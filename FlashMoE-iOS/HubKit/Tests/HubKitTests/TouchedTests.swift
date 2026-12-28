import XCTest
@testable import HubKit

final class TouchedTests: XCTestCase {
    func testWhatsAChange() {
        XCTAssertTrue(Touched.isChange("make this bigger", inText: false))
        XCTAssertTrue(Touched.isChange("I don’t need this", inText: false))
        XCTAssertTrue(Touched.isChange("hide it", inText: true))
        XCTAssertFalse(Touched.isChange("why this number?", inText: false))
        XCTAssertFalse(Touched.isChange("Send this to Sam", inText: false))
        XCTAssertFalse(Touched.isChange("shorter", inText: true))
        XCTAssertTrue(Touched.isChange("shorter", inText: false))
        XCTAssertFalse(Touched.isChange("", inText: false))
    }

    func testHowItsPut() {
        XCTAssertEqual(Touched.side(x: 0.9, y: 0.1), "at the top right")
        XCTAssertEqual(Touched.side(x: 0.5, y: 0.5), "in the middle")
        let s = Touched.say(" smaller ", near: ["Tonight", "Files"], page: "Home", side: "at the bottom", hasPicture: true)
        XCTAssertTrue(s.hasPrefix("smaller\n\n("))
        XCTAssertTrue(s.contains("“Tonight”, at the bottom of the screen, on Home"))
        XCTAssertTrue(s.contains("Around it: “Files”"))
        XCTAssertEqual(Touched.shown(s), "smaller")
        XCTAssertEqual(Touched.shown("a (b)"), "a (b)")
    }

    /// A page that stays on the phone: a cloud model hears where it was held, and nothing of what's there.
    func testKept() {
        let s = Touched.say("smaller", near: ["Slept badly", "Mood"], page: "the journal", side: "at the top", hasPicture: true, isKept: true)
        XCTAssertFalse(s.contains("Slept"))
        XCTAssertFalse(s.contains("Mood"))
        XCTAssertFalse(s.contains("picture"))
        XCTAssertTrue(s.contains("something private, which you aren’t shown, at the top of the screen, on the journal"))
        XCTAssertEqual(Touched.shown(s), "smaller")
    }
}
