import XCTest
@testable import HubKit

final class ScanTextTests: XCTestCase {
    func testFileName() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let d = Date(timeIntervalSince1970: 1_798_042_800)   // 2026-12-23 14:20 UTC
        XCTAssertEqual(ScanText.fileName("Receipt from Coles", date: d, calendar: cal), "Receipt from Coles.pdf")
        XCTAssertEqual(ScanText.fileName("lease.PDF", date: d, calendar: cal), "lease.pdf")
        XCTAssertEqual(ScanText.fileName("../../etc/passwd", date: d, calendar: cal), "etc passwd.pdf")
        XCTAssertEqual(ScanText.fileName("a/b: c\n?", date: d, calendar: cal), "a b c.pdf")
        for t in [nil, "", "  ", "///", ".pdf", "..."] as [String?] {
            let n = ScanText.fileName(t, date: d, calendar: cal)
            XCTAssertTrue(n.hasPrefix("Scan 2026-12-23 ") && n.hasSuffix(".pdf"), n)
        }
        XCTAssertEqual(ScanText.fileName(String(repeating: "x", count: 300)).count, 84)
    }

    func testJoined() {
        XCTAssertEqual(ScanText.joined(["  Hello \n"]), "Hello")
        XCTAssertEqual(ScanText.joined(["One", "", "Three"]), "[Page 1]\nOne\n\n[Page 2]\n(no text)\n\n[Page 3]\nThree")
        XCTAssertEqual(ScanText.joined([]), "")
        XCTAssertEqual(ScanText.joined([" ", "\n"]), "")
        XCTAssertEqual(ScanText.joined(["abcdefghij"], limit: 4), "abcd\n[… cut: 6 more characters]")
    }

    func testUnwrapped() {
        XCTAssertEqual(ScanText.unwrapped("We are writing to\nlet you know.\nRegards,\nAnna"), "We are writing to let you know.\nRegards,\nAnna")
        XCTAssertEqual(ScanText.unwrapped("infor-\nmation"), "information")
        XCTAssertEqual(ScanText.unwrapped("One.\n\ntwo"), "One.\n\ntwo")
        XCTAssertEqual(ScanText.unwrapped("- a\n- b"), "- a\n- b")
        XCTAssertEqual(ScanText.unwrapped("List:\nmilk"), "List:\nmilk")
        XCTAssertEqual(ScanText.unwrapped(""), "")
    }
}
