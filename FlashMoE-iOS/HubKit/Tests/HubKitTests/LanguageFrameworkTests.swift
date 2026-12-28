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
}
