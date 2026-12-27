import XCTest
@testable import HubKit

final class MomentsTests: XCTestCase {
    private var c: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }
    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date { c.date(from: DateComponents(year: y, month: m, day: d))! }

    func testOnlyWithSomethingToSpare() {
        XCTAssertTrue(Moments.mayPlay(saving: false, heat: 1, still: false))
        XCTAssertFalse(Moments.mayPlay(saving: true, heat: 0, still: false))
        XCTAssertFalse(Moments.mayPlay(saving: false, heat: 2, still: false))
        XCTAssertFalse(Moments.mayPlay(saving: false, heat: 0, still: true))
    }

    func testDaysInARowStopAtTheGap() {
        let days: Set<Date> = [day(2026, 12, 27), day(2026, 12, 26), day(2026, 12, 25), day(2026, 12, 23)]
        XCTAssertEqual(Moments.run(days, today: day(2026, 12, 27), calendar: c), [day(2026, 12, 27), day(2026, 12, 26), day(2026, 12, 25)])
        XCTAssertEqual(Moments.run(days, today: day(2026, 12, 28), calendar: c), [], "nothing was written today")
    }

    func testDaysInARowAtMostTwelve() {
        let days = Set((1...27).map { day(2026, 12, $0) })
        XCTAssertEqual(Moments.run(days, today: day(2026, 12, 27), calendar: c).count, 12)
    }

    func testDaysInARowOverTheClockChange() {
        // 25 October 2026 has 25 hours in Berlin, 29 March 23
        for (m, from, to) in [(10, 23, 27), (3, 27, 31)] {
            let days = Set((from...to).map { day(2026, m, $0) })
            XCTAssertEqual(Moments.run(days, today: day(2026, m, to), calendar: c).count, to - from + 1)
        }
    }

    func testFirstPictureOnlyOnce() {
        let id = UUID()
        XCTAssertTrue(Moments.isFirstPicture(of: id, sent: 0, shown: []))
        XCTAssertFalse(Moments.isFirstPicture(of: id, sent: 1, shown: []))
        XCTAssertFalse(Moments.isFirstPicture(of: id, sent: 0, shown: [id.uuidString]), "the chat was cleared")
        XCTAssertTrue(Moments.isFirstPicture(of: id, sent: 0, shown: [UUID().uuidString]))
    }

    func testMarksRunIntoEverySource() {
        let m = Moments.marks(pages: 40, sources: 5)
        XCTAssertEqual(m.count, 23)
        XCTAssertEqual(Set(m.map(\.to)), [0, 1, 2, 3, 4])
        XCTAssertTrue(m.allSatisfy { (0...1).contains($0.from) })
        XCTAssertLessThan(m.last!.delay, 0.3)
        XCTAssertEqual(Moments.marks(pages: 3, sources: 5).count, 5, "no source without one")
        XCTAssertEqual(Moments.marks(pages: 9, sources: 0), [])
    }

    func testLettersComeInOrder() {
        XCTAssertEqual(Moments.letter(0, of: 50, part: 0), 0)
        XCTAssertEqual(Moments.letter(49, of: 50, part: 1), 1)
        let half = (0..<50).map { Moments.letter($0, of: 50, part: 0.5) }
        XCTAssertEqual(half, half.sorted(by: >))
        XCTAssertEqual(half.first, 1); XCTAssertEqual(half.last, 0)
    }

    func testLanding() {
        XCTAssertTrue(Moments.hasLanded(was: true, isDone: true))
        XCTAssertFalse(Moments.hasLanded(was: false, isDone: true), "it was there when the app opened")
    }
}
