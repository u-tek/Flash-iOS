import XCTest
@testable import HubKit

final class ShapeTests: XCTestCase {
    func testLead() {
        let a = AnswerShape.split("Go in late March for the blossom, or mid-November for the leaves.[1] Hotels cost more then.\n\n## Spring\nBusy.")
        XCTAssertEqual(a.lead, "Go in late March for the blossom, or mid-November for the leaves.[1] Hotels cost more then.")
        XCTAssertEqual(a.rest, "## Spring\nBusy.")

        let long = "Yes. " + String(repeating: "It works well on phones with enough memory. ", count: 12)
        let b = AnswerShape.split(long)
        XCTAssertEqual(b.lead, "Yes. It works well on phones with enough memory. It works well on phones with enough memory.")
        XCTAssertEqual((b.lead + " " + b.rest), long.trimmingCharacters(in: .whitespaces))
    }

    func testNoLead() {
        for s in ["# Title\nText", "- one\n- two", "```\ncode\n```", "| a | b |", "Hi there!", ""] {
            XCTAssertEqual(AnswerShape.split(s).lead, "", s)
            XCTAssertEqual(AnswerShape.split(s).rest, s)
        }
        XCTAssertEqual(AnswerShape.split("Here are the best options for your trip this spring:\n- Kyoto").lead, "")
    }

    func testPlanText() {
        XCTAssertEqual(SendPlan(place: .phone).text, "Stays on your phone")
        XCTAssertEqual(SendPlan(place: .phone, searches: true).text, "Answers on your phone, searches the web")
        XCTAssertEqual(SendPlan(place: .computer("your PC")).text, "Goes to your PC")
        XCTAssertEqual(SendPlan(place: .cloud("Claude"), cost: 0.0412).text, "Goes to Claude, about 4¢")
        XCTAssertEqual(SendPlan(place: .cloud("Claude"), cost: 0.0004).text, "Goes to Claude, under 1¢")
        XCTAssertEqual(SendPlan(place: .cloud("GPT"), cost: 1.234).text, "Goes to GPT, about $1.23")
        XCTAssertEqual(SendPlan(place: .cloud("GPT")).text, "Goes to GPT")
    }

    func testEstimateGrowsWithTheChat() {
        let p = ModelPrice(inputPerMillion: 3, outputPerMillion: 15)
        let short = SendPlan.estimate(price: p, history: [], draft: "Hi", images: 0)
        let long = SendPlan.estimate(price: p, history: [.user(String(repeating: "word ", count: 20_000))], draft: "Hi", images: 1)
        XCTAssertEqual(short, 0.0108, accuracy: 0.0005)
        XCTAssertGreaterThan(long, 0.08)
        XCTAssertEqual(SendPlan.tokens("東京都"), 3)
    }
}
