import XCTest
@testable import HubKit

final class InboxTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Australia/Sydney")!
        return c
    }()
    private func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }
    /// Wednesday, 9:41
    private var now: Date { at(2026, 12, 16, 9, 41) }
    private func groups(_ e: [InboxEntry], _ box: InboxBox = .chats, _ t: Date? = nil) -> [InboxGroup] { Inbox.groups(e, in: box, now: t ?? now, calendar: cal) }

    func testWhatsGoingOnComesFirst() {
        let ask = InboxEntry(updated: at(2026, 12, 16, 7), standing: .asking)
        let failed = InboxEntry(updated: at(2026, 12, 16, 9), standing: .stopped)
        let work = InboxEntry(updated: at(2026, 12, 16, 9, 40), standing: .working)
        let old = InboxEntry(updated: at(2026, 12, 1), standing: .new)
        let fresh = InboxEntry(updated: at(2026, 12, 16, 9, 12), standing: .new)
        let quiet = InboxEntry(updated: at(2026, 12, 16, 9, 41))
        let g = groups([quiet, old, fresh, work, failed, ask])
        XCTAssertEqual(g.map(\.heading), [.now, .today])
        XCTAssertEqual(g[0].entries.map(\.id), [ask, failed, work, fresh, old].map(\.id))
        XCTAssertEqual(g[1].entries.map(\.id), [quiet.id])
    }

    func testDays() {
        let late = InboxEntry(updated: at(2026, 12, 15, 23, 59)), early = InboxEntry(updated: at(2026, 12, 16, 0, 1))
        let six = InboxEntry(updated: at(2026, 12, 10, 1)), seven = InboxEntry(updated: at(2026, 12, 9, 23))
        let november = InboxEntry(updated: at(2026, 11, 2)), lastYear = InboxEntry(updated: at(2025, 11, 2))
        let ahead = InboxEntry(updated: at(2026, 12, 17))   // a clock that was set back
        let g = groups([lastYear, late, seven, early, november, six, ahead])
        XCTAssertEqual(g.map(\.heading), [.today, .yesterday, .thisWeek, .month(year: 2026, month: 12), .month(year: 2026, month: 11), .month(year: 2025, month: 11)])
        XCTAssertEqual(g[0].entries.map(\.id), [ahead.id, early.id])
        XCTAssertEqual(g[1].entries.map(\.id), [late.id])
        XCTAssertEqual(g[2].entries.map(\.id), [six.id])
        XCTAssertTrue(groups([]).isEmpty)
    }

    func testPinnedStayOnTopUnderNow() {
        let pin = InboxEntry(updated: at(2026, 10, 1), pinned: true), today = InboxEntry(updated: at(2026, 12, 16, 8))
        let busy = InboxEntry(updated: at(2026, 12, 16, 8), standing: .working, pinned: true)
        XCTAssertEqual(groups([today, pin, busy]).map(\.heading), [.now, .pinned, .today])
    }

    func testSnoozedComesBackAsNew() {
        let until = at(2026, 12, 17, 8)
        let e = InboxEntry(updated: at(2026, 12, 9), snoozedUntil: until)
        XCTAssertTrue(groups([e]).isEmpty)
        XCTAssertEqual(groups([e], .snoozed).first?.entries.map(\.id), [e.id])
        // nothing has to run at eight: whenever the list is looked at next, it's there
        XCTAssertEqual(groups([e], .chats, until).first?.heading, .now)
        let back = groups([e], .chats, at(2026, 12, 19)).first
        XCTAssertEqual(back?.heading, .now)
        XCTAssertEqual(back?.entries.first?.standing, .new)
        XCTAssertEqual(back?.entries.first?.updated, until)
        XCTAssertTrue(groups([e], .snoozed, at(2026, 12, 19)).isEmpty)
    }

    func testSnoozedAndDoneOrder() {
        let mon = InboxEntry(updated: now, snoozedUntil: at(2026, 12, 21, 8)), tomorrow = InboxEntry(updated: at(2026, 1, 1), snoozedUntil: at(2026, 12, 17, 8))
        XCTAssertEqual(groups([mon, tomorrow], .snoozed)[0].entries.map(\.id), [tomorrow.id, mon.id])
        let a = InboxEntry(updated: now, doneAt: at(2026, 12, 9)), b = InboxEntry(updated: at(2026, 1, 1), doneAt: at(2026, 12, 14))
        XCTAssertEqual(groups([a, b], .done)[0].entries.map(\.id), [b.id, a.id])
        XCTAssertEqual(groups([a, b], .done).map(\.heading), [.plain])
        // done wins over a snooze that ran out, and doesn't come back by itself
        let both = InboxEntry(updated: now, snoozedUntil: at(2026, 12, 1), doneAt: at(2026, 12, 2))
        XCTAssertEqual(Inbox.box(both, now: now), .done)
        XCTAssertEqual(groups([both], .done)[0].entries[0].standing, .quiet)
    }

    func testAQuestionIsNeverHidden() {
        XCTAssertEqual(Inbox.box(InboxEntry(updated: now, standing: .asking, doneAt: now), now: now), .chats)
        XCTAssertEqual(Inbox.box(InboxEntry(updated: now, standing: .asking, snoozedUntil: at(2026, 12, 20)), now: now), .chats)
        XCTAssertEqual(Inbox.box(InboxEntry(updated: now, standing: .working, doneAt: now), now: now), .done)
        XCTAssertEqual(Inbox.box(InboxEntry(updated: now, standing: .stopped, snoozedUntil: at(2026, 12, 20)), now: now), .snoozed)
    }

    func testSearchFindsAllThree() {
        let e = [InboxEntry(updated: at(2026, 12, 1)), InboxEntry(updated: at(2026, 12, 3), snoozedUntil: at(2026, 12, 20)), InboxEntry(updated: at(2026, 12, 2), doneAt: now)]
        XCTAssertEqual(Inbox.found(e, now: now).first?.entries.map(\.id), [e[1].id, e[2].id, e[0].id])
        XCTAssertTrue(Inbox.found([]).isEmpty)
    }

    func testDetails() {
        XCTAssertEqual(Inbox.details(#"{"body":"See you at eight","to":"dana@example.com","subject":"Friday"}"#), "dana@example.com · Friday · See you at eight")
        XCTAssertEqual(Inbox.details(#"{"command":"ls -la"}"#), "ls -la")
        XCTAssertEqual(Inbox.details(#"{"count":3,"to":["Ann","Bo"],"note":""}"#), "Ann, Bo · count: 3")
        XCTAssertNil(Inbox.details("{}"))
        XCTAssertEqual(Inbox.details("not json"), "not json")
    }

    func testSnippets() {
        let t = "We could take the fast train from Tokyo.\nIt takes two hours and a bit, and the seats on the right see the mountain."
        XCTAssertEqual(Inbox.snippet(t, around: "tokyo"), "…fast train from Tokyo. It takes two hours and a bit, and the seats on the right s")
        XCTAssertEqual(Inbox.snippet("Tokyo", around: "TOKYO"), "Tokyo")
        XCTAssertEqual(Inbox.snippet("In a café", around: "cafe"), "In a café")
        XCTAssertNil(Inbox.snippet(t, around: "Kyoto"))
    }

    func testSymbols() {
        XCTAssertEqual(Inbox.symbol(for: "Trip to Kyoto, budget"), "airplane")
        XCTAssertEqual(Inbox.symbol(for: "Budget for the trip"), "dollarsign.circle")
        XCTAssertEqual(Inbox.symbol(for: "Sourdough recipes"), "fork.knife")
        XCTAssertEqual(Inbox.symbol(for: "Reply to Dana’s e-mail"), "envelope")
        XCTAssertEqual(Inbox.symbol(for: "PYTHON: parse dates"), "chevron.left.forwardslash.chevron.right")
        XCTAssertEqual(Inbox.symbol(for: "New chat"), "bubble.left")
        XCTAssertEqual(Inbox.symbol(for: ""), "bubble.left")
    }

    func testNextChange() {
        let midnight = at(2026, 12, 17)
        XCTAssertEqual(Inbox.nextChange([InboxEntry(updated: now)], now: now, calendar: cal), midnight)
        XCTAssertEqual(Inbox.nextChange([InboxEntry(updated: now, snoozedUntil: at(2026, 12, 16, 18)), InboxEntry(updated: now, snoozedUntil: at(2026, 12, 2))], now: now, calendar: cal),
                       at(2026, 12, 16, 18))
        XCTAssertEqual(Inbox.nextChange([InboxEntry(updated: now, snoozedUntil: at(2026, 12, 20))], now: now, calendar: cal), midnight)
    }

    func testSnoozeChoices() {
        func c(_ t: Date) -> [SnoozeChoice] { Inbox.snoozeChoices(now: t, calendar: cal) }
        XCTAssertEqual(c(now), [SnoozeChoice(kind: .laterToday, date: at(2026, 12, 16, 18)), SnoozeChoice(kind: .tomorrow, date: at(2026, 12, 17, 8)),
                                SnoozeChoice(kind: .nextWeek, date: at(2026, 12, 21, 8))])
        XCTAssertEqual(c(at(2026, 12, 16, 17)).first?.date, at(2026, 12, 16, 18))
        XCTAssertEqual(c(at(2026, 12, 16, 17, 1)).first?.date, at(2026, 12, 16, 21))
        XCTAssertEqual(c(at(2026, 12, 16, 20, 30)).map(\.kind), [.tomorrow, .nextWeek])
        // Sunday: Monday is tomorrow. Monday: the one after.
        XCTAssertEqual(c(at(2026, 12, 20, 10)).map(\.kind), [.laterToday, .tomorrow])
        XCTAssertEqual(c(at(2026, 12, 21, 10)).last?.date, at(2026, 12, 28, 8))
        XCTAssertEqual(c(at(2026, 12, 19, 10)).last?.date, at(2026, 12, 21, 8))
        // the night the clocks go forward (4 October 2026, Sydney)
        XCTAssertEqual(c(at(2026, 10, 3, 10)).first { $0.kind == .tomorrow }?.date, at(2026, 10, 4, 8))
        XCTAssertEqual(Inbox.firstPick(now: now, calendar: cal), at(2026, 12, 17, 9))
        XCTAssertEqual(Inbox.firstPick(now: at(2026, 12, 31, 23), calendar: cal), at(2027, 1, 1, 9))
    }

    func testNamingADay() {
        func d(_ t: Date) -> Inbox.Day { Inbox.day(of: t, now: now, calendar: cal) }
        XCTAssertEqual(d(at(2026, 12, 16, 18)), .today)
        XCTAssertEqual(d(at(2026, 12, 17, 8)), .tomorrow)
        XCTAssertEqual(d(at(2026, 12, 21, 8)), .weekday)
        XCTAssertEqual(d(at(2026, 12, 23, 8)), .weekday)
        XCTAssertEqual(d(at(2026, 12, 24, 8)), .date)
    }

    func testWords() {
        XCTAssertNil(Inbox.elapsed(since: now.addingTimeInterval(-59), now: now))
        XCTAssertEqual(Inbox.elapsed(since: now.addingTimeInterval(-400), now: now), "6 min")
        XCTAssertEqual(Inbox.elapsed(since: now.addingTimeInterval(-7300), now: now), "2 h")
        XCTAssertNil(Inbox.elapsed(since: now.addingTimeInterval(60), now: now))
        XCTAssertEqual(Inbox.question("Pushing to main…"), "Push to main?")
        XCTAssertEqual(Inbox.question("Running shortcut Lights off…"), "Run shortcut Lights off?")
        XCTAssertEqual(Inbox.question("Starting a coding agent on Desk…"), "Start a coding agent on Desk?")
        XCTAssertNil(Inbox.question("Hmm…"))
        XCTAssertNil(Inbox.question(""))
    }

    func testReadingLine() {
        var j = ResearchJob(question: "Which heat pump?")
        j.stage = .gathering
        j.pages = (1...12).map { ResearchJob.Page(id: $0, topic: 1, title: "Page \($0)", url: "https://example.com/\($0)") }
        XCTAssertEqual(Research.progressLine(j, .cloud), "Reading 1 of 12 pages")
        for i in 0..<5 { j.pages[i].opened = true }
        XCTAssertEqual(Research.progressLine(j, .cloud), "Reading 6 of 12 pages")
        j.pages[4].parts = [["More."]]
        XCTAssertEqual(Research.progressLine(j, .cloud), "Reading 5 of 12 pages")
        j.stage = .writing
        XCTAssertEqual(Research.progressLine(j, .cloud), Research.status(j, .cloud))
    }
}
