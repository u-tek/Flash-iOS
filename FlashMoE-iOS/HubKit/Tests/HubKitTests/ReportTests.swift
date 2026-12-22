import XCTest
@testable import HubKit

final class ReportTests: XCTestCase {
    private func job() -> ResearchJob {
        var j = ResearchJob(question: "Can a phone run it?")
        j.topics = [.init(id: 1, question: "How much memory?", searches: []), .init(id: 2, question: "How fast?", searches: []), .init(id: 3, question: "Nothing found", searches: [])]
        j.pages = [.init(id: 1, topic: 1, title: "Card", url: "https://www.example.com/a"), .init(id: 2, topic: 2, title: "Paper", url: "https://example.org/b")]
        j.pages[0].opened = true
        j.pages[1].opened = true
        j.claims = [.init(id: 4, topic: 1, text: "a", quote: "A", page: 1), .init(id: 9, topic: 2, text: "b", quote: "B", page: 2), .init(id: 12, topic: 2, text: "c", quote: "C", page: 2)]
        j.answer = "Yes, from storage [9]."
        j.topics[0].written = "It keeps little in memory [4, 9]. The rest waits [77]."
        j.topics[1].written = "Fast enough [12][4]."
        j.rejected = 2
        return j
    }

    func testNumbersCountUpInReadingOrder() {
        let r = Report(job())
        XCTAssertEqual(r.answer, "Yes, from storage [1].")
        XCTAssertEqual(r.parts.map(\.text), ["It keeps little in memory [2][1]. The rest waits.", "Fast enough [3][2]."])
        XCTAssertEqual(r.claims.map(\.id), [9, 4, 12])
        XCTAssertEqual(r.parts.map(\.id), [1, 2])   // a part with nothing written is left out
    }

    func testCounts() {
        let r = Report(job())
        XCTAssertEqual(r.counts, "2 pages read, 5 quotes checked")
        XCTAssertEqual(r.omissions, "Left out 2 claims. Their quotes weren’t on the pages.")
        var one = job(); one.rejected = 0; one.claims = [one.claims[0]]; one.pages[1].failed = true
        XCTAssertEqual(Report(one).counts, "1 page read, 1 quote checked")
        XCTAssertNil(Report(one).omissions)
    }

    func testLengths() {
        XCTAssertEqual(NightPlan.length(178 * 60), "2 h 58 min")
        XCTAssertEqual(NightPlan.length(4 * 3600), "4 h")
        XCTAssertEqual(NightPlan.length(20), "1 min")
        XCTAssertEqual(NightPlan.length(.infinity), "a long time")
    }

    func testStartsAtElevenUnlessItsLate() {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let noon = Date(timeIntervalSince1970: 1_797_940_800 - 1_797_940_800.truncatingRemainder(dividingBy: 86_400) + 12 * 3600)
        XCTAssertEqual(c.component(.hour, from: NightPlan.start(from: noon, calendar: c)), 23)
        let late = noon.addingTimeInterval(12.5 * 3600)   // half past midnight
        XCTAssertEqual(NightPlan.start(from: late, calendar: c), late)
    }
}
