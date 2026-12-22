import XCTest
@testable import HubKit

final class SourceWatchTests: XCTestCase {
    let page = """
    Harbour ferry timetable and fares
    The first ferry leaves the main wharf at 6:20 on weekdays. An adult ticket costs $8.40 each way.
    The service carries about 14 million passengers a year across nine routes. Dogs are allowed on the outside deck only.
    """
    func job() -> ResearchJob {
        var j = ResearchJob(question: "ferry")
        j.pages = [.init(id: 1, topic: 1, title: "Harbour ferry timetable and fares", url: "https://ferry.example/fares")]
        j.add("An adult ticket costs $8.40.", quote: "An adult ticket costs $8.40 each way.", page: 1, topic: 1)
        j.add("The first ferry leaves at 6:20.", quote: "The first ferry leaves the main wharf at 6:20 on weekdays.", page: 1, topic: 1)
        return j
    }
    let more = String(repeating: "Harbour news and timetable updates for the ferry network this summer. ", count: 16)

    func testNothingChanged() {
        XCTAssertEqual(SourceWatch.compare(job(), page: 1, with: page), [])
        XCTAssertEqual(SourceWatch.compare(job(), page: 1, with: page.uppercased().replacingOccurrences(of: " ", with: "  ")), [])
        XCTAssertEqual(SourceWatch.pages(job()).map(\.id), [1])
    }

    func testNewPriceIsAChangeButNewWordingIsnt() throws {
        let dearer = try XCTUnwrap(SourceWatch.compare(job(), page: 1, with: page.replacingOccurrences(of: "$8.40", with: "$9.10")))
        XCTAssertEqual(dearer.count, 1)
        XCTAssertEqual(dearer.first?.now, "An adult ticket costs $9.10 each way.")
        let reworded = page.replacingOccurrences(of: "An adult ticket costs $8.40 each way.", with: "Each adult ticket now costs $8.40.")
        XCTAssertEqual(SourceWatch.compare(job(), page: 1, with: reworded), [])
    }

    func testRemovedSentence() throws {
        let cut = page.replacingOccurrences(of: "An adult ticket costs $8.40 each way.", with: "")
        XCTAssertEqual(try XCTUnwrap(SourceWatch.compare(job(), page: 1, with: cut)).map(\.now), [nil])
        // everything it quoted is gone, but it's still that page
        XCTAssertEqual(try XCTUnwrap(SourceWatch.compare(job(), page: 1, with: "Harbour ferry timetable and fares\n" + more)).count, 2)
    }

    func testAPaywallIsntAChange() {
        XCTAssertNil(SourceWatch.compare(job(), page: 1, with: "We value your privacy. Accept all cookies to continue."))
        XCTAssertNil(SourceWatch.compare(job(), page: 1, with: String(repeating: "Please subscribe to keep reading this article today. ", count: 40)))
        let a = SourceWatch.Change(claim: 1, page: 1, was: "x", now: nil), b = SourceWatch.Change(claim: 2, page: 1, was: "y", now: nil)
        XCTAssertEqual(SourceWatch.agreed([a, b], [b]), [b])
    }
}
