import XCTest
@testable import HubKit

final class JournalTests: XCTestCase {
    private var c: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Australia/Sydney")!; return c }()
    private func at(_ d: Int, _ h: Int = 22, month: Int = 12) -> Date { c.date(from: DateComponents(year: 2026, month: month, day: d, hour: h))! }

    func testReadsOnlyWhatTheEntrySays() {
        let e = JournalEntry(at: at(24), text: "Saw the flat. 1,450 a month. They’ll tell us by Tuesday. Slept seven and a half hours, one coffee. Ran along the canal.")
        let n = JournalReading.read("""
        mood | 5
        number | sleep | 7.5 | hours
        number | Coffees | 1 | cups
        number | rent | 1450 |
        number | steps | 9000 |
        did | run
        did | gym
        did | saw
        keep | 2026-12-24 | 1
        about | the flat
        - keep | They answer by Tuesday | 2026-12-29 | 2
        ask | What does Ana need to see before you'd sign?
        Hope this helps!
        """, of: e, names: ["Coffee", "Run"], topics: ["The flat"])
        XCTAssertEqual(n.mood, 5)
        XCTAssertEqual(n.numbers, [.init("Sleep", 7.5, "h"), .init("Coffee", 1), .init("Rent", 1450)])
        XCTAssertEqual(n.did, ["Run"])
        XCTAssertEqual(n.topics, ["The flat"])
        XCTAssertEqual(n.keep.map(\.day), ["2026-12-29"])
        XCTAssertEqual(n.questions.count, 1)
        XCTAssertFalse(n.needsCare)
        XCTAssertTrue(JournalReading.numbers(in: "Half an hour, then twenty five minutes and 6:30").isSuperset(of: [30, 25, 6.5]))
    }

    func testAsksNothingWhenItsSerious() {
        let e = JournalEntry(at: at(24), text: "I don’t want to be here anymore.")
        let n = JournalReading.read("mood | 1\nask | What would help?", of: e)
        XCTAssertTrue(n.needsCare)
        XCTAssertTrue(n.questions.isEmpty)
        XCTAssertFalse(JournalReading.isWorrying("This meeting is killing me, I cut my finger cooking"))
        XCTAssertTrue(JournalReading.read("care", of: JournalEntry(at: at(24), text: "He hit me again")).needsCare)
        XCTAssertEqual(JournalReading.line(region: "AU").call, "131114")
    }

    func testCounts() {
        // the 1st to the 5th, then the 20th to the 23rd, the last one after midnight
        var all = (1...5).map { JournalEntry(at: at($0), text: "a b c") } + (20...22).map { JournalEntry(at: at($0), text: "a") } + [JournalEntry(at: at(24, 1), text: "late")]
        all[0].topics = ["Work", "Ana"]; all[1].topics = ["Work"]
        let n = JournalCounts(all, now: at(24, 9), calendar: c)
        XCTAssertEqual(n.entries, 9)
        XCTAssertEqual(n.run, 4)
        XCTAssertEqual(n.longest, 5)
        XCTAssertFalse(n.wroteToday)
        XCTAssertEqual(n.perWeek, 2.6)
        XCTAssertEqual(n.hours[22], 8)
        XCTAssertEqual(n.topics.first, .init(name: "Work", count: 2))
        XCTAssertEqual(JournalCounts(all, now: at(26, 9), calendar: c).run, 0)
        XCTAssertEqual(JournalCounts([], now: at(24), calendar: c), JournalCounts([]))
        // the clocks change on 4 October in Sydney: still one day after the other
        XCTAssertEqual(JournalCounts([3, 4, 5].map { JournalEntry(at: at($0, month: 10), text: "a") }, now: at(5, 23, month: 10), calendar: c).run, 3)
    }

    private var month: [JournalEntry] {
        (1...20).map { d in
            var e = JournalEntry(at: at(d), text: "x", mood: d % 5 + 1)
            let cups = Double(d % 4)
            e.numbers = [.init("Coffee", cups), .init("Sleep", cups >= 2 ? 6 : 7, "h"), .init("Weight", 70 + Double(d) / 10, "kg")]
            if d % 2 == 0 { e.did = ["Run"] }
            if d == 3 { e.did.append("Swim") }
            e.topics = d <= 6 ? ["Work"] : []
            return e
        }
    }

    func testPicksTheChart() {
        let s = JournalSeries.all(month, calendar: c), by = Dictionary(uniqueKeysWithValues: s.map { ($0.name, $0) })
        XCTAssertEqual(s.first?.name, "Mood")
        XCTAssertEqual(by["Mood"]?.chart, .line)
        XCTAssertEqual(by["Coffee"]?.chart, .columns)
        XCTAssertEqual(by["Weight"]?.chart, .line)
        XCTAssertEqual(by["Run"]?.chart, .dots)
        XCTAssertEqual(by["Run"]?.days.filter { $0.value > 0 }.count, 10)
        XCTAssertNil(by["Swim"], "once isn't a habit")
    }

    func testCompares() {
        let g = JournalAsk.compare("Sleep", by: "Coffee", in: month, calendar: c)
        XCTAssertEqual(g?.map(\.label), ["Up to 1", "2 or more"])
        XCTAssertEqual(g?.map(\.average), [7, 6])
        XCTAssertEqual(g?.map(\.days), [10, 10])
        XCTAssertEqual(g?.map(\.marks.count), [10, 10], "every day is on one side")
        XCTAssertEqual(JournalAsk.compare("Sleep", by: "Work", in: month, calendar: c)?.map(\.days), [14, 6])
        XCTAssertNil(JournalAsk.compare("Sleep", by: "Coffee", in: Array(month.prefix(6)), calendar: c), "too few days to say anything")
    }

    func testPlans() {
        let names = ["Mood", "Sleep", "Coffee", "Run"], topics = ["Work", "Ana"]
        func plan(_ r: String, _ q: String = "?") -> JournalAsk.Plan { JournalAsk.plan(r, question: q, names: names, topics: topics) }
        XCTAssertEqual(plan("compare | sleep | coffees"), .compare("Sleep", by: "Coffee"))
        XCTAssertEqual(plan("over | mood | 90 days"), .over("Mood", days: 90))
        XCTAssertEqual(plan("compare | steps | moon"), .find("?"))
        XCTAssertEqual(plan("over | Sleep | Coffee"), .compare("Sleep", by: "Coffee"))
        XCTAssertEqual(plan("compare | Mood | 3 months"), .over("Mood", days: 90))
        XCTAssertEqual(plan("Sure!", "Do I sleep worse after coffee?"), .compare("Sleep", by: "Coffee"))
        XCTAssertEqual(plan("", "How often did I run?"), .over("Run", days: 30))
        XCTAssertEqual(plan("find | the balcony"), .find("the balcony"))
    }

    func testFindsAndExports() {
        var a = JournalEntry(at: at(20), text: "The balcony is tiny", mood: 4), b = JournalEntry(at: at(21), text: "Work all day")
        a.numbers = [.init("Sleep", 7.5, "h")]; b.debrief = [.init(question: "Why?", answer: "Release"), .init(question: "And?", answer: "")]
        XCTAssertEqual(JournalAsk.fitting([a, b], to: "What did I say about the balcony?").map(\.id), [a.id])
        XCTAssertEqual(JournalEntry.markdown([b, a]) { _ in "D" }, "## D\n\n*Mood 4/5 · Sleep 7.5 h*\n\nThe balcony is tiny\n\n## D\n\nWork all day\n\n**Why?**\nRelease\n")
    }

    func testOpens() {
        let due = Remembered(text: "Flat viewing", day: "2026-12-24", learned: at(20), weight: 2)
        XCTAssertEqual(JournalQuestions.today([due], now: at(24, 20), calendar: c), "Flat viewing: how did it go?")
        XCTAssertTrue(JournalQuestions.plain.contains(JournalQuestions.today([], now: at(24), calendar: c)))
        XCTAssertEqual(JournalQuestions.read("“How was the flat?”\n"), "How was the flat?")
        XCTAssertNil(JournalQuestions.read("Here is a question"))
        XCTAssertNil(JournalQuestions.prompt([], last: nil, now: at(24), calendar: c))
        XCTAssertTrue(JournalQuestions.prompt([due], last: nil, now: at(25), calendar: c)!.contains("Flat viewing (yesterday)"))
    }
}
