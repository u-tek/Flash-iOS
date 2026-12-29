import XCTest
@testable import HubKit

final class LanguageAskingTests: XCTestCase {
    private let zh = LanguagePacks.pack("zh-Hans")!, es = LanguagePacks.pack("es")!
    private let now = Date(timeIntervalSince1970: 1_772_359_200)

    /// Words of the trial's sentences, the most common first.
    static let words = LanguageWordList([
        ("我", "wǒ", "I"), ("的", "de", "of"), ("是", "shì", "to be"), ("不", "bù", "not"), ("了", "le", "(done)"), ("在", "zài", "at"), ("他", "tā", "he"), ("们", "men", "(plural)"), ("们都", "men dōu", ""),
        ("一", "yī", "one"), ("有", "yǒu", "to have"), ("你", "nǐ", "you"), ("很", "hěn", "very"), ("好", "hǎo", "good"), ("说", "shuō", "to say"), ("去", "qù", "to go"), ("看", "kàn", "to look"), ("也", "yě", "also"),
        ("二", "èr", "two"), ("两", "liǎng", "two"), ("个", "gè", "(measure word)"), ("人", "rén", "person"), ("天", "tiān", "day"), ("今天", "jīn tiān", "today"), ("明天", "míng tiān", "tomorrow"), ("昨天", "zuó tiān", "yesterday"),
        ("过", "guò", "to pass"), ("没", "méi", "not"), ("茶", "chá", "tea"), ("杯", "bēi", "cup"), ("要", "yào", "to want"), ("学习", "xué xí", "to study"), ("中文", "zhōng wén", "Chinese"), ("北京", "běi jīng", "Beijing"),
        ("中国", "zhōng guó", "China"), ("喜欢", "xǐ huan", "to like"), ("菜", "cài", "dish"), ("朋友", "péng you", "friend"), ("见面", "jiàn miàn", "to meet"), ("见", "jiàn", "to see"), ("从来", "cóng lái", "always"), ("上海", "shàng hǎi", "Shanghai"),
        ("天气", "tiān qì", "weather"), ("公园", "gōng yuán", "park"), ("鸟", "niǎo", "bird"), ("照片", "zhào piàn", "photo"), ("裤子", "kù zi", "trousers"), ("条", "tiáo", "strip"), ("件", "jiàn", "item"), ("这", "zhè", "this"),
        ("雨伞", "yǔ sǎn", "umbrella"), ("高", "gāo", "tall"), ("下雨", "xià yǔ", "to rain"), ("你好", "nǐ hǎo", "hello"), ("水", "shuǐ", "water"), ("猫", "māo", "cat"),
    ].enumerated().map { (i: Int, w: (String, String, String)) in LanguageWord(w.0, reading: w.1, meanings: w.2.isEmpty ? [] : [w.2], rank: i + 1) })

    /// Somebody who knows the first `n` of them.
    static func study(_ n: Int = 40, _ pack: LanguagePack = LanguagePacks.pack("zh-Hans")!, words: LanguageWordList = LanguageAskingTests.words, phone: Set<LanguageNeed> = [.model, .voice, .microphone, .listener, .finger, .strokes], at: Date = Date(timeIntervalSince1970: 1_772_359_200)) -> LanguageStudy {
        var l = LanguageLearner(pack.id)
        l.take(words.all.map { LanguageSign($0.item, .meaning, .claimed($0.rank! <= n), rank: $0.rank) }, at: at)
        return LanguageStudy(pack, words: words, learner: l, phone: phone, now: at)
    }

    // MARK: what's asked

    func testAStoryStartsWithTheWordsTheyKnow() {
        let s = Self.study(), r = LanguageAsking.story(s, new: [.word("公园"), .word("鸟")], about: "a walk", at: now)
        XCTAssertTrue(r.system.hasPrefix("You write reading practice for someone who is learning Mandarin Chinese. The learner knows only these words:\n我 的 是 不"), "the list first: it can be kept")
        XCTAssertFalse(r.system.contains("公园")); XCTAssertTrue(r.turns[0].text.contains("these 2 new words, each at least once: 公园 (park), 鸟 (bird).")); XCTAssertTrue(r.turns[0].text.contains("about a walk"))
        XCTAssertTrue(r.turns[0].text.contains("no pinyin, ")); XCTAssertTrue(r.turns[0].text.contains("小明"))
        XCTAssertEqual(r.system, LanguageAsking.story(s, new: [.word("猫")], at: now).system, "the same beginning for the next one")
        let one = LanguageAsking.story(s, new: [.word("猫")], at: now); XCTAssertTrue(one.turns[0].text.contains("this new word, at least once: 猫 (cat)."), one.turns[0].text)
        // somebody new, and a language nobody has a list of
        let it = LanguageStudy(LanguagePacks.pack("Italian")!, phone: [.model], now: now), first = LanguageAsking.story(it, at: now)
        XCTAssertTrue(first.system.contains("just beginning")); XCTAssertTrue(first.turns[0].text.contains("in Italian")); XCTAssertFalse(first.turns[0].text.contains("pinyin")); XCTAssertEqual(first.sentences, 4...6)
        XCTAssertLessThan(LanguageAsking.story(s, ease: -1, at: now).sentences.upperBound, LanguageAsking.story(s, ease: 2, at: now).sentences.upperBound)
        XCTAssertLessThanOrEqual(r.maxTokens, 600, "a model that runs on is stopped")
        let c = r.chat(model: "m"); XCTAssertEqual(c.reasoning, .off); XCTAssertTrue(c.lively); XCTAssertEqual(c.messages.map(\.role), [.user]); XCTAssertEqual(c.maxTokens, r.maxTokens)
    }

    func testAStoryIsLookedAtInCode() {
        let s = Self.study(42), r = LanguageAsking.story(s, new: [.word("公园"), .word("鸟"), .word("照片")], at: now)
        let good = LanguageAsking.check("小明在公园看鸟。小明有照片。今天很好。", r, s, at: now)
        XCTAssertEqual(good.troubles, []); XCTAssertNil(LanguageAsking.again(r, good, s))
        let other = LanguageAsking.check("**故事**\n小明在公园看鸟。小明喜欢猫，小明喜欢雨伞。", r, s, at: now)
        XCTAssertEqual(other.troubles, [.missing(["照片"]), .unknown(["猫", "雨伞"])]); XCTAssertFalse(other.text.contains("故事"), "a title isn't part of it"); XCTAssertEqual(other.fit?.unknown, ["猫", "雨伞"])
        let more = LanguageAsking.again(r, other, s)!
        XCTAssertEqual(more.turns.count, 3); XCTAssertEqual(more.turns[1].text, other.text)
        XCTAssertTrue(more.turns[2].text.contains("猫, 雨伞")); XCTAssertTrue(more.turns[2].text.contains("missing: 照片")); XCTAssertEqual(more.system, r.system)
        // readings, thoughts, a fence and a translation go
        XCTAssertEqual(LanguageAsking.check("<think>hm</think>```\nHere is your story:\n今天（jīntiān）天气很好。\n\nTranslation: The weather is good today.\n```", r, s, at: now).text, "今天天气很好。")
        XCTAssertEqual(LanguageAsking.check("", r, s, at: now).troubles, [.empty]); XCTAssertEqual(LanguageAsking.check("<think>and on and on", r, s, at: now).troubles, [.empty])
        XCTAssertEqual(LanguageAsking.check("Once upon a time there was a bird.", r, s, at: now).troubles, [.otherLanguage])
        // far too long, and cut off in the middle
        let long = LanguageAsking.check(String(repeating: "今天很好。", count: 36) + "小明在", r, s, at: now)
        XCTAssertTrue(long.troubles.contains(.tooLong(36))); XCTAssertTrue(long.text.hasSuffix("今天很好。"))
    }

    func testAskedOnceMoreAndTheBetterOneIsKept() async throws {
        let s = Self.study(42), r = LanguageAsking.story(s, new: [.word("公园")], at: now)
        actor Model { var said: [String]; var heard: [LanguageRequest] = []; init(_ s: [String]) { said = s }; func ask(_ r: LanguageRequest) throws -> String { heard.append(r); if said.isEmpty { throw URLError(.timedOut) }; return said.removeFirst() } }
        func run(_ said: [String], _ r: LanguageRequest) async throws -> (LanguageAnswer, Int) { let m = Model(said); let a = try await LanguageAsking.run(r, s, at: now) { try await m.ask($0) }; return (a, await m.heard.count) }
        let bad = "小明喜欢猫。小明喜欢雨伞。", better = "小明在公园喜欢猫。", good = "小明在公园。今天很好。"
        var x = try await run([good], r); XCTAssertEqual(x.0.text, good); XCTAssertEqual(x.1, 1, "good enough: not asked again")
        x = try await run([bad, better], r); XCTAssertEqual(x.0.text, better); XCTAssertEqual(x.1, 2, "once more, never twice")
        x = try await run([better, bad], r); XCTAssertEqual(x.0.text, better, "the repair was worse: the first stays")
        x = try await run([bad], r); XCTAssertEqual(x.0.text, bad, "the second didn't come: the first is still something")
        x = try await run(["", good], r); XCTAssertEqual(x.0.text, good, "an empty one is asked for again"); XCTAssertEqual(x.1, 2)
        x = try await run(["", ""], r); XCTAssertFalse(x.0.isUsable)
        do { _ = try await run([], r); XCTFail("nothing came at all") } catch {}
    }

    // MARK: a talk

    func testAPartnerInATalk() {
        let s = Self.study(), scene = zh.scene("restaurant")
        let first = LanguageAsking.reply(s, scene: scene, turns: [], at: now)
        XCTAssertTrue(first.system.hasPrefix("The learner knows only these words:")); XCTAssertTrue(first.system.contains("You are a friendly waiter")); XCTAssertEqual(first.turns.count, 1)
        let r = LanguageAsking.reply(s, scene: scene, turns: [.init(isLearner: false, "你好！"), .init(isLearner: true, "我要二杯茶，我喜欢猫。")], isLast: true, at: now)
        XCTAssertEqual(r.system, first.system, "the same beginning all the way"); XCTAssertEqual(r.turns.prefix(1), first.turns.prefix(1)); XCTAssertTrue(r.turns.last!.text.contains("say goodbye"))
        let a = LanguageAsking.check("好的，两杯茶，还有猫（māo）！服务员说：谢谢。", r, s, at: now)
        XCTAssertFalse(a.fit!.unknown.contains("猫"), "they said it themselves"); XCTAssertFalse(a.fit!.unknown.contains("服务员"), "the scene's own words"); XCTAssertFalse(a.fit!.unknown.contains("谢谢")); XCTAssertFalse(a.text.contains("māo"))
        XCTAssertEqual(LanguageAsking.check("你好！你好！你好！你好！你好！", r, s, at: now).text, "你好！你好！你好！", "it's cut rather than asked again: nobody waits twice in a talk")
        XCTAssertNil(LanguageAsking.again(r, LanguageAsking.check("我喜欢雨伞，你喜欢照片。", r, s, at: now), s))
        XCTAssertNotNil(LanguageAsking.again(r, LanguageAsking.check("", r, s, at: now), s))
        XCTAssertTrue(LanguageAsking.check("茶 means tea. 你要茶吗？", r, s, at: now).isUsable, "a word explained in their own language")
    }

    // MARK: repairs

    func testWhetherSomethingWasWrongIsSeenByComparing() {
        let s = Self.study(60)
        func look(_ said: String, _ came: String) -> LanguageAnswer { LanguageAsking.check(came, LanguageAsking.repair(said, s), s, at: now) }
        func parts(_ a: LanguageAnswer) -> [String] { a.repair!.parts.map { ($0.how == .gone ? "-" : $0.how == .new ? "+" : "") + $0.text } }
        let two = look("我要二杯茶。", "我要两杯茶。"); XCTAssertFalse(two.repair!.isSame); XCTAssertEqual(parts(two), ["我要", "-二", "+两", "杯茶。"]); XCTAssertFalse(two.repair!.mayMeanOther)
        XCTAssertTrue(look("我也喜欢中国菜。", "“我也喜欢中国菜”").repair!.isSame, "a stop or a quote more is no mistake")
        XCTAssertFalse(look("我去看电影明天。", "我明天去看电影。").repair!.mayMeanOther, "it only moved")
        // what the trial's models did: 也 dropped, a place turned into another, 从来不去 for 从来没去过
        XCTAssertTrue(look("我很喜欢也中国菜。", "我很喜欢中国菜。").repair!.mayMeanOther); XCTAssertTrue(look("我去了北京。", "我去了中国。").repair!.mayMeanOther); XCTAssertTrue(look("我从来不去过上海。", "我从来不去上海。").repair!.mayMeanOther)
        XCTAssertFalse(look("我昨天见面了我的朋友。", "我昨天见了我朋友。").repair!.mayMeanOther); XCTAssertFalse(look("我不有茶。", "我没有茶。").repair!.mayMeanOther); XCTAssertFalse(look("他比我很高。", "他比我高。").repair!.mayMeanOther)
        XCTAssertFalse(look("我从来不去过上海。", "我从来没去过上海。").repair!.mayMeanOther)
        // not a repair at all
        XCTAssertEqual(look("我要二杯茶。", "The sentence is correct.").troubles, [.otherLanguage]); XCTAssertEqual(look("我要二杯茶。", "你好！").troubles, [.unreadable]); XCTAssertEqual(look("我要二杯茶。", " ").troubles, [.empty])
        XCTAssertEqual(look("我要二杯茶。", "Corrected: 我要两杯茶。\n二 is wrong here.").text, "我要两杯茶。")
        XCTAssertTrue(LanguageAsking.repair("我要二杯茶。", s).maxTokens < 60); XCTAssertEqual(LanguageAsking.repair("我要二杯茶。", s).temperature, 0)
    }

    func testRepairsInALanguageWithSpaces() {
        let s = LanguageStudy(es, phone: [.model], now: now)
        func look(_ said: String, _ came: String) -> LanguageRepair { LanguageAsking.check(came, LanguageAsking.repair(said, s), s, at: now).repair! }
        XCTAssertEqual(look("Las casa es grande.", "La casa es grande.").parts.map(\.text), ["Las", "La ", "casa es grande."]); XCTAssertFalse(look("Las casa es grande.", "La casa es grande.").mayMeanOther)
        XCTAssertFalse(look("Me gusta los libros.", "Me gustan los libros.").mayMeanOther); XCTAssertFalse(look("Quiero que vienes a mi casa.", "Quiero que vengas a mi casa.").mayMeanOther)
        XCTAssertTrue(look("Hoy no voy a la playa.", "Hoy voy a la playa.").mayMeanOther, "no went missing"); XCTAssertTrue(look("hoy voy a la playa", "Hoy voy a la playa.").isSame)
    }

    // MARK: the rest

    func testARuleIsPutIntoWordsNotMadeUp() {
        let s = Self.study()
        let r = LanguageAsking.explain("Why is it 两个人 and not 二个人?", s)!
        XCTAssertTrue(r.system.contains("Before a measure word, two is 两")); XCTAssertTrue(r.system.contains("add no other rule")); XCTAssertTrue(r.plain.hasPrefix("Before a measure word")); XCTAssertEqual(r.temperature, 0.3)
        XCTAssertNil(LanguageAsking.explain("Why is the moon called 月亮?", s), "no note: nobody makes one up")
        let a = LanguageAsking.check("Before a measure word you say 两 (liáng).", r, s, at: now); XCTAssertEqual(a.text, "Before a measure word you say 两 (liǎng).")
    }

    func testSentencesAndWordsFromAModel() {
        let s = Self.study()
        let r = LanguageAsking.examples(.word("天气"), s, at: now)
        let a = LanguageAsking.check("1. 今天天气很好。 | The weather is good today.\n2. 我喜欢你。 | I like you.\n- 明天的天气不好 (míngtiān) | Tomorrow's weather is bad.", r, s, at: now)
        XCTAssertEqual(a.examples, [.init("今天天气很好。", "The weather is good today."), .init("明天的天气不好", "Tomorrow's weather is bad.")], "the one without the word is left out")
        XCTAssertEqual(LanguageAsking.check("I can't do that.", r, s, at: now).troubles, [.unreadable])

        let it = LanguageStudy(LanguagePacks.pack("Italian")!, phone: [.model], now: now)
        let m = LanguageAsking.check("dormire | to sleep | verb", LanguageAsking.meaning("dorme", in: "Il gatto dorme.", it), it, at: now)
        XCTAssertEqual(m.words, [LanguageWord("dormire", meanings: ["to sleep"], also: ["dorme"], kind: "verb", source: .model)])
        XCTAssertEqual(LanguageAsking.check("sofa", LanguageAsking.meaning("divano", in: "", it), it, at: now).troubles, [.unreadable])
        XCTAssertEqual(LanguageAsking.check("letto | bed", LanguageAsking.meaning("divano", in: "", it), it, at: now).words.first?.text, "divano", "another word's form isn't taken")
        let f = LanguageAsking.check("ciao | hello\nacqua – water\nciao | hi\n**grazie** | thank you", LanguageAsking.firstWords(3, it, at: now), it, at: now)
        XCTAssertEqual(f.words.map(\.text), ["ciao", "acqua", "grazie"]); XCTAssertTrue(f.words.allSatisfy { $0.source == .model })
        // a language nobody has any data for gets going like that
        var t = it; t.change(at: now) { l in f.words.forEach { l.found($0) } }
        XCTAssertEqual(LanguagePlanner.next(t, at: now).step?.activity, "meet")
    }

    func testTheSameForALanguageThatWasMadeUp() {
        let v = LanguagePacks.read(LanguagePackTests.vashti)!
        let w = LanguageWordList(["ბა", "თი", "ლო", "მუ"].enumerated().map { (i: Int, t: String) in LanguageWord(t, reading: ["bá", "tì", "lo", "mú"][i], meanings: ["thing \(i)"], rank: i + 1) })
        let s = LanguageStudy(v, words: w, phone: [.model, .voice, .finger, .strokes], now: now)
        XCTAssertTrue(s.possible.map(\.id).contains("tone")); XCTAssertTrue(s.possible.map(\.id).contains("write"))
        XCTAssertTrue(LanguageAsking.story(s, at: now).turns[0].text.contains("no latin, no translation"))
        XCTAssertEqual(LanguageTeacher.check("ბა (bà) means thing.", s, at: now).text, "ბა (bá) means thing."); XCTAssertEqual(LanguageTeacher.check("ბა (bá)", s, at: now).mended, [])
        XCTAssertEqual(LanguageAsking.reply(s, scene: v.scene("market"), turns: [], at: now).system.contains("a loud fishmonger"), true)
    }

    // MARK: which model

    func testWhichModelIsAsked() {
        func c(_ id: String, _ wit: Double, cloud: Bool = false, ready: Bool = false, speed: Double? = nil) -> AutoModel.Candidate { .init(id: id, place: cloud ? .cloud("x") : .phone, wit: wit, speed: speed, isReady: ready) }
        let four = c("4B", 2), nine = c("9B", 3.17), tiny = c("1B", 0), far = c("cloud", 8, cloud: true)
        let all = [four, nine, tiny, far]
        XCTAssertEqual(LanguageTeacher.model(for: .repair, from: all), "4B"); XCTAssertEqual(LanguageTeacher.model(for: .story, from: all), "9B"); XCTAssertEqual(LanguageTeacher.model(for: .teacher, from: all), "9B")
        XCTAssertNil(LanguageTeacher.model(for: .teacher, from: [far]), "a cloud model only when it was chosen for this"); XCTAssertEqual(LanguageTeacher.model(for: .teacher, from: all, chosen: "cloud"), "cloud"); XCTAssertEqual(LanguageTeacher.model(for: .teacher, from: [four], chosen: "gone"), "4B")
        XCTAssertEqual(LanguageTeacher.model(for: .story, from: [tiny]), "1B"); XCTAssertEqual(LanguageTeacher.model(for: .repair, from: [four, c("9B", 3.17, ready: true)]), "9B", "it's in memory already")
        XCTAssertEqual(LanguageTeacher.model(for: .story, from: [four, c("70B", 6, speed: 1)]), "4B", "slower than one reads")
    }
}
