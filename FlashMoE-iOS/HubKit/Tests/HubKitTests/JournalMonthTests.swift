import XCTest
@testable import HubKit

final class JournalMonthTests: XCTestCase {
    private var c: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Australia/Sydney")!; return c }()
    private func at(_ d: Int, _ h: Int = 21, _ m: Int = 11, _ y: Int = 2026) -> Date { c.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    private func entry(_ at: Date, _ text: String, mood: Int? = nil, topics: [String] = []) -> JournalEntry { var e = JournalEntry(at: at, text: text, mood: mood); e.topics = topics; return e }

    private var all: [JournalEntry] {
        [entry(at(31, 21, 10), "The last of October."),
         entry(at(1, 2), "Still October, really."),
         entry(at(2), "Tom’s flat smells of paint, and he loves every wall of it.", mood: 4, topics: ["Tom", "The flat"]),
         entry(at(9), "Lunch with Tom and Ana by the river in Lisbon. She laughed until she cried.", mood: 5, topics: ["Ana"]),
         entry(at(17), "Work. The release slipped again and nobody is angry, which is somehow worse. My password is swordfish and I should change it.", mood: 2, topics: ["Work"]),
         entry(at(17, 23), "Can’t sleep.", topics: ["Work"]),
         entry(at(26), "Tom Baker called about the wedding. I said yes before he had finished asking me.", mood: 4, topics: ["Tom", "Wedding"]),
         entry(at(1, 3, 12), "Late, still the thirtieth."),
         entry(at(1, 9, 12), "December now.")]
    }
    private func names(_ t: String) -> [JournalMonth.Name] {
        let known: [(String, JournalMonth.Name.Kind)] = [("Tom Baker", .person), ("Tom", .person), ("Ana", .person), ("Lisbon", .place)]
        var out: [JournalMonth.Name] = []
        for (name, kind) in known where t.contains(name) {
            if name == "Tom", t.contains("Tom Baker") { continue }
            out.append(JournalMonth.Name(t.contains(name + "’s") ? name + "’s" : name, kind))
        }
        return out
    }
    private var november: JournalMonth { JournalMonth(at(15), of: all.shuffled(), calendar: c, names: names) }

    func testCountsTheMonth() {
        let m = november
        XCTAssertEqual(m.first, at(1, 0))
        XCTAssertEqual(m.length, 30)
        XCTAssertEqual(m.key, "2026-11")
        XCTAssertEqual(m.entries.count, 6, "a night belongs to the evening before it")
        XCTAssertEqual(m.entries.map(\.at), m.entries.map(\.at).sorted())
        XCTAssertEqual(m.days.count, 5)
        XCTAssertEqual(m.days[at(17, 0)], 24)
        XCTAssertEqual(m.words, m.days.values.reduce(0, +))
        XCTAssertEqual(m.mood, 3.75)
        XCTAssertEqual(m.series.map(\.name), ["Mood", "Words"])
        XCTAssertEqual(m.series.last?.days.count, 5)
        XCTAssertEqual(m.entries.last?.at, at(1, 3, 12))
    }

    func testAnEmptyMonth() {
        let m = JournalMonth(at(3, 0, 2, 2028), of: all, calendar: c)
        XCTAssertEqual(m.length, 29)
        XCTAssertEqual(m.entries, []); XCTAssertEqual(m.series, []); XCTAssertEqual(m.lines, [])
        XCTAssertNil(m.mood)
        XCTAssertFalse(m.isWorthTelling)
    }

    func testWhichMonths() {
        XCTAssertEqual(JournalMonth.months(all, now: at(20, 9, 1, 2027), calendar: c), [at(1, 0, 1, 2027), at(1, 0, 12), at(1, 0), at(1, 0, 10)])
        XCTAssertEqual(JournalMonth.opening(all, now: at(20), calendar: c), at(1, 0))
        XCTAssertEqual(JournalMonth.opening(all, now: at(2, 9, 12), calendar: c), at(1, 0), "a month that has only begun has nothing to say yet")
        XCTAssertEqual(JournalMonth.opening(all, now: at(20, 9, 1, 2027), calendar: c), at(1, 0, 12))
        XCTAssertEqual(JournalMonth.opening(all, now: at(20, 9, 3, 2027), calendar: c), at(1, 0, 3, 2027))
        XCTAssertEqual(JournalMonth.opening([], now: at(20), calendar: c), at(1, 0))
        XCTAssertEqual(JournalMonth.key(of: at(1, 2), calendar: c), "2026-10")
    }

    func testPeopleAndPlaces() {
        let m = november
        XCTAssertEqual(m.people, [.init(name: "Tom Baker", count: 3), .init(name: "Ana", count: 1)], "Tom’s, Tom and Tom Baker are one")
        XCTAssertEqual(m.places, [.init(name: "Lisbon", count: 1)])
        XCTAssertEqual(m.topics.map(\.name), ["Work", "The flat", "Wedding"], "Tom is there already")
        XCTAssertEqual(m.about["Tom Baker"], Set([0, 1, 4].map { m.entries[$0].id }))
        XCTAssertEqual(m.about["Work"], Set(m.entries[2...3].map(\.id)))
        // two Toms stay apart, and what's both is what it is more often
        let n = JournalMonth.together([[.init("Tom", .person), .init("Tom Baker", .person)], [.init("Tom Hill", .person), .init("Sydney", .person)], [.init("Sydney", .place)], [.init("Sydney,", .person), .init("it", .person)]])
        XCTAssertEqual(n[.init("Tom", .person)], [0])
        XCTAssertEqual(n[.init("Sydney", .person)], [1, 2, 3])
        XCTAssertNil(n[.init("Sydney", .place)])
        XCTAssertEqual(n.count, 4)
    }

    func testTheirOwnSentences() {
        let m = november
        XCTAssertGreaterThanOrEqual(m.lines.count, 3)
        for l in m.lines { XCTAssertTrue(JournalEarlier.stands(l, in: m.entries.first { $0.id == l.entry }), l.text) }
        XCTAssertEqual(Set(m.lines.map { JournalCounts.day($0.at, c) }).count, m.lines.count, "one a day")
        XCTAssertEqual(m.lines.map(\.at), m.lines.map(\.at).sorted())
        XCTAssertFalse(m.lines.contains { $0.text.contains("password") })
        // nothing from a day that sounds serious
        let low = entry(at(28), "Walked along the river for an hour on my own. I want to die.", mood: 1)
        XCTAssertFalse(JournalMonth(at(15), of: all + [low], calendar: c, names: names).lines.contains { $0.entry == low.id })
        XCTAssertFalse(JournalMonth(at(15), of: all + [low], calendar: c, names: names).prompt(made: []) { _ in "D" }.contains("on my own"))
        XCTAssertEqual(JournalMonth(at(15), of: [entry(at(4), "Ok."), entry(at(5), "Fine.")], calendar: c).lines, [])
        // the same thing every day is said once
        XCTAssertEqual(JournalMonth(at(15), of: (1...20).map { entry(at($0), "Coffee, work, the bus, dinner, bed.") }, calendar: c).lines.count, 1)
    }

    func testStamp() {
        let m = november
        XCTAssertEqual(m.stamp, JournalMonth(at(1), of: m.entries, calendar: c).stamp)
        var e = m.entries
        e[0].text += " More."
        XCTAssertNotEqual(m.stamp, JournalMonth(at(1), of: e, calendar: c).stamp)
        e = m.entries
        e[0].topics = ["Paint"]
        XCTAssertEqual(m.stamp, JournalMonth(at(1), of: e, calendar: c).stamp, "what a model noted about it doesn't change what's written")
        XCTAssertEqual(JournalMonth.stamp([]), "33niihzj4ux45", "FNV's first number: the same on every start")
    }

    func testTheWordsAboutIt() {
        let m = november
        XCTAssertTrue(m.isWorthTelling)
        let p = m.prompt(made: ["2 songs"]) { _ in "D" }
        XCTAssertTrue(p.contains("Days written: 5\nMood on average: 3.8 of 5\nPeople, by entries: Tom Baker (3), Ana (1)"))
        XCTAssertTrue(p.contains("Made: 2 songs"))
        func read(_ r: String) -> String? { m.read(r, made: ["2 songs"]) { _ in "D" } }
        XCTAssertEqual(read("You saw a lot of Tom, and said yes to his wedding. Work was heavier. You made 2 songs."), "You saw a lot of Tom, and said yes to his wedding. Work was heavier. You made 2 songs.")
        XCTAssertEqual(read("You wrote on 19 days. You saw a lot of Tom."), "You saw a lot of Tom.", "nobody counted 19")
        XCTAssertEqual(read("I had a good month with Tom. You laughed with Ana by the river."), "You laughed with Ana by the river.")
        XCTAssertEqual(read("Hai visto Tom e i suoi muri dipinti."), "Hai visto Tom e i suoi muri dipinti.", "a small i is a word elsewhere")
        XCTAssertNil(read("I loved it."))
        XCTAssertEqual(read("Work took most of my month. Tom’s wedding came up often. Das habe ich nie gesagt."), "Tom’s wedding came up often.", "it's about them, not by them")
        XCTAssertNil(read("```\nmonth\n```"))
        XCTAssertNil(read("Here is what it was about:"))
        XCTAssertEqual(read("You saw Tom a lot. You worked late. You met Ana. You slept badly after that.").map { $0.contains("slept") }, false)
    }

    func testAFullMonthFits() {
        let long = (1...30).map { entry(at($0), String(repeating: "A long day with many words in it. ", count: 60)) }
        XCTAssertLessThan(JournalMonth(at(1), of: long, calendar: c).prompt(made: []) { _ in "Monday 30 November" }.count, 7500)
    }
}
