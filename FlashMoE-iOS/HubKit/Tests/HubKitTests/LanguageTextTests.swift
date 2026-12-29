import XCTest
@testable import HubKit

final class LanguageTextTests: XCTestCase {
    private let zh = LanguagePacks.pack("zh-Hans")!, es = LanguagePacks.pack("es")!, ja = LanguagePacks.pack("ja")!
    /// A few words with places about as they are in lists of common words.
    static let some = LanguageWordList([
        .init("的", reading: "de", meanings: ["of"], rank: 1), .init("我", reading: "wǒ", meanings: ["I", "me"], rank: 2), .init("是", reading: "shì", meanings: ["to be"], rank: 3),
        .init("不", reading: "bù", meanings: ["not"], rank: 5), .init("和", reading: "hé", meanings: ["and"], rank: 20), .init("很", reading: "hěn", meanings: ["very"], rank: 25),
        .init("过", reading: "guò", meanings: ["to pass"], rank: 40), .init("得", reading: "de", meanings: ["(after a verb)"], rank: 30), .init("天", reading: "tiān", meanings: ["day", "sky"], rank: 60),
        .init("气", reading: "qì", meanings: ["air"], rank: 700), .init("天气", reading: "tiān qì", meanings: ["weather"], also: ["天氣"], rank: 900), .init("今天", reading: "jīn tiān", meanings: ["today"], rank: 90),
        .init("饺子", reading: "jiǎo zi", meanings: ["dumplings"], rank: 4000), .init("面条", reading: "miàn tiáo", meanings: ["noodles"], rank: 3500), .init("条", reading: "tiáo", meanings: ["strip"], rank: 300),
        .init("和面", reading: "huó miàn", meanings: ["to knead dough"]), .init("得很", reading: "de hěn", meanings: ["very much"]), .init("你好", reading: "nǐ hǎo", meanings: ["hello"], rank: 150),
        .init("长", reading: "cháng", meanings: ["long"], rank: 200), .init("长", reading: "zhǎng", meanings: ["to grow", "chief"], sense: "zhǎng"),
        .init("车", reading: "chē", meanings: ["car", "vehicle"], rank: 180), .init("站", reading: "zhàn", meanings: ["station", "to stand"], rank: 260), .init("车站", reading: "chē zhàn", meanings: ["station"], rank: 1900),
    ])

    private func cut(_ t: String, _ p: LanguagePack, _ w: any LanguageLexicon, names: [String] = []) -> [String] { LanguageText.pieces(t, p, w, names: names).filter(\.isWord).map(\.text) }

    func testWordsWithoutSpaces() {
        XCTAssertEqual(cut("今天天气很好。", zh, Self.some), ["今天", "天气", "很", "好"])
        XCTAssertEqual(cut("饺子和面条", zh, Self.some), ["饺子", "和", "面条"], "not 和面 and 条")
        XCTAssertEqual(cut("我过得很好", zh, Self.some), ["我", "过", "得", "很", "好"], "not 得很")
        XCTAssertEqual(cut("小明和我", zh, Self.some, names: ["小明"]), ["小明", "和", "我"])
        let p = LanguageText.pieces("小明说：天氣 OK 3次!", zh, Self.some, names: ["小明"])
        XCTAssertEqual(p.map(\.text).joined(), "小明说：天氣 OK 3次!", "nothing gets lost")
        XCTAssertEqual(p.first { $0.text == "天氣" }?.base, "天气", "the other way of writing it")
        XCTAssertEqual(p.filter(\.isName).map(\.text), ["小明", "OK", "3"])
        for x in p { XCTAssertEqual(String(Array("小明说：天氣 OK 3次!")[x.range]), x.text) }
        XCTAssertEqual(cut("天气", zh, LanguageWordList()), ["天", "气"], "no dictionary: character by character")
        XCTAssertEqual(LanguageText.pieces("今日は雨です", ja, LanguageWordList(), tokens: { _ in ["今日", "は", "雨", "です"] }).map(\.text), ["今日", "は", "雨", "です"])
        XCTAssertEqual(cut("", zh, Self.some), [])
    }

    func testWordsWithSpaces() {
        let w = LanguageWordList([.init("hablar", meanings: ["to speak"], also: ["hablo", "hablas"], rank: 50), .init("agua", meanings: ["water"], rank: 80)])
        let p = LanguageText.pieces("Ana: «Hablo bien.» ¿Y tú?", es, w, names: ["Ana"])
        XCTAssertEqual(p.filter(\.isWord).map(\.text), ["Ana", "Hablo", "bien", "Y", "tú"]); XCTAssertEqual(p.first { $0.text == "Hablo" }?.base, "hablar"); XCTAssertNil(p.first { $0.text == "bien" }?.base)
        XCTAssertEqual(LanguageText.pieces("dell'acqua e l’arte", LanguagePack(code: "it"), LanguageWordList([.init("acqua"), .init("arte")])).filter(\.isWord).map(\.text), ["acqua", "e", "arte"])
        XCTAssertEqual(cut("aujourd'hui", LanguagePack(code: "fr"), LanguageWordList([.init("aujourd'hui")])), ["aujourd'hui"])
        XCTAssertEqual(cut("השלום עליכם", LanguagePack(code: "he"), LanguageWordList()), ["השלום", "עליכם"])
    }

    func testOneWritingTwoWords() {
        XCTAssertEqual(Self.some.entries("长").map(\.reading), ["cháng", "zhǎng"])
        XCTAssertEqual(Self.some.entry(.word("长", of: "zhǎng"))?.meaning, "to grow"); XCTAssertEqual(Self.some.entry(.word("长"))?.meaning, "long")
        XCTAssertEqual(Self.some.common(from: 1, count: 3).map(\.text), ["的", "我", "是"]); XCTAssertEqual(Self.some.ranked, 20)
        XCTAssertEqual(LanguageItem.word("长", of: "zhǎng").id, "word|zhǎng|长"); XCTAssertEqual(LanguageItem(id: "word||a|b"), .word("a|b")); XCTAssertNil(LanguageItem(id: "word|")); XCTAssertNil(LanguageItem(id: "word||"))
        XCTAssertEqual(Self.some.entries("天气")[0].line, "天气 (tiān qì): weather")
    }

    func testWhatOfAMixedTextIsInTheLanguage() {
        func found(_ t: String, _ p: LanguagePack) -> [String] { LanguageText.stretches(t, p, else: .named("Latn")).map { String(Array(t)[$0]) } }
        XCTAssertEqual(found("You wrote 今天天气很好。 That's right, 很 is needed (不是 too).", zh), ["今天天气很好。", "很", "不是"])
        XCTAssertEqual(found("今天，天气很好！我 think so", zh), ["今天，天气很好！我"])
        XCTAssertEqual(found("Say **me gustan** and \"los libros\", not 'gusta'.", es), ["me gustan", "los libros"])
        XCTAssertEqual(found("No quotes here", es), [])
    }

    func testReadingsWrittenInOtherWays() {
        func same(_ a: String, _ b: String, _ w: String = "") -> LanguageReading.Match { LanguageReading.compare(a, to: b, of: w, zh) }
        for a in ["tiānqì", "tian1 qi4", "tiān qì", "Tiānqì", "tian1qi4"] { XCTAssertEqual(same(a, "tiān qì", "天气"), .same, a) }
        XCTAssertEqual(same("tiánqì", "tiān qì", "天气"), .otherTone); XCTAssertEqual(same("diànqì", "tiān qì", "天气"), .otherSound)
        XCTAssertEqual(same("tianqi", "tiān qì", "天气"), .otherTone, "no tones at all")
        // what speech does with tones isn't a mistake
        XCTAssertEqual(same("ní hǎo", "nǐ hǎo", "你好"), .same); XCTAssertEqual(same("bú shì", "bù shì", "不是"), .same); XCTAssertEqual(same("yí ge", "yī gè", "一个"), .same)
        XCTAssertEqual(same("nì hǎo", "nǐ hǎo", "你好"), .otherTone); XCTAssertEqual(same("shǐ", "shì", "是"), .otherTone)
        XCTAssertEqual(same("péngyou", "péng you", "朋友"), .same); XCTAssertEqual(same("peng2 you5", "péng you", "朋友"), .same)
        XCTAssertEqual(same("lv4", "lǜ", "绿"), .same); XCTAssertEqual(same("nu:3", "nǚ", "女"), .same); XCTAssertEqual(same("lu4", "lǜ", "绿"), .otherSound)
        XCTAssertEqual(LanguageReading.compare("テンキ", to: "てんき", of: "天気", ja), .same); XCTAssertEqual(LanguageReading.compare("でんき", to: "てんき", of: "天気", ja), .otherSound)
    }
}
