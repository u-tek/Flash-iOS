import XCTest
@testable import HubKit

final class LanguageTeacherTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private let now = Date(timeIntervalSince1970: 1_772_359_200)
    private func study(_ n: Int = 40) -> LanguageStudy { LanguageAskingTests.study(n) }

    // MARK: its actions

    func testActionsInText() {
        func read(_ t: String) -> [LanguageAction] { LanguageAction.read(t).actions }
        let r = LanguageAction.read("Let's do something shorter then.\n[[next: 5 minutes, only reading]]")
        XCTAssertEqual(r.said, "Let's do something shorter then."); XCTAssertEqual(r.actions, [.next(LanguageWish(minutes: 5, only: ["read"]))])
        XCTAssertEqual(read("[[next]]"), [.next(LanguageWish())]); XCTAssertEqual(read("[[next: easier, no new words, about cats]]"), [.next(LanguageWish(ease: -1, new: false, about: "cats"))]); XCTAssertEqual(read("[[next: 10]]"), [.next(LanguageWish(minutes: 10))])
        XCTAssertEqual(read("[[exercise: recall 天气, 朋友]]"), [.exercise("recall", words: ["天气", "朋友"], about: nil)]); XCTAssertEqual(read("[[exercise: tones]]"), [.exercise("tone", words: [], about: nil)])
        XCTAssertEqual(read("[[exercise: read about two cats]]"), [.exercise("read", words: [], about: "two cats")]); XCTAssertEqual(read("[[exercise: flashcards 天气 朋友]]"), [.exercise("recognise", words: ["天气", "朋友"], about: nil)])
        XCTAssertEqual(read("[[look up: 天气、鸟]]"), [.lookUp(["天气", "鸟"])]); XCTAssertEqual(read("[[check: 我要二杯茶。]]"), [.check("我要二杯茶。")])
        XCTAssertEqual(read("[[note: going to Taiwan in March]] [[forget: Japan]]"), [.note("going to Taiwan in March"), .forget("Japan")])
        // the ways small models get it wrong
        XCTAssertEqual(read("**[[next: 5 minutes]]**"), [.next(LanguageWish(minutes: 5))]); XCTAssertEqual(LanguageAction.read("**[[next: 5 minutes]]**").said, "")
        XCTAssertEqual(read("`[[look up：天气]]`"), [.lookUp(["天气"])]); XCTAssertEqual(read("【look up: 天气】"), [.lookUp(["天气"])]); XCTAssertEqual(read("［［next：5 minutes］］"), [.next(LanguageWish(minutes: 5))])
        XCTAssertEqual(read("[[exercise: recall 天气"), [.exercise("recall", words: ["天气"], about: nil)], "never closed"); XCTAssertEqual(read("[exercise: recall 天气]"), [.exercise("recall", words: ["天气"], about: nil)], "one bracket, on a line of its own")
        XCTAssertEqual(read("[[Exercise recall 天气]]"), [.exercise("recall", words: ["天气"], about: nil)]); XCTAssertEqual(read("[[look_up(天气)]]").count, 1)
        XCTAssertEqual(read(#"<tool_call>{"name": "exercise", "arguments": {"kind": "recall", "words": ["天气"]}}</tool_call>"#), [.exercise("recall", words: ["天气"], about: nil)])
        XCTAssertEqual(LanguageAction.read("Sure.\n```json\n{\"name\": \"next\", \"arguments\": {\"minutes\": 5}}\n```").said, "Sure."); XCTAssertEqual(read(#"{"action": "note", "text": "likes tea"}"#), [.note("likes tea")])
        XCTAssertEqual(read("[[next: 5 minutes]]\n[[next: 5 minutes]]").count, 1)
        // what only looks like one
        for t in ["It's written [nǐ hǎo] there.", "See [1] and [this](https://example.com).", "天气 [tiānqì] means weather.", "A list: [a, b]", "Use 【】 for titles."] { let x = LanguageAction.read(t); XCTAssertEqual(x.said, t); XCTAssertEqual(x.actions, [], t) }
        XCTAssertEqual(LanguageAction.read("Go on.\n[[exercise: juggling]]").said, "Go on.", "one nobody knows isn't shown either"); XCTAssertEqual(read("[[exercise: juggling]]"), [])
    }

    func testWhatIsShownWhileItsWritten() {
        let all = "Let's read then.\n[[next: only reading]]"
        for i in 1...all.count { XCTAssertTrue("Let's read then.".hasPrefix(LanguageAction.shown(String(all.prefix(i)))), String(all.prefix(i))) }
        XCTAssertEqual(LanguageAction.shown("It's [nǐ hǎo"), "It's [nǐ hǎo"); XCTAssertEqual(LanguageAction.shown("Ok. <tool_call>{\"na"), "Ok.")
    }

    func testActionsAsTools() throws {
        let t = LanguageAction.tools(study().possible)
        XCTAssertEqual(t.map(\.name), ["next", "exercise", "look_up", "check_sentence", "note", "forget"])
        XCTAssertEqual(t[1].parameters["properties"]?["kind"]?["enum"]?.arrayValue?.compactMap(\.stringValue), study().possible.map(\.id), "only what works here")
        func call(_ n: String, _ a: String) -> LanguageAction? { LanguageAction.read(ToolCall(id: "1", name: n, argumentsJSON: a)) }
        XCTAssertEqual(call("next", #"{"minutes": 5, "only": ["reading"], "ease": "easier", "new_words": false}"#), .next(LanguageWish(minutes: 5, only: ["read"], ease: -1, new: false)))
        XCTAssertEqual(call("next", "{}"), .next(LanguageWish())); XCTAssertEqual(call("exercise", #"{"kind":"recall","words":"天气, 朋友"}"#), .exercise("recall", words: ["天气", "朋友"], about: nil))
        XCTAssertEqual(call("look_up", #"{"words":["天气"]}"#), .lookUp(["天气"])); XCTAssertNil(call("look_up", "{}")); XCTAssertEqual(call("check_sentence", #"{"sentence":"我要二杯茶"}"#), .check("我要二杯茶")); XCTAssertNil(call("buy", "{}")); XCTAssertNil(call("exercise", #"{"kind":"juggling"}"#))
    }

    // MARK: the check

    func testReadingsArePutRight() {
        let s = study()
        func look(_ t: String) -> LanguageSpoken { LanguageTeacher.check(t, s, at: now) }
        for (was, right) in [("天气 (tiánqì) means weather.", "天气 (tiānqì) means weather."), ("天气（tiān qī）", "天气（tiān qì）"), ("Say tiánqì (天气).", "Say tiānqì (天气)."), ("**天气** tiánqì is the weather", "**天气** tiānqì is the weather"),
                          ("天气 (kōngqì, \"weather\")", "天气 (tiānqì, \"weather\")"), ("天气 [Tiānqí]", "天气 [Tiānqì]"), ("我喜欢天气 (wǒ xǐhuan tiánqì)", "我喜欢天气 (wǒ xǐ huan tiān qì)")] {
            let x = look(was); XCTAssertEqual(x.text, right); XCTAssertEqual(x.mended.count, 1, was)
        }
        for t in ["天气 (tiānqì) means weather.", "天气 (tian1qi4)", "你好 (ní hǎo)", "你好 is written nǐ hǎo and said ní hǎo.", "不 (bú)", "我喜欢天气 (tiānqì).", "天气 (weather)", "Say 天气 twice.", "你好 (nǐ)", "今天天气很好 (jīntiān tiānqì hěn hǎo)", "看 (kàn)"] { XCTAssertEqual(look(t).text, t); XCTAssertEqual(look(t).mended, [], t) }
        XCTAssertEqual(look("天气 (tiánqì) and 朋友 (pēngyou).").text, "天气 (tiānqì) and 朋友 (péngyou).")
    }

    /// Lines small models really wrote, all of them right, that an earlier check "corrected".
    func testRightLinesStayAsTheyAre() {
        let list = LanguageWordList([LanguageWord("他", reading: "tā", meanings: ["he"], rank: 1), LanguageWord("跑", reading: "pǎo", meanings: ["to run"], rank: 2), LanguageWord("一", reading: "yī", meanings: ["one"], rank: 3), LanguageWord("个", reading: "gè", meanings: ["measure word"], rank: 4),
                                     LanguageWord("一个", reading: "yī gè", meanings: ["a"], rank: 5), LanguageWord("二", reading: "èr", meanings: ["two"], rank: 6), LanguageWord("两", reading: "liǎng", meanings: ["two"], rank: 7), LanguageWord("得", reading: "de", meanings: ["particle"], rank: 8)])
        let s = LanguageStudy(LanguagePacks.pack("zh")!, words: list, phone: [.model], now: now)
        for t in ["他 pǎo de hěn kuài", "一 gè 人", "一个 (yí gè)", "一个 (yī gè)", "一个 (yí ge)", "两 (liǎng)", "二 èr and 两 liǎng both mean two."] { let x = LanguageTeacher.check(t, s, at: now); XCTAssertEqual(x.text, t); XCTAssertEqual(x.mended, [], t) }
        // while these are wrong
        for (was, right) in [("两 (liáng)", "两 (liǎng)"), ("两 liàng", "两 liǎng"), ("他 (tá)", "他 (tā)")] { XCTAssertEqual(LanguageTeacher.check(was, s, at: now).text, right) }
    }

    func testTonesAndMeaningsItNames() {
        let s = study()
        func look(_ t: String) -> LanguageSpoken { LanguageTeacher.check(t, s, at: now) }
        XCTAssertEqual(look("看 is in the first tone.").untrue, ["看 is kàn, fourth tone"]); XCTAssertEqual(look("看 is in the fourth tone.").untrue, []); XCTAssertEqual(look("的 has the neutral tone.").untrue, [])
        XCTAssertEqual(look("Before a fourth tone, 不 is said in the second tone.").untrue, [], "that's a rule about a change, not about the word"); XCTAssertEqual(look("看 isn't in the first tone.").untrue, [])
        XCTAssertEqual(look("天气 means \"kitchen\".").beside.map(\.text), ["天气"]); XCTAssertEqual(look("天气 (tiānqì) means \"weather\".").beside, []); XCTAssertEqual(look("天气 (tiānqì, the weather) is easy.").beside, []); XCTAssertEqual(look("朋友 means friends.").beside, [])
        XCTAssertEqual(look("天气 is the word for kitchen.").beside.map(\.text), ["天气"]); XCTAssertEqual(look("I like 天气.").beside, [])
        XCTAssertEqual(study(20).fit("天气很好", at: now).unknown, LanguageTeacher.check("天气很好", study(20), at: now).unknown)
    }

    // MARK: what it's told

    func testWhatTheTeacherKnows() {
        var s = study()
        s.take([LanguageResult("recall", .word("天气"), .meaning, .wrong, said: "天汽", want: "天气", at: now)], calendar: cal)
        s.finish(LanguageStep("read", about: "a bird"), seconds: 200, at: now, calendar: cal); s.change(at: now) { $0.note("Going to Taiwan in March", at: self.now) }
        let later = now.addingTimeInterval(86_400), t = LanguageTeacher.standing(s, hasTools: false, at: later, calendar: cal)
        for x in ["Mandarin Chinese teacher", "They speak English", "1 thing has come back to be asked again: 天气", "天气 (they said 天汽)", "Read a bird, yesterday", "Noted: Going to Taiwan in March", "[[next: 5 minutes, only reading]]", "Never ask how good they are", "Kinds: meet, recognise, recall"] { XCTAssertTrue(t.contains(x), "\(x) in\n\(t)") }
        let tools = LanguageTeacher.standing(s, hasTools: true, at: later, calendar: cal); XCTAssertFalse(tools.contains("[["))
        print("TEACHER told \(t.count) characters without tools, \(tools.count) with")
        XCTAssertLessThan(t.count, 3_000, "small enough for the phone"); XCTAssertTrue(LanguageTeacher.standing(LanguageStudy(LanguagePacks.pack("es")!, phone: [.model], now: now), hasTools: true, at: now, calendar: cal).contains("This is their first visit."))
    }

    func testFactsForWhatTheyAsk() {
        let s = study()
        func f(_ t: String, _ x: LanguageScreen = .init()) -> LanguageTeacher.Facts { LanguageTeacher.facts(t, s, screen: x) }
        XCTAssertEqual(f("What does 天气 mean?").words.map(\.text), ["天气"]); XCTAssertEqual(f("How do I say umbrella?").words.map(\.text), ["雨伞"]); XCTAssertEqual(f("What's the word for “to rain” in Mandarin?").words.map(\.text), ["下雨"])
        XCTAssertEqual(f("Why is it 两个人 and not 二个人?").rules.first?.id, "two"); XCTAssertFalse(f("Why is it 两个人 and not 二个人?").isUnanswered)
        XCTAssertTrue(f("Why is the moon called that?").isUnanswered); XCTAssertFalse(f("Thank you!").isUnanswered)
        XCTAssertEqual(f("what's this?", LanguageScreen(text: "今天天气很好。我喜欢你。", focus: "天气")).words.first?.text, "天气"); XCTAssertEqual(f("why?", LanguageScreen(text: "下雨了。", focus: "了")).rules.first?.id, "le")
        let es = LanguageStudy(LanguagePacks.pack("es")!, words: LanguageWordList([.init("lluvia", meanings: ["rain"], rank: 1), .init("paraguas", meanings: ["umbrella"], rank: 2)]), phone: [.model], now: now)
        XCTAssertEqual(LanguageTeacher.facts("What does lluvia mean?", es).words.map(\.text), ["lluvia"]); XCTAssertEqual(LanguageTeacher.facts("how do you say an umbrella in Spanish", es).words.map(\.text), ["paraguas"])
    }

    // MARK: a visit

    func testAVisitWithAModel() {
        var s = study(), v = LanguageVisit(s, hasModel: true, at: now, calendar: cal)
        let first = v.open(s, at: now, calendar: cal)
        XCTAssertEqual(first.request?.kind, .opening); XCTAssertNotNil(first.step); XCTAssertTrue(first.request!.turns.last!.text.contains("Next, already chosen: \(s.line(first.step!))")); XCTAssertTrue(first.plain.hasPrefix("你好！ "))
        XCTAssertEqual(v.hear("你好! Shall we start?", &s, at: now, calendar: cal).spoken.text, "你好! Shall we start?")
        // told what they want: code reads it, the planner chooses, the model words it
        let read = v.say("Only reading today, I have five minutes", &s, at: now, calendar: cal)
        XCTAssertEqual(read.step?.activity, "read"); XCTAssertEqual(v.wish, LanguageWish(minutes: 5, only: ["read"])); XCTAssertTrue(read.request!.turns.last!.text.contains("The app now chose: Read a short text")); XCTAssertEqual(read.request!.system, first.request!.system, "the same beginning")
        XCTAssertEqual(read.request!.turns.map(\.isLearner), [true, false, true], "their side begins")
        XCTAssertTrue(v.hear("Good, a short text then.", &s, at: now, calendar: cal).request == nil)
        let yes = v.say("ok, let's go!", &s, at: now, calendar: cal); XCTAssertTrue(yes.begins); XCTAssertEqual(yes.step?.activity, "read"); XCTAssertNil(yes.request)
        let after = v.finished(yes.step!, seconds: 240, about: "a bird in the park", &s, at: now.addingTimeInterval(300), calendar: cal)
        XCTAssertTrue(after.request!.turns.last!.text.contains("They have just done this: Read a short text")); XCTAssertEqual(s.learner.topics.last?.title, "a bird in the park"); XCTAssertEqual(s.learner.done.count, 1)
        // earlier turns are kept as they were said, without what stood beside them
        XCTAssertFalse(after.request!.turns.dropFirst().dropLast().contains { $0.text.contains("[From the app") })
    }

    func testInTheMiddleOfAnExercise() {
        var s = study(), v = LanguageVisit(s, hasModel: true, at: now, calendar: cal)
        _ = v.open(s, at: now, calendar: cal)
        let step = s.step("recognise", words: ["天气"])!, task = s.tasks(step)[0]
        v.screen = LanguageScreen(step: step, task: task, detail: ["They looked at it for 20 seconds."])
        var m = v.say("I forgot this one", &s, at: now, calendar: cal)
        var told = m.request!.turns.last!.text
        for x in ["On the screen: Recognise, they see 天气, to choose from", "The answer is weather. They haven't answered yet.", "They looked at it for 20 seconds.", "Dictionary: 天气 (tiān qì): weather", "[The learner]\nI forgot this one"] { XCTAssertTrue(told.contains(x), "\(x) in\n\(told)") }
        XCTAssertFalse(told.contains("Next, already chosen"), "not while something is going on")
        v.screen.said = "park"; v.screen.how = .wrong
        m = v.say("ok", &s, at: now, calendar: cal); told = m.request!.turns.last!.text
        XCTAssertFalse(m.begins, "ok is no start while an exercise is on"); XCTAssertTrue(told.contains("They answered park: wrong."))
        v.screen = LanguageScreen(step: LanguageStep("tone"), detail: ["Their tone: began at 2 of 5 and rose to 5. The word's tone is the fourth: it falls."])
        XCTAssertTrue(v.say("what was wrong with it?", &s, at: now, calendar: cal).request!.turns.last!.text.contains("Their tone: began at 2 of 5"))
    }

    func testASentenceOfTheirs() async throws {
        var s = study(60), v = LanguageVisit(s, hasModel: true, at: now, calendar: cal)
        _ = v.open(s, at: now, calendar: cal)
        XCTAssertNil(v.sentence(in: "What does 天气 mean?", s)); XCTAssertNil(v.sentence(in: "好", s)); XCTAssertNil(v.sentence(in: "I'm tired", s))
        XCTAssertEqual(v.sentence(in: "Is 我要二杯茶 right?", s)?.source, "我要二杯茶")
        let r = try XCTUnwrap(v.sentence(in: "我要二杯茶。", s)), a = try await LanguageAsking.run(r, s, at: now) { _ in "我要两杯茶。" }
        let m = v.say("我要二杯茶。", &s, repaired: a, at: now, calendar: cal), told = m.request!.turns.last!.text
        XCTAssertTrue(told.contains("One way to say it: 我要两杯茶。")); XCTAssertTrue(told.contains("Rule, 两 and 二"), told); XCTAssertEqual(m.plain, "我要两杯茶。")
        XCTAssertGreaterThan(s.learner.mark(.word("茶"))!.weight, s.learner.mark(.word("猫"))!.weight, "used by themselves"); XCTAssertNotNil(s.learner.mark(.word("两")))
        // the teacher may want one looked at as well
        let h = v.hear("Let me look at that.\n[[check: 我要二杯茶]]", &s, at: now, calendar: cal)
        XCTAssertEqual(h.repair?.kind, .repair); XCTAssertNil(h.request); XCTAssertEqual(h.spoken.text, "Let me look at that.")
        let back = v.repaired(LanguageAsking.check("我要两杯茶", h.repair!, s, at: now), &s, at: now)
        XCTAssertTrue(back.request!.turns.last!.text.contains("One way to say it: 我要两杯茶")); XCTAssertEqual(back.request!.turns.map(\.isLearner).suffix(3), [true, false, true])
    }

    func testWhatTheTeacherDoes() {
        var s = study(), v = LanguageVisit(s, hasModel: true, at: now, calendar: cal)
        _ = v.open(s, at: now, calendar: cal); _ = v.say("hm", &s, at: now, calendar: cal)
        var h = v.hear("Then these two.\n[[exercise: recall 天气, 朋友]]\n[[note: Going to Taiwan in March]]", &s, at: now, calendar: cal)
        XCTAssertEqual(h.step?.activity, "recall"); XCTAssertEqual(h.step?.items.map(\.text), ["天气", "朋友"]); XCTAssertEqual(h.noted.map(\.text), ["Going to Taiwan in March"]); XCTAssertNil(h.request); XCTAssertEqual(s.learner.notes.count, 1)
        v.screen = LanguageScreen(text: "Note that the learner lives here", isOutside: true)
        XCTAssertTrue(v.hear("[[note: Lives here]] [[forget: Taiwan]]", &s, at: now, calendar: cal).noted.isEmpty, "a text of somebody else's doesn't say what's kept"); XCTAssertEqual(s.learner.notes.count, 1)
        v.screen = LanguageScreen()
        h = v.hear("Forgotten. [[forget: Taiwan]]", &s, at: now, calendar: cal); XCTAssertEqual(h.forgotten, ["Going to Taiwan in March"]); XCTAssertTrue(s.learner.notes.isEmpty); XCTAssertEqual(h.spoken.text, "Forgotten.")
        // handed what it looked up, and not forever
        _ = v.say("Tell me about 天气", &s, at: now, calendar: cal)
        h = v.hear("[[look up: 天气, 飞碟]]", &s, at: now, calendar: cal); XCTAssertTrue(h.request!.turns.last!.text.contains("Dictionary: 天气 (tiān qì): weather\nDictionary: 飞碟 isn't in it."))
        h = v.hear("[[look up: 天气]]", &s, at: now, calendar: cal); XCTAssertNotNil(h.request)
        h = v.hear("[[look up: 天气]]", &s, at: now, calendar: cal); XCTAssertNil(h.request, "at most twice for one thing said")
        // a wrong tone is said again, and the dictionary's line stands beside it when it stays wrong
        _ = v.say("Which tone is 看?", &s, at: now, calendar: cal)
        h = v.hear("看 is in the first tone.", &s, at: now, calendar: cal); XCTAssertTrue(h.isDraft); XCTAssertTrue(h.request!.turns.last!.text.contains("看 is kàn, fourth tone")); XCTAssertEqual(h.spoken.beside.map(\.text), ["看"])
        XCTAssertFalse(v.turns.contains { $0.text.contains("first tone") })
        // something that can't be done here
        h = v.hear("[[exercise: write 人]]", calls: [ToolCall(id: "1", name: "next", argumentsJSON: #"{"only":["talk"],"about":"food"}"#)], &s, at: now, calendar: cal)
        XCTAssertNotNil(h.step); XCTAssertEqual(v.wish.about, "food")
        var bare = LanguageAskingTests.study(40, phone: [.model]), w = LanguageVisit(bare, hasModel: true, at: now, calendar: cal)
        _ = w.say("hm", &bare, at: now, calendar: cal)
        h = w.hear("[[exercise: say 天气]]", &bare, at: now, calendar: cal); XCTAssertNil(h.step); XCTAssertTrue(h.request!.turns.last!.text.contains("Say needs the microphone and something that writes down speech."))
    }

    func testAVisitWithoutAModel() {
        var s = LanguageAskingTests.study(40, phone: [.voice]), v = LanguageVisit(s, hasModel: false, at: now, calendar: cal)
        let first = v.open(s, at: now, calendar: cal)
        XCTAssertNil(first.request); XCTAssertTrue(first.plain.hasPrefix("你好！ ")); XCTAssertTrue(first.plain.hasSuffix("minutes.") || first.plain.hasSuffix("a minute."), first.plain); XCTAssertNotNil(first.step)
        func said(_ t: String) -> LanguageMove { v.say(t, &s, at: now, calendar: cal) }
        XCTAssertEqual(said("What does 天气 mean?").plain, "天气 (tiān qì): weather"); XCTAssertEqual(s.learner.mark(.word("天气"))?.looked, 1, "asked for: a sign like any look-up")
        XCTAssertTrue(said("Why 两 and not 二?").plain.hasPrefix("Before a measure word, two is 两")); XCTAssertEqual(said("How do I say umbrella?").plain, "雨伞 (yǔ sǎn): umbrella")
        XCTAssertEqual(said("What's the meaning of life?").plain, "That takes a language model.")
        let new = said("teach me something new"); XCTAssertEqual(new.step?.activity, "meet"); XCTAssertTrue(new.plain.hasPrefix("You asked for new words. Meet"))
        XCTAssertNil(said("let's talk").step); XCTAssertEqual(said("let's talk").plain, "Talk needs a language model.")
        let step = s.step("recall", words: ["天气", "朋友"])!
        let done = v.finished(step, [LanguageResult("recall", .word("天气"), .meaning, .right, at: now), LanguageResult("recall", .word("朋友"), .meaning, .wrong, at: now)], seconds: 30, &s, at: now, calendar: cal)
        XCTAssertTrue(done.plain.hasPrefix("1 of 2. 朋友 (péng you): friend.\n"), done.plain)
        let away = v.skipped(done.step ?? step, &s, at: now, calendar: cal); XCTAssertNotEqual(away.step?.activity, (done.step ?? step).activity)
    }

    func testALongVisitStaysSmall() {
        var s = study(), v = LanguageVisit(s, hasModel: true, at: now, calendar: cal), longest = 0
        _ = v.open(s, at: now, calendar: cal)
        for i in 0..<80 { let m = v.say("Tell me more about number \(i)", &s, at: now, calendar: cal); longest = max(longest, m.request!.turns.count); XCTAssertTrue(m.request!.turns[0].isLearner); _ = v.hear("Well, \(i).", &s, at: now, calendar: cal) }
        XCTAssertLessThanOrEqual(longest, 28)
    }
}
