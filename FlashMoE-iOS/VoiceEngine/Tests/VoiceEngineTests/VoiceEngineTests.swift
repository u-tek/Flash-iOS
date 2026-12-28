/*
 * VoiceEngineTests.swift: the port against the original, on the real model. `VOICE_MODEL` is the folder with its
 * files and `VOICE_GOLDEN` what tools/voice/golden.py wrote; without them only the parts that need neither run.
 */

import XCTest
import MLX
@testable import VoiceEngine

final class VoiceEngineTests: XCTestCase {
    private struct Case: Decodable { let text: String, voice: String, controls: [String: Double], eos: Int?, conditions: [Int] }

    private static let env = ProcessInfo.processInfo.environment
    private static let folder = env["VOICE_MODEL"].map { URL(fileURLWithPath: $0) }
    private static let golden = env["VOICE_GOLDEN"].map { URL(fileURLWithPath: $0) }
    private static let talk = folder.flatMap { try? VoiceTalk($0) }

    private func real() throws -> (VoiceTalk, URL) {
        guard Self.folder != nil, let g = Self.golden else { throw XCTSkip("VOICE_MODEL and VOICE_GOLDEN aren't set") }
        return (try XCTUnwrap(Self.talk), g)
    }
    private func numbers<T>(_ g: URL, _ name: String, _ type: T.Type) throws -> [T] {
        try Data(contentsOf: g.appendingPathComponent(name)).withUnsafeBytes { Array($0.bindMemory(to: T.self)) }
    }
    private func cases(_ g: URL) throws -> [(String, Case)] {
        try ["plain", "mood"].map { ($0, try JSONDecoder().decode(Case.self, from: Data(contentsOf: g.appendingPathComponent($0 + ".json")))) }
    }
    private func voice(_ name: String) throws -> [Float] {
        try VoiceTalk.voice(Data(contentsOf: XCTUnwrap(Self.folder).appendingPathComponent("voices/\(name).embedding.npy")))
    }

    func testWords() throws {
        let (talk, g) = try real()
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: g.appendingPathComponent("words.json"))) as? [[Any]])
        for pair in all {
            let text = try XCTUnwrap(pair[0] as? String), ids = try XCTUnwrap(pair[1] as? [Int])
            XCTAssertEqual(Array(talk.model.words.encode(text).dropFirst().dropLast()), ids, text)
        }
    }

    /// The same rows in, the same scores out, and with the same noise the same next row.
    func testScores() throws {
        let (talk, g) = try real(), m = talk.model
        for (name, c) in try cases(g) {
            let ids = try numbers(g, name + ".ids", Int32.self), rows = try numbers(g, name + ".rows", Int32.self), wide = m.books + 1
            XCTAssertEqual(talk.prompt(c.text), ids, "\(name): the prompt")
            let speaker = try talk.moods.speaker(voice(c.voice), c.controls)
            for (a, b) in zip(speaker, try numbers(g, name + ".speaker", Float.self)) { XCTAssertEqual(a, b, accuracy: 1e-4) }
            XCTAssertEqual(c.conditions, m.conditions)
            let push = try talk.moods.push(c.controls, width: m.width)
            let want = try numbers(g, name + ".scores", Float.self), noise = try numbers(g, name + ".noise", Float.self)
            let size = m.books * m.soundWords, steps = rows.count / wide
            let memory = VoiceMemory()
            var scores = m(MLXArray(ids, [ids.count / wide, wide]), memory, speaker: MLXArray(speaker), steps: m.conditions)
            var before: [[Int32]] = [], worst: Float = 0, off = 0
            for step in 0..<steps {
                let got = scores.asArray(Float.self)
                if (step + 1) * size <= want.count {
                    for b in 0..<m.books { for k in 0..<m.codes { worst = max(worst, abs(got[b * m.soundWords + k] - want[step * size + b * m.soundWords + k])) } }
                }
                let row = Array(rows[step * wide..<(step + 1) * wide])
                let drawn = MLXArray(Array(noise[step * size..<(step + 1) * size]), [m.books, m.soundWords])
                var picked = talk.pick(scores, noise: drawn, step: step, before: before).asArray(Int32.self)
                picked.append(Int32(m.textPad))
                off += zip(picked, row).filter { $0 != $1 }.count
                before.append(Array(row.dropLast()))
                let k = talk.moods.share(step + 1, rate: 15)
                var mood = push.steady.mapValues { MLXArray($0) }
                for (s, v) in push.fading { mood[s] = mood[s].map { $0 + MLXArray(v) * k } ?? MLXArray(v) * k }
                scores = m(MLXArray(row, [1, wide]), memory, mood: mood)
                eval([scores] + memory.arrays)
            }
            print("\(name): \(steps) steps, scores off by \(worst) at most, \(off) of \(steps * m.books) codes picked differently")
            XCTAssertLessThan(worst, 0.35, name)
            XCTAssertLessThan(off, steps * m.books / 50, name)
        }
    }

    /// The same codes give the same sound, in pieces.
    func testSound() throws {
        let (talk, g) = try real(), m = talk.model
        for (name, c) in try cases(g) {
            let rows = try numbers(g, name + ".rows", Int32.self), wide = m.books + 1
            // the original's sound begins with the silence, which is left out here so that it starts sooner
            let want = Array(try numbers(g, name + ".pcm", Float.self).dropFirst(VoiceTalk.quiet * talk.drawer.hop))
            var made = VoiceTalk.Rows(m, quiet: (0..<VoiceTalk.quiet).map { row in (0..<m.books).map { $0 <= row ? Int32(m.silence[$0]) : Int32(m.padCode) } })
            let sound = VoiceSound(talk.drawer)
            var out: [Float] = [], sent = 0
            for step in 0..<rows.count / wide {
                made.add(Array(rows[step * wide..<(step + 1) * wide - 1]))
                let (codes, over) = made.next(sent)
                if !codes.isEmpty {
                    sent += codes.count / m.books
                    out += sound.add(codes)
                }
                if over { break }
            }
            let rest = made.rest(sent)
            if !rest.isEmpty { out += sound.add(rest) }
            out += sound.finish()
            out.removeFirst(VoiceTalk.quiet * talk.drawer.hop)
            XCTAssertEqual(out.count, (try XCTUnwrap(c.eos)) * talk.drawer.hop, "\(name): the length")
            XCTAssertEqual(out.count, want.count)
            let error = zip(out, want).reduce(Float(0)) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }, power = want.reduce(Float(0)) { $0 + $1 * $1 }
            let db = 10 * log10(power / max(error, 1e-20))
            print("\(name): \(Float(out.count) / 44_100) s of sound, \(db) dB alike, the furthest sample off by \(zip(out, want).map { abs($0 - $1) }.max() ?? 0)")
            XCTAssertGreaterThan(db, 45, name)
        }
    }

    /// All of it, with its own noise: it ends by itself, makes sound, and stops when it's told to.
    func testTalks() throws {
        let (talk, _) = try real()
        var sound: [Float] = [], pieces = 0
        let start = Date()
        try talk.say("Oh, nice! How did it go?", voice: voice("Savannah_en-American_F_1"), manner: VoiceManner(["delivery.conversational": 2, "emotions.happy": 2]), seed: 3) {
            sound += $0
            pieces += 1
            return true
        }
        let long = Double(sound.count) / VoiceTalk.rate
        print("\(long) s of sound in \(pieces) pieces, made in \(Date().timeIntervalSince(start)) s")
        XCTAssertTrue((1...6).contains(long), "\(long) s")
        XCTAssertGreaterThan(pieces, 3)
        XCTAssertGreaterThan(sound.map { abs($0) }.max() ?? 0, 0.05)
        XCTAssertFalse(sound.contains { !$0.isFinite || abs($0) > 1 })
        if let to = Self.env["VOICE_OUT"] { try sound.withUnsafeBytes { try Data($0).write(to: URL(fileURLWithPath: to)) } }
        var count = 0
        try talk.say("This one is cut off after its first piece, because somebody talked over it.", voice: voice("Savannah_en-American_F_1"), seed: 3) { _ in count += 1; return false }
        XCTAssertEqual(count, 1)
        XCTAssertThrowsError(try talk.say("Hi", voice: voice("Savannah_en-American_F_1"), manner: VoiceManner(["no.such": 1])) { _ in true })
        XCTAssertThrowsError(try talk.say("Hi", voice: [1, 2, 3]) { _ in true })
    }

    func testCutsTheWords() {
        XCTAssertEqual(VoiceWords.cut("Hi there  you 12345!! ok "), ["Hi there", " ", " you ", "123", "45", "!!", " ok", " "])
        XCTAssertEqual(VoiceWords.cut(""), [])
    }

    /// A tone stays the same tone, whatever the pieces it comes in, and one too high to keep is gone.
    func testRate() {
        func tone(_ hz: Double, _ rate: Int) -> [Float] {
            let turn = 2 * Double.pi * hz / Double(rate)
            return (0..<rate).map { i in Float(sin(turn * Double(i))) }
        }
        func loudest(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).map { x, y in abs(x - y) }[200..<23_800].max() ?? 1 }
        func through(_ hz: Double, _ sizes: [Int]) -> [Float] {
            let x = tone(hz, 44_100)
            var r = VoiceRate(), out: [Float] = [], at = 0, i = 0
            while at < x.count {
                let n = min(sizes[i % sizes.count], x.count - at)
                out += r.add(Array(x[at..<at + n]))
                at += n
                i += 1
            }
            return out + r.finish()
        }
        for sizes in [[44_100], [1, 7, 2940, 441]] {
            let y = through(1000, sizes)
            XCTAssertEqual(y.count, 24_000)
            XCTAssertLessThan(loudest(y, tone(1000, 24_000)), 0.002)
            XCTAssertLessThan(loudest(through(15_000, sizes), [Float](repeating: 0, count: 24_000)), 0.002)
        }
    }

    func testReadsAVoice() throws {
        var file = Data([0x93]) + Data("NUMPY".utf8) + Data([1, 0])
        let head = "{'descr': '<f4', 'fortran_order': False, 'shape': (3,), }"
        file += Data([UInt8(head.utf8.count), 0]) + Data(head.utf8)
        for v in [Float(1), -2.5, 0.125] { withUnsafeBytes(of: v.bitPattern.littleEndian) { file.append(contentsOf: $0) } }
        XCTAssertEqual(try VoiceTalk.voice(file), [1, -2.5, 0.125])
        XCTAssertThrowsError(try VoiceTalk.voice(Data("nonsense, and long enough".utf8)))
        XCTAssertThrowsError(try VoiceTalk.voice(file.dropLast()))
    }
}
