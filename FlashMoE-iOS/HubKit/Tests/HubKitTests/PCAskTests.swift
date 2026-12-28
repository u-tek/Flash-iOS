import XCTest
@testable import HubKit

final class PCAskTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        return c
    }()
    private let english = Locale(identifier: "en_GB")
    /// Monday 28 December 2026, 15:00
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 15))! }

    /// Systems differ in where they put a comma and a 0.
    private func plain(_ a: PCAsk) -> [String] {
        a.lines(now, calendar: calendar, locale: english).map { $0.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: " 09:", with: " 9:") }
    }

    func testItComesWithTheMail() throws {
        let d = try JSONDecoder().decode(PCMail.Delivery.self, from: Data(#"""
        {"items":[{"seq":5,"kind":"ask","job":"0123","at":3,"ask":{"kind":"calendar","from":"Claude Code","in":"flash-ios","why":"to plan","day":"tomorrow","days":2,"until":1798450332}},
                  {"seq":6,"kind":"ask","job":"0124","ask":{"kind":"fax","days":"many"}},{"seq":7,"kind":"unask","job":"0123"}]}
        """#.utf8))
        let a = try XCTUnwrap(d.items[0].ask)
        XCTAssertEqual(a.headline, "Claude Code wants to read your calendar")
        XCTAssertEqual(a.whereFrom("DESKTOP"), "flash-ios on DESKTOP")
        XCTAssertEqual(plain(a), ["Tue 29 Dec – Wed 30 Dec", "to plan"])
        XCTAssertFalse(a.isOver(Date(timeIntervalSince1970: 1_798_450_331)))
        XCTAssertTrue(a.isOver(Date(timeIntervalSince1970: 1_798_450_332)))
        // what a newer PC app asks for doesn't stop the rest of the mail
        XCTAssertEqual(d.items[1].ask?.kind, .unknown)
        XCTAssertEqual(d.items[1].ask?.from, "A program")
        XCTAssertNil(d.items[2].ask)
        XCTAssertTrue(try XCTUnwrap(d.items[1].ask).isOver())
    }

    func testEverythingAskedIsShown() throws {
        let add = PCAsk(.add, why: "you asked", title: "Dentist", start: "2026-12-30 09:30", minutes: 45, place: "Main St 1", notes: "bring the card")
        XCTAssertEqual(plain(add), ["Dentist", "Wed 30 Dec 2026 9:30 – 10:15", "Main St 1", "bring the card", "you asked"])
        let day = PCAsk(.add, title: "Off", start: "2027-01-04")
        XCTAssertEqual(plain(day), ["Off", "Mon 4 Jan 2027"])
        XCTAssertEqual(day.entry(calendar: calendar)?.allDay, true)
        XCTAssertNil(PCAsk(.add, title: "x", start: "2026-02-30").entry(calendar: calendar))
        XCTAssertNil(PCAsk(.add, title: "x", start: "soon").entry(calendar: calendar))
        XCTAssertNil(PCAsk(.add, title: "x", start: "2026-12-30 25:00").entry(calendar: calendar))
        XCTAssertEqual(PCAsk(.question, what: "Red or blue?").lines(), ["Red or blue?"])
        XCTAssertEqual(PCAsk(.clipboard).lines(), [])
    }

    func testAlwaysIsOnlyForTheCalendar() {
        for k in [PCAsk.Kind.photo, .add, .contact, .clipboard, .question, .unknown] { XCTAssertNil(PCAsk(k).always(now, calendar: calendar)) }
        XCTAssertNil(PCAsk(.calendar, day: "2026-12-01", days: 31).always(now, calendar: calendar), "days that are gone")
        XCTAssertNil(PCAsk(.calendar, day: "nonsense").always(now, calendar: calendar))
        XCTAssertNil(PCAsk(.calendar, day: "2028-01-01").always(now, calendar: calendar))
        let week = PCAsk(.calendar, day: "today", days: 7).always(now, calendar: calendar)
        XCTAssertEqual(week, .init(from: "Claude Code", ahead: 6))
        XCTAssertEqual(week?.word, "The next 7 days")
        XCTAssertEqual(PCAsk(.calendar).always(now, calendar: calendar)?.word, "Today")

        let all = PCAsk.adding(week!, to: [])
        XCTAssertTrue(PCAsk(.calendar, day: "2027-01-03").isAllowed(by: all, now, calendar: calendar))
        XCTAssertFalse(PCAsk(.calendar, day: "2027-01-04").isAllowed(by: all, now, calendar: calendar))
        XCTAssertFalse(PCAsk(.calendar, day: "2026-12-27").isAllowed(by: all, now, calendar: calendar))
        XCTAssertFalse(PCAsk(.calendar, from: "Another").isAllowed(by: all, now, calendar: calendar))
        XCTAssertFalse(PCAsk(.contact, what: "Sam").isAllowed(by: all, now, calendar: calendar))
        XCTAssertFalse(PCAsk(.calendar).isAllowed(by: [], now, calendar: calendar))

        XCTAssertEqual(PCAsk.adding(.init(from: "Claude Code", ahead: 2), to: all), all)
        XCTAssertEqual(PCAsk.adding(.init(from: "Claude Code", ahead: 13), to: all), [.init(from: "Claude Code", ahead: 13)])
        XCTAssertEqual(PCAsk.adding(.init(from: "Another", ahead: 0), to: all).count, 2)
    }

    /// A notification carries the request, and it's read again when one is tapped.
    func testItSurvivesANotification() throws {
        let a = PCAsk(.add, from: "Claude Code", folder: "flash-ios", why: "The release", title: "Ship it", start: "2026-12-28 09:30", minutes: 30, place: "Home", notes: "Bring cake", until: Date(timeIntervalSince1970: 1_798_400_000), id: "7")
        var b = try JSONDecoder().decode(PCAsk.self, from: JSONEncoder().encode(a))
        XCTAssertEqual(b.id, "", "its name isn't part of it")
        b.id = "7"
        XCTAssertEqual(a, b)
    }

    func testWhatTheCalendarSays() {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        func at(_ d: Int, _ h: Int, _ m: Int) -> Date { c.date(from: DateComponents(year: 2026, month: 1, day: d, hour: h, minute: m))! }
        XCTAssertEqual(PCAsk.line("Dentist", from: at(5, 9, 5), to: at(5, 10, 0), allDay: false, place: "Main Street\n12", calendar: c), "2026-01-05 09:05–10:00 Dentist @ Main Street, 12")
        XCTAssertEqual(PCAsk.line("Night train", from: at(5, 22, 0), to: at(6, 7, 30), allDay: false, place: nil, calendar: c), "2026-01-05 22:00–2026-01-06 07:30 Night train")
        XCTAssertEqual(PCAsk.line("", from: at(5, 0, 0), to: at(5, 23, 59), allDay: true, place: "", calendar: c), "2026-01-05 all day (no title)")
        XCTAssertEqual(PCAsk.line("Away", from: at(5, 0, 0), to: at(8, 23, 59), allDay: true, place: nil, calendar: c), "2026-01-05 – 2026-01-08 all day Away")
    }

    func testANoCarriesNothing() throws {
        XCTAssertEqual(String(decoding: try JSONEncoder().encode(PCAsk.Answer.no()), as: UTF8.self), #"{"yes":false}"#)
        XCTAssertNil(PCAsk.Answer.photo(Data()).text)
    }
}
