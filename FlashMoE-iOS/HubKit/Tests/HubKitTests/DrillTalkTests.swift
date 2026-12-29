import XCTest
@testable import HubKit

final class DrillTalkTests: XCTestCase {
    private let now = DrillTests.now
    private let s = DrillTests.study()

    // MARK: "I can't talk right now"

    func testItIsUnderstood() {
        let talk: Set<LanguageNeed> = [.microphone], hand: Set<LanguageNeed> = [.finger]
        for t in ["I can't talk right now", "can't talk now", "I cannot speak out loud", "I can’t talk", "cant talk", "no talking please", "I'm on the train", "im on the bus", "on a crowded train right now", "I have to be quiet", "I'm at work", "lost my voice", "only typing today",
                  "I'm not able to speak at the moment", "Sorry, I can't say anything here", "text only please", "let's type", "I don't want to speak out loud"] { XCTAssertTrue(LanguageWish.read(t)?.cannot.isSuperset(of: talk) ?? false, t); XCTAssertEqual(LanguageWish.read(t)?.only ?? [], [], t) }
        for t in ["no writing", "one hand", "I only have one hand free", "I can't write right now", "my hands are full", "no writing today please"] { XCTAssertEqual(LanguageWish.read(t)?.cannot, hand, t); XCTAssertEqual(LanguageWish.read(t)?.only ?? [], [], t) }
        for t in ["I can't listen now", "no sound please", "I forgot my headphones", "sound is off"] { XCTAssertEqual(LanguageWish.read(t)?.cannot, [.voice], t) }
        for t in ["I'm in the library", "in a meeting", "I'm stuck in a meeting", "the baby is asleep"] { XCTAssertEqual(LanguageWish.read(t)?.cannot, [.voice, .microphone], t) }
        for t in ["i cannot talk atm", "my voice is gone", "nothing out loud", "not aloud", "I don't feel like talking", "there are people around", "people are listening", "don't make me talk", "please don't ask me to speak", "stop asking me to speak",
                  "I can't do speaking exercises right now", "let's not talk", "not speaking today", "I can't use my mic"] { XCTAssertEqual(LanguageWish.read(t)?.cannot, talk, t); XCTAssertEqual(LanguageWish.read(t)?.only ?? [], [], t) }
        for t in ["be quiet", "Quiet, please", "shh"] { XCTAssertEqual(LanguageWish.read(t)?.cannot, [.voice, .microphone], t) }
        for t in ["I can't use my finger", "holding the baby"] { XCTAssertEqual(LanguageWish.read(t)?.cannot, hand, t) }
        XCTAssertEqual(LanguageWish.read("can't talk, something to read")?.cannot, talk); XCTAssertEqual(LanguageWish.read("can't talk, something to read")?.only, ["read"])
        for t in ["I'm on the train to China next week", "I'm in the office tomorrow", "on the train to Beijing, what do I say?", "I'm in class 3", "she can't talk", "let's not talk about politics", "people are listening to music"] { XCTAssertEqual(LanguageWish.read(t)?.cannot ?? [], [], t) }
        XCTAssertEqual(LanguageWish.read("I can talk again")?.can, [.microphone, .voice]); XCTAssertEqual(LanguageWish.read("I can talk now")?.cannot, [])
        // with something else in the same breath
        let w = LanguageWish.read("I'm on the train, I have ten minutes, only reading")
        XCTAssertEqual(w?.cannot, talk); XCTAssertEqual(w?.minutes, 10); XCTAssertEqual(w?.only, ["read"])
        // something else
        for t in ["I can't speak Chinese", "I can't say this word", "how do I say I'm on the train", "What does no talking mean?", "I can't hear the difference", "let's talk", "I want to write", "a scene in a restaurant", "a story on the train", "let's practise ordering in a cafe", "a story about a family where everyone is asleep"] { XCTAssertEqual(LanguageWish.read(t)?.cannot ?? [], [], t) }
        XCTAssertEqual(LanguageWish.read("let's talk")?.only, ["talk"])
    }

    func testItIsTakenUpInAFewWords() throws {
        XCTAssertEqual(LanguageWish.read("I can't talk right now")?.taken, "No talking, then."); XCTAssertEqual(LanguageWish.read("I'm in the library")?.taken, "Quietly, then.")
        XCTAssertEqual(LanguageWish.read("no sound please")?.taken, "No sound, then."); XCTAssertEqual(LanguageWish.read("I can talk again")?.taken, "Good.")
        XCTAssertEqual(LanguageWish.read("something to read")?.taken, "")
        XCTAssertEqual(LanguageWish.read("I can't talk right now")?.isOnlyQuiet, true); XCTAssertEqual(LanguageWish.read("can't talk, something to read")?.isOnlyQuiet, false); XCTAssertEqual(LanguageWish.read("something to read")?.isOnlyQuiet, false)
        var s = s, v = LanguageVisit(s, hasModel: false, at: now)
        XCTAssertTrue(v.say("I can't talk right now", &s, at: now).plain.hasPrefix("No talking, then.\n"))
        XCTAssertFalse(v.say("something else", &s, at: now).plain.contains("No talking"))
    }

    func testItHoldsUntilTheVisitEnds() throws {
        var s = s, v = LanguageVisit(s, hasModel: true, at: now)
        _ = v.say("I'm on the train", &s, at: now)
        XCTAssertEqual(v.cannot, [.microphone])
        for i in 1..<8 {
            let at = now.addingTimeInterval(Double(i) * 200), m = v.say(i % 2 == 0 ? "something else" : "ten more minutes", &s, at: at)
            if let a = m.step.flatMap({ s.activity($0.activity) }) { XCTAssertTrue(a.missing(s.there.subtracting([.microphone])).isEmpty, a.id) }
            XCTAssertTrue(m.request?.turns.last?.text.contains("don't ask them to say anything aloud") ?? false)
        }
        // the model can't talk them into it, nor take it back
        let h = v.hear("[[exercise: say 茶]]", &s, at: now)
        XCTAssertNotEqual(h.step?.activity, "say"); XCTAssertNotNil(h.request)
        // but they can
        _ = v.say("let's do say", &s, at: now)
        XCTAssertEqual(v.plan?.step?.activity, "say"); XCTAssertEqual(v.cannot, [])
        _ = v.say("no talking", &s, at: now); _ = v.say("I can talk again", &s, at: now); XCTAssertEqual(v.cannot, [])
        XCTAssertEqual(LanguageVisit(s, hasModel: true, at: now).cannot, [], "the next visit is as always")
        // what was asked for before takes the voice: something else, not nothing
        let p = LanguagePlanner.next(s, wish: LanguageWish(only: ["say"]).and(LanguageWish(cannot: [.microphone])), at: now)
        XCTAssertNotNil(p.step); XCTAssertNotEqual(p.step?.activity, "say")
    }

    func testTheModelCanPassItOn() throws {
        XCTAssertEqual(LanguageAction.read(ToolCall(id: "1", name: "next", argumentsJSON: #"{"cannot":["talk"]}"#)), .next(LanguageWish(cannot: [.microphone])))
        let w = LanguageWish(cannot: [.finger]); XCTAssertEqual(try JSONDecoder().decode(LanguageWish.self, from: JSONEncoder().encode(w)), w)
        XCTAssertEqual(try JSONDecoder().decode(LanguageWish.self, from: Data(#"{"minutes":5}"#.utf8)), LanguageWish(minutes: 5))
    }

    // MARK: the talk with their voice

    func testWhoseLineItIs() {
        let t = DrillTalk([
            .init(isLearner: false, "Good that you're here! 你喜欢茶吗？"),
            .init(isLearner: true, "我喜欢茶。", takes: [.init("a", heard: "", seconds: 2), .init("b", heard: "我喜欢茶", seconds: 2)]),
            .init(isLearner: true, "what does that mean?", takes: [.init("c", heard: "what does that mean", seconds: 2)]),
            .init(isLearner: false, "It means tea."),
            .init(isLearner: true, "我买二本书。", better: "我买两本书。", takes: [.init("d", heard: "我买二本书", seconds: 2), .init("e", heard: "我买两本书", seconds: 2), .init("f", heard: "我买", seconds: 0.2)]),
            .init(isLearner: true, "他很高。", better: "他不高。", takes: [.init("g", heard: "他很高", seconds: 2)]),
            .init(isLearner: true, "我去学校。"),
        ])
        let r = t.script(s)
        XCTAssertEqual(r.lines.map(\.text), ["你喜欢茶吗？", "我喜欢茶。", "我买两本书。", "他很高。", "我去学校。"]); XCTAssertEqual(r.lines.map(\.take), [nil, "b", "e", "g", nil]); XCTAssertEqual(r.lines.map(\.toSay), [nil, nil, nil, "他不高。", "我去学校。"])
        XCTAssertEqual(r.left, [2, 3]); XCTAssertEqual(r.spare, ["a", "c", "d", "f"]); XCTAssertTrue(r.isWorthIt); XCTAssertFalse(DrillTalk().script(s).isWorthIt)
        XCTAssertTrue(DrillTalk.isSame("他很高", "他很高！", s)); XCTAssertFalse(DrillTalk.isSame("我很高", "他很高", s))
    }

    // MARK: the audio lesson

    private let story = "我有一只猫。猫很漂亮。昨天我买了一本书。猫也喜欢书。"

    func testAMeaningIsWrittenForTheEar() {
        for (a, b) in [("to know (a fact)", "to know, a fact"), ("hello? (on the phone)", "hello? on the phone"), ("even (with 都 or 也)", "even"), ("a sleep, as in 睡觉", "a sleep"), ("water", "water"), ("(of water) clear", "of water clear"), ("open (", "open (")] { XCTAssertEqual(DrillLesson.forTheEar(a), b) }
    }

    func testALessonNeedsNoModel() throws {
        let items = ["茶", "学校", "朋友", "天气"].map { LanguageItem.word($0) }, l = try XCTUnwrap(DrillLesson(items, story: story, s, at: now))
        XCTAssertGreaterThan(l.seconds, 80); XCTAssertLessThanOrEqual(l.seconds, DrillLesson.longest)
        for x in l.lines { for p in x.pieces { XCTAssertEqual(p.language, p.text.contains { s.pack.way.has($0) } ? "zh-Hans" : "en", p.text) } }
        XCTAssertTrue(l.lines.filter { $0.who == 1 }.allSatisfy { $0.pieces.allSatisfy { $0.language == "zh-Hans" } })
        XCTAssertTrue(l.lines.contains { $0.text == "weather." }); XCTAssertEqual(l.lines.last?.text, l.lines.contains { $0.text == "And once more." } ? "茶" : "天气"); XCTAssertNil(DrillLesson([], s)); XCTAssertNil(DrillLesson([], story: "Only English here.", s))
        XCTAssertEqual(try JSONDecoder().decode(DrillLesson.self, from: JSONEncoder().encode(l)), l)
        let many = try XCTUnwrap(DrillLesson(DrillTests.words.all.map(\.item), story: String(repeating: story, count: 4), s, at: now)); XCTAssertLessThanOrEqual(many.seconds, DrillLesson.longest)
    }

    func testWhatTheModelSaysIsChecked() throws {
        var l = try XCTUnwrap(DrillLesson([.word("茶")], story: story, s, at: now))
        let r = try XCTUnwrap(l.request(s)); XCTAssertTrue(r.turns[0].text.contains(story))
        let raw = """
        A: So who lives there? What is it called in the story, a «猫»?
        B: 我有一只猫。
        A: Right, a cat, and «猫» means cat. What is it like?
        B: 猫很漂亮。
        A: And «书» means table.
        A: What happened yesterday?
        B: 昨天我去了超市。
        A: And what does he drink?
        B: 他喝茶，不喝水。
        A: The book, then: who likes it?
        B: 猫也喜欢书。
        """
        XCTAssertTrue(l.talk(raw, s, at: now))
        let all = l.lines.map(\.text).joined(separator: "\n")
        XCTAssertTrue(all.contains("means cat")); XCTAssertFalse(all.contains("means table"), "the dictionary says otherwise"); XCTAssertFalse(all.contains("超市"), "not in the story"); XCTAssertFalse(all.contains("不喝水"), "they know the word, but it's another story"); XCTAssertFalse(all.contains("what does he drink"))
        XCTAssertFalse(all.contains("What happened yesterday"), "a question without its answer")
        XCTAssertFalse(all.contains("«")); XCTAssertTrue(l.lines.first { $0.text.contains("means cat") }!.pieces.contains(.init("猫", "zh-Hans")))
        var other = try XCTUnwrap(DrillLesson([.word("茶")], story: story, s, at: now)); let before = other
        XCTAssertFalse(other.talk("I can't do that.", s, at: now)); XCTAssertEqual(other, before)
    }
}
