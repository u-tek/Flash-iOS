import XCTest
@testable import HubKit

final class JournalHealthTests: XCTestCase {
    private let c: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    private func at(_ day: Int, _ hour: Int = 0, _ min: Int = 0) -> Date { c.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: min))! }

    func testANightBelongsToTheMorningAfter() {
        let h = JournalHealth(sleep: [
            .init(from: at(1, 23), to: at(2, 3), kind: .asleep), .init(from: at(2, 3), to: at(2, 3, 30), kind: .awake), .init(from: at(2, 3, 30), to: at(2, 7), kind: .asleep),
            // the phone's own idea of the same night
            .init(from: at(1, 23, 30), to: at(2, 6), kind: .asleep), .init(from: at(1, 22, 30), to: at(2, 7, 30), kind: .inBed),
            // asleep before midnight, and only in bed
            .init(from: at(2, 21), to: at(2, 23), kind: .asleep), .init(from: at(3, 23), to: at(4, 7), kind: .inBed),
            .init(from: at(5, 7), to: at(5, 7), kind: .asleep),
        ], steps: [at(2): 8400.4, at(3): 0], calendar: c)
        XCTAssertEqual(h.days, [at(2): .init(slept: 7.5, steps: 8400), at(3): .init(slept: 2), at(4): .init(inBed: 8)])
        XCTAssertEqual(h.figures(at(2)), [.init(name: "Sleep", value: "7.5 h"), .init(name: "Steps", value: "8,400")])
        XCTAssertEqual(h.figures(at(4)), [.init(name: "In bed", value: "8 h")])
        XCTAssertEqual(h.figures(at(9)), [])
        XCTAssertEqual(h.line(at(2)), "7.5 h sleep, 8,400 steps")
        XCTAssertNil(h.line(at(9)))
        XCTAssertEqual([0, 950, 12_034, 1_200_000].map(JournalHealth.grouped), ["0", "950", "12,034", "1,200,000"])
    }

    private func health(_ n: Int, slept: (Int) -> Double, steps: (Int) -> Double) -> JournalHealth {
        JournalHealth(sleep: (1...n).map { .init(from: at($0), to: at($0).addingTimeInterval(slept($0) * 3600), kind: .asleep) }, steps: Dictionary(uniqueKeysWithValues: (1...n).map { (at($0), steps($0)) }), calendar: c)
    }

    func testChartsStandBesideTheEntries() {
        var e = JournalEntry(at: at(2, 21), text: "Slept five hours", mood: 2)
        e.numbers = [.init("Sleep", 5, "h")]
        let h = health(6, slept: { _ in 8 }, steps: { Double($0) * 1000 })
        let s = JournalSeries.all([e], health: h, calendar: c)
        XCTAssertEqual(s.map(\.name), ["Mood", "Sleep", "Steps"])
        // what was written wins over what was measured
        XCTAssertEqual(s[1].days.map(\.value), [8, 5, 8, 8, 8, 8])
        XCTAssertEqual(s[2].days.map(\.value), [1000, 2000, 3000, 4000, 5000, 6000])
        XCTAssertEqual(JournalSeries.all([e], health: JournalHealth(), calendar: c), JournalSeries.all([e], calendar: c))
        // two days aren't a chart
        XCTAssertEqual(JournalSeries.all([e], health: health(2, slept: { _ in 8 }, steps: { _ in 1 }), calendar: c).map(\.name), ["Mood"])
        // the entries' own chart makes way for the one with both
        let own = (1...4).map { d in var e = JournalEntry(at: at(d, 21), text: "x", mood: 3); e.numbers = [.init("Coffee", 2), .init("Sleep", 6, "h")]; return e }
        XCTAssertEqual(JournalSeries.all(own, health: h, calendar: c).map(\.name), ["Mood", "Sleep", "Steps", "Coffee"])
    }

    func testMoodAgainstSleep() {
        let entries = (1...20).map { JournalEntry(at: at($0, 21), text: "x", mood: $0 % 2 == 0 ? 4 : 2) }
        let h = health(20, slept: { $0 % 2 == 0 ? 8 : 6 }, steps: { _ in 5000 })
        XCTAssertNil(JournalAsk.compare("Mood", by: "Sleep", in: entries, calendar: c))
        XCTAssertEqual(JournalAsk.compare("Mood", by: "Sleep", in: entries, health: h, calendar: c)?.map(\.average), [2, 4])
    }

    func testAMonthsChartsHaveItButNotTheMonthAModelReads() {
        let entries = (2...6).map { JournalEntry(at: at($0, 21), text: "x", mood: 3) }
        let m = JournalMonth(at(1), of: entries, calendar: c), h = health(9, slept: { _ in 8 }, steps: { Double($0) })
        XCTAssertEqual(m.charts(health: h, calendar: c).map(\.name), ["Mood", "Sleep", "Steps", JournalMonth.wordsName])
        XCTAssertEqual(m.charts(health: JournalHealth(), calendar: c), m.series)
        XCTAssertFalse(m.prompt(made: []) { _ in "" }.contains("Sleep"))
        // nothing from the month before
        let before = JournalHealth(sleep: [], steps: Dictionary(uniqueKeysWithValues: (1...5).map { (at(1).addingTimeInterval(-86_400 * Double($0)), 900) }), calendar: c)
        XCTAssertEqual(m.charts(health: before, calendar: c), m.series)
        XCTAssertEqual(JournalMonth(at(1), of: [], calendar: c).charts(health: h, calendar: c), [])
    }

    func testItIsNeverInAnExport() {
        // it can't even be encoded
        XCTAssertFalse((JournalHealth() as Any) is Encodable)
        XCTAssertFalse((JournalHealth.Day() as Any) is Encodable)
        let text = JournalEntry.markdown([JournalEntry(at: at(2, 21), text: "A quiet day")]) { _ in "2 December" }
        XCTAssertFalse(text.contains("Sleep") || text.contains("teps"))
    }
}
