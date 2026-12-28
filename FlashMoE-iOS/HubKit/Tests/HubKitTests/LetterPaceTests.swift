import XCTest
@testable import HubKit

final class LetterPaceTests: XCTestCase {
    /// How far the letters have come, 30 times a second, of `words` words of five letters.
    private func frames(_ words: Int, every gap: Double) -> [Double] {
        var p = LetterPace(), out: [Double] = [], letters = 0
        for i in 0..<Int(Double(words) * gap * 30) {
            let now = Double(i) / 30
            let before = letters
            while letters / 5 < words, now >= Double(letters / 5) * gap { letters += 5 }
            if letters > before { p.arrived(letters, at: now) }
            out.append(Double(letters) - p.waiting(letters, at: now))
        }
        return out
    }

    func testASlowModelsLettersMoveOnEvenly() {
        for gap in [0.15, 0.25, 0.4] {
            let f = frames(24, every: gap).suffix(Int(gap * 30 * 12))
            let steps = zip(f, f.dropFirst()).map { $1 - $0 }
            XCTAssertGreaterThanOrEqual(steps.min()!, 0)
            XCTAssertLessThan(steps.max()!, 5 / (gap * 30) * 1.5, "no jumps at \(gap)")
            XCTAssertLessThan(steps.filter { $0 < 0.01 }.count, steps.count / 8, "no standing still at \(gap)")
        }
    }

    func testNeverFarBehind() {
        XCTAssertEqual(frames(200, every: 0.02).last!, 1000, accuracy: 25)
        var p = LetterPace()
        p.arrived(5, at: 0)
        p.arrived(10, at: 3)
        XCTAssertEqual(p.waiting(10, at: 3.5), 0)
        XCTAssertLessThanOrEqual(p.ends, 3.5)
    }

    func testWhatWasThereAlreadyDoesNotComeInAgain() {
        var p = LetterPace()
        XCTAssertEqual(p.waiting(300, at: 5), 0)
        XCTAssertEqual(p.waiting(4, at: 5), 4)
        p.arrived(300, at: 5)
        XCTAssertEqual(p.waiting(300, at: 5), 0)
        XCTAssertEqual(p.waiting(305, at: 5.2), 5)   // before it was told of them
        p.arrived(305, at: 5.2)
        XCTAssertEqual(p.waiting(305, at: 5.2), 5, accuracy: 0.001)
        p.arrived(301, at: 6)
        XCTAssertEqual(p.waiting(301, at: 6), 0)
        p.ended(301, at: 7)
        XCTAssertEqual(p.tail(at: p.ends), 0)
        XCTAssertEqual(p.waiting(301, at: p.ends), 0)
    }

    /// What's shown of the thinking starts at the same word for a good while.
    func testTheThinkingsLinesStand() {
        var text = "", starts = 0, first = ""
        for i in 0..<1500 {
            text += "word\(i % 97) "
            let end = ThinkingEnd.of(text)
            XCTAssertTrue(text.hasSuffix(end))
            XCTAssertGreaterThanOrEqual(end.count, min(text.count, 490))
            XCTAssertLessThan(end.count, 960)
            let f = String(end.prefix(12))
            if i > 5, f != first { starts += 1 }
            first = f
        }
        XCTAssertLessThan(starts, 30)
        let paragraphs = String(repeating: "A line of thought that goes on for a bit.\n", count: 40)
        XCTAssertTrue(ThinkingEnd.of(paragraphs).hasPrefix("A line"))
        XCTAssertEqual(ThinkingEnd.of("Short."), "Short.")
    }
}
