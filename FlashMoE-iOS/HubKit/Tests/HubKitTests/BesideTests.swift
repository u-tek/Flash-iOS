import XCTest
@testable import HubKit

final class BesideTests: XCTestCase {
    func testTheNewestComesUp() {
        XCTAssertNil(BesideKind.first([:]))
        XCTAssertEqual(BesideKind.first([.page: 3]), .page)
        XCTAssertEqual(BesideKind.first([.page: 3, .sources: 7]), .sources)
        XCTAssertEqual(BesideKind.first([.sources: 5, .aside: 5]), .sources)
        XCTAssertEqual(BesideKind.first([.aside: 9, .file: 0, .page: 9]), .page)
    }

    func testTheOneThatWasOpenComesBack() {
        XCTAssertEqual(BesideKind.first([.page: 3, .sources: 7], after: .page), .page)
        XCTAssertEqual(BesideKind.first([.sources: 7], after: .page), .sources)   // the page was deleted
        XCTAssertNil(BesideKind.first([:], after: .aside))
    }
}
