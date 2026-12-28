import XCTest
@testable import HubKit

final class TouchCardTests: XCTestCase {
    func testSums() {
        func v(_ s: String, _ x: [String: Double] = [:]) -> Double? { Formula(s)?.value(x) }
        XCTAssertEqual(v("1 + 2 * 3"), 7)
        XCTAssertEqual(v("(1+2)*3 - -4"), 13)
        XCTAssertEqual(v("2^3^2"), 512)
        XCTAssertEqual(v("-2^2"), -4)
        XCTAssertEqual(v("Math.round(a × 1.5)", ["a": 3]), 5)
        XCTAssertEqual(v("round(3.14159, 2)"), 3.14)
        XCTAssertEqual(v("a > 2 ? 10 : 20", ["a": 3]), 10)
        XCTAssertEqual(v("if(a >= 4 && b, 1, 0)", ["a": 4, "b": 1]), 1)
        XCTAssertEqual(v("100 * 19%"), 19)
        XCTAssertEqual(v("7 % 4"), 3)
        XCTAssertEqual(v("{a}*{b}", ["a": 2, "b": 5]), 10)
        XCTAssertEqual(v("1e3 + 1"), 1001)
        XCTAssertEqual(v("max(1, a, 3)", ["a": 9]), 9)
        XCTAssertNil(v("1/0"))
        XCTAssertNil(v("a", [:]))
        XCTAssertNil(Formula("1 +"))
        XCTAssertNil(Formula("alert('x')"))
        XCTAssertNil(Formula(String(repeating: "(", count: 400)))
        XCTAssertEqual(Formula("a*b+c")?.names, ["a", "b", "c"])
    }

    func testTheExampleInTheGuideWorks() throws {
        let c = try XCTUnwrap(TouchCard("""
        {"title":"Paint","items":[
         {"slider":"width","label":"Wall length","min":1,"max":20,"step":0.5,"value":8,"unit":"m"},
         {"choice":"coats","label":"Coats","options":[1,2,3],"value":2},
         {"switch":"primer","label":"Primer","value":false},
         {"result":"litres","label":"Paint","formula":"width*2.5*coats/10","unit":"L","digits":1,"big":true},
         {"chart":"width*2.5/10","over":"width","label":"Litres by length"},
         {"timer":480,"label":"Pasta"},
         {"checks":["Buy paint","Tape the edges"]},
         {"text":"For {litres} you need {ceil(litres/2.5)} tins"},
         {"ask":"Shopping list for {litres}","label":"Shopping list"},
        ]}
        """))
        XCTAssertEqual(c.title, "Paint")
        XCTAssertEqual(c.pieces.count, 9)
        let v = c.values([:])
        XCTAssertEqual(v["litres"], 4)
        XCTAssertEqual(c.fill("For {litres} you need {ceil(litres/2.5)} tins", v), "For 4.0 L you need 2 tins")
        XCTAssertEqual(c.values(["width": 16])["litres"], 8)
        XCTAssertEqual(c.state([:]), "Wall length: 8 m, Coats: 2, Primer: no, Paint: 4.0 L")
        guard case .curve(_, let sum, let over, let a, let b, _) = c.pieces[4] else { return XCTFail() }
        XCTAssertEqual(c.ends(over: over, a, b), 1...20)
        XCTAssertEqual(c.points(sum, over: over, 1...20, v).count, 49)
    }

    func testOtherWaysOfWritingIt() throws {
        let c = try XCTUnwrap(TouchCard("""
        {"controls":[{"type":"range","id":"people","min":1,"max":12,"default":4},{"type":"select","id":"size","options":["Small","Large"],"value":"Large"},
         {"type":"output","label":"Rice","value":"people*75","suffix":"g"},{"result":"people*nobody"},{"type":"spaceship"}]}
        """))
        XCTAssertEqual(c.pieces.count, 3)
        XCTAssertEqual(c.start, ["people": 4, "size": 1])
        XCTAssertEqual(c.said("size", c.start), "Large")
        guard case .result(nil, "Rice", let sum, "g", nil, false) = c.pieces[2] else { return XCTFail("\(c.pieces[2])") }
        XCTAssertEqual(sum.value(c.start), 300)
        XCTAssertNil(TouchCard("{\"items\":[{\"text\":\"only words\"}]}"))
        XCTAssertNil(TouchCard("not json"))
        let one = try XCTUnwrap(TouchCard("{\"timer\": 90, \"label\": \"Tea\"}"))
        XCTAssertEqual(one.pieces.count, 1)
    }

    func testNumbers() {
        XCTAssertEqual(TouchCard.number(1250, unit: "$"), "$1,250")
        XCTAssertEqual(TouchCard.number(12.5, unit: "€"), "€12.50")
        XCTAssertEqual(TouchCard.number(-3, unit: "$"), "-$3")
        XCTAssertEqual(TouchCard.number(20, unit: "%"), "20%")
        XCTAssertEqual(TouchCard.number(0.333, unit: "m"), "0.33 m")
        XCTAssertEqual(TouchCard.number(-0.0), "0")
    }

    func testALoan() throws {
        let c = try XCTUnwrap(TouchCard(#"""
        {"title":"Your loan","items":[
        {"slider":"amount","label":"Loan","min":5000,"max":60000,"step":1000,"value":24000,"unit":"$"},
        {"slider":"years","label":"Years","min":1,"max":10,"step":1,"value":5},
        {"slider":"rate","label":"Interest","min":1,"max":12,"step":0.1,"value":4.9,"unit":"%"},
        {"result":"month","label":"Each month","formula":"amount*(rate/1200)/(1-(1+rate/1200)^(-years*12))","unit":"$","digits":0,"big":true},
        {"result":"interest","label":"Interest in all","formula":"month*years*12-amount","unit":"$","digits":0},
        {"result":"total","label":"You pay back","formula":"month*years*12","unit":"$","digits":0},
        {"chart":"Each month, by years","formula":"amount*(rate/1200)/(1-(1+rate/1200)^(-years*12))","over":"years","unit":"$"},
        {"ask":"Is that a good rate?","says":"Is {rate}% a good rate for a car loan of ${amount}?"}]}
        """#))
        XCTAssertEqual(c.pieces.count, 8)
        XCTAssertEqual(c.values([:])["month"] ?? 0, 451.8, accuracy: 0.1)
        XCTAssertEqual(c.values(["years": 10])["total"] ?? 0, 30406, accuracy: 5)
    }

    func testWhenASmallModelHearsOfIt() {
        XCTAssertTrue(TouchCard.fits(["hi", "How much paint do I need"]))
        XCTAssertTrue(TouchCard.fits(["rice for 6"]))
        XCTAssertFalse(TouchCard.fits(["Write a poem about autumn"]))
        for t in ["show me how a sine wave changes", "Show me how a sine wave changes with its frequency", "let me see what frequency does to it", "What happens if I pay more?", "I want to play with gravity", "chart how coffee cools",
                  "Zeig mir, wie sich die Rate ändert"] { XCTAssertTrue(TouchCard.fits([t]), t) }
        for t in ["why is the sky blue?", "make an SVG of a cat in space", "draw me a fox", "how do vaccines work?", "tell me about the French Revolution"] { XCTAssertFalse(TouchCard.fits([t]), t) }
    }

    func testTheGuidesOwnExamplesAreRead() {
        for short in [true, false] { XCTAssertTrue(TouchCard.guide(short: short).contains("```touch")) }
        XCTAssertTrue(TouchCard.isCard("touch"))
        XCTAssertFalse(TouchCard.isCard("json"))
    }
}
