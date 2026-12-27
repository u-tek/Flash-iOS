import XCTest
@testable import HubKit

final class SitePartTests: XCTestCase {
    private func part(_ tag: String, _ role: String = "", _ text: String = "") -> SitePart { SitePart(selector: "x", tag: tag, role: role, text: text)! }

    func testWhatItIs() {
        XCTAssertEqual(part("H2").name, "Headline")
        XCTAssertEqual(part("a").kind, .button)
        XCTAssertEqual(part("div", "button").kind, .button)
        XCTAssertEqual(part("svg").theName, "the picture")
        XCTAssertEqual(part("UL").kind, .list)
        XCTAssertEqual(part("nav").kind, .menu)
        XCTAssertEqual(part("article").kind, .section)
        for k in SitePart.Kind.allCases {
            let c = SitePart(selector: "x", kind: k, text: "").changes
            XCTAssertTrue((2...3).contains(c.count) && Set(c).count == c.count)
        }
        for k in Building.Kind.allCases { XCTAssertTrue((3...4).contains(SitePart.changes(k).count)) }
    }

    func testWhatsSaid() {
        XCTAssertEqual(part("h1").said("Shorter"), "Headline: shorter")
        XCTAssertEqual(part("h1").said(" NASA in blue "), "Headline: NASA in blue")
        XCTAssertEqual(part("img").said("I want a cat"), "Picture: I want a cat")
        XCTAssertEqual(part("p", "", "Two\n   words").text, "Two words")
        XCTAssertTrue(part("p", "", "Two words").note.contains("the element at `x`, which reads “Two words”"))
        XCTAssertFalse(part("img").note.contains("reads"))
        XCTAssertNil(SitePart(selector: "  ", tag: "p"))
        XCTAssertEqual(part("p", "", String(repeating: "a", count: 500)).text.count, 160)
    }
}
