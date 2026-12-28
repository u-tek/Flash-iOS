import XCTest
@testable import HubKit

/// Languages and exercises nobody had in mind when the core was written: each only a pack or a value here.
final class LanguageFrameworkTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private func on(_ day: Double, _ h: Double = 10) -> Date { cal.date(from: DateComponents(year: 2026, month: 3, day: 1))!.addingTimeInterval((day - 1) * 86_400 + h * 3_600) }
    private let everything: Set<LanguageNeed> = [.voice, .microphone, .listener, .model, .finger, .strokes, .translator]
    private func study(_ pack: LanguagePack, _ words: [(String, String)] = [], tokens: (@Sendable (String) -> [String])? = nil) -> LanguageStudy {
        var s = LanguageStudy(pack, words: LanguageWordList(words.enumerated().map { LanguageWord($0.element.0, meanings: [$0.element.1], rank: $0.offset + 1) }), phone: everything, now: on(1))
        s.tokens = tokens
        return s
    }
    /// Its words, each with the dictionary's form when that's another one.
    private func words(_ s: LanguageStudy, _ text: String) -> [String] {
        s.pieces(text).filter(\.isWord).map { p in
            if p.isName { return p.text + "*" }
            guard let b = p.base else { return p.text + "?" }
            return b.lowercased() == p.text.lowercased() ? p.text : p.text + "=" + b
        }
    }

    // MARK: Vietnamese: words with a space inside, tones in the spelling itself, one of them without a mark

    static let vietnamese = LanguagePacks.read(#"""
    { "id": "vi", "has": ["spaces", "tones"], "names": ["Lan"], "always": ["xin chào"],
      "tones": [ { "number": 1, "name": "ngang", "course": [3, 3] }, { "number": 2, "name": "huyền", "mark": "\u0300", "course": [2, 1] }, { "number": 3, "name": "sắc", "mark": "\u0301", "course": [3, 5] },
                 { "number": 4, "name": "hỏi", "mark": "\u0309", "course": [3, 1, 3] }, { "number": 5, "name": "ngã", "mark": "\u0303", "course": [3, 2, 5] }, { "number": 6, "name": "nặng", "mark": "\u0323", "course": [2, 1] } ] }
    """#)!
    private var vi: LanguageStudy { study(Self.vietnamese, [("tôi", "I"), ("là", "to be"), ("sinh viên", "student"), ("cảm ơn", "thank you"), ("ma", "ghost"), ("mà", "but"), ("học", "to study"), ("tiếng Việt", "Vietnamese"), ("ơn", "favour")]) }

    func testAWordMayHaveASpaceInIt() {
        var s = vi
        XCTAssertEqual(words(s, "Tôi là sinh viên. Lan học tiếng Việt, cảm ơn!"), ["Tôi", "là", "sinh viên", "Lan*", "học", "tiếng Việt", "cảm ơn"])
        XCTAssertEqual(words(s, "xin chào, ơn"), ["xin?", "chào?", "ơn"]); XCTAssertEqual(s.fit("xin chào").outside, 0, "a phrase that's always fine")
        s.read("Tôi là sinh viên.", looked: ["sinh viên"], at: on(1), calendar: cal)
        XCTAssertEqual(s.learner.mark(.word("sinh viên"))?.looked, 1); XCTAssertEqual(s.learner.marks.count, 3)
        let es = study(LanguagePacks.pack("es")!, [("pesar", "grief"), ("a pesar de", "in spite of"), ("de", "of")])
        XCTAssertEqual(words(es, "A pesar de todo, el pesar"), ["A pesar de", "todo?", "el?", "pesar"])
        XCTAssertEqual(s.pieces("Tôi là sinh viên.").map(\.text).joined(), "Tôi là sinh viên.", "nothing gets lost")
    }

    // MARK: Korean and Arabic: little words written onto others

    func testWhatIsWrittenOntoAWord() {
        let ko = study(LanguagePacks.read(#"{ "id": "ko", "names": ["민수"], "endings": ["은", "는", "이", "가", "을", "를", "에", "에서", "와", "과", "도"] }"#)!, [("저", "I"), ("학교", "school"), ("친구", "friend"), ("밥", "rice"), ("가", "edge")])
        XCTAssertEqual(words(ko, "저는 친구와 학교에서 밥을 먹어요. 민수는 가."), ["저는=저", "친구와=친구", "학교에서=학교", "밥을=밥", "먹어요?", "민수는*", "가"])
        var k = ko; k.read("저는 학교에 가요", looked: ["학교에"], at: on(1), calendar: cal)
        XCTAssertEqual(k.learner.mark(.word("학교"))?.looked, 1); XCTAssertGreaterThan(k.learner.mark(.word("저"))!.weight, 0)
        let ar = study(LanguagePacks.read(#"{ "id": "ar", "starts": ["ال", "و", "وال", "ب"] }"#)!, [("كتاب", "book"), ("بيت", "house"), ("أين", "where")])
        XCTAssertEqual(words(ar, "أين الكتاب والبيت؟"), ["أين", "الكتاب=كتاب", "والبيت=بيت"])
        XCTAssertEqual(try! JSONDecoder().decode(LanguagePack.self, from: JSONEncoder().encode(ar.pack)).starts, ar.pack.starts)
    }

    // MARK: scripts

    func testStopsAndDigitsOfAScriptArentLetters() {
        XCTAssertEqual(words(study(LanguagePacks.pack("ar")!, [("كتاب", "book"), ("نعم", "yes")]), "كتاب؟ نعم، كتاب."), ["كتاب", "نعم", "كتاب"])
        XCTAssertEqual(words(study(LanguagePacks.pack("hi")!, [("है", "is"), ("यह", "this")]), "यह है। यह है॥"), ["यह", "है", "यह", "है"])
        XCTAssertEqual(words(study(LanguagePacks.pack("hy")!, [("բարև", "hello")]), "Բարև։"), ["Բարև"]); XCTAssertEqual(words(study(LanguagePacks.pack("am")!, [("ሰላም", "hello")]), "ሰላም።"), ["ሰላም"])
        XCTAssertEqual(words(study(LanguagePacks.pack("he")!, [("בית", "house"), ("ספר", "book")]), "בית־ספר"), ["בית", "ספר"])
        for c in ["zh-Hans", "ja"] { let w = LanguagePacks.pack(c)!.way; for x in "人々〇一三" { XCTAssertTrue(w.has(x), String(x)) }; for x in "。、（1a" { XCTAssertFalse(w.has(x), String(x)) } }
        XCTAssertEqual(Sentences.split("यह किताब है। यह है।"), ["यह किताब है।", "यह है।"]); XCTAssertEqual(Sentences.split("أين كتاب؟ نعم."), ["أين كتاب؟", "نعم."])
    }

    func testAScriptNobodyListedAndLanguagesWithoutAShortCode() {
        let dv = study(LanguagePacks.pack("dv")!, [("ފޮތް", "book")])
        XCTAssertEqual(dv.pack.script, "Thaa"); XCTAssertTrue(dv.isInLanguage("މިއީ ފޮތް")); XCTAssertFalse(dv.isInLanguage("a book")); XCTAssertEqual(words(dv, "މިއީ ފޮތް."), ["މިއީ?", "ފޮތް"])
        XCTAssertTrue(dv.pack.way.isApart(from: .named("Latn"))); XCTAssertFalse(dv.pack.way.has("人"))
        XCTAssertEqual(LanguagePacks.pack("haw")?.name, "Hawaiian"); XCTAssertEqual(LanguagePacks.pack("Hawaiian")?.id, "haw"); XCTAssertEqual(LanguagePacks.pack("chr")?.script, "Cher")
        XCTAssertNil(LanguagePacks.pack("a sandwich")); XCTAssertNil(LanguagePacks.pack("xq"))
    }

    // MARK: no spaces and no dictionary: Japanese as it is now, Thai

    func testWhatCutsALanguageWithoutADictionaryGoesOnBeingAsked() {
        let ja = study(LanguagePacks.pack("ja")!, tokens: { t in t == "昨日映画を見ました" ? ["昨日", "映画", "を", "見", "ました"] : [] })
        XCTAssertEqual(ja.pieces("昨日映画を見ました。").filter(\.isWord).map(\.text), ["昨日", "映画", "を", "見", "ました"], "that the pack has names changes nothing")
        var th = study(LanguagePacks.pack("th")!, tokens: { _ in ["ฉัน", "กิน", "ข้าว"] })
        XCTAssertEqual(th.pieces("ฉันกินข้าว").map(\.text), ["ฉัน", "กิน", "ข้าว"])
        th.change(at: on(1)) { $0.found(LanguageWord("ข้าว", meanings: ["rice"], source: .translator)) }
        XCTAssertEqual(th.pieces("ฉันกินข้าว").map(\.text), ["ฉัน", "กิน", "ข้าว"], "nor does the first word they looked up"); XCTAssertEqual(th.pieces("ฉันกินข้าว").map(\.base), [nil, nil, "ข้าว"])
        // where there is a dictionary, it decides
        let zh = study(LanguagePacks.pack("zh")!, [("很", "very"), ("好", "good"), ("天气", "weather")], tokens: { _ in ["天气", "很好"] })
        XCTAssertEqual(zh.pieces("天气很好").map(\.text), ["天气", "很", "好"])
    }

    // MARK: tones without a reading beside the word

    func testTonesOfALanguageThatWritesThem() {
        let s = vi, tone = LanguageActivity.tone
        XCTAssertTrue(s.possible.contains { $0.id == "tone" })
        XCTAssertEqual(tone.task(.word("mà"), s)?.answer, "huyền"); XCTAssertEqual(tone.task(.word("ma"), s)?.answer, "ngang", "the one without a mark is a tone as well")
        XCTAssertEqual(tone.task(.word("mà"), s)?.choices, ["ngang", "huyền", "sắc", "hỏi", "ngã", "nặng"]); XCTAssertNil(tone.task(.word("cảm ơn"), s), "two syllables")
        XCTAssertEqual(tone.task(LanguageItem(.tone, "ma mà"), s)?.answer, "1 2")
        XCTAssertEqual(LanguageTeacher.check("“mà” is in the sắc tone.", s, at: on(1)).untrue, ["mà is huyền"]); XCTAssertEqual(LanguageTeacher.check("“mà” is in the huyền tone.", s, at: on(1)).untrue, [])
        // Mandarin's light syllable isn't asked for, neither by itself nor behind another
        let zh = LanguageStudy(LanguagePacks.pack("zh")!, words: LanguageWordList([LanguageWord("吗", reading: "ma", meanings: ["(question)"], rank: 1), LanguageWord("朋友", reading: "péng you", meanings: ["friend"], rank: 2), LanguageWord("猫", reading: "māo", meanings: ["cat"], rank: 3)]), phone: everything, now: on(1))
        XCTAssertNil(tone.task(.word("吗"), zh)); XCTAssertNil(tone.task(.word("朋友"), zh)); XCTAssertEqual(tone.task(.word("猫"), zh)?.choices.count, 4); XCTAssertEqual(tone.task(LanguageItem(.tone, "péng you"), zh)?.answer, "2 5")
    }

    // MARK: kinds of exercise that came later

    /// A word left out of a sentence: the same side of a word as recalling it, and as far along.
    private let gap = LanguageActivity(id: "gap", name: "Fill the gap", family: "gaps", side: .meaning, depth: 1, needs: [[.words]], seconds: 10, task: { i, s in s.word(i).map { LanguageTask("gap", i, ask: "I like ___ (\($0.meaning))", answer: i.text) } })
    /// About sentences instead of words.
    private let order = LanguageActivity(id: "order", name: "Put in order", family: "sentences", takes: [.sentence], side: .meaning, depth: 1, needs: [[.sentences]], seconds: 15, task: { i, s in
        i.text.contains(" ") ? LanguageTask("order", i, ask: i.text.split(separator: " ").sorted().joined(separator: " / "), answer: i.text) : nil
    })

    func testNewKindsComeUpByThemselves() {
        let list = LanguageWordList((1...2000).map { (n: Int) in LanguageWord("w\(n)", meanings: ["thing\(n)"], rank: n) })
        var l = LanguageLearner("zh-Hans")
        l.take((1...40).map { LanguageSign(.word("w\($0)"), .meaning, .met, rank: $0) }, at: on(1), calendar: cal)
        for d in [2.0, 5] { l.take((1...40).map { LanguageSign(.word("w\($0)"), .meaning, .right(guess: 0.05), rank: $0) }, at: on(d), calendar: cal) }
        var s = LanguageStudy(LanguagePacks.pack("zh")!, words: list, learner: l, phone: [.sentences], activities: LanguageActivity.all + [gap, order], ahead: ["w1 w2 w3", "w4 w5 w6"].map { LanguageItem(.sentence, $0) }, now: on(12))
        var had: [String] = [], at = on(12)
        for _ in 0..<6 {
            guard let x = LanguagePlanner.next(s, at: at, calendar: cal).step else { break }
            had.append(x.activity); at += 60
            s.finish(x, x.items.map { LanguageResult(x.activity, $0, .meaning, .right, at: at) }, seconds: 60, at: at, calendar: cal)
        }
        XCTAssertTrue(had.contains("gap") && had.contains("recall"), "two that ask for the same take turns: \(had)"); XCTAssertTrue(had.contains("order"), "sentences come from what stands ahead: \(had)")
        // the teacher can put one in as well
        XCTAssertEqual(s.step("order", words: ["w1 w2 w3", "w9"])?.items, [LanguageItem(.sentence, "w1 w2 w3")])
        XCTAssertEqual(LanguageAction.read("[[exercise: order w4 w5 w6]]", s.activities).actions, [.exercise("order", words: ["w4 w5 w6"], about: nil)])
    }

    func testAnAnswerIsJudgedByWhatWasAskedNotByWhoAsked() {
        let s = LanguageStudy(LanguagePacks.pack("es")!, words: LanguageWordList([LanguageWord("perro", meanings: ["dog"], rank: 1)]), phone: everything, now: on(1))
        let g = gap.task(.word("perro"), s)!
        XCTAssertEqual(LanguageTasks.judge("Perro", g, s.pack), .right); XCTAssertEqual(LanguageTasks.judge("pero", g, s.pack), .almost); XCTAssertEqual(LanguageTasks.judge("gato", g, s.pack), .wrong, "code can tell: nobody has to say")
        let half = LanguageTask("recognise", .word("medio"), ask: "medio", answer: "½", choices: ["½", "a dog"]); XCTAssertEqual(LanguageTasks.judge("½", half, s.pack), .right)
        let ja = LanguagePacks.pack("ja")!; XCTAssertEqual(LanguageTasks.judge("てんき", LanguageTask("recall", .word("天気"), ask: "weather", answer: "天気", also: ["テンキ"]), ja), .right, "no tones to miss")
    }

    // MARK: the same letters as the learner's own language, and no list of words

    func testAModelThatAnswersInTheWrongLanguage() {
        var s = LanguageStudy(LanguagePacks.pack("es")!, phone: [.model], now: on(1))
        s.tells = { $0.contains(" the ") ? "en" : $0.contains(" gatto ") ? "it" : "es-419" }
        let r = LanguageAsking.story(s, at: on(1)), english = "Ana walks to the market. She buys the bread and an apple. Then she goes home.", spanish = "Ana va al mercado. Compra pan y una manzana. Después vuelve a casa."
        XCTAssertEqual(LanguageAsking.check(english, r, s, at: on(1)).troubles, [.otherLanguage]); XCTAssertEqual(LanguageAsking.check(spanish, r, s, at: on(1)).troubles, [])
        XCTAssertTrue(s.isInLanguage("Ana ha un gatto nero e un cane."), "a rare language is easily taken for its neighbour"); XCTAssertTrue(s.isInLanguage("the pan"), "too short to tell")
        s.tells = nil; XCTAssertTrue(s.isInLanguage(english), "nobody can tell")
        // where English is what's learned, by somebody who speaks Spanish
        var en = LanguageStudy(LanguagePacks.pack("en")!, own: "es", now: on(1)); en.tells = { _ in "en" }; XCTAssertTrue(en.isInLanguage(english))
    }

    // MARK: Cantonese: tones as digits, none of them light

    func testTonesThatAreDigits() {
        let yue = LanguagePacks.read(#"""
        { "id": "yue", "script": "Hant", "has": ["readingAid", "tones", "characters"], "aid": { "name": "jyutping" },
          "tones": [ { "number": 1, "name": "high" }, { "number": 2, "name": "mid rising" }, { "number": 3, "name": "mid" }, { "number": 4, "name": "low falling" }, { "number": 5, "name": "low rising" }, { "number": 6, "name": "low" } ] }
        """#)!
        let s = LanguageStudy(yue, words: LanguageWordList([LanguageWord("好", reading: "hou2", meanings: ["good"], rank: 1), LanguageWord("水", reading: "seoi2", meanings: ["water"], rank: 2), LanguageWord("多謝", reading: "do1 ze6", meanings: ["thanks"], rank: 3)]), phone: everything, now: on(1))
        XCTAssertEqual(LanguageReading.compare("hou2", to: "hou2", yue), .same); XCTAssertEqual(LanguageReading.compare("hou3", to: "hou2", yue), .otherTone); XCTAssertEqual(LanguageReading.compare("hai2", to: "hou2", yue), .otherSound)
        let t = LanguageActivity.tone.task(.word("好"), s); XCTAssertEqual(t?.answer, "mid rising"); XCTAssertEqual(t?.choices.count, 6)
        XCTAssertEqual(LanguageActivity.tone.task(LanguageItem(.tone, "do1 ze6"), s)?.answer, "1 6")
        XCTAssertEqual(LanguageTasks.judge("do1 ze6", LanguageTask("recall", .word("多謝"), ask: "thanks", answer: "多謝", also: ["do1 ze6"]), yue), .right); XCTAssertEqual(LanguageTasks.judge("do1 ze3", LanguageTask("recall", .word("多謝"), ask: "thanks", answer: "多謝", also: ["do1 ze6"]), yue), .almost)
        XCTAssertEqual(s.pieces("多謝，水好！").filter(\.isWord).map(\.text), ["多謝", "水", "好"])
    }
}
