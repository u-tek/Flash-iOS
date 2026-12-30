import XCTest
@testable import HubKit

/// Words written by hand.
final class DrillTests: XCTestCase {
    static let now = Date(timeIntervalSince1970: 1_772_359_200)
    private let now = DrillTests.now
    static let words: LanguageWordList = {
        let rows = """
        我|wǒ|I|pronoun|;你|nǐ|you|pronoun|;他|tā|he|pronoun|;我们|wǒ men|we|pronoun|;他们|tā men|they|pronoun|;的|de|'s|particle|;了|le|done|particle|;吗|ma|yes or no?|particle|;过|guo|has done before|particle|;得|de|how it's done|particle|
        是|shì|to be|verb|;在|zài|at|preposition|;不|bù|not|adverb|;没|méi|not|adverb|;没有|méi yǒu|not have|verb|;也|yě|also|adverb|;都|dōu|all|adverb|;很|hěn|very|adverb|;比|bǐ|than|preposition|;会|huì|can|verb|;可以|kě yǐ|may|verb|
        昨天|zuó tiān|yesterday|time word|;明天|míng tiān|tomorrow|time word|;每天|měi tiān|every day|time word|;一|yī|one|number|;二|èr|two|number|;两|liǎng|two|number|;三|sān|three|number|;这|zhè|this|pronoun|;那|nà|that|pronoun|
        书|shū|book|noun|本;茶|chá|tea|noun|杯;猫|māo|cat|noun|只;狗|gǒu|dog|noun|只;朋友|péng you|friend|noun|个;老师|lǎo shī|teacher|noun|位;水|shuǐ|water|noun|杯;天气|tiān qì|weather|noun|;学校|xué xiào|school|noun|所;灯|dēng|lamp|noun|盏;桌子|zhuō zi|table|noun|张
        买|mǎi|to buy|verb|;卖|mài|to sell|verb|;喝|hē|to drink|verb|;看|kàn|to look|verb|;去|qù|to go|verb|;喜欢|xǐ huan|to like|verb|;住|zhù|to live|verb|;关|guān|to close|verb|;跑|pǎo|to run|verb|;学习|xué xí|to study|verb|;吃|chī|to eat|verb|
        高|gāo|tall|adjective|;快|kuài|fast|adjective|;冷|lěng|cold|adjective|;好|hǎo|good|adjective|;漂亮|piào liang|pretty|adjective|;本|běn|measure word for books|measure word|;杯|bēi|cup|measure word|;只|zhī|measure word for animals|measure word|;张|zhāng|measure word for flat things|measure word|
        北京|běi jīng|Beijing|name|;什么|shén me|what|pronoun|;谁|shéi|who|pronoun|;为什么|wèi shén me|why|adverb|;有关|yǒu guān|to concern|verb|
        """.split(whereSeparator: { "\n;".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces).components(separatedBy: "|") }
        return LanguageWordList(rows.enumerated().map { i, r in LanguageWord(r[0], reading: r[1], meanings: [r[2]], kind: r[3], with: r[4], rank: i + 1) })
    }()
    static func study(_ drills: [LanguageActivity] = [], knows: Int = 100, phone: Set<LanguageNeed> = [.voice, .microphone, .listener, .finger, .model, .strokes], at: Date = DrillTests.now) -> LanguageStudy {
        let pack = LanguagePacks.pack("zh")!
        var l = LanguageLearner(pack.id)
        l.take(words.all.map { LanguageSign($0.item, .meaning, .claimed($0.rank! <= knows), rank: $0.rank) }, at: at)
        return LanguageStudy(pack, words: words, learner: l, phone: phone, activities: LanguageActivity.all + drills, now: at)
    }
    private let s = DrillTests.study()
    private func x(_ t: String, _ m: String = "…") -> DrillSentence { DrillSentence(t, meaning: m) }

    // MARK: tones

    func testTheEarOnlyAsksWhatCanBeHeard() {
        let sounds = DrillSounds(s.pack, s.words), ear = DrillEar(sounds, s, at: now)
        XCTAssertFalse(sounds.isEmpty)
        let round = ear.round(12, seed: 3)
        XCTAssertGreaterThan(round.count, 4)
        for q in round {
            XCTAssertEqual(q.choices[q.right].tones, ToneWord(q.word.reading, of: q.word.text, s.pack)!.syllables.map(\.said), q.word.text)
            XCTAssertEqual(Set(q.choices.map(\.tones)).count, q.choices.count, "each sounds another way")
            // two third tones are said 2 3
            XCTAssertFalse(q.choices.contains { $0.tones == [3, 3] })
            XCTAssertTrue(q.choices.allSatisfy { !$0.curves.isEmpty })
        }
        XCTAssertEqual(ear.round(12, seed: 3), round, "the same seed, the same round")
        XCTAssertNil(ear.question(.word("的")), "a light one isn't asked for")
        let named = LanguageActivity.all + [.sayTones, .ear(sounds)]
        XCTAssertEqual(LanguageAction.read("[[exercise: tones]]", named).actions, [.exercise("ear", words: [], about: nil)])
        XCTAssertEqual(LanguageWish.read("I want to practise tones", named)?.only.contains("ear"), true)
    }

    func testTheEarKnowsWhatWentWrong() throws {
        var s = self.s
        XCTAssertFalse(DrillToneMix(s, at: now).isTheirs)
        XCTAssertEqual(DrillToneMix(s, at: now).pairs.first, .init(2, 3))
        s.take((0..<4).map { LanguageResult("say", .word("买"), .tone, .wrong, said: "4", want: "3", at: now.addingTimeInterval(Double($0))) })
        XCTAssertEqual(DrillToneMix(s, at: now.addingTimeInterval(60)).pairs.first, .init(3, 4), "said wrong counts for what's heard")
        let q = try XCTUnwrap(DrillEar(DrillSounds(s.pack, s.words), s, at: now).question(.word("买"))), wrong = q.choices.indices.first { $0 != q.right }!
        XCTAssertEqual(q.choices[wrong].word?.text, "卖", "the other word with other tones")
        XCTAssertEqual(q.result(wrong, seconds: 2).side, .tone); XCTAssertEqual(q.result(wrong, seconds: 2).how, .wrong); XCTAssertEqual(q.result(q.right).how, .right)
        XCTAssertEqual(q.result(wrong).want, "3")
    }

    func testTheEarLeavesOutWhatsSaidLightlyOrCalledOut() {
        let words = LanguageWordList([("看见", "kàn jiàn"), ("父亲", "fù qīn"), ("慢慢", "màn màn"), ("嘿", "hēi"), ("嘘", "xū"), ("山", "shān"), ("学习", "xué xí")].enumerated().map { LanguageWord($1.0, reading: $1.1, meanings: ["…"], kind: "noun", rank: $0 + 1) })
        XCTAssertEqual(DrillSounds(s.pack, words).all.map(\.word.text), ["山", "学习"])
    }

    // MARK: pieces

    private func syllable(_ l: String, _ tone: Int) -> WordsSyllable { WordsSyllable(l, tone) }

    private static let family = LanguageWordList([("妈", "mā", "mum"), ("马", "mǎ", "horse"), ("女", "nǚ", "woman"), ("京", "jīng", "capital")].enumerated().map { LanguageWord($1.0, reading: $1.1, meanings: [$1.2], kind: "noun", rank: $0 + 1) })

    func testACharacterComesApart() throws {
        let words = Self.family, parts = try WordsParts(WordsBox(data: WordsSample.parts)), s = LanguageStudy(LanguagePacks.pack("zh")!, words: words)
        let p = DrillPieces(parts, nil, words), a = try XCTUnwrap(p.apart("妈", s))
        XCTAssertEqual(a.pieces[1].sound, .otherTone); XCTAssertEqual(a.pieces[1].reading, "mǎ"); XCTAssertEqual(a.pieces[1].gloss, "horse")
        XCTAssertEqual(a.pieces.map(\.text), ["女", "马"]); XCTAssertEqual(a.pieces.map(\.role), [.meaning, .sound]); XCTAssertTrue(a.isSideways)
        XCTAssertTrue(a.pieces.allSatisfy { $0.strokes.isEmpty }, "without the strokes nothing is claimed about them")
        XCTAssertNil(p.apart("女", s), "a picture has no pieces"); XCTAssertNil(p.apart("天", s))
        XCTAssertNil(p.missing("妈", s), "too few others to choose from")
        XCTAssertEqual(p.toTakeApart(s), [], "only what they know")
        XCTAssertEqual(DrillNear.of(syllable("ma", 3), syllable("ma", 1)), .otherTone)
        XCTAssertFalse(DrillNear.of(syllable("gong", 1), syllable("jiang", 1)).isAlike)
    }

    func testAPieceOnlyGetsAPartThatHoldsToday() throws {
        let p = DrillPieces(try WordsParts(WordsBox(data: WordsSample.parts)), nil, Self.family)
        func c(_ x: String, _ meaning: String, _ sound: String) -> WordsCharacter { .init(text: x, parts: [meaning, sound], shape: "⿰", radical: meaning, how: .meaningAndSound, story: "", meaningPart: meaning, soundPart: sound, isIn: [], meaning: "") }
        // 又 took the place of a piece for the sound, and 就 isn't sure at all
        XCTAssertEqual(p.role("手", c("拿", "手", "合")), .meaning); XCTAssertEqual(p.role("合", c("拿", "手", "合")), .neither)
        XCTAssertEqual(p.role("京", c("就", "京", "尤")), .neither); XCTAssertEqual(p.role("尤", c("就", "京", "尤")), .neither)
        XCTAssertEqual(p.role("冫", c("净", "冫", "争")), .neither)
        XCTAssertEqual(p.role("马", c("妈", "女", "马")), .sound)
        XCTAssertEqual(p.role("女", c("嬷", "女", "麼")), .meaning); XCTAssertEqual(p.role("麼", c("嬷", "女", "麼")), .neither, "nobody can say how it's read")
        XCTAssertEqual(p.gloss("行"), "a road"); XCTAssertEqual(p.gloss("王"), "jade"); XCTAssertEqual(p.gloss("王", .neither), "king")
    }

    // MARK: sentences

    func testPutItInHasOneRightPlace() {
        func places(_ w: String, _ t: String) -> [Int]? { DrillSentences.gap(w, in: x(t), s)?.places }
        XCTAssertEqual(places("也", "我也喜欢茶。"), [1]); XCTAssertEqual(places("都", "我们都喜欢茶。"), [1]); XCTAssertEqual(places("本", "我买了三本书。"), [4])
        XCTAssertEqual(places("很", "天气很冷。"), [1]); XCTAssertEqual(places("吗", "你喜欢茶吗？"), [3]); XCTAssertEqual(places("得", "他跑得很快。"), [2])
        XCTAssertEqual(places("了", "我买了书。"), [2, 3], "behind it or at the end"); XCTAssertEqual(places("了", "我买书了。"), [3, 2])
        XCTAssertEqual(places("了", "我买了两本书。"), [2], "at the end it would be about how many so far")
        XCTAssertEqual(places("的", "这是我的书。"), [3])
        // where another place is right too, or it isn't sure
        for (w, t) in [("也", "我明天也去学校。"), ("的", "他是我的朋友。"), ("都", "我都喜欢。"), ("了", "他住了北京。"), ("了", "我不喜欢他了。"), ("也", "我也在学校学习。")] { XCTAssertNil(places(w, t), t) }
        XCTAssertNil(DrillSentences.gap("也", in: x("我也喜欢茶。", ""), s), "the meaning is part of the question")
        let g = DrillSentences.gap("也", in: x("我也喜欢茶。"), s)!
        XCTAssertEqual(g.text(1), "我也喜欢茶。"); XCTAssertEqual(g.result(3).how, .wrong); XCTAssertEqual(g.result(1).item, .word("也")); XCTAssertEqual(g.result(1).side, .use); XCTAssertEqual(g.rule, "ye")
    }

    func testOneTooMany() {
        func extra(_ w: String, _ t: String, _ m: String = "…") -> String? { DrillSentences.extra(w, in: x(t, m), s).map { e in e.words.enumerated().map { $0 == e.extra ? "[\($1)]" : $1 }.joined() } }
        XCTAssertEqual(extra("很", "他比我高。"), "他比我[很]高"); XCTAssertEqual(extra("的", "我买书。"), "我[的]买书"); XCTAssertEqual(extra("吗", "这是什么？"), "这是什么[吗]")
        XCTAssertEqual(extra("了", "我没买书。", "I didn't buy a book."), "我没买[了]书"); XCTAssertNil(extra("了", "我没买书。", "I'm without a book"), "only where it's surely not done")
        XCTAssertEqual(extra("也", "我也喜欢茶。"), "我也喜欢[也]茶")
        XCTAssertNil(extra("的", "我是老师。")); XCTAssertNil(extra("很", "我喜欢茶。"), "that can be said"); XCTAssertNil(extra("吗", "你喜欢茶？"))
        let e = DrillSentences.extra("很", in: x("他比我高。"), s)!
        XCTAssertEqual(e.result(3).how, .right); XCTAssertEqual(e.result(1).how, .wrong); XCTAssertEqual(e.rule, "bi")
    }

    func testBuildAcceptsWhatIsJustAsGood() throws {
        let o = try XCTUnwrap(DrillSentences.order(x("我昨天买了书。"), s))
        XCTAssertEqual(o.tiles.sorted(), ["我", "昨天", "买", "了", "书"].sorted()); XCTAssertNotEqual(o.tiles, o.right[0])
        XCTAssertEqual(o.judge(["昨天", "我", "买", "了", "书"]), .right); XCTAssertEqual(o.judge(["昨天", "我", "买", "书", "了"]), .right)
        XCTAssertEqual(o.judge(["我", "买", "了", "书", "昨天"]), .wrong); XCTAssertNil(o.judge(["书", "我", "昨天", "买", "了"]), "it may be said")
        XCTAssertEqual(o.result(["书", "我", "昨天", "买", "了"], .word("书")).how, .almost)
        let p = try XCTUnwrap(DrillSentences.order(x("我去过学校了。"), s))
        XCTAssertFalse(p.right.contains { $0.joined().contains("了过") }); XCTAssertEqual(p.judge(["我", "去", "了", "过", "学校"]), .wrong)
        let q = try XCTUnwrap(DrillSentences.order(x("我每天都喝茶。"), s))
        XCTAssertNil(q.judge(["我", "都", "每天", "喝", "茶"])); XCTAssertEqual(q.judge(["每天", "我", "都", "喝", "茶"]), .right)
        XCTAssertNil(DrillSentences.order(x("我住在北京。"), s)); XCTAssertEqual(DrillSentences.order(x("我没有关灯。"), s)?.right[0], ["我", "没有", "关", "灯"]); XCTAssertNil(DrillSentences.order(x("我去，他不去。"), s))
    }

    func testWhatsRightInTwoWaysIsRightInBoth() throws {
        XCTAssertEqual(DrillSentences.gap("也", in: x("他也跑得很快。"), s)?.places, [1, 3], "他跑得也很快"); XCTAssertEqual(DrillSentences.gap("都", in: x("他们都跑得很快。"), s)?.places, [1, 3])
        XCTAssertEqual(DrillSentences.order(x("他们都跑得很快。"), s)?.judge(["他们", "跑", "得", "都", "很", "快"]), .right)
        XCTAssertEqual(DrillSentences.order(x("你为什么喜欢茶？"), s)?.judge(["为什么", "你", "喜欢", "茶"]), .right)
        let two = try XCTUnwrap(DrillSentences.order(x("我买了两本书。"), s))
        XCTAssertNil(two.judge(["我", "买", "两", "本", "书", "了"]), "said of something else"); XCTAssertEqual(two.judge(["两", "本", "书", "我", "买", "了"]), .wrong)
        let cold = try XCTUnwrap(DrillSentences.order(x("昨天天气很冷。"), s))
        XCTAssertEqual(cold.judge(["天气", "昨天", "很", "冷"]), .right); XCTAssertEqual(cold.judge(["天气", "很", "昨天", "冷"]), .wrong)
        let teacher = try XCTUnwrap(DrillSentences.order(x("他是我的老师。"), s))
        XCTAssertNil(teacher.judge(["我", "的", "老师", "是", "他"])); XCTAssertEqual(DrillSentences.order(x("朋友是一位老师。"), s)?.judge(["一", "位", "老师", "是", "朋友"]) ?? .wrong, .wrong)
    }

    func testASentenceNobodyWouldSayIsLeftOut() {
        for t in ["我没喜欢茶。", "我从来没喝茶。", "这是什么吗？"] { XCTAssertNil(DrillParse.read(t, s), t) }
        XCTAssertNotNil(DrillParse.read("我没喜欢过茶。", s))
        // what it means has to be what it says
        func fits(_ t: String, _ m: String) -> Bool { DrillParse.read(t, s).map { DrillSentences.isMeant($0, m) } ?? false }
        XCTAssertTrue(fits("你喜欢茶吗？", "Do you like tea?")); XCTAssertFalse(fits("你喜欢茶吗？", "What do you like?")); XCTAssertFalse(fits("你喜欢茶。", "Do you like tea?"))
        XCTAssertTrue(fits("我不喜欢茶。", "I don’t like tea.")); XCTAssertFalse(fits("我不喜欢茶。", "I like tea.")); XCTAssertFalse(fits("我喜欢茶。", "I never drink tea."))
        XCTAssertTrue(fits("我喜欢茶。", "My uncle and I like tea.")); XCTAssertTrue(fits("你为什么喜欢茶？", "Why do you like tea?"))
    }

    func testTheBookGivesASentence() throws {
        let words = try WordsFile(WordsBox(data: WordsSample.zh)), book = try ReadingSentences(WordsBox(data: WordsSample.sentences)), b = DrillSentences(book), s = LanguageStudy(LanguagePacks.pack("zh")!, words: words)
        XCTAssertNil(b.gap("猫", s), "only what has a place of its own"); XCTAssertNil(b.extra("猫", s))
        if let g = b.gap("本", s) { XCTAssertEqual(g.sentence.source?.by, "anna"); XCTAssertTrue(g.isRight(g.places[0])) }
        XCTAssertFalse(LanguageActivity.putIn(b).suits(.word("猫"))); XCTAssertTrue(LanguageActivity.putIn(b).suits(.word("也"))); XCTAssertTrue(LanguageActivity.build(b).suits(.word("猫")))
    }

    // MARK: their own sentences

    func testASentenceOfTheirsComesBackAfterAWeek() throws {
        var s = Self.study([.mine])
        s.change(at: now) { $0.mended("我买二本书。", better: "我买两本书。", isPrivate: false, at: now); $0.mended("我不去过学校。", better: "我没去过学校。", isPrivate: true, at: now) }
        XCTAssertEqual(s.learner.mended.map(\.better), ["我买两本书。"], "nothing from a sealed chat")
        XCTAssertTrue(DrillMine.all(s, at: now.addingTimeInterval(3 * 86_400)).isEmpty)
        let later = now.addingTimeInterval(8 * 86_400), m = try XCTUnwrap(DrillMine.all(s, at: later).first)
        XCTAssertEqual(m.text, m.isRight ? "我买两本书。" : "我买二本书。"); XCTAssertEqual(m.result(m.isRight).how, .right); XCTAssertEqual(m.result(!m.isRight).how, .wrong)
        XCTAssertEqual(s.sentencesToAsk(at: later).map(\.text), ["我买两本书。"])
        XCTAssertEqual(s.fresh([.sentence], 4, at: later).map(\.text), ["我买两本书。"], "it comes by itself"); XCTAssertEqual(s.fresh([.sentence], 4, at: now), [])
        // written, read, forgotten
        let back = try JSONDecoder().decode(LanguageLearner.self, from: JSONEncoder().encode(s.learner))
        XCTAssertEqual(back.mended, s.learner.mended)
        s.take([m.result(!m.isRight, at: later)])
        XCTAssertEqual(s.learner.slips.map(\.item), [m.mended.item])
        // a file from before has none
        XCTAssertTrue(try JSONDecoder().decode(LanguageLearner.self, from: Data(#"{"version":1,"language":"zh-Hans"}"#.utf8)).mended.isEmpty)
    }

    func testOnlyASureMistakeIsCalledOne() {
        XCTAssertTrue(DrillMine.isSure("我买二本书。", "我买两本书。", s)); XCTAssertTrue(DrillMine.isSure("三张书", "三本书", s))
        XCTAssertFalse(DrillMine.isSure("我买书。", "我买书。", s))
        for (a, b) in [("我去学校昨天。", "我昨天去学校。"), ("三个书", "三本书"), ("我不去过学校。", "我没去过学校。")] { XCTAssertTrue(DrillMine.isSure(a, b, s), a) }
        // only another way to say it, or something else that's as right
        for (a, b) in [("我喜欢喝茶。", "我喜欢茶。"), ("我买书了。", "我买了书。"), ("我在北京住。", "我住在北京。"), ("他跑得也很快。", "他也跑得很快。"), ("明天我去学校。", "我明天去学校。"), ("三杯水", "三只猫"), ("我喜欢猫。", "我喜欢狗。")] { XCTAssertFalse(DrillMine.isSure(a, b, s), a) }
        var l = LanguageLearner("zh-Hans")
        for i in 0..<80 { l.mended("我买了\(i)本书", better: "我买过\(i)本书", isPrivate: false, at: now) }
        XCTAssertEqual(l.mended.count, LanguageLearner.mostMended)
    }

    // MARK: rain

    private func rainy(_ seed: UInt64) -> DrillRain? { DrillRain(Self.study([.rain]), seed: seed, at: now.addingTimeInterval(20 * 86_400)) }

    func testRainFallsTheSameWayForTheSameSeed() throws {
        func play(_ seed: UInt64) throws -> ([String], DrillRain) {
            var r = try XCTUnwrap(rainy(seed)), t = 0.0, log: [String] = [], last: Set<String> = []
            while !r.isOver(t), t < 90 {
                t += 0.25
                for d in r.tick(t) { log.append("- \(d.word.text)") }
                guard let d = r.low, t - d.at > 1.5 else { continue }
                XCTAssertEqual(Set(d.choices).count, 4); XCTAssertEqual(d.choices[d.right], d.word.meaning)
                let wrong = Set(d.choices).subtracting([d.word.meaning]); XCTAssertNotEqual(wrong, last); last = wrong
                let ok = r.tap(log.count % 5 == 4 ? (d.right + 1) % 4 : d.right, at: t)
                log.append("\(ok == true ? "+" : "x") \(d.word.text) \(d.across)")
            }
            XCTAssertLessThan(t, 61.5)
            return (log, r)
        }
        let (a, r) = try play(4)
        XCTAssertEqual(a, try play(4).0); XCTAssertNotEqual(a, try play(5).0); XCTAssertGreaterThan(a.count, 10)
        let out = r.results(from: now)
        XCTAssertEqual(Set(out.map(\.item)).count, out.count, "only the first try counts"); XCTAssertTrue(out.allSatisfy { $0.side == .meaning && ($0.seconds ?? 0) > 0 })
    }

    func testRainSlowsDownWhenItIsTooMuch() throws {
        var fast = try XCTUnwrap(rainy(1)), slow = fast, t = 0.0
        let first = { () -> Double in var r = fast; _ = r.tick(0.5); return r.low!.falls }()
        while t < 40 { t += 0.25; _ = slow.tick(t); _ = fast.tick(t); if let d = fast.low { fast.tap(d.right, at: t) } }
        XCTAssertGreaterThan(slow.low?.falls ?? 99, first); XCTAssertLessThanOrEqual(slow.low?.falls ?? 0, DrillRain.slowest); XCTAssertLessThan(fast.low?.falls ?? 0, first); XCTAssertGreaterThan(slow.missed, 2); XCTAssertEqual(fast.missed, 0)
    }

    func testRainIsOfferedWhenEnoughIsFading() throws {
        let later = now.addingTimeInterval(20 * 86_400), some = ["茶", "猫", "狗", "水", "书", "灯", "高", "冷"].filter { Self.words.has($0) }
        func learned(_ n: Int) -> LanguageStudy {
            var s = LanguageStudy(LanguagePacks.pack("zh")!, words: Self.words, activities: LanguageActivity.all + [.rain], now: now)
            for t in some.prefix(n) { s.take([LanguageResult("meet", .word(t), .meaning, .met, at: now)]) }
            return s
        }
        XCTAssertGreaterThanOrEqual(DrillRain.waiting(learned(8), at: later).count, DrillRain.least)
        func offers(_ s: LanguageStudy, _ wish: LanguageWish = LanguageWish()) -> [String] { LanguagePlanner.visit(s, minutes: 25, wish: wish, at: later).map(\.activity) }
        XCTAssertTrue(offers(learned(8)).contains("rain")); XCTAssertFalse(offers(learned(3)).contains("rain"))
        XCTAssertEqual(LanguagePlanner.next(learned(8), wish: LanguageWish(only: ["rain"]), at: later).step?.activity, "rain")
    }

    /// A word that was met once with its sense and once without is one word: it neither falls twice nor stops the app.
    func testRainTakesAWordWithTwoMarksOnce() {
        var s = LanguageStudy(LanguagePacks.pack("zh")!, words: Self.words, activities: LanguageActivity.all + [.rain], now: now)
        let later = now.addingTimeInterval(20 * 86_400), some = ["茶", "猫", "狗", "水", "书", "灯", "高", "冷"].filter { Self.words.has($0) }
        for t in some { for sense in ["", "met without knowing which"] { s.take([LanguageResult("meet", .word(t, of: sense), .meaning, .met, at: now)]) } }
        XCTAssertNotNil(DrillRain(s, seed: 1, at: later))
        let all = DrillRain.waiting(s, at: later)
        XCTAssertGreaterThanOrEqual(all.count, DrillRain.least)
        XCTAssertEqual(Set(all).count, all.count)
    }

    func testRainCanBeSaid() throws {
        var r = try XCTUnwrap(rainy(2)); _ = r.tick(0.6)
        let d = try XCTUnwrap(r.low)
        XCTAssertNil(r.say("嗯", at: 1)); XCTAssertEqual(r.say(d.word.text, at: 1)?.id, d.id); XCTAssertEqual(r.results(from: now).first?.side, .sound); XCTAssertEqual(r.caught, 1)
        XCTAssertNil(DrillRain(LanguageStudy(LanguagePacks.pack("zh")!, words: Self.words), seed: 1), "nothing learned yet")
    }

    func testAWrongMeaningIsNeverAlsoRight() {
        var dice = DrillDice(1)
        for w in Self.words.all where DrillRain.fits(w, s) {
            for m in DrillMeanings.wrong(w, s, 3, not: [], &dice) { XCTAssertTrue(Set(LanguageTasks.tokens(m)).isDisjoint(with: w.meanings.flatMap(LanguageTasks.tokens)), "\(w.text): \(m)") }
        }
        XCTAssertFalse(DrillMeanings.says(["to look"]).isDisjoint(with: ["see"]))
    }

    // MARK: what they're called

    /// The names on the page and those they had before are both understood, and what was saved by its id still opens.
    func testTheNamesOfTheExercises() throws {
        let words = Self.family, parts = try WordsParts(WordsBox(data: WordsSample.parts)), book = try ReadingSentences(WordsBox(data: WordsSample.sentences))
        let all = LanguageActivity.all + [.sayTones, .trace] + Drills(LanguagePacks.pack("zh")!, words, parts: parts, sentences: book).activities
        let names = [("recognise", "Multiple choice", "Recognise"), ("recall", "From memory", "Recall"), ("rain", "Falling words", "Word rain"), ("ear", "Hear the tones", "Ear for tones"),
                     ("talk", "Conversation", "Talk"), ("say", "Say it", "Say"), ("missingpiece", "Missing part", "The missing piece"), ("aboutwhat", "Meaning of a part", "What it’s about"),
                     ("putin", "Fill the gap", "Put it in"), ("build", "Build a sentence", "Build it"), ("onetoomany", "Extra word", "One too many")]
        for (id, name, was) in names {
            XCTAssertEqual(all.first { $0.id == id }?.name, name)
            for said in [name, was] { XCTAssertEqual(LanguageWish.read("Only \(said.lowercased())", all)?.only.contains(id), true, said) }
            XCTAssertEqual(LanguageAction.read("[[exercise: \(name)]]", all).actions, [.exercise(id, words: [], about: nil)], name)
        }
        let saved = try JSONDecoder().decode(LanguageStep.self, from: Data(#"{"activity":"recognise","items":[]}"#.utf8))
        XCTAssertEqual(Self.study().activity(saved.activity)?.name, "Multiple choice")
        XCTAssertEqual(LanguageActivity.recall.line(LanguageStep("recall", [.word("茶"), .word("水")])), "2 words from memory")
    }

    // MARK: the planner with them

    func testNothingEmptyIsOffered() {
        let book = try! ReadingSentences(WordsBox(data: WordsSample.sentences)), s = Self.study([.putIn(DrillSentences(book)), .oneTooMany(DrillSentences(book)), .build(DrillSentences(book)), .rain, .mine])
        var now = s, at = self.now
        for _ in 0..<12 {
            guard let step = LanguagePlanner.next(now, at: at).step, let a = now.activity(step.activity) else { break }
            if !a.isWhole { XCTAssertFalse(now.tasks(step).isEmpty, step.activity) }
            now.finish(step, seconds: 90, at: at); at += 120
        }
    }
}
