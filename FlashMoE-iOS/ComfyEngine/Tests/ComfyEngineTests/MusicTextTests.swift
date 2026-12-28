import Foundation
import XCTest
@testable import ComfyEngine

/// The parts of the music engine that need no model.
final class MusicTextTests: XCTestCase {
    func testTheChatItWasTrainedOn() {
        XCTAssertEqual(MusicText.chat(style: "  Quiet piano  ", lyrics: "[Verse]\r\n"),
                       "<|im_start|>system\n# Instruction\nGenerate audio semantic tokens based on the given conditions:<|im_end|>\n<|im_start|>user\n# Caption\nQuiet piano\n\n# Lyric\n[Instrumental]\n\n\n# Reference\nnone\nuse_abc: false<|im_end|>\n<|im_start|>assistant\n")
        XCTAssertTrue(MusicText.chat(style: "Pop", lyrics: "[Verse]\n  Rain on the roof \n").contains("# Lyric\n[Verse]\nRain on the roof\n\n\n# Reference"))
    }

    func testReadsAPlan() throws {
        var p = try XCTUnwrap(MusicText.Plan("<think>\nbpm: 80\ncaption: |\n  Piano in a quiet room.\nduration: 120\nlanguage: zxx\n</think>\nmore"))
        XCTAssertEqual(p.value("caption"), "Piano in a quiet room."); XCTAssertEqual(p.value("bpm"), "80")
        p.set(seconds: 45)
        XCTAssertTrue(p.text.contains("\nduration: 45\nlanguage: zxx\n</think>") && p.text.hasSuffix("</think>"))
        p = try XCTUnwrap(MusicText.Plan("<think>\ncaption: 'A dreamy song: it''s slow,\n  with soft drums'\ntimesignature: '4'\nkeyscale: null\n</think>"))
        XCTAssertEqual(p.value("caption"), "A dreamy song: it's slow, with soft drums"); XCTAssertEqual(p.value("timesignature"), "4"); XCTAssertNil(p.value("keyscale"))
        p.set(seconds: 30)
        XCTAssertTrue(p.text.hasSuffix("duration: 30\n</think>"))
        XCTAssertNil(MusicText.Plan("<think>\nbpm: 80"))
    }

    func testTheWindowsJoinWithoutAGap() {
        var t = MusicTimeline(), got: [Float] = []
        let total = 1400
        XCTAssertNil(t.next(available: 700, closed: false))
        while let w = t.next(available: total, closed: true) {
            let first = w.start * MusicText.samplesPerFrame
            let sound = (0..<(w.frames * MusicText.samplesPerFrame)).flatMap { [Float(first + $0), -Float(first + $0)] }
            got += t.accept(w, latent: [Float](repeating: 0.5, count: w.frames * 128), sound: sound)
        }
        got += t.finish()
        XCTAssertEqual(got.count, total * 1920 * 2)
        XCTAssertLessThan(stride(from: 0, to: got.count, by: 2).reduce(Float(0)) { max($0, abs(got[$1] - Float($1 / 2))) }, 0.5)
    }

    func testDrawsLikeTheModelsOwnCode() {
        let probs: [Float] = [0.05, 0.2, 0.2, 0.1, 0.2, 0.2, 0.05], scores = probs.map { log($0) }
        XCTAssertEqual(TokenDice(seed: 0, temperature: 1, topK: 3, topP: 1).choices(scores, played: []).map(\.index), [1, 2, 4])
        XCTAssertEqual(TokenDice(seed: 0, temperature: 1, topK: 3, topP: 0.6).choices(scores, played: []).map(\.index), [1, 2])
        XCTAssertEqual(TokenDice(seed: 0, temperature: 1, topK: 2, topP: 1, penalty: 2, window: 50).choices(scores, played: [1, 1, 2]).map(\.index), [4, 5])
        var a = TokenDice(seed: 7, temperature: 1, topK: 0, topP: 1), n = [Int](repeating: 0, count: 7)
        for _ in 0..<20_000 { n[a.pick(scores, played: [])] += 1 }
        XCTAssertEqual(Double(n[1]) / 20_000, 0.2, accuracy: 0.015)
    }

    func testTheSolverIsExactForAStraightLine() {
        let end = MusicSolver.run(0.0, steps: 5, velocity: { _, t in t }, step: { x, v, h in x - h * v.reduce(0) { $0 + $1.0 * $1.1 } })
        XCTAssertEqual(end, -0.5, accuracy: 1e-12)
    }

    func testLanguage() {
        XCTAssertEqual(MusicText.language(planned: nil, lyrics: "[verse]") { _ in "de" }, "zxx")
        XCTAssertEqual(MusicText.language(planned: "unknown", lyrics: "[verse]\nRegen") { _ in "de" }, "de")
        XCTAssertEqual(MusicText.language(planned: "fr, en", lyrics: "la pluie") { _ in nil }, "fr")
    }
}
