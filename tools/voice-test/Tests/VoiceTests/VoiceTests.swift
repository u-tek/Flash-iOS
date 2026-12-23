/*
 * VoiceTests.swift — a reply arrives a few letters at a time, is cut, spoken by Phonon and
 * trimmed as in the app (SpeechCutter, PauseTrimmer): how soon each piece starts, how fast it's
 * made, how long the pauses are. Writes reply.wav to listen to.
 */

import AVFoundation
import FluidAudio
import HubKit
import XCTest

final class VoiceTests: XCTestCase {
    func testAReplyIsSpokenFasterThanItPlays() async throws {
        let reply = "**Sure.** The museum opens at 9:30 [1] and tickets are $18 [2], so I'd get there early.\n\nWant me to look up the train as well?"
        var cutter = SpeechCutter()
        var pieces: [String] = []
        for n in stride(from: 1, through: reply.count, by: 5) { pieces += cutter.take(String(reply.prefix(n))) }
        pieces += cutter.take(reply, final: true)
        XCTAssertEqual(pieces.first, "Sure.")

        let voice = PocketTtsSmallManager(model: .phonon31m)
        let t0 = Date()
        try await voice.initialize()
        print(String(format: "VOICE downloaded and loaded in %.1f s", Date().timeIntervalSince(t0)))
        let names = try await voice.availableVoices()
        for n in ["en_us_Zoey", "en_us_Easton", "en_gb_Maeve"] { XCTAssertTrue(names.contains(n), "\(n) is missing") }

        var all: [Float] = []
        for piece in ["Hello."] + pieces {   // the first one warms it up
            var trimmer = PauseTrimmer(sampleRate: 24_000, pause: PauseTrimmer.pause(after: piece))
            var out: [Float] = []
            var first: TimeInterval?
            let t = Date()
            for try await frame in try await voice.synthesizeStreaming(text: piece, voice: "en_us_Zoey") {
                out += trimmer.add(frame.samples)
                if first == nil, !out.isEmpty { first = Date().timeIntervalSince(t) }
            }
            out += trimmer.finish()
            let took = Date().timeIntervalSince(t), long = Double(out.count) / 24_000
            print(String(format: "VOICE first sound %.0f ms, %.1fx real time, %.2f s: ", (first ?? 0) * 1000, long / took, long) + piece)
            if piece == "Hello." { continue }
            XCTAssertLessThan(took, long, "slower than it plays: \(piece)")
            all += out
        }
        XCTAssertLessThan(longestSilence(all), 0.45)
        if let path = ProcessInfo.processInfo.environment["VOICE_WAV"] { try write(all, URL(fileURLWithPath: path)) }
    }

    private func longestSilence(_ s: [Float]) -> Double {
        var best = 0, run = 0
        for i in stride(from: 0, to: s.count - 240, by: 240) {
            let loud = s[i..<(i + 240)].reduce(Float(0)) { max($0, abs($1)) } > 0.01
            run = loud ? 0 : run + 240
            best = max(best, run)
        }
        return Double(best) / 24_000
    }

    private func write(_ s: [Float], _ url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(s.count))!
        buffer.frameLength = AVAudioFrameCount(s.count)
        for i in s.indices { buffer.floatChannelData![0][i] = s[i] }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1,
                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]
        try AVAudioFile(forWriting: url, settings: settings).write(from: buffer)
    }
}
