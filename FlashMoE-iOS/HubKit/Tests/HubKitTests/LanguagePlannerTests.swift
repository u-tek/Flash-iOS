import XCTest
@testable import HubKit

final class LanguagePlannerTests: XCTestCase {
    private let cal = Calendar.gregorian()
    private func on(_ day: Double, _ h: Double = 10) -> Date { cal.date(from: DateComponents(year: 2026, month: 3, day: 1))!.addingTimeInterval((day - 1) * 86_400 + h * 3_600) }
    private let zh = LanguagePacks.pack("zh-Hans")!
    private static let words = LanguageWordList((1...4000).map { (n: Int) in LanguageWord("w\(n)", reading: "wō", meanings: ["thing\(n)"], rank: n) })
    private let everything: Set<LanguageNeed> = [.voice, .microphone, .listener, .model, .finger, .strokes]
    private let ahead = ["人", "大", "小", "口", "山", "水"].map { LanguageItem(.character, $0) } + ["mā", "má", "mǎ", "mà"].map { LanguageItem(.tone, $0) }

    private func study(_ l: LanguageLearner = LanguageLearner("zh-Hans"), phone: Set<LanguageNeed>? = nil, activities: [LanguageActivity] = LanguageActivity.all, at: Date? = nil) -> LanguageStudy {
        LanguageStudy(zh, words: Self.words, learner: l, phone: phone ?? everything, activities: activities, ahead: ahead, now: at ?? on(1))
    }
    /// Somebody who knows the first `n` words, and has some that wait on day 10.
    private func knows(_ n: Int, due: Int = 0) -> LanguageLearner {
        var l = LanguageLearner("zh-Hans")
        l.take(stride(from: 1, through: 4000, by: 25).map { LanguageSign(.word("w\($0)"), .meaning, .claimed($0 <= n), rank: $0) }, at: on(9), calendar: cal)
        l.take((0..<due).map { LanguageSign(.word("w\(n + 2 + $0)"), .meaning, .met, rank: n + 2 + $0) }, at: on(8), calendar: cal)
        return l
    }
    private func next(_ s: LanguageStudy, _ w: LanguageWish = .init(), at: Date? = nil) -> LanguagePlan { LanguagePlanner.next(s, wish: w, at: at ?? on(10), calendar: cal) }

    func testTheFirstDay() {
        var s = study()
        let first = next(s, at: on(1))
        XCTAssertEqual(first.step?.activity, "meet"); XCTAssertEqual(first.why.words, "A first few words to begin with."); XCTAssertEqual(first.step?.items.map(\.text), ["w1", "w2", "w3", "w4", "w5"])
        s.finish(first.step!, first.step!.items.map { LanguageResult("meet", $0, .meaning, .met, at: on(1, 10.02)) }, seconds: 60, at: on(1, 10.02), calendar: cal)
        let then = next(s, at: on(1, 10.03))
        XCTAssertEqual(then.step?.activity, "recognise"); XCTAssertEqual(then.why.kind, .met); XCTAssertEqual(Set(then.step!.items), Set(first.step!.items))
    }

    func testWhatWaitsComesFirstAndSlowsDownNewWords() {
        let many = next(study(knows(600, due: 24)))
        XCTAssertEqual(many.why.kind, .due); XCTAssertEqual(many.why.words, "24 words have come back."); XCTAssertEqual(many.step?.activity, "recognise"); XCTAssertLessThanOrEqual(many.step!.items.count, 12)
        let new = LanguagePlanner.visit(study(knows(600, due: 60)), minutes: 6, at: on(10), calendar: cal).filter { $0.activity == "meet" }
        XCTAssertEqual(new, [], "nothing new while sixty are waiting")
        XCTAssertTrue(LanguagePlanner.visit(study(knows(600)), minutes: 30, at: on(10), calendar: cal).contains { $0.activity == "meet" })
    }

    func testAWordAlreadyFarAlongIsRecalledNotRecognised() {
        var l = knows(600, due: 1)
        let w = LanguageItem.word("w602")
        for (d, _) in [(9, 0), (12, 0)] { l.take([LanguageSign(w, .meaning, .right(guess: 0.25), rank: 602)], at: on(Double(d)), calendar: cal) }
        let p = LanguagePlanner.next(study(l), wish: .init(only: ["words"]), at: on(19), calendar: cal)
        XCTAssertEqual(p.step?.activity, "recall"); XCTAssertEqual(p.why.words, "w602 has come back.")
        XCTAssertEqual(LanguagePlanner.next(study(l), wish: .init(only: ["words"], ease: -1), at: on(19), calendar: cal).step?.activity, "recognise", "something easier")
    }

    func testWhatWentWrongTwice() {
        var l = knows(600)
        let w = LanguageItem.word("w700")
        l.take(LanguageResult("recall", w, .meaning, .wrong, at: on(10, 1)), rank: 700, calendar: cal); l.take(LanguageResult("recall", w, .meaning, .wrong, at: on(10, 2)), rank: 700, calendar: cal)
        let all = LanguagePlanner.next(study(l), wish: .init(only: ["recognise", "recall"]), at: on(10, 8), calendar: cal)
        XCTAssertEqual(all.why.words, "w700 went wrong twice.")
    }

    func testAskedFor() {
        let s = study(knows(600, due: 10))
        XCTAssertEqual(next(s, .init(only: ["read"])).step?.activity, "read"); XCTAssertEqual(next(s, .init(only: ["reading"])).step?.activity, "read", "by its kind too")
        XCTAssertEqual(next(s, .init(only: ["read"])).why.words, "You asked for it."); XCTAssertEqual(next(s, .init(about: "cats")).step?.about, "cats"); XCTAssertTrue(["read", "talk"].contains(next(s, .init(about: "cats")).step!.activity))
        XCTAssertNotEqual(next(s, .init(without: ["words"])).step?.activity, "recognise")
        let short = next(s, .init(minutes: 2)); XCTAssertLessThanOrEqual(short.step!.minutes, 2); XCTAssertFalse(["read", "talk"].contains(short.step!.activity), "no time for those")
        XCTAssertEqual(next(study(knows(600)), .init(new: true)).step?.activity, "meet"); XCTAssertNotEqual(next(study(knows(600)), .init(new: false)).step?.activity, "meet")
        XCTAssertEqual(next(study(knows(600, due: 30)), .init(new: true)).why.words, "You asked for new words.")
        let off = LanguagePlanner.next(study(knows(600), phone: [.voice]), wish: .init(only: ["talk"]), at: on(10), calendar: cal)
        XCTAssertNil(off.step); XCTAssertEqual(off.why.words, "“Conversation” needs a language model.")
        XCTAssertEqual(next(study(knows(600), phone: []), .init(only: ["say"])).why.words, "“Say it” needs the microphone and something that writes down speech.")
    }

    func testNeverTheSameKindForLong() {
        for (n, due) in [(0, 0), (40, 5), (600, 0), (600, 200), (3000, 40)] {
            let v = LanguagePlanner.visit(study(n == 0 ? LanguageLearner("zh-Hans") : knows(n, due: due)), minutes: 60, at: on(10), calendar: cal)
            let family = v.map { s in LanguageActivity.all.first { $0.id == s.activity }!.family }
            var run = 0, minutes = 0
            for (i, f) in family.enumerated() {
                if i > 0, family[i - 1] == f { run += 1; minutes += v[i].minutes } else { run = 1; minutes = v[i].minutes }
                XCTAssertLessThanOrEqual(run, LanguagePlanner.rounds, "\(family)"); XCTAssertLessThanOrEqual(minutes, 12, "\(family)")
            }
            print("VISIT knows \(n), \(due) waiting: " + v.map { "\($0.activity) \($0.items.count) (\($0.minutes) min; \($0.why.words))" }.joined(separator: " | "))
            XCTAssertGreaterThan(Set(family).count, 1); XCTAssertTrue(v.allSatisfy { !$0.why.words.isEmpty && $0.why.words.hasSuffix(".") })
        }
    }

    func testTheSameAnswerToTheSameQuestion() {
        let l = knows(300, due: 30)
        let first = LanguagePlanner.visit(study(l), minutes: 40, at: on(10), calendar: cal)
        for _ in 0..<3 { XCTAssertEqual(LanguagePlanner.visit(study(l), minutes: 40, at: on(10), calendar: cal), first) }
        let read = try! LanguageLearner.read(l.data())
        XCTAssertEqual(LanguagePlanner.visit(study(read), minutes: 40, at: on(10), calendar: cal), first, "also after it was saved")
    }

    func testPutAwayAFewTimesItComesLess() {
        var s = study(knows(600))
        let a = next(s).step!
        s.skip(a, at: on(10)); s.skip(a, at: on(10))
        XCTAssertNotEqual(next(s).step?.activity, a.activity)
    }

    func testOnlyWhatWorksHere() {
        XCTAssertEqual(study(phone: everything).possible.map(\.id), ["meet", "recognise", "recall", "hear", "say", "write", "read", "talk"])
        XCTAssertEqual(study(phone: [.finger]).possible.map(\.id), ["meet", "recognise", "recall"], "no voice, no strokes, no model")
        let es = LanguagePacks.pack("es")!
        XCTAssertEqual(LanguageStudy(es, words: Self.words, phone: everything).possible.map(\.id), ["meet", "recognise", "recall", "hear", "say", "read", "talk"], "no tones and no characters in Spanish")
        XCTAssertEqual(LanguageStudy(LanguagePacks.pack("ja")!, words: Self.words, phone: everything).possible.map(\.id), ["meet", "recognise", "recall", "hear", "say", "write", "read", "talk"])
        // in a list of all of them what a language has nothing of isn't there, and what's missing just now is
        let all = LanguageActivity.all + [.sayTones, .trace, .accent], some = LanguageStudy(es, words: Self.words, phone: [.voice, .finger], activities: all), tones = LanguageStudy(zh, words: Self.words, phone: [.voice], activities: all)
        for id in ["write", "trace", "saytones", "accent", "nothing"] { XCTAssertNil(some.can(id), id) }
        XCTAssertEqual(some.can("meet"), true); XCTAssertEqual(some.can("talk"), false); XCTAssertEqual(some.can("say"), false)
        XCTAssertEqual(some.can("hear"), true); XCTAssertEqual(some.can("hear", without: [.voice]), false)
        XCTAssertEqual(tones.can("saytones"), false); XCTAssertEqual(tones.can("write"), false); XCTAssertNil(tones.can("accent"))
        let bare = LanguageStudy(es, phone: []); XCTAssertNil(LanguagePlanner.next(bare).step); XCTAssertEqual(LanguagePlanner.next(bare).why.kind, .needs)
    }

    func testAnotherKindOfThingToDoIsOneValue() {
        // clapping a word's rhythm: needs something no language here has and nobody else knows about
        let clap = LanguageActivity(id: "clap", name: "Clap", called: ["rhythm"], family: "rhythm", side: "rhythm", needs: [["rhythm"], [.microphone]], seconds: 5, task: { item, s in
            s.word(item).map { LanguageTask("clap", item, "rhythm", ask: item.text, answer: "\($0.reading.split(separator: " ").count)") }
        })
        XCTAssertFalse(study(activities: LanguageActivity.all + [clap]).possible.contains { $0.id == "clap" })
        var l = knows(600)
        l.take([LanguageSign(.word("w51"), "rhythm", .met, rank: 51)], at: on(8), calendar: cal)
        var s = LanguageStudy(zh, words: Self.words, learner: l, phone: everything.union(["rhythm"]), activities: LanguageActivity.all + [clap], now: on(10))
        let p = LanguagePlanner.next(s, wish: LanguageWish.read("just some rhythm", s.activities)!, at: on(10), calendar: cal)
        XCTAssertEqual(p.step?.activity, "clap"); XCTAssertEqual(p.step?.items, [.word("w51")]); XCTAssertEqual(s.tasks(p.step!).first?.answer, "1")
        s.finish(p.step!, [LanguageResult("clap", .word("w51"), "rhythm", .right, at: on(10))], seconds: 20, at: on(10), calendar: cal)
        XCTAssertGreaterThan(s.known(.word("w51"), "rhythm", at: on(10)).chance, 0.5); XCTAssertEqual(s.learner.done.last?.family, "rhythm")
    }

    func testWishesInPlainWords() {
        func w(_ t: String) -> LanguageWish? { LanguageWish.read(t) }
        XCTAssertEqual(w("I have five minutes")?.minutes, 5); XCTAssertEqual(w("I've only got 10 min")?.minutes, 10); XCTAssertEqual(w("half an hour today")?.minutes, 30); XCTAssertEqual(w("I have an hour")?.minutes, 60); XCTAssertEqual(w("just a few minutes")?.minutes, 5)
        XCTAssertEqual(w("Something easier, please")?.ease, -1); XCTAssertEqual(w("this is too easy")?.ease, 1)
        XCTAssertEqual(w("only reading today")?.only, ["read"]); XCTAssertEqual(w("Let's talk")?.only, ["talk"]); XCTAssertEqual(w("cards")?.only, ["recognise"])
        XCTAssertEqual(w("no writing please")?.without, ["write"]); XCTAssertEqual(w("no new words today")?.new, false); XCTAssertEqual(w("teach me something new")?.new, true)
        XCTAssertEqual(w("can we talk about the weather today")?.about, "the weather"); XCTAssertEqual(w("a story about two cats")?.about, "two cats")
        XCTAssertNil(w("What does 天气 mean?")); XCTAssertNil(w("Why is it 两 and not 二?")); XCTAssertNil(w("")); XCTAssertNil(w("I read that book last year and it was great"))
        let both = LanguageWish(only: ["read"]).and(w("I have five minutes")!)
        XCTAssertEqual(both.only, ["read"]); XCTAssertEqual(both.minutes, 5); XCTAssertEqual(both.and(LanguageWish(without: ["read"])).only, [])
    }

    func testTasksForAWord() {
        let s = study(knows(600)), w = LanguageItem.word("w300")
        let t = LanguageActivity.recognise.task(w, s)!
        XCTAssertEqual(t.choices.count, 4); XCTAssertEqual(Set(t.choices).count, 4); XCTAssertTrue(t.choices.contains("thing300")); XCTAssertEqual(LanguageActivity.recognise.task(w, s), t, "the same four every time")
        XCTAssertEqual(LanguageTasks.judge("thing300", t, zh), .right); XCTAssertEqual(LanguageTasks.judge("thing301", t, zh), .wrong)
        let h = LanguageActivity.hear.task(w, s)!; XCTAssertEqual(h.ask, ""); XCTAssertEqual(h.say, "w300"); XCTAssertEqual(h.side, .sound)
        XCTAssertNil(LanguageActivity.recognise.task(.word("nowhere"), s))

        let real = LanguageStudy(zh, words: LanguageTextTests.some, phone: everything)
        let r = LanguageActivity.recall.task(.word("天气"), real)!
        XCTAssertEqual(r.ask, "weather")
        for (said, how) in [("天气", LanguageResult.How.right), ("天氣", .right), ("tiānqì", .right), ("tian1 qi4", .right), ("tianqi", .almost), ("tiánqì", .almost), ("车站", .wrong), ("", .wrong)] { XCTAssertEqual(LanguageTasks.judge(said, r, zh), how, said) }
        let open = LanguageTask("say it in English", .word("车"), .meaning, ask: "车", answer: "car", also: ["to drive a vehicle"])
        XCTAssertEqual(LanguageTasks.judge("a car", open, zh), .right); XCTAssertNil(LanguageTasks.judge("bus", open, zh), "somebody has to say")
        let es = LanguagePacks.pack("es")!
        let cafe = LanguageTask("recall", .word("camión"), .meaning, ask: "lorry", answer: "camión")
        XCTAssertEqual(LanguageTasks.judge("camion", cafe, es), .almost); XCTAssertEqual(LanguageTasks.judge("Camión!", cafe, es), .right); XCTAssertEqual(LanguageTasks.judge("cambión", cafe, es), .almost); XCTAssertEqual(LanguageTasks.judge("coche", cafe, es), .wrong)
    }

    // MARK: odd states

    func testWhatCantBeAskedHereHoldsNothingUp() {
        // sixty characters wait to be written, and nothing can be written here
        var l = knows(600)
        l.take((0..<60).map { LanguageSign(LanguageItem(.character, "字\($0)"), .writing, .met) }, at: on(8), calendar: cal)
        XCTAssertEqual(study(l).due(at: on(10)).count, 60)
        let s = study(l, phone: [.strokes])
        XCTAssertEqual(next(s).step?.activity, "meet"); XCTAssertEqual(next(s).why.words, "Nothing is waiting, so there's room for new ones.")
        XCTAssertEqual(s.due(at: on(10)), []); XCTAssertFalse(LanguageTeacher.today(s, at: on(10), calendar: cal).contains { $0.contains("come back") })
    }

    func testAClockThatWasWrong() {
        // for five days it said April, now it's March again
        var l = knows(600)
        for d in 40...44 {
            l.take((0..<10).map { LanguageSign(.word("w\(1000 + d * 10 + $0)"), .meaning, .met, rank: 1000 + d * 10 + $0) }, at: on(Double(d)), calendar: cal)
            l.finished(LanguageDone("meet", family: "words", at: on(Double(d)), seconds: 60, count: 10)); l.finished(LanguageDone("read", family: "reading", at: on(Double(d), 11), seconds: 300))
        }
        var s = study(l, phone: [])
        let p = next(s)
        XCTAssertEqual(p.why.words, "50 words have come back.", "their day would be in April")
        s.finish(p.step!, p.step!.items.map { LanguageResult(p.step!.activity, $0, .meaning, .right, at: on(10)) }, seconds: 60, at: on(10), calendar: cal)
        XCTAssertEqual(s.due(at: on(10)).count, 38); XCTAssertEqual(s.learner.mark(p.step!.items[0])?.recall.due, cal.date(byAdding: .day, value: 3, to: cal.startOfDay(for: on(10))), "and from now on they're on time")
        // rounds from April neither tire anybody nor use up the day's new words
        l.take((0..<50).map { LanguageSign(.word("w\(1400 + $0)"), .meaning, .claimed(true), rank: 1400 + $0) }, at: on(10), calendar: cal)
        XCTAssertEqual(next(study(l, phone: [])).step?.activity, "meet")
    }

    func testEnoughOfOneKindIsSaidTruthfully() {
        // no voice, no model: cards are all there is
        var s = study(knows(600, due: 60), phone: []), v = LanguageVisit(s, hasModel: false, at: on(10), calendar: cal), at = on(10)
        var m = v.open(s, at: at, calendar: cal), n = 0
        while let x = m.step, n < 9 { n += 1; at += 70; m = v.finished(x, x.items.map { LanguageResult(x.activity, $0, .meaning, .right, at: at) }, seconds: 70, &s, at: at, calendar: cal) }
        XCTAssertEqual(n, LanguagePlanner.rounds); XCTAssertEqual(v.plan?.why, LanguageWhy(.enough, "That's enough of one kind for now. 24 words are still waiting."))
        let more = v.say("go on", &s, at: at, calendar: cal)
        XCTAssertTrue(more.begins, "whoever wants to, may"); XCTAssertEqual(more.step?.items.count, 12)
        XCTAssertEqual(next(study(knows(600, due: 1), phone: []), .init(without: ["words"])).why.words, "There's nothing else now. 1 word is still waiting.")
    }

    func testWordsTheyKnewAlreadyArentNewOnes() {
        // somebody who skipped the start and knows a lot: ten times "I know this one"
        var s = study(LanguageLearner("zh-Hans"), phone: [])
        for i in 0..<3 {
            let x = next(s, at: on(1, 10 + Double(i))).step
            XCTAssertEqual(x?.activity, "meet", "round \(i)")
            guard let x else { break }
            s.finish(x, x.items.map { LanguageResult("meet", $0, .meaning, .known, at: on(1, 10 + Double(i))) }, seconds: 20, at: on(1, 10 + Double(i)), calendar: cal)
        }
        XCTAssertGreaterThan(s.size, 40)
    }

    func testTimeRunsOut() {
        var s = study(knows(600, due: 200)), v = LanguageVisit(s, hasModel: false, at: on(10), calendar: cal), at = on(10), n = 0
        _ = v.open(s, at: at, calendar: cal)
        var m = v.say("I have five minutes", &s, at: at, calendar: cal)
        while let x = m.step, n < 20 {
            n += 1; XCTAssertLessThanOrEqual(Double(x.minutes) * 60, on(10).addingTimeInterval(330).timeIntervalSince(at), "it fits into what's left")
            at += Double(x.minutes) * 60; m = v.finished(x, x.items.map { LanguageResult(x.activity, $0, .meaning, .right, at: at) }, seconds: Double(x.minutes) * 60, &s, at: at, calendar: cal)
        }
        XCTAssertEqual(at.timeIntervalSince(on(10)), 300, accuracy: 31); XCTAssertEqual(v.plan?.why.words, "Your 5 minutes are up."); XCTAssertTrue(m.plain.hasSuffix("Your 5 minutes are up."))
        XCTAssertTrue(v.say("more", &s, at: at, calendar: cal).begins, "unless they want to go on"); XCTAssertNil(v.wish.minutes)
        XCTAssertEqual(v.say("two more minutes", &s, at: at, calendar: cal).step?.minutes, 1); XCTAssertEqual(v.wish.minutes, 2)
        XCTAssertEqual(LanguageWish.read("I have 9223372036854775807 hours")?.minutes, 180)
    }
}
