import XCTest
@testable import HubKit

final class JournalYearsTests: XCTestCase {
    private let c: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Berlin")!; return c }()
    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 21) -> Date { c.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }

    func testTheSameDayInOtherYears() {
        let late = JournalEntry(at: at(2025, 12, 29, 2), text: "Still up."), evening = JournalEntry(at: at(2025, 12, 28), text: "Snow.")
        let old = JournalEntry(at: at(2023, 12, 28), text: "First one.")
        let all = [JournalEntry(at: at(2026, 12, 28, 9), text: "Today."), late, evening, JournalEntry(at: at(2025, 12, 28, 3), text: "The day before."),
                   JournalEntry(at: at(2024, 12, 27), text: "No."), JournalEntry(at: at(2024, 12, 28), text: ""), old]
        let years = JournalYear.before(at(2026, 12, 28), in: all, calendar: c)
        XCTAssertEqual(years.map(\.year), [2023, 2025])
        XCTAssertEqual(years.last?.entries.map(\.id), [evening.id, late.id])
        XCTAssertEqual(years.last?.day, c.startOfDay(for: at(2025, 12, 28)))
        // after midnight it's still that day
        XCTAssertEqual(JournalYear.before(at(2026, 12, 29, 1), in: all, calendar: c), years)
        XCTAssertEqual(JournalYear.before(at(2026, 12, 28), in: all, most: 1, calendar: c).map(\.year), [2025])
        XCTAssertTrue(JournalYear.before(at(2026, 6, 1), in: all, calendar: c).isEmpty)
    }

    func testALeapDay() {
        let e = JournalEntry(at: at(2024, 2, 29), text: "Extra.")
        XCTAssertTrue(JournalYear.before(at(2025, 2, 28), in: [e], calendar: c).isEmpty)
        XCTAssertEqual(JournalYear.before(at(2028, 2, 29), in: [e], calendar: c).count, 1)
    }
}
