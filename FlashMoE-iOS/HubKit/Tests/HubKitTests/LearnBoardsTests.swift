import XCTest
@testable import HubKit

final class LearnBoardsTests: XCTestCase {
    private let zh = LanguagePacks.pack("zh")!, es = LanguagePacks.pack("es")!
    private func study() -> LanguageStudy { LanguageAskingTests.study(40) }

    // MARK: stories

    func testAStoryInPages() {
        let t = "今天下雨。小明在家。小猫不在。他问妈妈：“你看见小猫了吗？”妈妈说：“没有。”"
        let p = LearnStory.pages(t, letters: 20)
        XCTAssertEqual(p.joined(), t); XCTAssertGreaterThan(p.count, 1); XCTAssertTrue(p.allSatisfy { !$0.isEmpty })
        XCTAssertEqual(LearnStory.pages("Hoy llueve. Diego está en casa.", letters: 80), ["Hoy llueve. Diego está en casa."])
        XCTAssertEqual(LearnStory.pages("水", letters: 20), ["水"])
    }

    func testAQuestionIsOnlyAskedWhenTheStorySaysIt() {
        let s = study(), text = "我喝水。他喝茶。"
        var a = LearnStory(text)
        a.take("他喝茶 | He drinks tea\nWhat does he drink? | tea | 他喝茶", s)
        XCTAssertEqual([a.title, a.own, a.question, a.answer, a.quote], ["他喝茶", "He drinks tea", "What does he drink?", "tea", "他喝茶"])
        XCTAssertEqual(a.judge("tea", s), .right); XCTAssertEqual(a.judge("he drinks tea", s), .right); XCTAssertEqual(a.judge("他喝茶。", s), .right)
        XCTAssertNil(a.judge("coffee", s)); XCTAssertEqual(a.judge(" ", s), .wrong)
        var b = LearnStory(text)
        b.take("他喝茶 | He drinks tea\nWhat does she eat? | rice | 她吃米饭", s)
        XCTAssertFalse(b.hasQuestion, "the story doesn't say so"); XCTAssertEqual(b.title, "他喝茶")
        XCTAssertFalse(LanguageAsking.check("I can't do that.", LanguageAsking.question(text, s), s).isUsable)
        XCTAssertTrue(LanguageAsking.question(text, s).turns[0].text.contains(text))
        XCTAssertEqual(LearnStory("水。").named, "水。")
    }

    func testAStoryFromAnOlderFile() throws {
        let a = try JSONDecoder().decode(LearnStory.self, from: Data(#"{"text":"水","from":"hologram"}"#.utf8))
        XCTAssertEqual(a.text, "水"); XCTAssertEqual(a.from, .made); XCTAssertFalse(a.isAsked)
        var b = LearnStory("茶", from: .pasted); b.looked = ["茶"]; b.page = 2
        XCTAssertEqual(try JSONDecoder().decode(LearnStory.self, from: JSONEncoder().encode(b)), b)
    }

    func testStopsStandAgainstTheirWord() {
        let s = study(), t = LearnToken.all(s.seen("我说：“喝茶！”\n他喝水。"))
        XCTAssertEqual(t.map { $0.before + $0.text + $0.after }.joined(), "我说：“喝茶！”他喝水。")
        XCTAssertTrue(t.allSatisfy { !"：！。”".contains($0.before.first ?? "a") }); XCTAssertEqual(t.filter(\.isLast).count, 1)
        XCTAssertEqual(t.first { $0.text.hasPrefix("喝") }?.before, "“"); XCTAssertEqual(LearnToken.all([]), [])
        let e = LearnToken.all(LanguageStudy(es, words: LanguageWordList([LanguageWord("dónde", meanings: ["where"], rank: 1)])).seen("¿Dónde está? Aquí."))
        XCTAssertEqual(e.map { $0.before + $0.text + $0.after }, ["¿Dónde", "está?", "Aquí."])
        XCTAssertEqual(LearnCount.words(3), "three"); XCTAssertEqual(LearnCount.words(14), "14")
    }

    func testAWordThatWasReadIsNotYetLearned() {
        var s = LanguageAskingTests.study(3)
        let new = s.words.common(from: 30, count: 1)[0]
        XCTAssertFalse(LearnKept.has(new.item, s))
        s.read(new.text + "。")
        XCTAssertFalse(LearnKept.isLearned(new.item, s), "it only stood there")
        s.take([LanguageResult("meet", new.item, .meaning, .met)])
        XCTAssertTrue(LearnKept.isLearned(new.item, s)); XCTAssertTrue(LearnKept.has(new.item, s))
    }

    func testWhatsTakenInWhenItIsPutAway() throws {
        var s = LanguageAskingTests.study(3), t = LanguageAskingTests.study(3)
        let new = s.words.common(from: 30, count: 2).map(\.text)
        var a = LearnStory(new.joined(separator: "。") + "。")
        a.looked = [new[1]]
        a.read(&s, isWhole: false)
        func mark(_ i: Int, _ s: LanguageStudy) -> LanguageMark? { s.learner.mark(s.words.entries(new[i])[0].item) }
        XCTAssertEqual(mark(0, s)?.passed ?? 0, 0, "it wasn't read to there"); XCTAssertEqual(mark(1, s)?.looked, 1)
        a.read(&t, isWhole: true)
        XCTAssertEqual(mark(0, t)?.passed, 1); XCTAssertEqual(mark(1, t)?.looked, 1)
        let b = try JSONDecoder().decode(LearnStory.self, from: JSONEncoder().encode(a))
        XCTAssertEqual(b.id, a.id, "the same one the next time")

        var k = LearnTalked("cafe")
        k.say(new[0], isSpoken: true); k.mended(new[1])
        k = try JSONDecoder().decode(LearnTalked.self, from: JSONEncoder().encode(k))
        XCTAssertEqual(k.told, [.init(new[0], better: new[1], isSpoken: true)]); XCTAssertEqual(k.said, 1)
        var u = LanguageAskingTests.study(3)
        let was = mark(1, u)
        k.read(&u)
        XCTAssertNotEqual(mark(1, u), was, "the word that was missing")
    }

    // MARK: talks

    func testATalkEnds() throws {
        let s = study()
        var t = LearnTalked("cafe")
        XCTAssertFalse(t.isLast || t.isDone)
        for i in 1...LearnTalked.answers { t.turns += [LanguageTurn(isLearner: false, "你好！"), LanguageTurn(isLearner: true, "我喝茶\(i)")] }
        XCTAssertTrue(t.isLast); XCTAssertFalse(t.isDone); XCTAssertEqual(t.mine, "我喝茶3")
        t.turns.append(LanguageTurn(isLearner: false, "再见！"))
        XCTAssertTrue(t.isDone); XCTAssertEqual(t.theirs, "再见！"); XCTAssertEqual(t.mine, "我喝茶3")
        t.take(LanguageAsking.compare("我喝茶", "我喝茶。", s), s); XCTAssertEqual(t.was, "", "nothing was wrong")
        t.take(LanguageAsking.compare("我喝", "我喝茶", s), s); XCTAssertEqual(t.now, "我喝茶")
        t.take(LanguageAsking.compare("我喝水", "我喝茶", s), s); XCTAssertEqual(t.was, "我喝水", "a word changed for another says more")
        XCTAssertEqual(try JSONDecoder().decode(LearnTalked.self, from: JSONEncoder().encode(t)), t)
        XCTAssertEqual(try JSONDecoder().decode(LearnTalked.self, from: Data("{}".utf8)).turns, [])
    }

    func testWhichScene() {
        let s = study(), titles = zh.scenes.map(\.title)
        XCTAssertEqual(LearnTalked.scene(nil, s, had: []).id, "cafe")
        XCTAssertEqual(LearnTalked.scene(nil, s, had: ["At the café"]).id, "restaurant")
        XCTAssertEqual(LearnTalked.scene(nil, s, had: titles).id, "cafe", "the one furthest back")
        XCTAssertEqual(LearnTalked.scene("the café", s, had: []).id, "cafe"); XCTAssertEqual(LearnTalked.scene("At the doctor's", s, had: []).id, "doctor")
        XCTAssertEqual(LearnTalked.scene("football", s, had: []).id, "free")
    }

    // MARK: gaps

    func testAGapFromAMistake() throws {
        let words = LanguageWordList([("我", "I"), ("要", "want"), ("二", "two"), ("两", "two"), ("杯", "cup"), ("茶", "tea"), ("咖啡", "coffee"), ("喝", "drink"), ("水", "water")].enumerated().map { LanguageWord($1.0, meanings: [$1.1], rank: $0 + 1) })
        let s = LanguageStudy(zh, words: words)
        let a = try XCTUnwrap(LearnGap.from(LanguageAsking.compare("我要二杯咖啡。", "我要两杯咖啡。", s), s))
        XCTAssertEqual(a.sentence, "我要两杯茶。", "the rule's own sentence"); XCTAssertEqual(a.before, "我要"); XCTAssertEqual(a.after, "杯茶。"); XCTAssertEqual(a.meaning, "I'd like two cups of tea.")
        XCTAssertEqual(Set(a.choices), ["两", "二"])
        let b = try XCTUnwrap(LearnGap.from(LanguageAsking.compare("我喝水。", "我喝茶。", s), s))
        XCTAssertEqual([b.before, b.right, b.after, b.wrong], ["我喝", "茶", "。", "水"]); XCTAssertEqual(b.sentence, "我喝茶。")
        XCTAssertNil(LearnGap.from(LanguageAsking.compare("我喝", "我喝茶", s), s)); XCTAssertNil(LearnGap.from(LanguageAsking.compare("我喝茶", "我喝茶", s), s))
        let e = LanguageStudy(es, words: LanguageWordList([LanguageWord("té", meanings: ["tea"], rank: 1), LanguageWord("dos", meanings: ["two"], rank: 2)]))
        let c = try XCTUnwrap(LearnGap.from(LanguageAsking.compare("Quiero dos té, por favor.", "Quiero dos tés, por favor.", e), e))
        XCTAssertEqual(c.sentence, "Quiero dos tés, por favor."); XCTAssertEqual(c.right, "tés"); XCTAssertEqual(c.wrong, "té")
        // a word that's only missing before one that was mixed up
        let d = try XCTUnwrap(LearnGap.from(LanguageAsking.compare("我水。", "我喝茶。", s), s))
        XCTAssertEqual(d.sentence, "我喝茶。")
    }

    // MARK: strokes

    private func line(_ a: (Double, Double), _ b: (Double, Double), dot: Bool = false) -> Stroke {
        let p = (0...8).map { StrokePoint(a.0 + (b.0 - a.0) * Double($0) / 8, a.1 + (b.1 - a.1) * Double($0) / 8) }
        return Stroke(outline: [.move(p[0]), .line(p[8]), .close], middle: p, isDot: dot)
    }

    func testDropsArePutInInAnyOrder() {
        let c = StrokeCharacter("雨", [line((0.2, 0.1), (0.8, 0.1)), line((0.3, 0.3), (0.38, 0.4), dot: true), line((0.6, 0.3), (0.68, 0.4), dot: true), line((0.6, 0.7), (0.68, 0.8), dot: true)])
        var g = StrokeGap(c)
        XCTAssertEqual(g.hers, 1); XCTAssertEqual(g.missing, [2, 3])
        XCTAssertEqual(g.draw([StrokePoint(0.6, 0.7), StrokePoint(0.68, 0.8)]).put, 3, "the last one first")
        let wrong = g.draw([StrokePoint(0.1, 0.9), StrokePoint(0.9, 0.9)])
        XCTAssertNil(wrong.put); XCTAssertNotEqual(wrong.found, .right); XCTAssertEqual(g.slips, 1)
        XCTAssertEqual(g.draw([StrokePoint(0.6, 0.3), StrokePoint(0.68, 0.4)]).put, 2)
        XCTAssertTrue(g.isDone); XCTAssertEqual(g.result().how, .almost); XCTAssertEqual(g.result().item, .init(.character, "雨"))
        XCTAssertNil(g.show())
        var one = StrokeGap(StrokeCharacter("十", [line((0.1, 0.5), (0.9, 0.5)), line((0.5, 0.1), (0.5, 0.9))]))
        XCTAssertNil(one.hers); XCTAssertEqual(one.missing, [1]); XCTAssertEqual(one.show(), 1); XCTAssertEqual(one.result().how, .helped)
        XCTAssertTrue(StrokeGap(StrokeCharacter("x", [])).isDone)
    }

    // MARK: accents

    func testAnAccentGoesBack() throws {
        let a = try XCTUnwrap(LearnAccent("está"))
        XCTAssertEqual(a.plain, "esta"); XCTAssertEqual(a.at, 3); XCTAssertEqual(a.put(3), .right); XCTAssertEqual(a.put(0), .otherVowel); XCTAssertEqual(a.put(1), .no)
        let n = try XCTUnwrap(LearnAccent("mañana")); XCTAssertEqual(n.plain, "manana"); XCTAssertEqual(n.mark, .tilde); XCTAssertEqual(n.put(4), .no); XCTAssertEqual(n.put(2), .right)
        XCTAssertNil(LearnAccent("casa")); XCTAssertNil(LearnAccent("por qué")); XCTAssertNil(LearnAccent("ñandú"), "two of them")
        let words = LanguageWordList([LanguageWord("está", meanings: ["is"], rank: 1), LanguageWord("casa", meanings: ["house"], rank: 2)])
        let s = LanguageStudy(es, words: words, phone: [.finger, .accents], activities: LanguageActivity.all + [.accent])
        XCTAssertTrue(s.possible.contains { $0.id == "accent" })
        XCTAssertEqual(s.tasks(LanguageStep("accent", [.word("está"), .word("casa")])).map(\.ask), ["esta"])
        XCTAssertFalse(LanguageStudy(zh, phone: [.finger], activities: [.accent]).possible.contains { $0.id == "accent" })
    }
}
