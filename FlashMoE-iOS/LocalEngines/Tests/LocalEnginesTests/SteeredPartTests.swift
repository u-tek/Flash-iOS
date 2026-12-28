/*
 * SteeredPartTests.swift — which part of a reply gets the chat's mood: the answer, not the
 * thinking before it.
 */

import XCTest
@testable import LocalEngines

final class SteeredPartTests: XCTestCase {
    /// On or off while each of these pieces is the last one written.
    private func parts(_ pieces: [String], opened: Bool) -> [Bool] {
        var p = SteeredPart(opened: opened)
        return pieces.map { p.wrote(Array($0.utf8)); return p.isOn }
    }

    func testAnAnswerAlone() {
        XCTAssertTrue(SteeredPart(opened: false).isOn)
        XCTAssertEqual(parts(["You", " opened", " <think>", "</think>"], opened: false), [true, true, true, true])
        XCTAssertEqual(parts(["\n", "<", "b>"], opened: false), [true, true, true])
    }

    func testThinkingFirst() {
        // the prompt opened it
        XCTAssertFalse(SteeredPart(opened: true).isOn)
        XCTAssertEqual(parts(["Hm", ", why", "</think>", "You", "<think>"], opened: true), [false, false, true, true, true])
        // cut into pieces anywhere
        XCTAssertEqual(parts(["a long thought about it </", "thi", "nk>", "\n\nYou"], opened: true), [false, false, true, true])
        // the model opened it itself
        XCTAssertEqual(parts(["\n", "<think>", "Hm", "</think>", "You"], opened: false), [true, false, false, true, true])
        XCTAssertEqual(parts(["<th", "ink>", "Hm", "</think>"], opened: false), [true, false, false, true])
    }

    /// Settled, nothing is looked at any more.
    func testCostsNothingAfterwards() {
        var p = SteeredPart(opened: false), asked = 0
        func piece(_ s: String) -> [UInt8] { asked += 1; return Array(s.utf8) }
        p.wrote(piece("You"))
        for _ in 0..<50 { p.wrote(piece(" opened")) }
        XCTAssertEqual(asked, 1)
    }
}
