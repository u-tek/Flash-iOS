import XCTest
@testable import HubKit

final class WritingSamplesTests: XCTestCase {
    func testPicksWritingAndLeavesOutTheRest() {
        let got = WritingSamples.pick(from: [
            "yeah that looks good, ship it",
            "ok", "look at https://example.com for the thing",
            "```swift\nlet x = 1\n``` why does this not work at all",
            "call me on 0412 345 678 when you get there",
            "my email is sam@example.com if you need it",
            "the wifi password is hunter two dont share it",
            "use sk_live4242abcdEFGH99xyz0 for the api thing",
            "Yeah, that looks good — ship it!",
            "if (a[0] == b) { return x; } else { y = 2; } fix it",
            "can we move it to 3pm on the 14th instead"])
        XCTAssertEqual(got, ["yeah that looks good, ship it", "can we move it to 3pm on the 14th instead"])
    }

    func testLongMessagesGoInByParagraph() {
        let para = Array(repeating: "words", count: 50).joined(separator: " ")
        let got = WritingSamples.pick(from: ["\(para) one\n\n\(para) two\nshort"])
        XCTAssertEqual(got, ["\(para) one", "\(para) two"])
        XCTAssertEqual(WritingSamples.pick(from: (0..<500).map { "this is message number \($0) ok" }).count, WritingSamples.most)
    }

    func testPairs() {
        XCTAssertTrue(WritingSamples.isUsable(.init(plain: "Hello Sam, I am running late.", yours: "hey sam running late")))
        XCTAssertFalse(WritingSamples.isUsable(.init(plain: "Yes, you can do that by opening Settings.", yours: "can i change this?")), "an answer")
        XCTAssertFalse(WritingSamples.isUsable(.init(plain: "The same.", yours: "The same.")))
        XCTAssertFalse(WritingSamples.isUsable(.init(plain: Array(repeating: "a", count: 40).joined(separator: " "), yours: "one two three four")))
        XCTAssertTrue(WritingSamples.instruction("X").contains("X"))
    }

    func testTime() {
        let s = WritingSamples.seconds(messages: 300, tokensPerSecond: 38)
        XCTAssertGreaterThan(s, 10 * 60); XCTAssertLessThan(s, 60 * 60)
        XCTAssertEqual(WritingSamples.seconds(messages: 300, tokensPerSecond: 0), .infinity)
        print("CHECK writing: 300 messages at 38 tok/s, \(NightPlan.about(s))")
    }
}
