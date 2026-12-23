/*
 * DictationTests.swift — the app's own SpeechModel.swift on real speech (LibriSpeech, fetched by
 * the workflow into DICTATION_DIR as 0.flac + 0.txt …): how many words come out wrong, what it's
 * like while someone is still talking, whether names from the chat are spelled right, how much
 * memory it takes.
 */

import AVFoundation
import HubKit
import XCTest

final class DictationTests: XCTestCase {
    private struct Clip { var name: String, sound: [Float], text: String }

    private func clips() throws -> [Clip] {
        let dir = try XCTUnwrap(ProcessInfo.processInfo.environment["DICTATION_DIR"], "no clips")
        let files = try FileManager.default.contentsOfDirectory(atPath: dir).filter { $0.hasSuffix(".txt") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return try files.map { f in
            let base = URL(fileURLWithPath: dir).appendingPathComponent(String(f.dropLast(4)))
            return Clip(name: String(f.dropLast(4)), sound: try Self.samples(base.appendingPathExtension("flac")),
                        text: try String(contentsOf: base.appendingPathExtension("txt"), encoding: .utf8))
        }
    }

    private static func buffer(_ url: URL) throws -> AVAudioPCMBuffer {
        let f = try AVAudioFile(forReading: url)
        let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
        try f.read(into: b)
        return b
    }

    /// As the app takes a microphone's sound.
    private static func samples(_ url: URL) throws -> [Float] {
        let k = SoundKeeper(), b = try buffer(url)
        k.add(try XCTUnwrap(SoundKeeper.mono(b)))
        return k.all
    }

    // MARK: how many words are wrong

    private static let spelled = ["mr": "mister", "mrs": "missus", "dr": "doctor", "st": "saint", "ok": "okay"]
    static func words(_ s: String) -> [String] {
        s.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "-", with: " ")
            .split { !($0.isLetter || $0.isNumber || $0 == "'") }.map { spelled[String($0)] ?? String($0) }
    }

    /// Words added, dropped or changed.
    static func wrong(_ heard: [String], _ said: [String]) -> Int {
        var row = Array(0...said.count)
        for (i, h) in heard.enumerated() {
            var last = row[0]
            row[0] = i + 1
            for (j, s) in said.enumerated() {
                let next = min(row[j + 1] + 1, row[j] + 1, last + (h == s ? 0 : 1))
                last = row[j + 1]
                row[j + 1] = next
            }
        }
        return row[said.count]
    }

    private static var memory: Double {
        var info = task_vm_info_data_t()
        var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let r = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) }
        }
        return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    func testReadsSpeechRight() async throws {
        let all = try clips()
        XCTAssertGreaterThan(all.count, 10)
        let before = Self.memory
        var t = Date()
        try await SpeechModel.shared.load()
        print(String(format: "CHECK dictation loaded in %.1f s", Date().timeIntervalSince(t)))
        _ = try await SpeechModel.shared.words(all[0].sound)
        print(String(format: "CHECK dictation memory: +%.0f MB", Self.memory - before))
        var said = 0, bad = 0, seconds = 0.0
        t = Date()
        for c in all {
            let heard = try await SpeechModel.shared.words(c.sound).map(\.text).joined(separator: " ")
            let h = Self.words(heard), s = Self.words(c.text), w = Self.wrong(h, s)
            said += s.count; bad += w; seconds += Double(c.sound.count) / SpeechModel.rate
            if w > 0 { print("CHECK clip \(c.name): \(w) of \(s.count) wrong: \(heard)") }
        }
        let took = Date().timeIntervalSince(t)
        print(String(format: "CHECK dictation: %d of %d words wrong (%.1f%%), %.0f s of speech in %.1f s (%.0fx real time)",
                     bad, said, 100 * Double(bad) / Double(said), seconds, took, seconds / took))
        XCTAssertLessThan(Double(bad) / Double(said), 0.08)
    }

    /// Several clips as one message, at the speed they were said.
    @MainActor
    func testWhileTalking() async throws {
        let some = try clips().filter { $0.sound.count < Int(12 * SpeechModel.rate) }.prefix(5)
        let gap = [Float](repeating: 0, count: Int(0.5 * SpeechModel.rate))
        let sound = some.flatMap { $0.sound + gap }, text = some.map(\.text).joined(separator: " ")
        try await SpeechModel.shared.load()
        let live = LiveTranscript()
        var first: Double?, taken: [Double] = [], back = 0, settledBefore = ""
        let start = Date()
        live.onChange = {
            if first == nil { first = Date().timeIntervalSince(start) }
            taken.append(live.took)
            let s = live.spoken.settled
            // words that had been shown as settled and changed all the same
            back += zip(settledBefore.split(separator: " "), s.split(separator: " ")).filter { $0 != $1 }.count
            settledBefore = s
        }
        live.start()
        let step = 1600, format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: SpeechModel.rate, channels: 1, interleaved: false)!
        for i in stride(from: 0, to: sound.count, by: step) {
            let n = min(step, sound.count - i), b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
            b.frameLength = AVAudioFrameCount(n)
            for j in 0..<n { b.floatChannelData![0][j] = sound[i + j] }
            live.sound.add(b)
            try await Task.sleep(until: .now + .seconds(max(0, Double(i + n) / SpeechModel.rate - Date().timeIntervalSince(start))), clock: .continuous)
        }
        let t = Date(), heard = await live.finish()
        let last = Date().timeIntervalSince(t)
        let s = Self.words(text), w = Self.wrong(Self.words(heard), s)
        print(String(format: "CHECK live: first words after %.1f s, %d readings, %.0f ms each on average, %.0f ms at most, done %.0f ms after the end",
                     first ?? -1, live.readings, 1000 * taken.reduce(0, +) / Double(max(1, taken.count)), 1000 * (taken.max() ?? 0), 1000 * last))
        print("CHECK live: \(w) of \(s.count) words wrong, \(back) settled words changed afterwards, \(Int(Double(sound.count) / SpeechModel.rate)) s")
        print("CHECK live: \(Dictated.tidy(heard, english: true))")
        XCTAssertLessThan(Double(w) / Double(s.count), 0.1)
        XCTAssertLessThan(last, 1.5)
    }

    /// Names from the chat, said by the Mac's own voice.
    func testSpellsNamesFromTheChat() async throws {
        let line = "Send the Aurora sheet to Priyanka Raghunathan and ask Siobhan about ComfyUI."
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("names.wav")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        p.arguments = ["-o", url.path, "--data-format=LEI16@22050", line]
        try p.run(); p.waitUntilExit()
        let sound = try Self.samples(url)
        let names = Dictated.names(in: "I talked to Priyanka Raghunathan today. Then Siobhan opened ComfyUI, and Siobhan liked it.")
        let plain = try await SpeechModel.shared.words(sound).map(\.text).joined(separator: " ")
        let helped = try await SpeechModel.shared.words(sound, names: names).map(\.text).joined(separator: " ")
        print("CHECK names without help: \(plain)")
        print("CHECK names with \(names): \(helped)")
        let right = { (s: String) in ["Priyanka", "Raghunathan", "Siobhan", "ComfyUI"].filter { s.contains($0) }.count }
        XCTAssertGreaterThanOrEqual(right(helped), right(plain))
        // and they don't creep into speech that has nothing to do with them
        let other = try clips()[0]
        let a = try await SpeechModel.shared.words(other.sound).map(\.text), b = try await SpeechModel.shared.words(other.sound, names: names).map(\.text)
        print("CHECK names left alone: \(a == b)")
        XCTAssertFalse(names.contains { n in b.joined(separator: " ").contains(n) })
    }

    /// A long recording from a file, with the second each sentence starts at.
    func testRecording() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("long.wav")
        let some = try clips().prefix(12), sound = some.flatMap { $0.sound }
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: SpeechModel.rate, channels: 1, interleaved: false)!
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sound.count))!
        b.frameLength = AVAudioFrameCount(sound.count)
        for i in sound.indices { b.floatChannelData![0][i] = sound[i] }
        do { try AVAudioFile(forWriting: url, settings: format.settings).write(from: b) }
        let t = Date(), words = try await SpeechModel.shared.words(in: url)
        let lines = Dictated.sentences(words), s = Self.words(some.map(\.text).joined(separator: " "))
        let w = Self.wrong(Self.words(words.map(\.text).joined(separator: " ")), s)
        print(String(format: "CHECK recording: %.0f s read in %.1f s, %d of %d words wrong, %d sentences", Double(sound.count) / SpeechModel.rate,
                     Date().timeIntervalSince(t), w, s.count, lines.count))
        XCTAssertLessThan(Double(w) / Double(s.count), 0.1)
        XCTAssertEqual(lines.map(\.start), lines.map(\.start).sorted())
    }
}
