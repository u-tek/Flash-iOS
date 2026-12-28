import XCTest
@testable import HubKit

final class TwoVoicesTests: XCTestCase {
    private typealias T = TwoVoices.Turn

    /// The turns of a whole script, fed as it would come in.
    private func read(_ s: String, step: Int = 7, turns: Int = 12) -> [T] {
        var script = TwoVoices.Script(turns: turns), out: [T] = [], i = 0
        let all = Array(s)
        while i < all.count { i = min(all.count, i + step); out += script.take(String(all[..<i])) }
        return out + script.take(s, final: true)
    }

    private let good = [T(who: 0, text: "It's about bees."), T(who: 1, text: "Which bees?"), T(who: 0, text: "Wild ones.")]

    func testAGoodScript() {
        XCTAssertEqual(read("A: It's about bees.\nB: Which bees?\nA: Wild ones."), good)
        XCTAssertEqual(read("A: It's about bees.\n\nB: Which bees?\n\nA: Wild ones.\n", step: 1), good)
    }

    func testATurnIsReadyWithItsLine() {
        var s = TwoVoices.Script()
        XCTAssertEqual(s.take("A: It's about be"), [])
        XCTAssertEqual(s.take("A: It's about bees.\nB: Wh"), [good[0]])
        XCTAssertEqual(s.take("A: It's about bees.\nB: Which bees?\n"), [good[1]])
        XCTAssertEqual(s.take("A: It's about bees.\nB: Which bees?\n", final: true), [])
    }

    func testOtherLabels() {
        for (a, b) in [("**A:**", "**B:**"), ("**A**:", "**B**:"), ("Speaker 1:", "Speaker 2:"), ("Host A:", "Host B:"), ("[A]:", "[B]:"), ("[A]", "[B]"), ("- A:", "- B:"), ("A：", "B："),
                       ("1:", "2:"), ("Anna:", "Tom:"), ("**Dr. Brown:**", "**Mia:**"), ("A (smiling):", "B (curious):"), ("A -", "B -"), ("HOST:", "GUEST:")] {
            XCTAssertEqual(read("\(a) It's about bees.\n\(b) Which bees?\n\(a) Wild ones."), good, a)
        }
    }

    func testWhatStandsAroundIt() {
        XCTAssertEqual(read("Sure! Here is the conversation:\n\n# Bees\n---\nTitle: Bees\n```\nA: It's about bees.\n(Music fades)\nB: Which bees?\nA: [laughs] Wild ones. *chuckles*\n```"), good)
        XCTAssertEqual(read("<think>\nA: a draft of it\nB: more\n</think>\n\nA: It's about bees.\nB: Which bees?\nA: Wild ones."), good)
    }

    func testAllOnOneLine() {
        XCTAssertEqual(read("A: It's about bees. B: Which bees? A: Wild ones."), good)
        XCTAssertEqual(read("**A:** It's about bees. **B:** Which bees? **A:** Wild ones."), good)
    }

    func testTheLabelOnItsOwnLine() {
        XCTAssertEqual(read("A:\nIt's about bees.\n\nB:\nWhich bees?\n\nA:\nWild ones."), good)
    }

    func testMoreLinesInOneTurn() {
        XCTAssertEqual(read("A: It's about bees.\nThere are many: honey bees aren't in it.\nB: Which bees?").map(\.who), [0, 0, 1])
        XCTAssertEqual(read("A: Look at this.\nBerlin: 300 kinds.\nB: So many?").map(\.text), ["Look at this.", "Berlin: 300 kinds.", "So many?"], "that's no third person")
    }

    func testNoLabelsAtAll() {
        XCTAssertEqual(read("It's about bees.\nWhich bees?\nWild ones."), good)
        let six = read("One is here.\nTwo is here.\nThree is here.\nFour is here.\nFive is here.\nSix is here.")
        XCTAssertEqual(six.map(\.who), [0, 1, 0, 1, 0, 1])
    }

    func testEverythingUnderOneName() {
        let t = read("A: One is here.\nA: Two is here.\nA: Three is here.\nA: Four is here.\nA: Five is here.\nA: Six is here.")
        XCTAssertEqual(t.count, 6)
        XCTAssertEqual(Set(t.map(\.who)), [0, 1], "two voices, whatever it says")
    }

    func testAThirdPerson() {
        let t = read("Anna: It's about bees.\nTom: Which bees?\nMia: Wild ones.\nTom: Oh.\nMia: Yes.")
        XCTAssertEqual(t.map(\.who), [0, 1, 0, 1, 0])
    }

    func testLongTurnsAreCut() {
        let long = (1...20).map { "This is sentence number \($0) of a very long turn." }.joined(separator: " ")
        let t = read("A: \(long)\nB: Right.")
        XCTAssertGreaterThan(t.count, 3)
        XCTAssertTrue(t.allSatisfy { $0.text.count <= 330 })
        XCTAssertEqual(t.dropLast().map(\.text).joined(separator: " "), long)
        XCTAssertTrue(t.dropLast().allSatisfy { $0.who == 0 })
    }

    func testRoundInCircles() {
        let same = "A: The bees live in the ground.\nB: They live in the ground, really?\n"
        var s = TwoVoices.Script(turns: 12), out: [T] = [], text = ""
        for _ in 0..<40 { text += same; out += s.take(text) }
        XCTAssertEqual(out.count, 2, "once is enough")
        XCTAssertTrue(s.isStuck)
        s.next(turns: 12)
        XCTAssertFalse(s.isStuck)
        XCTAssertEqual(s.take("B: And the honey?\n"), [T(who: 1, text: "And the honey?")])
    }

    func testNeverEnding() {
        var s = TwoVoices.Script(turns: 6), out: [T] = [], text = ""
        for i in 0..<200 { text += "A: Yes \(i).\nB: No \(i).\n"; out += s.take(text) }
        XCTAssertEqual(out.count, 18)
        XCTAssertTrue(s.isStuck)
    }

    func testNamesStayTheSameInTheNextPart() {
        var s = TwoVoices.Script()
        XCTAssertEqual(s.take("Tom: It's about bees.\nAnna: Which bees?", final: true).map(\.who), [0, 1])
        s.next(turns: 6)
        XCTAssertEqual(s.take("Anna: And then?\nTom: They sleep.", final: true).map(\.who), [1, 0])
    }

    func testADraftThatWasThrownAway() {
        var s = TwoVoices.Script()
        XCTAssertEqual(s.take("A: It's about bees.\nB: Wh").count, 1)
        XCTAssertEqual(s.take("A: Bees, then.\n"), [T(who: 0, text: "Bees, then.")])
    }

    func testNothingToSay() {
        XCTAssertEqual(read(""), [])
        XCTAssertEqual(read("A:\nB:\n---\n***"), [])
    }

    func testMarkdownAndSourcesArentSaid() {
        XCTAssertEqual(read("A: It's **about** bees[1], see [this page](https://a.org/x). 🐝\nB: Ok").map(\.text), ["It's about bees, see this page.", "Ok."])
    }

    func testParts() {
        XCTAssertEqual(TwoVoices.parts(["A short text, but long enough to talk about for a moment."], size: 6000).parts.count, 1)
        XCTAssertEqual(TwoVoices.parts(["Hi"], size: 6000).parts, [])
        let para = String(repeating: "Bees are small. ", count: 60)   // 960
        let text = Array(repeating: para, count: 20).joined(separator: "\n\n")
        let p = TwoVoices.parts([text], size: 6000)
        XCTAssertEqual(p.covers, 1)
        XCTAssertEqual(p.parts.count, 4)
        XCTAssertTrue(p.parts.allSatisfy { $0.count < 7300 && $0.count > 1000 })
        let book = TwoVoices.parts(Array(repeating: para, count: 600), size: 6000)
        XCTAssertEqual(book.covers, 300_000 / 576_000, accuracy: 0.001)
        XCTAssertLessThanOrEqual(book.parts.reduce(0) { $0 + $1.count }, 302_000)
    }

    /// Chinese says more in as many characters: as much per part and per turn as an English text.
    func testChinese() {
        let para = String(repeating: "蜜蜂很小，但是它们很重要。", count: 40)   // 520
        let p = TwoVoices.parts([Array(repeating: para, count: 12).joined(separator: "\n\n")], size: 4000)
        XCTAssertEqual(p.covers, 1)
        XCTAssertTrue(p.parts.allSatisfy { $0.count <= 1300 }, "\(p.parts.map(\.count))")
        XCTAssertEqual(TwoVoices.turns(for: String(repeating: "蜂", count: 1000)), 10)
        XCTAssertLessThan(TwoVoices.parts(Array(repeating: para, count: 600), size: 4000).covers, 0.3)
        XCTAssertEqual(read("A：蜜蜂很小。\nB：它们吃什么？\nA：花蜜。"), [T(who: 0, text: "蜜蜂很小。"), T(who: 1, text: "它们吃什么？"), T(who: 0, text: "花蜜。")])
        let long = read("A: " + para + "\nB: 好。")
        XCTAssertTrue(long.allSatisfy { $0.text.count <= 400 }, "\(long.map(\.text.count))")
        XCTAssertEqual(long.last, T(who: 1, text: "好。"))
        XCTAssertEqual(long.dropLast().map(\.text).joined(), para)
    }

    /// Whatever a model writes, it ends, nothing is said by a third one, and nothing is lost of what comes line by line.
    func testNonsense() {
        let bits = ["A:", "B:", "\n", " ", "**", "Anna:", "[A]", "<think>", "</think>", "```", "#", "Well.", "Which bees?", "1.", "—", "：", "\r\n", "🐝", "蜂。", "http://a.b/c", "A: B: A:", "(laughs)", "\"", "12:30"]
        var seed: UInt64 = 7
        for _ in 0..<400 {
            var s = ""
            for _ in 0..<40 { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; s += bits[Int(seed >> 33) % bits.count] + (seed >> 60 < 6 ? " " : "") }
            let t = read(s, step: 3)
            XCTAssertTrue(t.allSatisfy { ($0.who == 0 || $0.who == 1) && $0.text.contains { $0.isLetter || $0.isNumber } }, s)
            XCTAssertLessThanOrEqual(t.count, 60)
        }
    }

    func testThePrompt() {
        let first = TwoVoices.prompt("Bees.", title: "Bees", number: 1, of: 2, said: [])
        XCTAssertTrue(first.contains("Part 1 of 2")); XCTAssertFalse(first.contains("End with"))
        let last = TwoVoices.prompt("Bees.", title: "Bees", number: 2, of: 2, said: Array(repeating: good[1], count: 9))
        XCTAssertEqual(last.components(separatedBy: "B: Which bees?").count, 5, "only the last few")
        XCTAssertTrue(last.contains("End with"))
        XCTAssertEqual(TwoVoices.turns(for: String(repeating: "x", count: 100)), 6)
        XCTAssertEqual(TwoVoices.turns(for: String(repeating: "x", count: 99_000)), 30)
    }

    func testTwoVoicesThatDiffer() {
        let phonon = ["en_us_Zoey", "en_us_Juniper", "en_us_Easton", "en_gb_Maeve", "en_gb_Alfie"], kokoro = ["af_heart", "am_michael", "bf_emma", "bm_george"]
        XCTAssertTrue(TwoVoices.pair(phonon, picked: "en_us_Juniper")! == ("en_us_Juniper", "en_us_Easton"))
        XCTAssertTrue(TwoVoices.pair(phonon, picked: "en_gb_Alfie")! == ("en_gb_Alfie", "en_gb_Maeve"))
        XCTAssertTrue(TwoVoices.pair(kokoro, picked: "bm_george")! == ("bm_george", "bf_emma"))
        XCTAssertTrue(TwoVoices.pair(kokoro, picked: "gone")! == ("af_heart", "am_michael"))
        XCTAssertNil(TwoVoices.pair(["af_heart"], picked: nil))
    }

    func testAReportsText() {
        var job = ResearchJob(question: "Why bees?")
        job.answer = "They feed us."
        XCTAssertEqual(TwoVoices.pages(Report(job), asked: job.question), ["Why bees?\n\nThey feed us."])
        XCTAssertEqual(TwoVoices.firstName("Elodie-Rose (British)"), "Elodie-Rose")
        XCTAssertEqual(TwoVoices.firstName("Samantha"), "Samantha")
    }

    func testTheSoundFile() {
        let h = GrowingSound.header(samples: 1000, rate: 24_000)
        XCTAssertEqual(h.count, 44)
        XCTAssertEqual(String(decoding: h.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(Array(h[40..<44]), [0xD0, 0x07, 0, 0])
        XCTAssertEqual(Array(h[4..<8]), [0xF4, 0x07, 0, 0])
        XCTAssertEqual(Array(h[24..<28]), [0xC0, 0x5D, 0, 0])
        XCTAssertEqual(Array(GrowingSound.bytes([0, 1, -1, 9, .nan])), [0, 0, 0xFF, 0x7F, 0x01, 0x80, 0xFF, 0x7F, 0, 0])
    }
}
