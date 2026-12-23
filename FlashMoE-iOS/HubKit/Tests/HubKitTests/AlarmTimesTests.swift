import XCTest
@testable import HubKit

final class AlarmTimesTests: XCTestCase {
    func testLengths() {
        for (s, want) in [("10 minutes", 600), ("10", 600), ("90 seconds", 90), ("1h 30m", 5400), ("1h30m", 5400), ("1 hour and 30 minutes", 5400),
                          ("an hour", 3600), ("a minute", 60), ("half an hour", 1800), ("an hour and a half", 5400), ("one and a half hours", 5400),
                          ("two and a half hours", 9000), ("twenty five minutes", 1500), ("twenty-five minutes", 1500), ("ten min", 600),
                          ("in 20 minutes", 1200), ("5 minutes from now", 300), ("05:00", 300), ("1:30:00", 5400), ("2.5 hours", 9000),
                          ("45 sec", 45), ("1 day", 86_400), ("1 hour, 5 minutes", 3900), ("half a minute", 30)] as [(String, Double)] {
            XCTAssertEqual(AlarmTimes.duration(s), want, s)
        }
        for s in ["", "0", "-5", "soon", "ten", "minutes", "10 bananas", "7:30 am", "1:75", "in the morning", "nan", "inf"] {
            XCTAssertNil(AlarmTimes.duration(s), s)
        }
        XCTAssertEqual(AlarmTimes.words(5400), "1 hour 30 minutes")
        XCTAssertEqual(AlarmTimes.words(61), "1 minute 1 second")
        XCTAssertEqual(AlarmTimes.words(0.2), "0 seconds")
    }

    func testClock() {
        for (s, h, m) in [("7", 7, 0), ("7am", 7, 0), ("7:30 pm", 19, 30), ("7.30pm", 19, 30), ("19:05", 19, 5), ("07:30:00", 7, 30), ("0730", 7, 30),
                          ("noon", 12, 0), ("midnight", 0, 0), ("12am", 0, 0), ("12:15 am", 0, 15), ("12pm", 12, 0), ("half past 7", 7, 30),
                          ("quarter to 8", 7, 45), ("quarter to 12am", 23, 45), ("at 6 o'clock", 6, 0), ("7 in the morning", 7, 0),
                          ("8:20 in the evening", 20, 20), ("24:00", 0, 0), ("seven am", 7, 0), ("6:45 a.m.", 6, 45), ("19:30 pm", 19, 30)] as [(String, Int, Int)] {
            XCTAssertEqual(AlarmTimes.clock(s), .init(h, m), s)
        }
        for s in ["", "25:00", "7:60", "7:5", "13am", "breakfast", "0pm", "-7", "24:30"] { XCTAssertNil(AlarmTimes.clock(s), s) }
        XCTAssertEqual(AlarmTimes.Clock(7, 5).text, "07:05")
    }

    func testDays() {
        XCTAssertEqual(AlarmTimes.days("weekdays"), [2, 3, 4, 5, 6])
        XCTAssertEqual(AlarmTimes.days("every weekday"), [2, 3, 4, 5, 6])
        XCTAssertEqual(AlarmTimes.days("Mon, Wed and Fri"), [2, 4, 6])
        XCTAssertEqual(AlarmTimes.days("Mondays"), [2])
        XCTAssertEqual(AlarmTimes.days("tues/thurs"), [3, 5])
        XCTAssertEqual(AlarmTimes.days("fri-mon"), [2, 6, 7, 1])
        XCTAssertEqual(AlarmTimes.days("daily")?.count, 7)
        XCTAssertEqual(AlarmTimes.days("weekends"), [7, 1])
        XCTAssertEqual(AlarmTimes.days("never"), [])
        XCTAssertEqual(AlarmTimes.days(""), [])
        XCTAssertNil(AlarmTimes.days("fortnightly"))
        XCTAssertNil(AlarmTimes.days("Mon and lunch"))
        XCTAssertEqual(AlarmTimes.words(days: [2, 4]), "Mon, Wed")
        XCTAssertEqual(AlarmTimes.words(days: [1, 7]), "weekends")
        XCTAssertEqual(AlarmTimes.words(days: []), "once")
    }

    func testMoments() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "Australia/Sydney"))
        // Wednesday 23 December 2026, 16:20
        let now = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 16, minute: 20)))
        func at(_ s: String) -> String? {
            AlarmTimes.date(s, now: now, calendar: cal).map {
                let c = cal.dateComponents([.month, .day, .hour, .minute], from: $0)
                return "\(c.month!)-\(c.day!) \(AlarmTimes.Clock(c.hour!, c.minute!).text)"
            }
        }
        XCTAssertEqual(at("18:00"), "12-23 18:00")
        XCTAssertEqual(at("7am"), "12-24 07:00")
        XCTAssertEqual(at("16:20"), "12-24 16:20")
        XCTAssertEqual(at("tomorrow at 6:45"), "12-24 06:45")
        XCTAssertEqual(at("7:30 tomorrow"), "12-24 07:30")
        XCTAssertEqual(at("tonight at 9"), "12-23 21:00")
        XCTAssertEqual(at("Friday 8am"), "12-25 08:00")
        XCTAssertEqual(at("wednesday 9:00"), "12-30 09:00")
        XCTAssertEqual(at("in 20 minutes"), "12-23 16:40")
        XCTAssertEqual(at("2026-12-24 07:30"), "12-24 07:30")
        XCTAssertEqual(at("2026-12-24T07:30:00Z"), "12-24 07:30")
        XCTAssertEqual(at("2026-12-31T07:30:00+11:00"), "12-31 07:30")
        XCTAssertNil(at("2026-12-20 07:30"))
        XCTAssertNil(at("2026-02-31 07:30"))
        XCTAssertNil(at("today 9am"))
        XCTAssertNil(at("whenever"))
        XCTAssertNil(at(""))
    }

    func testPick() {
        let wake = AlarmTimes.Entry(id: "A1B2C3D4-0000", label: "Wake up", isTimer: false, clock: .init(7, 30))
        let gym = AlarmTimes.Entry(id: "A1FFFFFF-0000", label: "Gym", isTimer: false, clock: .init(18))
        let pasta = AlarmTimes.Entry(id: "0C0C0C0C-0000", label: "Pasta", isTimer: true)
        let all = [wake, gym, pasta]
        func p(_ s: String) -> [String] { AlarmTimes.pick(s, from: all).found.map(\.label) }
        XCTAssertEqual(p("a1b2c3d4"), ["Wake up"])
        XCTAssertEqual(p("wake up"), ["Wake up"])
        XCTAssertEqual(p("the gym alarm"), ["Gym"])
        XCTAssertEqual(p("7:30"), ["Wake up"])
        XCTAssertEqual(p("my 6pm alarm"), ["Gym"])
        XCTAssertEqual(p("the timer"), ["Pasta"])
        XCTAssertEqual(p("pasta timer"), ["Pasta"])
        XCTAssertEqual(p("alarm"), ["Wake up", "Gym"])
        XCTAssertFalse(AlarmTimes.pick("alarm", from: all).all)
        XCTAssertEqual(p("all"), ["Wake up", "Gym", "Pasta"])
        XCTAssertTrue(AlarmTimes.pick("all timers", from: all).all)
        XCTAssertEqual(p("all timers"), ["Pasta"])
        XCTAssertEqual(p("laundry"), [])
        XCTAssertEqual(p("9:15"), [])
    }
}
