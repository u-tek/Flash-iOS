import XCTest
@testable import HubKit

final class ChaptersTests: XCTestCase {
    private typealias R = RecordingReading
    private let lines = [R.Line(start: 1, text: "Thanks for coming in again."), R.Line(start: 40, text: "Mostly the booking system."),
                         R.Line(start: 1140, text: "You'd work with Jonas."), R.Line(start: 1925, text: "We'll let you know by Thursday."), R.Line(start: 3700, text: "Bye.")]

    func testNameAndChapters() {
        let r = R.read("TITLE: Second interview\n[0:00] The old job\n- [19:05] The team\n[19:20] Again the team\n[32:10] What's next\n[1:01:45] Goodbye", lines: lines)
        XCTAssertEqual(r.title, "Second interview")
        XCTAssertEqual(r.chapters.map(\.title), ["The old job", "The team", "What's next", "Goodbye"])
        XCTAssertEqual(r.chapters.map(\.start), [1, 1140, 1925, 3700], "each starts where something was said")
    }

    func testOneChapterIsNone() {
        XCTAssertEqual(R.read("TITLE: Note\n[0:00] All of it", lines: lines).chapters, [])
        XCTAssertNil(R.read("I can't do that", lines: lines).title)
    }

    func testLinesInChapters() {
        let c = [R.Chapter(title: "a", start: 1), R.Chapter(title: "b", start: 1140), R.Chapter(title: "c", start: 1925)]
        XCTAssertEqual(R.lines(lines, in: c), [0..<2, 2..<3, 3..<5])
        XCTAssertEqual(R.lines(lines, in: []), [0..<5])
        XCTAssertEqual(R.lines([], in: []), [])
    }

    func testTheLineBeingSaid() {
        XCTAssertNil(R.line(at: 0, in: lines))
        XCTAssertEqual(R.line(at: 1, in: lines), 0)
        XCTAssertEqual(R.line(at: 39, in: lines), 0)
        XCTAssertEqual(R.line(at: 2000, in: lines), 3)
        XCTAssertEqual(R.line(at: 9999, in: lines), 4)
    }

    func testTimes() {
        XCTAssertEqual(R.times(in: "By Thursday [32:05], one more call (1:00:10). At 5:30 pm."), [1925, 3610])
        XCTAssertEqual(R.withoutTimes("By Thursday [32:05], one more call [1:00:10]."), "By Thursday, one more call.")
        XCTAssertEqual(R.clock(3700), "1:01:40")
    }

    func testOutlineFits() {
        let many = (0..<900).map { R.Line(start: Double($0) * 5, text: String(repeating: "word ", count: 30)) }
        let o = R.outline(many, most: 6000)
        XCTAssertLessThanOrEqual(o.count, 6400)
        XCTAssertTrue(o.hasPrefix("[0:00]"))
        XCTAssertGreaterThan(R.times(in: o).last ?? 0, 4000, "the end counts too")
        XCTAssertEqual(R.outline(lines, most: 6000).split(separator: "\n").count, 5)
    }

    func testPlainTitle() {
        XCTAssertEqual(R.plainTitle([R.Line(start: 0, text: "Call the installer on Monday, and ask about the radiators.")]), "Call the installer on Monday, and")
        XCTAssertEqual(R.plainTitle([R.Line(start: 0, text: "Buy milk. Then go home.")]), "Buy milk")
        XCTAssertNil(R.plainTitle([]))
    }
}
