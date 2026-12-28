import XCTest
@testable import HubKit

final class PageDataTests: XCTestCase {
    private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Amsterdam")!; c.firstWeekday = 2; return c }()
    /// a Monday, half past four in the afternoon
    private lazy var now = at(2026, 12, 28, 16, 30)
    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))! }
    private func wish(_ k: PageData.Kind, _ o: JSONValue? = nil) throws -> PageData.Wish { try .init(k, o, now: now, calendar: cal) }

    func testEveryKindIsNamed() {
        for k in PageData.Kind.allCases {
            XCTAssertEqual(PageData.Kind(called: k.rawValue), k)
            for w in [k.name, k.asked, k.what] { XCTAssertFalse(w.isEmpty) }
        }
        XCTAssertEqual(Set(PageData.Kind.allCases.map(\.name)).count, PageData.Kind.allCases.count)
        XCTAssertEqual(PageData.Kind(called: "Events"), .calendar)
        XCTAssertEqual(PageData.Kind(called: "mood"), .journal)
        XCTAssertEqual(PageData.Kind(called: "song"), .songs)
        XCTAssertNil(PageData.Kind(called: "contacts"))
        XCTAssertNil(PageData.Kind(called: "internet"))
    }

    /// Calendar, reminders, recordings, the journal and files only go to a private model.
    func testWhatIsPrivate() {
        XCTAssertEqual(Set(PageData.Kind.allCases.filter(\.isPrivate)), [.calendar, .reminders, .files, .recordings, .journal])
    }

    func testAskingHasLimits() throws {
        XCTAssertEqual(try wish(.calendar).days, 7)
        XCTAssertEqual(try wish(.calendar, ["days": 9999]).days, 62)
        XCTAssertEqual(try wish(.calendar, ["days": -3]).days, 1)
        XCTAssertEqual(try wish(.calendar, ["days": "14"]).days, 14)
        XCTAssertEqual(try wish(.calendar, ["days": .number(.infinity)]).days, 7)
        XCTAssertEqual(try wish(.calendar, ["from": "week"]).from, at(2026, 12, 28))
        XCTAssertEqual(try wish(.calendar, ["from": "2026-12-20"]).from, at(2026, 12, 20))
        XCTAssertThrowsError(try wish(.calendar, ["from": "whenever"]))
        XCTAssertEqual(try wish(.pictures, ["most": 500]).most, 24)
        XCTAssertEqual(try wish(.chats, ["limit": 3]).most, 3)
        XCTAssertEqual(try wish(.journal, ["days": 5000]).days, 400)
    }

    func testDatesAsPagesWriteThem() {
        func d(_ v: JSONValue) -> Date? { PageData.date(v, now: now, calendar: cal)?.at }
        XCTAssertEqual(d("tomorrow"), at(2026, 12, 29))
        XCTAssertEqual(d("2026-12-28T09:30"), at(2026, 12, 28, 9, 30))
        XCTAssertEqual(d("2026-12-28 09:30"), at(2026, 12, 28, 9, 30))
        XCTAssertEqual(d("2026-12-28T08:30:00.000Z"), at(2026, 12, 28, 9, 30))
        XCTAssertEqual(d(.number(at(2026, 12, 28, 9, 30).timeIntervalSince1970 * 1000)), at(2026, 12, 28, 9, 30))
        for bad in ["", "soon", "2026-13-01", "12/28/2026", "2026-12-28T"] as [JSONValue] { XCTAssertNil(d(bad), "\(bad)") }
        XCTAssertNil(d(7))
        XCTAssertEqual(PageData.stamp(at(2026, 1, 5, 7, 4), cal), "2026-01-05T07:04")
    }

    func testCalendarAndReminders() throws {
        let r = PageData.calendar([.init(title: "Later", start: at(2026, 12, 29, 9), end: at(2026, 12, 29, 10), isAllDay: false, place: "", calendar: "Work"),
                                   .init(title: String(repeating: "x", count: 900), start: at(2026, 12, 28), end: at(2026, 12, 29), isAllDay: true, place: "Home", calendar: nil)], try wish(.calendar), calendar: cal)
        XCTAssertEqual(r[0]?["title"]?.stringValue?.count, 200)
        XCTAssertEqual(r[0]?["allDay"], true)
        XCTAssertEqual(r[1], ["title": "Later", "start": "2026-12-29T09:00", "end": "2026-12-29T10:00", "allDay": false, "place": .null, "calendar": "Work"])
        let one = PageData.reminders([.init(title: "No date", due: nil, hasTime: false, list: "A"), .init(title: "Today", due: at(2026, 12, 28), hasTime: false, list: "B")], try wish(.reminders, ["most": 1]), calendar: cal)
        XCTAssertEqual(one, [["title": "Today", "due": "2026-12-28T00:00", "allDay": true, "list": "B"]])
    }

    /// Pages made before there was hub.data get the lines they were made for.
    func testTheOldToolsStillAnswerInLines() throws {
        let e = PageData.calendar([.init(title: "Dentist", start: at(2026, 12, 28, 9, 30), end: at(2026, 12, 28, 10), isAllDay: false, place: "Main Street", calendar: "Home"), .init(title: "Trip", start: at(2026, 12, 29), end: at(2026, 12, 30), isAllDay: true, place: nil, calendar: "Home")], try wish(.calendar), calendar: cal)
        XCTAssertEqual(PageData.lines(e), "- Dentist: 2026-12-28 09:30 – 10:00 @ Main Street [Home]\n- Trip: 2026-12-29, all day [Home]")
        XCTAssertEqual(PageData.lines(PageData.reminders([.init(title: "Milk", due: at(2026, 12, 28, 18), hasTime: true, list: "Shop"), .init(title: "Call", due: nil, hasTime: false, list: nil)], try wish(.reminders), calendar: cal)), "- Milk (due 2026-12-28 18:00) [Shop]\n- Call")
        XCTAssertEqual(PageData.lines([]), "Nothing.")
    }

    func testARecordingsWordsOnlyWhenOneIsAsked() throws {
        let all = [PageData.Recording(id: "a", title: "Meeting", at: now, seconds: 61, text: "the secret plan", notes: "a note"), .init(id: "b", title: "Empty", at: at(2026, 1, 1), seconds: 5, text: nil, notes: nil)]
        let list = try PageData.recordings(all, try wish(.recordings), calendar: cal)
        XCTAssertFalse(list.jsonString.contains("secret"))
        XCTAssertFalse(list.jsonString.contains("a note"))
        XCTAssertEqual(list[0]?["hasText"], true)
        XCTAssertEqual(list[1]?["hasText"], false)
        XCTAssertEqual(try PageData.recordings(all, try wish(.recordings, ["id": "a"]), calendar: cal)["text"], "the secret plan")
        XCTAssertThrowsError(try PageData.recordings(all, try wish(.recordings, ["id": "zz"]), calendar: cal))
    }

    /// Marks and numbers, never a word of what was written, asked, answered or read in it.
    func testTheJournalsWordsNeverGo() throws {
        let all = (0..<4).map { n -> JournalEntry in
            var e = JournalEntry(at: at(2026, 12, 28 - n, 21), text: "Anna said something awful", mood: 2 + n)
            e.numbers = [.init("Sleep", 7, "h")]
            e.did = ["Run"]
            e.topics = ["Anna"]
            e.debrief = [.init(question: "What did Anna say?", answer: "Never mind")]
            return e
        } + [{ var e = JournalEntry(at: at(2026, 12, 20, 12), text: "Once"); e.did = ["Cried"]; e.numbers = [.init("Wine", 3)]; return e }()]
        let r = PageData.journal(all, try wish(.journal), now: at(2026, 12, 28, 22), calendar: cal), s = r.jsonString
        XCTAssertEqual(r.arrayValue?.count, 5)
        for word in ["Anna", "awful", "Never", "Once", "Cried", "Wine"] { XCTAssertFalse(s.contains(word), word) }
        XCTAssertEqual(r[4], ["day": "2026-12-28T00:00", "words": 4, "mood": 2, "numbers": [["name": "Sleep", "value": 7, "unit": "h"]], "did": ["Run"]])
        XCTAssertEqual(r[0], ["day": "2026-12-20T00:00", "words": 1, "mood": .null, "numbers": [], "did": []])
        // after midnight it's still the day before, as in the journal
        XCTAssertEqual(PageData.journal([JournalEntry(at: at(2026, 12, 28, 1), text: "late")], try wish(.journal, ["days": 1]), now: at(2026, 12, 28, 2), calendar: cal)[0]?["day"], "2026-12-27T00:00")
        XCTAssertEqual(PageData.journal(all, try wish(.journal, ["days": 2]), now: at(2026, 12, 28, 22), calendar: cal).arrayValue?.count, 2)
    }

    func testSpending() throws {
        let r = PageData.spending([.init(at: at(2026, 12, 28, 9), account: "A", usd: 0.1), .init(at: at(2026, 12, 27, 9), account: "B", usd: 0.2), .init(at: at(2026, 12, 1), account: "Old", usd: 9)],
                                  budget: nil, try wish(.spending, ["days": 3]), now: now, calendar: cal)
        XCTAssertEqual(r["total"], 0.3)
        XCTAssertEqual(r["days"]?.arrayValue?.map { $0["usd"] }, [0, 0.2, 0.1])
        XCTAssertEqual(r["accounts"], [["name": "B", "usd": 0.2], ["name": "A", "usd": 0.1]])
    }

    func testAReminderAPageAdds() throws {
        let r = try PageData.NewReminder(["title": " Water\nthe plants ", "due": "2026-12-29T18:00", "list": "Home"], now: now, calendar: cal)
        XCTAssertEqual(r.title, "Water the plants")
        XCTAssertEqual(r.arguments(cal), ["title": "Water the plants", "due": "2026-12-29 18:00", "list": "Home"])
        XCTAssertEqual(try PageData.NewReminder(["title": "x", "due": "tomorrow"], now: now, calendar: cal).arguments(cal)["due"], "2026-12-29")
        XCTAssertNil(try PageData.NewReminder(["title": "x", "due": ""], now: now, calendar: cal).due)
        XCTAssertThrowsError(try PageData.NewReminder(["title": "  "], now: now, calendar: cal))
        XCTAssertThrowsError(try PageData.NewReminder(["title": "x", "due": "some day"], now: now, calendar: cal))
    }

    /// Nothing a page writes goes to a service on the internet, and no tool gets around the asking.
    func testTheToolsAPageCanUse() throws {
        for t in ["web_search", "fetch_page", "browser_open", "read_file", "list_files", "write_file", "run_python", "run_javascript", "places_search", "directions", "contacts_search", "search_photos", "message_draft", "email_draft",
                  "ssh_run", "github_push", "run_shortcut", "generate_image", "calendar_add", "calendar_events", "reminders_list", "reminders_add", "app_open", "profile_edit", "remember", "scan_document", "widget_edit"] {
            XCTAssertFalse(PageData.tools.contains(t), t)
        }
        XCTAssertTrue(PageData.changes.isSubset(of: PageData.tools))
        XCTAssertEqual(PageData.kind(ofTool: "calendar_events"), .calendar)
        XCTAssertEqual(PageData.kind(ofTool: "reminders_list"), .reminders)
        XCTAssertNil(PageData.kind(ofTool: "weather"))
        XCTAssertThrowsError(try PageData.arguments("weather", ["place": "what I wrote today"]))
        XCTAssertEqual(try PageData.arguments("weather", ["days": 13]), ["days": 7])
        XCTAssertEqual(try PageData.arguments("translate_text", ["path": "diary.txt", "to": "Dutch"]), ["to": "Dutch"])
    }

    func testWhatAPageMayHaveTheAppDo() {
        for s in [AppStep.open(.journal), .page("week"), .show("privacy"), .flip("look.compact", true), .pick("look.scheme", "dark"), .back] { XCTAssertTrue(s.isForPages, "\(s)") }
        for s in [AppStep.find("the doctor"), .model("x"), .voice(true), .chat(.delete), .flip("privacy", true), .flip("memory", false), .own("x"), .undo, .watch(true), .quiz] { XCTAssertFalse(s.isForPages, "\(s)") }
    }

    func testWhoAsksForWhat() {
        let p = AppProfile.read(JSONValue.parse(##"""
        {"pages": {"week": {"title": "My week"}, "plain": {"title": "Plain"}, "notes": {"title": "Notes"}}, "tools": {"day plan": {"says": "x", "run": "return await hub.tool('calendar_events', {})"}},
         "buttons": {"b": {"title": "Sum up", "does": {"run": "const s = await hub.data(`songs`)"}}, "c": {"title": "Ask", "does": {"ask": "hub.data('chats')"}}}, "rules": {"morning-look": {"when": "opens", "does": {"run": "await hub.remind('x'); await hub.data('reminders')"}}}}
        """##)!).profile
        let html = ["week": "<script>hub.data('calendar', {days: 7}); await hub.data(\"mood\")</script>", "plain": "<script>hub.remind('only adds'); hub.tool('reminders_add', {title: 'x'})</script>", "notes": "<script>hub.file()</script>"]
        let u = p.users({ html[$0] }, allowed: { $0 == "plain" ? [.chats] : [] })
        XCTAssertEqual(u.map(\.id), ["notes", "plain", "week", "tool.day_plan", "does.sum up", "does.morning look"])
        XCTAssertEqual(u.map(\.title), ["Notes", "Plain", "My week", "Day plan", "Sum up", "Morning Look"])
        XCTAssertEqual(u.map(\.kinds), [[.files], [.chats], [.calendar, .journal], [.calendar], [.songs], [.reminders]])
        XCTAssertTrue(Set(u.map(\.id)).isSubset(of: p.userIds))
        for x in u { XCTAssertEqual(p.title(ofUser: x.id), x.title) }
        // two that have no letters of ours in their names don't share what they're allowed
        XCTAssertNotEqual(PageUser.deed("今日"), PageUser.deed("明日"))
    }

    /// A page is tried with things in the shape it will get, and none of the user's.
    func testTheTrialHasEveryKind() {
        for k in PageData.Kind.allCases {
            let v = PageData.sample(k, now: now, calendar: cal)
            XCTAssertFalse(v.arrayValue?.isEmpty ?? (v.objectValue?.isEmpty ?? true), k.rawValue)
            XCTAssertTrue(PageData.trial(now: now, calendar: cal).contains("\"\(k.rawValue)\""))
        }
        XCTAssertEqual(PageData.sample(.journal, now: now, calendar: cal)[4]?["did"], ["Run"])
        XCTAssertFalse(PageData.trial().contains("</"))
        XCTAssertTrue(PageData.script(isCard: true).contains("hub.isCard = true"))
    }
}
