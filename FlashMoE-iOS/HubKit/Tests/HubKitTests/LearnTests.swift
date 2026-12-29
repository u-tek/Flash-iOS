import XCTest
@testable import HubKit

final class LearnTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private let now = Date(timeIntervalSince1970: 1_798_200_000)   // 25 December 2026
    private func study() -> LanguageStudy { LanguageAskingTests.study(40) }

    // MARK: the teacher's shape

    func testEveryShapeTurnsIntoEveryOther() {
        let all: [LearnShape] = [.drop(100, 100, 30), .tilde(100, 100, 30), .under(20, 40, 80, 30), .strike(20, 40, 80, 30), .ring(20, 40, 80, 30), .along([(0, 0), (10, 0), (10, 40)], width: 6)]
        for a in all {
            XCTAssertEqual(a.points.count, LearnShape.count)
            XCTAssertEqual(a.outline.count, 2 * LearnShape.count)
            for p in a.points { XCTAssertTrue(p.x.isFinite && p.y.isFinite && p.w.isFinite && p.w >= 0) }
            for b in all {
                XCTAssertEqual(a.mixed(b, 0).points.map(\.x), a.points.map(\.x))
                for (p, q) in zip(a.mixed(b, 1).points, b.points) { XCTAssertEqual(p.x, q.x, accuracy: 0.001); XCTAssertEqual(p.y, q.y, accuracy: 0.001) }
                for p in a.mixed(b, 0.5).outline { XCTAssertTrue(p.x.isFinite && p.y.isFinite) }
            }
        }
        let d = LearnShape.drop(100, 100, 30)
        XCTAssertLessThan(d.points.map(\.w).first!, 2); XCTAssertGreaterThan(d.points.map(\.w).max()!, 5)
        XCTAssertTrue(d.outline.allSatisfy { abs($0.x - 100) < 30 && abs($0.y - 100) < 30 }, "it stays about as big as it was asked to be")
        let u = LearnShape.under(20, 40, 80, 30)
        XCTAssertTrue(u.points.allSatisfy { $0.y > 70 }, "below the word"); XCTAssertEqual(u.points.first!.x, 17, accuracy: 0.01); XCTAssertEqual(u.points.last!.x, 103, accuracy: 0.01)
        let r = LearnShape.ring(20, 40, 80, 30)
        XCTAssertFalse(r.points.contains { $0.x > 22 && $0.x < 98 && $0.y > 42 && $0.y < 68 }, "around it, not through it")
        XCTAssertEqual(LearnShape.along([(5, 5)], width: 3).points.first!.x, 5)
        XCTAssertEqual(LearnShape.along([(0, 0), (0, 0)], width: 3).points.last!.x, 0)
    }

    // MARK: what happened

    func testDays() throws {
        func ago(_ d: Int, _ h: Int = 0) -> Date { cal.date(byAdding: .hour, value: -h, to: cal.date(byAdding: .day, value: -d, to: now)!)! }
        var l = LearnDays()
        l.add(LearnEvent(.word, "水", own: "water", at: ago(40))); l.add(LearnEvent(.word, "你好", own: "hello", at: ago(52)))
        l.add(LearnEvent(.word, "朋友", own: "friend", at: ago(23)))
        l.add(LearnEvent(.word, "火车", own: "train", at: ago(3))); l.add(LearnEvent(.story, "火车几点开？", own: "What time does the train leave?", text: "火车几点开？", at: ago(3, 1)))
        l.add(LearnEvent(.word, "水", own: "water", at: now)); l.add(LearnEvent(.word, "", at: now))
        let d = l.days(now: now, calendar: cal)
        XCTAssertEqual(d.map { $0.events.map(\.title) }, [["你好", "水"], ["朋友"], ["火车几点开？", "火车"]], "a word stays on the day it was met")
        XCTAssertEqual(d.map(\.isMonth), [true, false, false])
        XCTAssertEqual(Set(d.map(\.id)).count, d.count)
        // the same again from its file, and one from another version of the app
        let back = try JSONDecoder().decode(LearnDays.self, from: JSONEncoder().encode(l))
        XCTAssertEqual(back.events.map(\.title), l.events.map(\.title)); XCTAssertEqual(back.events.map(\.id), l.events.map(\.id))
        let old = #"{"events":[{"what":"word","title":"茶"},{"what":"hologram","title":"x","more":[1]},{"title":"broken"},7]}"#
        XCTAssertEqual(try JSONDecoder().decode(LearnDays.self, from: Data(old.utf8)).events.map(\.title), ["茶", "x"])
        l.remove(l.events[0].id); XCTAssertEqual(l.events.count, 4)
    }

    func testAMonthThatBeginsWhereADayDoes() {
        let first = cal.date(from: DateComponents(year: 2026, month: 11, day: 30))!, today = cal.date(from: DateComponents(year: 2026, month: 12, day: 28))!
        var l = LearnDays()
        l.add(LearnEvent(.word, "a", at: first)); l.add(LearnEvent(.word, "b", at: cal.date(byAdding: .day, value: 1, to: first)!)); l.add(LearnEvent(.word, "c", at: cal.date(byAdding: .day, value: 2, to: first)!))
        let d = l.days(now: today, calendar: cal)
        XCTAssertEqual(d.flatMap(\.events).map(\.title), ["a", "b", "c"]); XCTAssertEqual(Set(d.map(\.id)).count, d.count)
    }

    func testWordsOfARoundGoIntoTheirDay() {
        let s = study(), known = s.words.common(from: 1, count: 3)
        var l = LearnDays()
        l.add([LanguageResult("meet", known[0].item, .meaning, .met, at: now), LanguageResult("meet", known[1].item, .meaning, .known, at: now), LanguageResult("recall", known[2].item, .meaning, .wrong, at: now)], s)
        XCTAssertEqual(l.events.map(\.title), [known[0].text], "only what was new"); XCTAssertEqual(l.events.first?.own, known[0].meaning)
    }

    // MARK: the page of words

    func testKeptWords() {
        var s = LanguageStudy(LanguagePacks.pack("zh")!, words: LanguageStartTests.words)
        XCTAssertEqual(LearnKept.all(s, at: now), [], "nobody new knows a word")
        var a = LanguageStart(s.words, madeUp: LanguageStartTests.madeUp, seed: 3), dice = LanguageDice(7)
        let person = PretendLearner(middle: 900, edge: 0.2, dice: &dice)
        while let q = a.ask { a.answer(q.isMadeUp ? false : person.says(q.word.rank, &dice)) }
        s.change(at: now) { $0.take(a, at: now) }
        let all = LearnKept.all(s, at: now)
        XCTAssertGreaterThan(all.count, 300); XCTAssertLessThan(all.count, 3_000)
        XCTAssertEqual(all.first?.item.text, "w1"); XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertGreaterThan(all[0].how, all[all.count - 1].how, "bright where it's sure")
        // one that was known and is being lost
        let lost = LanguageItem.word("w9000")
        s.change(at: now) { l in for i in 0..<3 { l.take(LanguageResult("recall", lost, .meaning, .right, at: now.addingTimeInterval(Double(i) * 60 - 3600))) } }
        XCTAssertTrue(LearnKept.all(s, at: now).contains { $0.item == lost && !$0.isFading })
        let later = now.addingTimeInterval(400 * 86_400)
        let k = LearnKept.all(s, at: later).first { $0.item == lost }
        XCTAssertNotNil(k, "it stays on the page"); XCTAssertEqual(k?.isFading, true)
    }

    func testRows() {
        let r = LearnRow.solid(["你好", "朋友", "天气预报", "茶"], perLine: 5, cell: 40)
        XCTAssertEqual(r.map { $0.pieces.map(\.text) }, [["你好", "朋友", "天"], ["气预报", "茶"]], "no gap: a word goes on in the next line")
        XCTAssertEqual(r[1].pieces.map(\.word), [2, 3]); XCTAssertEqual(r[1].pieces[1].x, 120); XCTAssertEqual(r.map(\.id), [0, 1])
        XCTAssertEqual(r[0].word(at: 90), 1); XCTAssertEqual(r[1].word(at: 5), 2); XCTAssertNil(r[1].word(at: 390)); XCTAssertEqual(r[1].word(at: 165), 3, "just beside it still counts")
        let w = LearnRow.spaced(["el agua", "hola", "gracias", "supercalifragilistico"], width: 100, gap: 10) { Double($0.count) * 6 }
        XCTAssertEqual(w.map { $0.pieces.map(\.text) }, [["el agua", "hola"], ["gracias"], ["supercalifragilistico"]])
        XCTAssertEqual(LearnRow.solid([], perLine: 5, cell: 40), []); XCTAssertEqual(LearnRow.solid(["一二三"], perLine: 0, cell: 40).count, 3)
        let many = (0..<20_000).map { "字\($0 % 7)" }, t = Date()
        XCTAssertEqual(LearnRow.solid(many, perLine: 10, cell: 42).count, 4_000); XCTAssertLessThan(Date().timeIntervalSince(t), 2)
    }

    func testFind() {
        func has(_ q: String, _ k: LearnKept) -> Bool { LearnFind(q).fits(k) }
        let u = LearnKept(.word("雨伞"), reading: "yǔ sǎn", meaning: "umbrella; parasol", how: 1)
        for q in ["", "雨伞", "伞", "yu san", "yusan", "yǔsǎn", "umb", "Umbrella", "para"] { XCTAssertTrue(has(q, u), q) }
        for q in ["rain", "茶", "san yu x", "brella y"] { XCTAssertFalse(has(q, u), q) }
        XCTAssertTrue(LearnFind("  ").isEmpty)
        let s = LearnEvent(.story, "火车几点开？", own: "What time does the train leave?", text: "他问")
        XCTAssertTrue(LearnFind("story").fits(s)); XCTAssertTrue(LearnFind("train").fits(s)); XCTAssertTrue(LearnFind("tuesday").fits(s, day: "Tuesday 22 December")); XCTAssertFalse(LearnFind("talk").fits(s))
        XCTAssertTrue(LearnFind("shui").fits(LearnEvent(.word, "水", own: "water"), reading: "shuǐ")); XCTAssertFalse(LearnFind("word").fits(LearnEvent(.word, "水", own: "water")), "every word is one")
    }

    // MARK: half done

    func testRoundGoesOn() throws {
        let s = study(), step = LanguageStep("recall", s.words.common(from: 1, count: 4).map(\.item)), tasks = s.tasks(step)
        XCTAssertEqual(tasks.count, 4)
        var r = LearnRound(step, at: now)
        XCTAssertEqual(r.next(tasks), 0)
        r.take(LanguageResult("recall", tasks[0].item, tasks[0].side, .wrong, seconds: 8, at: now)); r.take(LanguageResult("recall", tasks[0].item, tasks[0].side, .right, seconds: 600, at: now))
        XCTAssertEqual(r.results.map(\.how), [.wrong], "the first answer is the one that counts"); XCTAssertEqual(r.seconds, 68); XCTAssertEqual(r.next(tasks), 1)
        let back = try JSONDecoder().decode(LearnRound.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(back.results.count, 1); XCTAssertEqual(back.step, step); XCTAssertEqual(back.next(s.tasks(back.step)), 1, "the same tasks again")
        XCTAssertTrue(r.isFresh(now.addingTimeInterval(3_600), calendar: cal)); XCTAssertFalse(r.isFresh(now.addingTimeInterval(86_400 * 2), calendar: cal))
        for t in tasks.dropFirst() { r.take(LanguageResult("recall", t.item, t.side, .right, at: now)) }
        XCTAssertNil(r.next(tasks))
    }

    // MARK: her line

    func testLineOffers() {
        let s = study(), step = LanguageStep("recognise", s.words.common(from: 1, count: 3).map(\.item))
        func parts(_ t: String, _ x: LanguageStep? = nil) -> [LearnPart] { LearnLine.parts(t, step: x ?? step, s) }
        let plain = parts("3 words have come back. \(s.line(step)), about a minute.")
        XCTAssertEqual(plain.filter { $0.link == .begin }.map(\.text), [s.line(step)]); XCTAssertEqual(plain.map(\.text).joined(), "3 words have come back. \(s.line(step)), about a minute.")
        XCTAssertEqual(parts("Let's do some flashcards now.").filter { $0.link == .begin }.map(\.text), ["flashcards"])
        XCTAssertEqual(parts("Good. Shall we look at them?").filter { $0.link == .begin }.map(\.text), ["Shall we look at them"])
        XCTAssertEqual(parts("Nothing more today.").map(\.link), [nil]); XCTAssertEqual(LearnLine.parts("Recognise three.", s).map(\.link), [nil], "nothing's on offer")
        XCTAssertEqual(LearnLine.parts("", s), [])
        XCTAssertNil(parts("Have a rest, or go on with the discards.").first { $0.link == .begin }, "not in the middle of another word")
    }

    func testLineHasTheWordsOfTheLanguage() {
        let s = study()
        let p = LearnLine.parts("*天气* (tiānqì) means weather, 朋友 is a friend.", s)
        XCTAssertEqual(p.compactMap { if case .word(let w)? = $0.link { w } else { nil } }, ["天气", "朋友"])
        XCTAssertEqual(p.map(\.text).joined(), "天气 (tiānqì) means weather, 朋友 is a friend.")
    }

    func testAnswersAndQuestions() {
        for t in ["why 两 and not 二?", "what does it mean?", "Tell me", "skip this one", "something easier", "let's read", "为什么？", "help", "how do I say umbrella", "only reading today", "can you say it again", "stop"] { XCTAssertTrue(LearnLine.isForTeacher(t), t) }
        for t in ["umbrella", "to eat", "what", "how", "a friend", "天气", "", "good weather", "is it", "when", "me duele la cabeza", "no", "do"] { XCTAssertFalse(LearnLine.isForTeacher(t), t) }
    }

    func testTwoSideBySide() {
        let zh = LanguageStudy(LanguagePacks.pack("zh")!, words: LanguageWordList([LanguageWord("两", reading: "liǎng", meanings: ["two of"], rank: 1), LanguageWord("二", reading: "èr", meanings: ["two"], rank: 2), LanguageWord("茶", reading: "chá", meanings: ["tea"], rank: 3)]))
        let p = LearnPair.about("why 两 and not 二?", zh)
        XCTAssertEqual(p?.left.word.text, "两"); XCTAssertEqual(p?.right.word.text, "二"); XCTAssertEqual(p?.left.word.reading, "liǎng")
        XCTAssertNotNil(p?.left.example); XCTAssertTrue(p?.left.example?.text.contains("两") ?? false)
        XCTAssertNil(LearnPair.about("what does 茶 mean?", zh)); XCTAssertNil(LearnPair.about("why?", zh))
        let es = LanguageStudy(LanguagePacks.pack("es")!)
        let q = LearnPair.about("what's the difference between ser and estar?", es)
        XCTAssertEqual(Set([q?.left.word.text, q?.right.word.text]), ["ser", "estar"], "also without a dictionary")
    }
}
