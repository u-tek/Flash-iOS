import XCTest
@testable import HubKit

final class BookNotesTests: XCTestCase {
    let filler = "The cabin has storage in the doors and under the seats. Seat belts must be worn at all times by every passenger. "
    func manual() -> [String] {
        var p = (1...40).map { "Section \($0)\n\n" + String(repeating: filler, count: 14) }
        p[17] += "\n\nChanging a tyre: park on level ground, loosen the wheel nuts, then raise the car with the jack. Tighten the nuts to 103 Nm."
        p[30] += "\n\nThe tyre pressure is 230 kPa at the front and 210 kPa at the rear when cold."
        return p
    }

    func testPartsCoverEveryPageInOrder() {
        let b = BookNotes(title: "Car manual", pages: manual())
        XCTAssertEqual(b.pages, 40)
        XCTAssertEqual(b.parts.first?.from, 1); XCTAssertEqual(b.parts.last?.to, 40)
        for (a, c) in zip(b.parts, b.parts.dropFirst()) { XCTAssertLessThanOrEqual(a.to, c.from + 1); XCTAssertLessThanOrEqual(a.from, c.from) }
        XCTAssertTrue(b.parts.allSatisfy { $0.text.count <= 6100 })
        XCTAssertTrue(b.parts.contains { $0.text.contains("103 Nm") })
        // one page with no breaks at all still splits, and loses nothing
        let run = BookNotes(title: "x", pages: [String(repeating: filler, count: 200)], size: 3000)
        XCTAssertGreaterThan(run.parts.count, 6)
        XCTAssertEqual(run.parts.map { $0.text.filter { !$0.isWhitespace }.count }.reduce(0, +), String(repeating: filler, count: 200).filter { !$0.isWhitespace }.count)
        XCTAssertTrue(BookNotes(title: "empty", pages: ["", " "]).parts.isEmpty)
    }

    func testReadsToTheEndAndSkips() async throws {
        var b = BookNotes(title: "Car manual", pages: manual())
        var asks = 0, last = 0.0
        while !b.isDone {
            if asks == 2 { b.skip() }
            b = try await BookNotes.advance(b) { system, prompt, _ in system.contains("sum up") ? "A car manual." : "Notes: " + (prompt.contains("103 Nm") ? "Wheel nuts take 103 Nm." : "Seats and belts.") }
            asks += 1
            XCTAssertGreaterThanOrEqual(b.progress, last); last = b.progress
            XCTAssertLessThan(asks, 100)
        }
        XCTAssertEqual(b.progress, 1); XCTAssertEqual(b.skipped, 1); XCTAssertEqual(asks, b.parts.count)
        XCTAssertEqual(try JSONDecoder().decode(BookNotes.self, from: JSONEncoder().encode(b)), b)
    }

    func testFindsTheRightPage() async throws {
        var b = BookNotes(title: "Car manual", pages: manual())
        let early = b.context(for: "How tight should the wheel nuts be?")
        XCTAssertTrue(early.contains("103 Nm"), "the text can be searched before it's been read")
        while !b.isDone { b = try await BookNotes.advance(b) { s, _, _ in s.contains("sum up") ? "A car manual." : "Seats and belts." } }
        let c = b.context(for: "What are the tyre pressures?", limit: 4000)
        XCTAssertTrue(c.contains("230 kPa")); XCTAssertTrue(c.contains("Overview: A car manual.")); XCTAssertLessThanOrEqual(c.count, 4000)
        XCTAssertTrue(c.range(of: "page 31|pages \\d+ to 3[1-9]", options: .regularExpression) != nil, c)
        let later = b.context(for: "And how tight are the wheel nuts?", limit: 2000, brief: true)
        XCTAssertTrue(later.contains("103 Nm")); XCTAssertFalse(later.contains("Notes:")); XCTAssertLessThanOrEqual(later.count, 2000)
        XCTAssertEqual(b.context(for: "zebra", brief: true), "")
        XCTAssertGreaterThan(b.seconds(at: ModelPace(reads: 300, writes: 30)), 10)
        let plain = BookNotes(title: "notes.txt", pages: [String(repeating: filler, count: 200)], hasPages: false)
        XCTAssertTrue(plain.context(for: "seat belts").contains("[part 1]"))
        // nothing matches: the overview and notes still go in
        let n = b.context(for: "zebra")
        XCTAssertTrue(n.contains("Notes:")); XCTAssertFalse(n.contains("Passages:"))
    }
}
