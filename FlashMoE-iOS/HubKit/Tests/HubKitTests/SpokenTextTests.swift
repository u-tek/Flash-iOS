import XCTest
@testable import HubKit

final class SpokenTextTests: XCTestCase {
    private func words(_ s: String, from: Double = 0, each: Double = 0.4, gap: Double = 0.05, pause: [Int: Double] = [:]) -> [HeardWord] {
        var t = from
        return s.split(separator: " ").enumerated().map { i, w in
            let h = HeardWord(String(w), t, t + each - gap)
            t += each + (pause[i] ?? 0)
            return h
        }
    }

    func testWordsSettleWhenTwoReadingsAgree() {
        var s = SpokenText()
        XCTAssertEqual(s.read(words("I scream"), length: 1), 0)
        XCTAssertEqual(s.settled, "")
        _ = s.read(words("I scream for"), length: 1.4)
        XCTAssertEqual(s.settled, "I scream")
        _ = s.read(words("Ice cream for everyone."), length: 2)
        XCTAssertEqual(s.settled, "")
        XCTAssertEqual(s.text, "Ice cream for everyone.")
    }

    func testCutsAtTheEndOfASentence() {
        var s = SpokenText()
        let w = words("One two three four five. Six seven eight nine ten eleven twelve", pause: [4: 0.6])
        XCTAssertEqual(s.read(w, length: 6), 0, "short sound stays whole")
        let long = w.map { HeardWord($0.text, $0.start * 2.4, $0.end * 2.4) }
        let at = s.read(long, length: 13)
        XCTAssertGreaterThan(at, long[4].end); XCTAssertLessThan(at, long[5].start)
        XCTAssertEqual(s.done, ["One", "two", "three", "four", "five."])
        XCTAssertEqual(s.words.first?.start ?? 0, long[5].start - at, accuracy: 0.001)
        XCTAssertEqual(s.text, "One two three four five. Six seven eight nine ten eleven twelve")
        // the next reading only has what's left, and the text doesn't change
        _ = s.read(words("Six seven eight nine ten eleven twelve thirteen.", from: 0.3), length: 4)
        XCTAssertEqual(s.text, "One two three four five. Six seven eight nine ten eleven twelve thirteen.")
    }

    func testCutInTheMiddleOfASentenceKeepsItsSmallLetter() {
        var s = SpokenText()
        let w = words("so I went all the way down to the shop and then I walked along the river for an hour", each: 1.1, pause: [9: 0.6])
        let at = s.read(w, length: 23)
        XCTAssertGreaterThan(at, 0)
        XCTAssertEqual(s.done.last, "shop")
        _ = s.read(words("And then I walked"), length: 3)
        XCTAssertTrue(s.text.hasSuffix("the shop and then I walked"), s.text)
    }

    func testNoCutWithoutAPauseOrNearTheEnd() {
        var s = SpokenText()
        XCTAssertEqual(s.read(words("a b c d e f g h i j k l m n o p q r s t", each: 0.7), length: 14), 0)
        var t = SpokenText()   // the only full stop is in the last second
        XCTAssertEqual(t.read(words("a b c d e f g h i j. K", each: 1.2, pause: [9: 0.3]), length: 13.2), 0)
    }

    func testForgetsTheVoiceItInterrupted() {
        var s = SpokenText()
        let w = words("The tide comes in stop what about Fundy")
        _ = s.read(w, length: 4)
        let gone = s.forget(first: 4)
        XCTAssertEqual(s.text, "stop what about Fundy")
        XCTAssertEqual(s.words[0].start, w[4].start - gone, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(gone, w[3].end)
        XCTAssertEqual(s.forget(first: 0), 0)
        XCTAssertGreaterThan(s.forget(first: 9), 0)
        XCTAssertTrue(s.isEmpty)
    }

    func testTidy() {
        let cases = [
            ("Um, so I think we should go.", "So I think we should go."),
            ("I, um, think it's fine.", "I think it's fine."),
            ("Get eggs, uh, milk and bread.", "Get eggs, milk and bread."),
            ("It was great, um.", "It was great."),
            ("I I want the the red one.", "I want the red one."),
            ("Uh-huh, that that is fine.", "Uh-huh, that that is fine."),
            ("The summary is an umbrella.", "The summary is an umbrella."),
            ("Dear Sam, new line, thanks for the book. New paragraph. see you soon.", "Dear Sam\nThanks for the book.\n\nSee you soon."),
            ("We started a new line of work.", "We started a new line of work."),
            ("Um.", ""), ("", ""),
        ]
        for (said, want) in cases { XCTAssertEqual(Dictated.tidy(said, english: true), want, said) }
        XCTAssertEqual(Dictated.tidy("Wir gehen um den See.", english: false), "Wir gehen um den See.")
    }

    func testFitsIntoWhatsTyped() {
        XCTAssertEqual(Dictated.fit("What's the time?", before: "", after: ""), "What's the time?")
        XCTAssertEqual(Dictated.fit("And the river.", before: "Tell me about the sea", after: ""), " and the river.")
        XCTAssertEqual(Dictated.fit("And the river.", before: "Tell me about the sea. ", after: ""), "And the river.")
        XCTAssertEqual(Dictated.fit("London.", before: "We went to", after: ""), " London.")
        XCTAssertEqual(Dictated.fit("I think so.", before: "Well,", after: ""), " I think so.")
        XCTAssertEqual(Dictated.fit("Really big.", before: "Draw a ", after: " cat"), "really big")
        XCTAssertEqual(Dictated.fit("Blue.", before: "a ", after: "cat"), "Blue ")
        XCTAssertEqual(Dictated.fit("Next.", before: "One\n", after: ""), "Next.")
        XCTAssertEqual(Dictated.fit("  ", before: "a", after: "b"), "")
    }

    func testNames() {
        let t = """
        Set up Tailscale on the PC. Then install SideStore with iLoader, and open Hugging Face.
        Tailscale runs in the background. The model is Qwen from Alibaba.
        ```
        let NotThis = 1
        ```
        See https://Example.com/Page and `CodeName` too. I think Monday works, NASA says.
        """
        let n = Dictated.names(in: t)
        for w in ["Tailscale", "SideStore", "iLoader", "Hugging Face", "Qwen", "Alibaba"] { XCTAssertTrue(n.contains(w), "\(w) in \(n)") }
        for w in ["Set", "Then", "The", "NotThis", "CodeName", "Example", "I", "NASA", "PC"] { XCTAssertFalse(n.contains(w), "\(w) in \(n)") }
        XCTAssertEqual(Dictated.names(in: String(repeating: "Ask Ana and Ben now. ", count: 3), limit: 1).count, 1)
    }

    func testSentences() {
        let w = words("Hello there. This one is a fair bit longer than that. Bye", each: 0.5, pause: [1: 1])
        let s = Dictated.sentences(w)
        XCTAssertEqual(s.map(\.text), ["Hello there.", "This one is a fair bit longer than that.", "Bye"])
        XCTAssertEqual(s[1].start, w[2].start)
        XCTAssertGreaterThan(Dictated.sentences(words(String(repeating: "word ", count: 200))).count, 2)
    }

    func testSameWords() {
        XCTAssertTrue(Dictated.sameWords("hello there", "Hello, there."))
        XCTAssertFalse(Dictated.sameWords("hello there", "Hello, there you."))
    }

    func testNamesKeepTheirCapitals() {
        let n = ["ComfyUI", "Will", "Apple iPhone"]
        XCTAssertEqual(Dictated.spelled("Comfyui.", like: n), "ComfyUI.")
        XCTAssertEqual(Dictated.spelled("\"iphone's", like: n), "\"iPhone's")
        XCTAssertEqual(Dictated.spelled("will", like: n), "will")
        XCTAssertEqual(Dictated.spelled("comfyuis", like: n), "comfyuis")
    }

    func testNewerWordsStartAtAWord() {
        let s = "near the station, somewhere"
        XCTAssertEqual(Dictated.wholeWords(s, 22), 18)   // "somew|here"
        XCTAssertEqual(Dictated.wholeWords(s, 17), 17)
        XCTAssertEqual(Dictated.wholeWords(s, 18), 18)
        XCTAssertEqual(Dictated.wholeWords(s, 99), s.count)
        XCTAssertEqual(Dictated.wholeWords(s, 2), 0)
        XCTAssertEqual(Dictated.wholeWords("", 0), 0)
    }
}
