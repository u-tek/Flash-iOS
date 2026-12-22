import XCTest
@testable import HubKit

final class DoubtTests: XCTestCase {
    typealias R = TokenScore.Rival
    func t(_ s: String, _ p: Double = 0.99, _ rivals: [(String, Double)] = []) -> TokenScore {
        TokenScore(s, p, rivals: rivals.map { R($0.0, $0.1) })
    }

    func testDoubtfulYear() {
        let toks = [t("It"), t(" opened"), t(" in"), t(" "), t("1"), t("9"), t("5", 0.5, [("6", 0.4), ("4", 0.05)]), t("6"), t(" in"), t(" Kyoto"), t(".")]
        let d = DoubtFinder.find(in: "It opened in 1956 in Kyoto.", tokens: toks)
        XCTAssertEqual(d.count, 1)
        XCTAssertEqual(d.first?.text, "1956")
        XCTAssertEqual(d.first?.nearly, ["196…"])
        XCTAssertEqual(d.first?.sentence, "It opened in 1956 in Kyoto.")
        XCTAssertEqual(d.first!.confidence, 0.5 / 0.95, accuracy: 0.01)
    }

    func testNamesJoinAndWordingIsIgnored() {
        let reply = "The large prize went to Marie Curie that year."
        let toks = [t("The"), t(" large", 0.4, [(" big", 0.35)]), t(" prize"), t(" went"), t(" to"),
                    t(" Marie", 0.45, [(" Pierre", 0.4), (" the", 0.1)]), t(" Curie", 0.5, [(" Sk", 0.4)]), t(" that"), t(" year"), t(".")]
        let d = DoubtFinder.find(in: reply, tokens: toks)
        XCTAssertEqual(d.map(\.text), ["Marie Curie"])
        XCTAssertEqual(d.first?.nearly, ["Pierre"])
    }

    func testRivalOfAnotherKindIsOnlyWording() {
        // "in 1998" against "in the nineties": not a doubt about the year
        let d = DoubtFinder.find(in: "It began in 1998.", tokens: [t("It"), t(" began"), t(" in"), t(" 1998", 0.4, [(" the", 0.5), (" late", 0.1)]), t(".")])
        XCTAssertEqual(d, [])
        // "Ky" would have become Kyoto too
        let k = DoubtFinder.find(in: "We saw Kyoto.", tokens: [t("We"), t(" saw"), t(" Kyoto", 0.4, [(" Ky", 0.5)]), t(".")])
        XCTAssertEqual(k, [])
    }

    func testNumberThatCouldHaveEnded() {
        let d = DoubtFinder.find(in: "About 150 people came.", tokens: [t("About"), t(" "), t("1"), t("5"), t("0", 0.4, [(" people", 0.55)]), t(" people"), t(" came"), t(".")])
        XCTAssertEqual(d.first?.nearly, ["15"])
    }

    func testSkipsCodeListsCitationsAndHeadings() {
        let reply = "# Big Plans\n1. Go to `X9` now [2]\n```\nlet Foo = 42\n```\nSee [Site](https://a.com/2024)."
        XCTAssertEqual(DoubtFinder.facts(Array(reply)).map { String(Array(reply)[$0.range]) }, ["Site"])
    }

    func testAlignsPastRemovedText() {
        // the app trimmed the leading blank lines and dropped an end mark
        let toks = [t("\n\n"), t("Paris", 0.9), t(" has"), t(" "), t("2", 0.5, [("3", 0.45)]), t("1"), t("<|im_end|>")]
        let d = DoubtFinder.find(in: "Paris has 21", tokens: toks)
        XCTAssertEqual(d.map(\.text), ["21"])
    }

    func testAfterThinking() {
        let a = [t("hm 7"), t("</"), t("think"), t(">"), t("\n\n"), t("Seven")]
        XCTAssertEqual(DoubtFinder.afterThinking(a, startsInside: true).map(\.text), ["\n\n", "Seven"])
        XCTAssertEqual(DoubtFinder.afterThinking([t("hm")], startsInside: true), [])
        XCTAssertEqual(DoubtFinder.afterThinking([t("Hi")], startsInside: false).count, 1)
    }

    func testRangesInShownText() {
        let d = [Doubt(text: "21", occurrence: 1, confidence: 0.5, nearly: [], sentence: "")]
        let shown = "21 cats and 21 dogs and 21 birds"
        let r = Doubt.ranges(d, in: shown)
        XCTAssertEqual(shown.distance(from: shown.startIndex, to: r[0].range.lowerBound), 12)
        XCTAssertEqual(Doubt.ranges([Doubt(text: "gone", occurrence: 0, confidence: 0, nearly: [], sentence: "")], in: shown).count, 0)
    }

    func testKeepsTheStrongest() {
        var toks: [TokenScore] = [], reply = ""
        for i in 0..<30 { toks += [t("a "), t("\(i % 9 + 1)", 0.5 - Double(i) * 0.01, [("0", 0.5)]), t(" ")]; reply += "a \(i % 9 + 1) " }
        XCTAssertEqual(DoubtFinder.find(in: reply, tokens: toks, limit: 5).count, 5)
    }
}
