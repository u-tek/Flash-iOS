import XCTest
@testable import HubKit

final class NoticesTests: XCTestCase {
    func testAnEmailIsShownWholeWithItsButton() {
        let n = ApprovalNotice(chat: "The landlord", status: "Sending an email…", arguments: #"{"to":"dana@example.com","subject":"Heating","body":"It has been out since Tuesday."}"#)
        XCTAssertEqual(n.title, "The landlord"); XCTAssertEqual(n.question, "Send an email?")
        XCTAssertEqual(n.verb, "Send"); XCTAssertEqual(n.category, "approve.Send")
        for w in ["dana@example.com", "Heating", "It has been out since Tuesday."] { XCTAssertTrue(n.body.contains(w), w) }
    }

    func testMoreThanFitsHasToBeReadInTheChat() {
        let long = String(repeating: "word ", count: 300)
        let n = ApprovalNotice(chat: "Mail", status: "Sending an email…", arguments: "{\"to\":\"a@b.c\",\"body\":\"\(long)\"}")
        XCTAssertNil(n.verb); XCTAssertEqual(n.category, "approve"); XCTAssertTrue(n.body.hasSuffix("…"))
        XCTAssertLessThan(n.body.count, 610)
    }

    func testSomethingElseIsAllowed() {
        let n = ApprovalNotice(chat: "Home", status: "Frobnicating", arguments: "{}")
        XCTAssertEqual(n.question, "Allow this action?"); XCTAssertEqual(n.verb, "Allow"); XCTAssertEqual(n.body, "")
    }

    func testEveryButtonIsKnownBeforehand() {
        XCTAssertTrue(ApprovalNotice.verbs.contains("Allow")); XCTAssertTrue(ApprovalNotice.verbs.contains("Send"))
        XCTAssertEqual(Set(ApprovalNotice.verbs).count, ApprovalNotice.verbs.count)
        for (status, verb) in Inbox.asks { XCTAssertEqual(ApprovalNotice(chat: "", status: "\(status) it", arguments: "").verb, verb) }
    }

    func testPageMarks() {
        var job = ResearchJob(question: "Which heat pump?")
        XCTAssertNil(PageMarks(job))
        job.pages = (0..<12).map { ResearchJob.Page(id: $0, topic: 0, title: "\($0)", url: "https://a.b/\($0)") }
        for i in 0..<5 { job.pages[i].opened = true }
        job.pages[4].parts = [["being read"]]
        XCTAssertEqual(PageMarks(job), PageMarks(done: 4, of: 12))
        XCTAssertFalse(PageMarks(done: 4, of: 30).isBar); XCTAssertTrue(PageMarks(done: 4, of: 31).isBar)
        XCTAssertEqual(PageMarks(done: 40, of: 20).share, 1)
    }

    func testSquares() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let today = cal.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 15))!
        func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: -n, to: cal.startOfDay(for: today))! }
        let l = DaySquares.levels([day(0): 200, day(1): 3, day(40): 120, day(200): 900], today: today, calendar: cal)
        XCTAssertEqual(l.count, 63)
        XCTAssertEqual(l[62], 1); XCTAssertEqual(l[61], 0.4); XCTAssertEqual(l[22], 0.6, accuracy: 0.001)
        XCTAssertEqual(l.filter { $0 > 0 }.count, 3)   // summer time ended in between
        XCTAssertEqual(DaySquares.levels([:], today: today, calendar: cal).max(), 0)
    }
}
