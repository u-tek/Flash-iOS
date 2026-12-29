import XCTest
@testable import HubKit

final class DrillSoundTests: XCTestCase {
    private let s = DrillTests.study(), now = DrillTests.now
    private let story = "我有一只猫。猫很漂亮。昨天我买了一本书。猫也喜欢书。"

    private func tone(_ seconds: Double, _ loud: Float, rate: Double = 16_000) -> [Float] { (0..<Int(seconds * rate)).map { loud * Float(sin(Double($0) * 0.13)) } }

    func testALineIsCutToTheVoice() {
        let hiss = tone(1.5, 0.002), voice = tone(1, 0.2), cut = VoiceWave.trimmed(hiss + voice + hiss, rate: 16_000)
        XCTAssertEqual(Double(cut.count) / 16_000, 1.32, accuracy: 0.05)
        XCTAssertEqual(VoiceWave.trimmed(hiss, rate: 16_000), []); XCTAssertEqual(VoiceWave.trimmed([], rate: 16_000), [])
        // a knock isn't somebody speaking
        XCTAssertEqual(VoiceWave.trimmed(hiss + tone(0.02, 0.5) + hiss, rate: 16_000), [])
        let after = VoiceWave.trimmed(tone(0.01, 0.6) + hiss + voice + hiss, rate: 16_000)
        XCTAssertLessThan(Double(after.count) / 16_000, 1.5)
    }

    func testEveryLineIsAsLoud() {
        for loud: Float in [0.01, 0.05, 0.6] {
            let out = VoiceWave.leveled(tone(1, loud)), peak = out.map(abs).max() ?? 0
            XCTAssertEqual(peak, loud == 0.01 ? 0.12 : 0.17, accuracy: 0.03); XCTAssertLessThanOrEqual(peak, 0.93)
        }
        XCTAssertEqual(VoiceWave.leveled([0, 0]), [0, 0]); XCTAssertEqual(VoiceWave.leveled([]), [])
    }

    func testTheWaveIsTheSound() {
        let b = VoiceWave.bars(tone(1, 0.1) + tone(1, 0.4) + [Float](repeating: 0, count: 16_000), 9)
        XCTAssertEqual(b.count, 9); XCTAssertEqual(b[4], 1, accuracy: 0.01); XCTAssertLessThan(b[1], 0.5); XCTAssertGreaterThan(b[1], 0.3); XCTAssertEqual(b[8], 0)
        XCTAssertEqual(VoiceWave.fewer([1, 0, 0, 1], 2), [0.75, 0.75]); XCTAssertEqual(VoiceWave.fewer([1, 0.5], 4), [1, 0.5]); XCTAssertEqual(VoiceWave.fewer(b, 0), b)
        let sound: [Float] = [0, 0.5, -0.5, 1], back = VoiceWave.read(VoiceWave.file(sound, rate: 16_000))
        XCTAssertEqual(back.count, 4); for (x, y) in zip(sound, back) { XCTAssertEqual(x, y, accuracy: 0.0001) }; XCTAssertEqual(VoiceWave.read(Data([1, 2])), [])
        XCTAssertEqual(VoiceWave.bars([0.1, 0.2], 5).count, 5); XCTAssertEqual(VoiceWave.bars([], 4), []); XCTAssertEqual(VoiceWave.bars([0, 0, 0], 2), [0, 0])
    }

    func testATalkKeepsWhoseVoiceIsWhere() throws {
        var t = LearnTalked("cafe")
        t.turns.append(LanguageTurn(isLearner: false, "你喜欢茶吗？"))
        t.say("我喜欢茶。", isSpoken: true, take: .init("a", heard: "我喜欢茶", seconds: 2)); t.mended("我喜欢茶。")
        t.turns.append(LanguageTurn(isLearner: false, "你买书吗？"))
        t.say("我买二本书。", isSpoken: true, take: .init("b", heard: "我买二本书", seconds: 2)); t.mended("我买两本书。")
        t.was = "我买二本书。"; t.now = "我买两本书。"
        t.say("他很高。", isSpoken: false)
        var script = t.tape.script(s)
        XCTAssertEqual(script.lines.map(\.take), [nil, "a", nil, "b", nil]); XCTAssertEqual(script.lines.map(\.toSay), [nil, nil, nil, "我买两本书。", "他很高。"]); XCTAssertTrue(script.isWorthIt)
        t.add(.init("c", heard: "我买两本书", seconds: 2), to: try XCTUnwrap(t.mendedTurn))
        script = t.tape.script(s)
        XCTAssertEqual(script.lines[3].take, "c"); XCTAssertEqual(script.lines[3].text, "我买两本书。"); XCTAssertEqual(script.spare, ["b"])
        t.add(.init("x", heard: "", seconds: 1), to: 0); XCTAssertEqual(t.told.compactMap(\.takes).joined().count, 3)
        t.isKept = true
        XCTAssertEqual(try JSONDecoder().decode(LearnTalked.self, from: JSONEncoder().encode(t)), t)
        // one of before
        let old = try JSONDecoder().decode(LearnTalked.self, from: Data(#"{"scene":"cafe","turns":[{"isLearner":true,"text":"我喜欢茶。"}],"told":[{"text":"我喜欢茶。","isSpoken":true}]}"#.utf8))
        XCTAssertFalse(old.isKept); XCTAssertNil(old.told[0].takes); XCTAssertFalse(old.tape.script(s).isWorthIt)
        let e = LearnEvent(.talk, "Café", turns: t.turns, tape: t.tape)
        XCTAssertEqual(try JSONDecoder().decode(LearnEvent.self, from: JSONEncoder().encode(e)), e)
        XCTAssertNil(try JSONDecoder().decode(LearnEvent.self, from: Data(#"{"what":"talk","title":"Café"}"#.utf8)).tape)
    }

    func testRowsStandBesideEachOther() throws {
        let l = try XCTUnwrap(DrillLesson([.word("茶"), .word("天气")], story: story, s, at: now)), rows = l.rows
        XCTAssertEqual(rows.flatMap(\.lines), Array(l.lines.indices), "every line once, in its order")
        for r in rows { XCTAssertTrue(r.own.map { l.lines[$0].who == 0 } ?? true); XCTAssertTrue(r.other.map { l.lines[$0].who == 1 } ?? true) }
        func with(_ t: String) -> DrillLesson.Row? { rows.first { r in r.own.map { l.lines[$0].text == t } ?? false } }
        XCTAssertEqual(with("tea.")?.other.map { l.lines[$0].text }, "茶"); XCTAssertEqual(with("Tea?")?.other.map { l.lines[$0].text }, "茶")
        for t in ["Now the story.", "Here are today's words, and a story with them.", "How do you say it?"] { XCTAssertNotNil(with(t), t); XCTAssertNil(with(t)?.other, t) }
        XCTAssertEqual(Set(l.answers.map { l.lines[$0].text }), ["天气", "茶"], "not to be seen before they're said")
        XCTAssertEqual(l.seconds(before: 0), 0); XCTAssertEqual(l.seconds(before: l.lines.count), l.seconds, accuracy: 0.01); XCTAssertLessThan(l.seconds(before: 3), l.seconds(before: 4))
        // what a model adds comes later: what's being played stays what it was
        var more = l
        XCTAssertTrue(more.talk("A: What does he have?\nB: 我有一只猫。\nA: What is it like?\nB: 猫很漂亮。\nA: And who likes the book?\nB: 猫也喜欢书。", s, at: now))
        let read = try XCTUnwrap(l.lines.lastIndex { $0.gap == 0.5 }); XCTAssertEqual(Array(more.lines.prefix(read + 1)), Array(l.lines.prefix(read + 1)))
    }

    func testWhichWordIsSaid() {
        let t = "“昨天我买了一本书，”他说。", l = DrillLesson.Line(who: 1, [.init(t, s.pack.id)]), w = DrillLesson.words(l, s)
        XCTAssertEqual(w.map(\.text).joined(), t); XCTAssertEqual(w.first?.text, "“昨天"); XCTAssertTrue(w.allSatisfy(\.isOther)); XCTAssertEqual(w.map(\.id), Array(w.indices))
        for x in w { XCTAssertTrue(String(decoding: Array(t.utf16)[x.from...], as: UTF16.self).hasPrefix(x.text.prefix(1))) }
        func at(_ n: Int, _ k: Int, _ w: [DrillLesson.Word]) -> String? { DrillLesson.word(at: n, k, w).map { w[$0].text } }
        XCTAssertEqual(at(1, 0, w), "“昨天"); XCTAssertEqual(at((t as NSString).range(of: "书").location, 0, w), "书，”"); XCTAssertEqual(at(99, 0, w), w.last?.text); XCTAssertNil(at(0, 0, []))
        // a word and what it means, in two languages
        let two = DrillLesson.words(DrillLesson.Line(who: 0, [.init("天气", s.pack.id), .init("the weather, today.", "en")]), s)
        XCTAssertEqual(two.map(\.text), ["天气", "the", "weather,", "today."]); XCTAssertEqual(two.map(\.isOther), [true, false, false, false])
        XCTAssertEqual(at(0, 0, two), "天气"); XCTAssertEqual(at(4, 1, two), "weather,"); XCTAssertEqual(at(0, 1, two), "the")
    }

    func testListeningIsAskedFor() {
        for t in ["let me listen", "Let me listen, please.", "a lesson for the walk", "I want to listen", "audio lesson", "an audio lesson please", "Can I listen to something?", "give me something to listen to", "something for the walk", "I'd like to listen to today's words", "make me an audio lesson for the way home", "listen to today's words", "can you make an audio lesson about cats"] { XCTAssertTrue(DrillLesson.isWanted(t), t) }
        for t in ["to listen", "listen", "Listen!", "let me", "just listen", "I'm going for a walk", "how do you say listen?", "I can't listen now", "listening", "what does 听 mean", "he is going for a walk with his dog", "a story about a walk", "to go for a walk", "something shorter", "lesson one was hard"] { XCTAssertFalse(DrillLesson.isWanted(t), t) }
    }

    func testWhatThereIsToHear() {
        var d = LearnDays()
        func word(_ t: String, _ ago: Double) { d.add(LearnEvent(.word, t, at: now.addingTimeInterval(-ago * 3600))) }
        XCTAssertTrue(d.toHear(hasSpaces: false, now: now).isEmpty)
        word("茶", 30); word("猫", 29); word("狗", 0.3)
        var h = d.toHear(hasSpaces: false, now: now); XCTAssertEqual(h.words.map(\.text), ["茶", "猫", "狗"]); XCTAssertFalse(h.isNew)
        word("书", 0.2); word("水", 0.2)
        h = d.toHear(hasSpaces: false, now: now); XCTAssertEqual(Set(h.words.map(\.text)), ["狗", "书", "水"]); XCTAssertTrue(h.isNew); XCTAssertNil(h.story)
        d.add(LearnEvent(.story, "猫", text: story, at: now.addingTimeInterval(-300))); d.add(LearnEvent(.story, "长", text: String(repeating: story, count: 30), at: now.addingTimeInterval(-200)))
        h = d.toHear(hasSpaces: false, now: now); XCTAssertEqual(h.story, story); XCTAssertTrue(h.isNew)
        d.add(LearnEvent(.lesson, "狗", text: "{}", at: now.addingTimeInterval(-60)))
        XCTAssertFalse(d.toHear(hasSpaces: false, now: now).isNew, "there's a lesson with all of it")
        d.add(LearnEvent(.word, "学校", at: now.addingTimeInterval(-20))); XCTAssertTrue(d.toHear(hasSpaces: false, now: now).isNew)
    }
}
