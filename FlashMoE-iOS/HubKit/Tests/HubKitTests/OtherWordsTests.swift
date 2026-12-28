import XCTest
@testable import HubKit

final class OtherWordsTests: XCTestCase {
    typealias R = TokenScore.Rival
    func t(_ s: String, _ p: Double = 0.99, _ rivals: [(String, Double)] = []) -> TokenScore {
        TokenScore(s, p, rivals: rivals.map { R($0.0, $0.1) })
    }
    /// One token for each word with its space.
    func plain(_ s: String) -> [TokenScore] {
        var out: [TokenScore] = [], cur = ""
        for c in s { if c == " ", !cur.isEmpty { out.append(t(cur)); cur = "" }; cur.append(c) }
        return out + [t(cur)]
    }
    func names(_ w: OtherWords?) -> [String] { w?.options.map(\.name) ?? [] }

    func testWhatElseWasLikely() {
        let reply = "It opened in 1956 as a small museum."
        let toks = [t("It"), t(" opened", 0.6, [(" began", 0.3), (" was", 0.06), (" Op", 0.02), (" opened", 0.01)]), t(" in"), t(" "),
                    t("1"), t("9"), t("5", 0.5, [("4", 0.4), ("6", 0.05)]), t("6"), t(" as"), t(" a"),
                    t(" small", 0.45, [(" big", 0.3), (" public", 0.1), (",", 0.05), ("\n", 0.05), ("er", 0.04)]), t(" museum"), t(".")]
        let w = ReplyWords(reply, tokens: toks)
        XCTAssertEqual(w.words.indices.map { w.text(of: $0) }, ["It", "opened", "in", "1956", "as", "a", "small", "museum"])
        XCTAssertEqual(w.words.indices.filter { w.words[$0].isOpen }, [1, 3, 6])

        let opened = w.others(at: 1)!
        XCTAssertEqual(names(opened), ["opened", "began…", "was…", "Op…"])
        XCTAssertEqual(opened.before, "It")
        XCTAssertEqual(opened.lead, "It")
        XCTAssertEqual(opened.rest, 0.02, accuracy: 0.001)
        XCTAssertTrue(opened.options[0].isCurrent)

        // the digits are written one by one: it was open from the third on
        let year = w.others(at: 3)!
        XCTAssertEqual(names(year), ["1956", "194…", "196…"])
        XCTAssertEqual(year.before, "It opened in 19")
        XCTAssertEqual(year.lead, "It opened in 19")
        XCTAssertEqual(year.options.map(\.piece), ["5", "4", "6"])

        // a comma, a new line and an ending of the word before it aren't other words
        XCTAssertEqual(names(w.others(at: 6)), ["small", "big…", "public…"])
        XCTAssertEqual(w.others(at: 6)!.lead, "1956 as a")
        XCTAssertEqual(names(w.others(at: 0)), ["It"])
        XCTAssertTrue(w.others(at: 0)!.isFirst)
        XCTAssertNil(w.others(at: 99))
    }

    func testAWordThatCouldHaveEnded() {
        let w = ReplyWords("About 150 people", tokens: [t("About"), t(" "), t("1"), t("5"), t("0", 0.4, [(" people", 0.4), (",", 0.1)]), t(" people")])
        let o = w.others(at: 1)!
        XCTAssertEqual(names(o), ["150", "15"])
        XCTAssertEqual(o.options[1].piece, " people")
        XCTAssertEqual(o.options[1].share, 0.5, accuracy: 0.001)
        XCTAssertTrue(o.options[1].isWhole)
    }

    func testSpacesAreThereOnce() {
        // "**" was a token of its own, and so was the new line
        let w = ReplyWords("**Paris** is\nbig", tokens: [t("**"), t("Paris", 0.5, [(" Lyon", 0.4)]), t("**"), t(" is"), t("\n"), t("big", 0.5, [(" old", 0.3)])])
        XCTAssertEqual(w.others(at: 0)?.options.last?.piece, "Lyon")
        XCTAssertEqual(w.others(at: 0)?.before, "**")
        XCTAssertEqual(w.others(at: 0)?.lead, "")
        XCTAssertEqual(w.others(at: 2)?.options.last?.piece, "old")
        XCTAssertEqual(w.others(at: 2)?.lead, "")
    }

    func testFinishingAWord() {
        let w = ReplyWords("We saw Kyoto.", tokens: [t("We"), t(" saw"), t(" Kyoto", 0.5, [(" Ky", 0.2), (" K", 0.15), (" Osaka", 0.1)]), t(".")])
        var o = w.others(at: 2)!
        XCTAssertEqual(names(o), ["Kyoto", "Ky…", "K…", "Osaka…"])
        XCTAssertEqual(o.begun.map(\.id), [1, 2, 3])
        o.finish(1, " Kyiv")
        o.finish(2, " Kyoto")        // came to the same: it's among everything else
        o.finish(3, " Osaka")
        XCTAssertEqual(names(o), ["Kyoto", "Kyiv", "Osaka"])
        XCTAssertEqual(o.options[1].piece, " Kyiv")
        XCTAssertEqual(o.options[1].share, 0.2)
        XCTAssertEqual(o.rest, 0.2, accuracy: 0.001)
        XCTAssertEqual(o.begun, [])
        // a word that may only turn out the same isn't marked for it
        XCTAssertFalse(w.words[2].isOpen)
    }

    func testWhereAWordEnds() {
        XCTAssertEqual(WordEnd.whole(" Ky", then: "iv is"), " Kyiv")
        XCTAssertEqual(WordEnd.whole(" big", then: " and"), " big")
        XCTAssertNil(WordEnd.whole(" Ky", then: "iv"))
        XCTAssertEqual(WordEnd.whole(" Ky", then: "iv", over: true), " Kyiv")
        XCTAssertNil(WordEnd.whole(" don", then: "'"))
        XCTAssertEqual(WordEnd.whole(" don", then: "'t "), " don't")
        XCTAssertEqual(WordEnd.whole(" cats", then: "' "), " cats")
        XCTAssertNil(WordEnd.whole("3", then: "."))
        XCTAssertEqual(WordEnd.whole("3", then: ".5 m"), "3.5")
        XCTAssertEqual(WordEnd.whole("4", then: "8."  , over: true), "48")
        XCTAssertNil(WordEnd.whole("(", then: " "))
    }

    func testMarksAreGone() {
        let reply = "# The *old* town\n\n1. **Go** to [Gion](https://gion.jp/go) now [2]\n2. Then the un**believ**able `go` hill\n\nThe end &amp; go."
        let w = ReplyWords(reply, tokens: [t(reply)])
        var f = ReplyWords.Finder(w)
        func found(_ s: String) -> [String] {
            let c = Array(s)
            return f.next(s).map { p in
                XCTAssertEqual(String(c[p.range]), w.text(of: p.word))
                return "\(String(c[p.range]))@\(p.word)"
            }
        }
        let all = w.words.indices.map { w.text(of: $0) }
        XCTAssertEqual(all, ["The", "old", "town", "1", "Go", "to", "Gion", "now", "2", "Then", "the", "un", "believ", "able", "hill", "The", "end", "amp", "go"])
        XCTAssertEqual(found("The old town"), ["The@0", "old@1", "town@2"])
        XCTAssertEqual(found("Go to Gion now [2]"), ["Go@4", "to@5", "Gion@6", "now@7"])
        XCTAssertEqual(found("Then the unbelievable go hill"), ["Then@9", "the@10", "hill@14"])
        XCTAssertEqual(found("The end & go."), ["The@15", "end@16", "go@18"])
        XCTAssertEqual(found("Something else entirely"), [])
    }

    func testTheSameWordTwice() {
        let reply = "The cat saw the cat.\n\nThe cat sat."
        let toks = [t("The"), t(" cat"), t(" saw"), t(" the"), t(" cat", 0.5, [(" dog", 0.4)]), t("."), t("\n\n"), t("The"), t(" cat", 0.6, [(" bird", 0.3)]), t(" sat"), t(".")]
        let w = ReplyWords(reply, tokens: toks)
        var f = ReplyWords.Finder(w)
        let first = f.next("The cat saw the cat."), second = f.next("The cat sat.")
        XCTAssertEqual(first.map(\.word), [0, 1, 2, 3, 4])
        XCTAssertEqual(first.last?.range, 16..<19)
        XCTAssertEqual(second.map(\.word), [5, 6, 7])
        XCTAssertEqual(names(w.others(at: 1)), ["cat"])
        XCTAssertEqual(names(w.others(at: 4)), ["cat", "dog…"])
        XCTAssertEqual(names(w.others(at: 6)), ["cat", "bird…"])
        XCTAssertEqual(w.others(at: 6)?.before, "The cat saw the cat.\n\nThe")
        XCTAssertEqual(w.word(of: Doubt(text: "cat", occurrence: 2, confidence: 0, nearly: [], sentence: "")), 6)
        XCTAssertNil(w.word(of: Doubt(text: "cow", occurrence: 0, confidence: 0, nearly: [], sentence: "")))
    }

    func testCodeIsLeftAlone() {
        let reply = "Run this now:\n\n```swift\nlet now = 5\nprint(now)\n```\n\nThen look at `now` now."
        let w = ReplyWords(reply, tokens: [t(reply)])
        XCTAssertEqual(w.words.indices.map { w.text(of: $0) }, ["Run", "this", "now", "Then", "look", "at", "now"])
        var f = ReplyWords.Finder(w)
        XCTAssertEqual(f.next("Run this now:").map(\.word), [0, 1, 2])
        let end = f.next("Then look at now now.")
        XCTAssertEqual(end.map(\.word), [3, 4, 5, 6])
        XCTAssertEqual(end.last?.range, 17..<20)
        // one that never closes
        XCTAssertEqual(ReplyWords("See\n```\nfoo bar", tokens: [t("See")]).words.count, 1)
    }

    func testEmojiOverSeveralTokens() {
        let x = "\u{FFFD}"
        // llama.cpp gives the bytes one by one, the app's own engine nothing until it's whole
        for toks in [[t("Hi"), t(" " + x), t(x), t(x), t(" fox", 0.5, [(" dog", 0.4)]), t("!"), t("東"), t("京", 0.6, [("都", 0.3)])],
                     [t("Hi"), t(" "), t(""), t(""), t("🦊"), t(" fox", 0.5, [(" dog", 0.4)]), t("!"), t("東"), t("京", 0.6, [("都", 0.3)])]] {
            let w = ReplyWords("Hi 🦊 fox!東京", tokens: toks)
            XCTAssertEqual(w.words.indices.map { w.text(of: $0) }, ["Hi", "fox", "東", "京"])
            XCTAssertEqual(names(w.others(at: 1)), ["fox", "dog…"])
            XCTAssertEqual(w.others(at: 1)?.before, "Hi 🦊")
            XCTAssertEqual(names(w.others(at: 3)), ["京", "都"])
        }
        // a sign that took two tokens has no others, and what follows does
        let w = ReplyWords("我𠮷好", tokens: [t("我"), t(x), t(x, 0.5, [(x, 0.4)]), t("好", 0.5, [("大", 0.4)])])
        XCTAssertEqual(names(w.others(at: 1)), ["𠮷"])
        XCTAssertEqual(names(w.others(at: 2)), ["好", "大"])
    }

    func testLanguagesWithoutSpaces() {
        let reply = "**東京**は大きい都市です。iPhone是的"
        let toks = [t("**"), t("東京", 0.5, [("大阪", 0.3), ("京", 0.1)]), t("**"), t("は"), t("大", 0.5, [("小", 0.4)]), t("きい"), t("都市"), t("です"), t("。"), t("iPhone"), t("是"), t("的")]
        let w = ReplyWords(reply, tokens: toks)
        XCTAssertEqual(w.words.indices.map { w.text(of: $0) }, ["東京", "は", "大", "きい", "都市", "です", "iPhone", "是", "的"])
        let o = w.others(at: 0)!
        XCTAssertEqual(names(o), ["東京", "大阪", "京"])
        XCTAssertEqual(o.begun, [])
        var f = ReplyWords.Finder(w)
        let p = f.next("東京は大きい都市です。iPhone是的")
        XCTAssertEqual(p.map(\.word), Array(0..<9))
        XCTAssertEqual(p[2].range, 3..<4)
        XCTAssertTrue(p[2].isOpen)
    }

    func testUnknownTokensCantBeTapped() {
        let toks = [ReplyWords.unknown("The start of it"), t(" went", 0.5, [(" was", 0.4)]), t(" well")]
        let w = ReplyWords("The start of it went well", tokens: toks)
        XCTAssertEqual(w.words.indices.map { w.text(of: $0) }, ["went", "well"])
        XCTAssertEqual(ReplyWords("Nothing is known", tokens: []).words, [])
        XCTAssertEqual(DoubtFinder.find(in: "In 1956 it went", tokens: [ReplyWords.unknown("In 1956 it"), t(" went")]), [])
    }

    func testWhatIsLeftOfACutReply() {
        let x = "\u{FFFD}"
        let toks = [t("It"), t(" is"), t(" round"), t(" round"), t(" round"), t("<|im_end|>")]
        let left = ReplyWords.kept(toks, of: "It is round")
        XCTAssertEqual(left.map(\.text), ["It", " is", " round"])
        XCTAssertEqual(ReplyWords("It is round. New", tokens: left + [t("."), t(" New", 0.5, [(" Old", 0.4)])]).words.count, 4)
        // cut right behind an emoji: its pieces stay
        let emoji = ReplyWords.kept([t("Hi"), t(" " + x), t(x), t(x), t(" fox")], of: "Hi 🦊")
        XCTAssertEqual(emoji.count, 4)
        XCTAssertEqual(names(ReplyWords("Hi 🦊 dog", tokens: emoji + [t(" dog", 0.5, [(" fox", 0.4)])]).others(at: 1)), ["dog", "fox…"])
        // of another reply
        XCTAssertEqual(ReplyWords.kept([t("Never")], of: "It is"), [ReplyWords.unknown("It is")])
        XCTAssertEqual(ReplyWords.kept(toks, of: ""), [])
    }

    func testLinesUnderAFewWordsOnly() {
        let reply = (0..<70).map { "word\($0)" }.joined(separator: " ")
        let toks = plain(reply).enumerated().map { t($0.element.text, 0.5, [(" other", 0.3 + Double($0.offset) * 0.001)]) }
        XCTAssertEqual(ReplyWords(reply, tokens: toks).words.filter(\.isOpen).count, 10)
    }

    func testScoresAfterGoingAnotherWay() {
        let old = [t("It"), t(" opened", 0.6, [(" began", 0.3), (" was", 0.06)]), t(" in")]
        let new = ReplyWords.joined(old, fork: 1, put: " began", share: 0.3, then: [t(" with"), t(" us")])
        XCTAssertEqual(new.map(\.text), ["It", " began", " with", " us"])
        XCTAssertEqual(new[1].rivals.map(\.text), [" opened", " was"])
        // and back again
        XCTAssertEqual(names(ReplyWords("It began with us", tokens: new).others(at: 1)), ["began", "opened…", "was…"])
    }

    func testTheTokensHaveToBeOfThisReply() {
        let toks = [t("It"), t(" opened"), t(" in"), t(" 1956"), t("<|im_end|>")]
        XCTAssertTrue(ReplyWords.fits("It opened in 1956", toks))
        XCTAssertFalse(ReplyWords.fits("I'll look that up on the web first.", toks))
        XCTAssertFalse(ReplyWords.fits("", toks))
        XCTAssertFalse(ReplyWords.fits("It", []))
    }

    func testShelf() throws {
        var s = WordShelf()
        let toks = [t("It"), t(" opened", 0.6, [(" began", 0.3), (" x", 0.004)]), ReplyWords.unknown("?")], p = UUID()
        let ids = (0..<34).map { _ in UUID() }
        for id in ids { s.keep(.init(id: id, provider: p, model: "m", tokens: toks)) }
        XCTAssertEqual(s.replies.count, 30)
        XCTAssertNil(s[ids[3]])
        s.keep(.init(id: ids[9], provider: p, model: "n", tokens: toks))
        XCTAssertEqual(s.replies.count, 30)
        XCTAssertEqual(s.replies.last?.model, "n")
        let back = try JSONDecoder().decode(WordShelf.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
        XCTAssertEqual(back[ids[9]]?.tokens, [t("It"), t(" opened", 0.6, [(" began", 0.3)]), ReplyWords.unknown("?")])
        XCTAssertEqual(s.only([ids[9], ids[0]]).replies.map(\.id), [ids[9]])
        XCTAssertEqual(WordShelf.Reply(id: p, provider: p, model: "m", tokens: Array(repeating: t("a"), count: 5000)).tokens.count, 4000)
    }

    func testWays() throws {
        var m = Message(role: .assistant, parts: [.reasoning("hm", signature: nil), .text("It opened in 1956.")], modelLabel: "Q", usage: Usage(inputTokens: 1, outputTokens: 2))
        m.memories = [UUID()]
        let id = m.id
        XCTAssertEqual(m.version, id)
        m.turn(back: true)
        XCTAssertNil(m.ways)

        var b = m.another(from: "It")
        XCTAssertEqual(b.id, id)
        XCTAssertNotEqual(b.version, id)
        XCTAssertEqual(b.text, "It")
        XCTAssertEqual(b.reasoning, "hm")
        XCTAssertNil(b.usage)
        XCTAssertNil(b.memories)
        XCTAssertEqual([b.ways?.place, b.ways?.count], [2, 2])
        b.appendText(" began in 1948.")
        let second = b.version
        b.turn(back: true)
        XCTAssertEqual(b.text, "It opened in 1956.")
        XCTAssertEqual(b.version, id)
        XCTAssertEqual(b.id, id)
        XCTAssertEqual(b.usage?.outputTokens, 2)
        XCTAssertEqual(b.memories, m.memories)
        XCTAssertEqual([b.ways?.place, b.ways?.count], [1, 2])
        // from the first of two: the third comes last
        var c = b.another(from: "It op")
        XCTAssertEqual(c.ways?.earlier.map(\.text), ["It opened in 1956.", "It began in 1948."])
        XCTAssertEqual(c.ways?.earlier.map(\.id), [id, second])
        c.turn(back: true)
        XCTAssertEqual(c.version, second)
        XCTAssertEqual([c.ways?.place, c.ways?.count], [2, 3])
        c.turn(back: false)
        XCTAssertEqual(c.text, "It op")
        XCTAssertTrue(c.ways!.earlier.allSatisfy { $0.ways == nil })
        XCTAssertEqual(c.version(from: "It began"), second)
        XCTAssertEqual(c.versions, [id, second, c.version])
        XCTAssertEqual(m.versions, [id])
        XCTAssertNil(c.version(from: "It went"))
        // "be…" may become "began"; the word "be" is another one
        XCTAssertEqual(c.version(from: "It be"), second)
        XCTAssertNil(c.version(from: "It be", isWhole: true))
        XCTAssertEqual(c.version(from: "It began", isWhole: true), second)
        XCTAssertNil(c.version(from: "It began in 19", isWhole: true))
        XCTAssertEqual(c.version(from: "It began in 1948", isWhole: true), second)
        XCTAssertEqual(c.version(from: "It began in 1948.", isWhole: true), second)
        c.turn(to: id)
        XCTAssertEqual(c.text, "It opened in 1956.")
        XCTAssertEqual(c.ways?.place, 1)
        c.turn(to: UUID())
        XCTAssertEqual(c.ways?.place, 1)
        c.turn(to: second)
        XCTAssertEqual([c.ways?.place, c.ways?.count], [2, 3])

        let back = try JSONDecoder().decode(Message.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back.ways, c.ways)
        // a chat from before
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(m)) as! [String: Any]
        old["ways"] = nil
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: JSONSerialization.data(withJSONObject: old)), m)
    }
}
