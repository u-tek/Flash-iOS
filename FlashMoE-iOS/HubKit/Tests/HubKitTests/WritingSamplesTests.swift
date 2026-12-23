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

    func testNoticesLostFacts() {
        XCTAssertEqual(WritingSamples.lost("I will be at the airport by nine.", in: "i will be at the airport by  cheers"), ["nine"])
        XCTAssertEqual(WritingSamples.lost("I will be at the airport by nine.", in: "ill be at the airport by 9"), [])
        XCTAssertEqual(WritingSamples.lost("Please tell Marcus the call is at 4:15 on Wednesday.", in: "pls tell marcus the calls at 4:15 on wed"), [])
        XCTAssertEqual(WritingSamples.lost("Please tell Marcus the call is at 4:15 on Wednesday.", in: "pls tell him the calls at 4 on thurs"), ["4:15", "Marcus", "Wednesday"])
        // a time that lost a digit, though its parts turn up elsewhere
        XCTAssertEqual(WritingSamples.lost("The bus leaves from gate 14 at 6:50.", in: "the bus leaves from gate 14 at 6:5 cheers"), ["6:50"])
        XCTAssertEqual(WritingSamples.lost("Bus 50 leaves at 6:50.", in: "bus 50 leaves at 6"), ["6:50"])
        XCTAssertEqual(WritingSamples.lost("Bus 50 leaves at 6:50, back by 11:05.", in: "bus 50 leaves 6:50 back by 11:05"), [])
        XCTAssertEqual(WritingSamples.lost("Dinner is at 6:00 pm.", in: "dinner at 6"), [])
        XCTAssertEqual(WritingSamples.lost("Dinner is at 6:00 pm.", in: "dinner at 7"), ["6:00"])
        XCTAssertEqual(WritingSamples.lost("Dinner is at 6:30 pm.", in: "dinner at 6.30pm"), [])
        XCTAssertEqual(WritingSamples.lost("It costs 6.50 and takes 3 days.", in: "costs 6.5, takes 3 days"), [])
        XCTAssertEqual(WritingSamples.lost("The landlord wants $1,450 by March.", in: "landlord wants 1450 by march"), [])
        XCTAssertEqual(WritingSamples.lost("Rosa scored 92 percent.", in: "r osa scored 92 percent", names: ["Rosa"]), ["Rosa"])
        XCTAssertEqual(WritingSamples.lost("Rosa scored 92 percent.", in: "rosa got 92 percent", names: ["Rosa"]), [])
        XCTAssertEqual(WritingSamples.lost("Please ask Rosa.", in: "pls ask her", names: ["Rosa"]), ["Rosa"])   // once, not twice
    }

    func testTime() {
        let s = WritingSamples.seconds(messages: 300, tokensPerSecond: 38)
        XCTAssertGreaterThan(s, 10 * 60); XCTAssertLessThan(s, 60 * 60)
        XCTAssertEqual(WritingSamples.seconds(messages: 300, tokensPerSecond: 0), .infinity)
        print("CHECK writing: 300 messages at 38 tok/s, \(NightPlan.about(s))")
    }
}
