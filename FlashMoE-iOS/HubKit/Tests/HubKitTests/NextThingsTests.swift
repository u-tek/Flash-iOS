import XCTest
@testable import HubKit

final class NextThingsTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private func at(_ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: h, minute: m))! }
    private func names(_ p: PhoneNow, _ now: Date, away: Set<String> = []) -> [String] {
        NextThings.all(p, putAway: away, now: now, calendar: cal, time: { _ in "T" }).map(\.name)
    }

    func testNothingMeansNothing() { XCTAssertEqual(names(PhoneNow(), at(20)), []) }

    func testAnEventWithinTheHourComesFirst() {
        var p = PhoneNow()
        p.shot = .init(id: "a", taken: at(9, 50)); p.link = 4
        p.event = .init(id: "e", title: "Viewing", starts: at(10, 40))
        XCTAssertEqual(names(p, at(10)), ["Get ready", "Explain", "Sum up"])
        p.event?.starts = at(13)
        XCTAssertEqual(names(p, at(10)), ["Explain", "Sum up", "Get ready"])
        p.event?.starts = at(16)
        XCTAssertEqual(names(p, at(10)), ["Explain", "Sum up"])
        p.event?.starts = at(9, 50)
        XCTAssertEqual(names(p, at(10)), ["Explain", "Sum up"])
    }

    func testOldScreenshotsAndPicturesGo() {
        var p = PhoneNow()
        p.shot = .init(id: "a", taken: at(8)); p.picture = .init(id: UUID(), versions: 3, changed: at(8))
        XCTAssertEqual(names(p, at(10)), ["Keep editing"])
        XCTAssertEqual(names(p, at(10).addingTimeInterval(4 * 86400)), [])
    }

    func testTheJournalAsksInTheEvening() {
        var p = PhoneNow()
        p.journal = .init(days: 214, wroteToday: false, halfway: false)
        XCTAssertEqual(names(p, at(10)), [])
        XCTAssertEqual(names(p, at(21)), ["Write today"])
        p.journal?.halfway = true
        XCTAssertEqual(names(p, at(10)), ["Finish writing"])
        p.journal = .init(days: 214, wroteToday: true, halfway: false)
        XCTAssertEqual(names(p, at(21)), [])
        p.journal = .init(days: 0, wroteToday: false, halfway: false)
        XCTAssertEqual(names(p, at(21)), [])
    }

    func testALooseEndIsPutAwayForTheDay() {
        var p = PhoneNow()
        p.loose = .init(id: UUID(), text: "Send Anna the lease")
        let t = NextThings.all(p, now: at(10), calendar: cal)[0]
        XCTAssertEqual([t.name, t.detail], ["Loose end", "Send Anna the lease"])
        XCTAssertEqual(names(p, at(20), away: [t.id]), [])
        XCTAssertEqual(names(p, at(20).addingTimeInterval(86400), away: [t.id]), ["Loose end"])
    }

    func testPutAwayUntilItsAnotherOne() {
        var p = PhoneNow(); p.link = 4
        let id = NextThings.all(p, now: at(10), calendar: cal)[0].id
        XCTAssertEqual(names(p, at(10), away: [id]), [])
        p.link = 5
        XCTAssertEqual(names(p, at(10), away: [id]), ["Sum up"])
    }

    func testNamesAndQuestions() {
        XCTAssertEqual(NextThings.maybeAName(" dark mode "), "dark mode")
        XCTAssertNil(NextThings.maybeAName("how do I make bread rise"))
        XCTAssertNil(NextThings.maybeAName("why?"))
        XCTAssertNil(NextThings.maybeAName("a"))
        XCTAssertEqual(NextThings.greeting(at(23), calendar: cal), "Good evening")
        XCTAssertEqual(NextThings.greeting(at(5), calendar: cal), "Good morning")
    }

    func testFiveThingsToDoBeforeAnythingIsAsked() {
        var p = PhoneNow()
        p.isNew = true
        let all = NextThings.all(p, now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(all.map(\.name), ["Ask about a photo", "Make a picture", "Write today", "New companion", "Import chats"])
        XCTAssertEqual(NextThings.all(p, putAway: ["first import"], now: Date(timeIntervalSince1970: 0)).count, 4)
    }
}
