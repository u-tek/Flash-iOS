import XCTest
@testable import HubKit

final class ReceiptsTests: XCTestCase {
    func testSentences() {
        let s = Sentences.split("Dr. J. Smith paid $3.5 million on Jan. 5, 2026. It worked! Did it? “Yes.” He left.\nNew line without stop\n---")
        XCTAssertEqual(s, ["Dr. J. Smith paid $3.5 million on Jan. 5, 2026.", "It worked!", "Did it?", "“Yes.”", "He left.", "New line without stop"])
        XCTAssertEqual(Sentences.numbered(["A b.", "C d."], from: 7), "[7] A b.\n[8] C d.")
        let long = Sentences.split(String(repeating: "word ", count: 200), maxLength: 100)
        XCTAssertTrue(long.allSatisfy { $0.count <= 100 })
        XCTAssertEqual(long.joined(separator: " ").split(separator: " ").count, 200)
        XCTAssertEqual(Sentences.split("東京は首都です。人口は多い。").count, 2)
    }

    func testQuoteIsFound() {
        let page = "The audit covered 98,020 claims.[12] About 11.0% weren’t supported — mostly\n  through omission. Nothing else was tested."
        XCTAssertEqual(QuoteCheck.find("the audit covered 98,020 claims", in: page), "The audit covered 98,020 claims.")
        XCTAssertEqual(QuoteCheck.find("About 11.0% weren't supported - mostly through omission", in: page),
                       "About 11.0% weren’t supported — mostly\n  through omission.")
        XCTAssertNotNil(QuoteCheck.find("The audit covered ... mostly through omission", in: page))
    }

    func testQuoteIsNotFound() {
        let page = "The audit covered 98,020 claims. About 11.0% weren't supported. They restart often."
        XCTAssertNil(QuoteCheck.find("The audit covered 98,200 claims", in: page), "changed number")
        XCTAssertNil(QuoteCheck.find("About 110% weren't supported", in: page), "a decimal point matters")
        XCTAssertNil(QuoteCheck.find("start often", in: page), "whole words only, and too short")
        XCTAssertNil(QuoteCheck.find("supported ... the audit covered", in: page), "wrong order")
        XCTAssertNil(QuoteCheck.find("", in: page))
    }

    func testClaimBacked() {
        let q = "In a Washington University audit of 98,020 claims, 11.0% weren't supported by the pages cited."
        XCTAssertTrue(ClaimCheck.check("About 11% of claims weren't supported by their cited pages.", quote: q).isBacked)
        XCTAssertTrue(ClaimCheck.check("The audit from Washington University looked at 98,000 claims.", quote: q).isBacked)
        XCTAssertTrue(ClaimCheck.check("The factory cost $2 billion.", quote: "It spent $2bn on the factory, which cost more than planned.").isBacked)
        XCTAssertTrue(ClaimCheck.check("Sales at Apple rose 7%.", quote: "The company's sales rose seven percent.", context: "Apple results").isBacked)
    }

    func testClaimNotBacked() {
        let q = "In a Washington University audit of 98,020 claims, 11.0% weren't supported by the pages cited."
        XCTAssertEqual(ClaimCheck.check("The audit found 37% of claims weren't supported.", quote: q), .missing(["37"]))
        XCTAssertEqual(ClaimCheck.check("An audit by Stanford looked at the claims.", quote: q), .missing(["Stanford"]))
        XCTAssertEqual(ClaimCheck.check("Phones get warm while charging overnight.", quote: q), .unrelated)
        XCTAssertEqual(ClaimCheck.check("It launched in 2025.", quote: "It launched in 2026."), .missing(["2025"]), "years are never rounded")
        XCTAssertEqual(ClaimCheck.check("The chip is an A20 Pro.", quote: "The chip is an A19 Pro."), .missing(["A20 Pro"]))
    }

    func testNumbers() {
        XCTAssertEqual(ClaimCheck.numbers(in: "1,200 people, 3.5 million phones, 2bn dollars, 5 m tall, twelve A20 chips, one of them"),
                       [1200, 3_500_000, 2_000_000_000, 5, 12])
    }

    func testNumbersInWords() {
        XCTAssertEqual(ClaimCheck.numbers(in: "Sixteen workers, twenty-five boats and ninety days"), [16, 25, 90])
        XCTAssertEqual(ClaimCheck.check("Eighteen workers died", quote: "Sixteen workers died"), .missing(["Eighteen"]))
        XCTAssertTrue(ClaimCheck.check("16 workers died", quote: "Sixteen workers died").isBacked)
    }
}
