import XCTest
@testable import HubKit

final class WordsTests: XCTestCase {
    private var zh: WordsFile { get throws { try WordsFile(WordsBox(data: WordsSample.zh)) } }
    private func study(knowing: Int = 0) throws -> LanguageStudy {
        var s = LanguageStudy(LanguagePacks.pack("zh")!, words: try zh)
        let known = s.words.common(from: 1, count: knowing).map { LanguageSign($0.item, .meaning, .right(guess: 0.05), rank: $0.rank) }
        let not = knowing == 0 ? [] : s.words.common(from: knowing + 1, count: 100).map { LanguageSign($0.item, .meaning, .wrong, rank: $0.rank) }
        for _ in 0..<3 { s.change { $0.take(known + not) } }
        return s
    }
    private func words(_ t: String) throws -> [String] { try study().seen(t).filter(\.piece.isWord).map(\.text) }

    func testReadsTheFile() throws {
        let f = try zh
        XCTAssertEqual(f.count, f.ranked)
        XCTAssertEqual(f.entries("书").first?.meaning, "book"); XCTAssertEqual(f.entries("書").first?.text, "书"); XCTAssertEqual(f.entries("书").first?.with, "本")
        XCTAssertEqual(f.entries("长").map(\.reading), ["cháng", "zhǎng"]); XCTAssertEqual(f.entries("长").map(\.sense), ["", "zhǎng"])
        XCTAssertTrue(f.has("银行")); XCTAssertFalse(f.has("银")); XCTAssertEqual(f.entries("没有的"), [])
        XCTAssertEqual(f.common(from: 1, count: 3).map(\.text), ["的", "我", "你"]); XCTAssertEqual(f.common(from: 2, count: 1).first?.rank, 2)
        XCTAssertEqual(f.common(from: f.ranked, count: 50).count, 1); XCTAssertEqual(f.common(from: 9_999, count: 5), [])
    }

    func testFindsByMeaning() throws {
        let f = try zh
        XCTAssertEqual(f.meaning("cat").first?.text, "猫"); XCTAssertEqual(f.meaning("to drink").first?.text, "喝"); XCTAssertEqual(f.meaning("happy", most: 2).map(\.text), ["高兴", "愉快"])
        XCTAssertEqual(f.meaning("cats").first?.text, "猫"); XCTAssertEqual(f.meaning("zeppelin"), []); XCTAssertEqual(f.meaning(""), [])
    }

    func testABrokenFileIsRefusedOrEmptyNeverACrash() throws {
        XCTAssertThrowsError(try WordsBox(data: Data())); XCTAssertThrowsError(try WordsBox(data: Data("FMWORDS1".utf8))); XCTAssertThrowsError(try WordsFile(WordsBox(data: WordsSample.parts)))
        for n in stride(from: 20, to: WordsSample.zh.count, by: 97) {
            guard let f = try? WordsFile(WordsBox(data: WordsSample.zh.prefix(n))) else { continue }
            _ = f.entries("书"); _ = f.common(from: 1, count: 80); _ = f.meaning("cat"); _ = f.cut(Array("研究生命起源"), with: [])
        }
        var seed: UInt64 = 7
        for _ in 0..<60 {
            var d = WordsSample.zh
            for _ in 0..<12 { seed = LanguageTasks.next(seed); d[d.startIndex + 1_200 + Int(seed % UInt64(d.count - 1_200))] = UInt8(truncatingIfNeeded: seed >> 20) }
            guard let f = try? WordsFile(WordsBox(data: d)) else { continue }
            _ = f.entries("书"); _ = f.common(from: 1, count: 80); _ = f.meaning("cat"); _ = f.cut(Array("研究生命起源"), with: [])
        }
    }

    func testCutsTheWellKnownOnes() throws {
        XCTAssertEqual(try words("研究生命起源"), ["研究", "生命", "起源"])
        XCTAssertEqual(try words("结婚的和尚未结婚的人"), ["结婚", "的", "和", "尚未", "结婚", "的", "人"])
        XCTAssertEqual(try words("他是研究生。"), ["他", "是", "研究生"])
        XCTAssertEqual(try words("我看了23本书，二十三个人。"), ["我", "看", "了", "23", "本", "书", "二十三", "个", "人"])
        let all = try study().seen("他是，研究生！\nok")
        XCTAssertEqual(all.map(\.text).joined(), "他是，研究生！\nok")
    }

    func testReadsAWordAsItIsThere() throws {
        func reading(_ t: String, _ w: String) throws -> String? { try study().seen(t).last { $0.text == w }?.reading }
        XCTAssertEqual(try reading("这个很长", "长"), "cháng"); XCTAssertEqual(try reading("他长大了", "长"), "zhǎng")
        XCTAssertEqual(try reading("他还去", "还"), "hái"); XCTAssertEqual(try reading("我还他书", "还"), "huán")
        XCTAssertEqual(try reading("我去银行", "银行"), "yín háng")
        let s = try study().seen("你好，我很好。")
        XCTAssertEqual(s.first { $0.text == "很" }?.spoken, "hén"); XCTAssertEqual(s.first { $0.text == "很" }?.reading, "hěn")
    }

    func testReadsTheOnesALearnerMeets() throws {
        func here(_ t: String, _ a: (String, String)?, _ b: (String, String)?, then: String = "", back: (String, String)? = nil, _ earlier: [String] = []) -> String? {
            func w(_ x: (String, String)?) -> WordsHere.Beside? { x.map { ($0.0, LanguageWord($0.0, kind: $0.1)) } }
            return WordsHere.reading(t, before: w(a), after: w(b), then: then, back: w(back), earlier: earlier)
        }
        // 昨天得了感冒 is to get, 吃得了 is to manage
        XCTAssertEqual(here("得", ("昨天", "time word"), ("了", "particle")), "dé"); XCTAssertEqual(here("得", ("吃", "verb"), ("了", "particle")), "de")
        XCTAssertEqual(here("了", ("得", "particle"), nil, back: ("昨天", "time word")), "le"); XCTAssertEqual(here("了", ("得", "particle"), nil, back: ("吃", "verb")), "liǎo")
        XCTAssertEqual(here("过", ("看", "verb"), ("这", "pronoun")), "guo"); XCTAssertEqual(here("过", ("喜欢", "verb"), ("生日", "noun")), "guò"); XCTAssertEqual(here("过", nil, ("马路", "noun")), "guò")
        XCTAssertEqual(here("长", ("变", "verb"), ("了", "particle")), "cháng"); XCTAssertEqual(here("长", ("孩子", "noun"), ("了", "particle")), "zhǎng")
        XCTAssertEqual(here("为", ("他", "pronoun"), ("荣", "noun"), ["我", "以", "他"]), "wéi"); XCTAssertEqual(here("为", ("我", "pronoun"), ("你", "pronoun"), ["我"]), "wèi")
    }

    func testAPageOfOneCharacterIsNoTrouble() throws {
        let s = try study(), t = Date()
        for c in ["一", "九千", "王明", "研究生命起源"] { XCTAssertEqual(s.seen(String(repeating: c, count: 3_000)).map(\.text).joined().count, 3_000 * c.count) }
        XCTAssertLessThan(Date().timeIntervalSince(t), 60)
    }

    func testPinyin() {
        XCTAssertEqual(WordsPinyin.marked("ni3 hao3"), "nǐ hǎo"); XCTAssertEqual(WordsPinyin.marked("lu:4 se4"), "lǜ sè"); XCTAssertEqual(WordsPinyin.marked("nv3"), "nǚ")
        XCTAssertEqual(WordsPinyin.numbered("nǐ hǎo"), "ni3 hao3"); XCTAssertEqual(WordsPinyin.numbered("dōng xi"), "dong1 xi5")
        XCTAssertEqual(WordsPinyin.marked("gui4"), "guì"); XCTAssertEqual(WordsPinyin.marked("liu2"), "liú"); XCTAssertEqual(WordsPinyin.marked("xue2"), "xué")
        XCTAssertEqual(WordsPinyin.read("yīdiǎnr")?.map(\.marked), ["yī", "diǎnr"]); XCTAssertEqual(WordsPinyin.read("xī'ān")?.count, 2); XCTAssertNil(WordsPinyin.read("hello"))
        XCTAssertTrue(WordsPinyin.splits("xian").contains(["xian"])); XCTAssertTrue(WordsPinyin.splits("xian").contains(["xi", "an"]))
        XCTAssertTrue(WordsPinyin.legal.contains("zhuang")); XCTAssertFalse(WordsPinyin.legal.contains("bong")); XCTAssertGreaterThan(WordsPinyin.legal.count, 395)
        XCTAssertEqual(WordsPinyin.spoken("你好", "nǐ hǎo"), "ní hǎo"); XCTAssertEqual(WordsPinyin.spoken("不是", "bù shì"), "bú shì"); XCTAssertEqual(WordsPinyin.spoken("一个", "yī gè"), "yí gè")
        XCTAssertEqual(WordsPinyin.spoken("一天", "yī tiān"), "yì tiān"); XCTAssertEqual(WordsPinyin.spoken("第一天", "dì yī tiān"), ""); XCTAssertEqual(WordsPinyin.spoken("老师", "lǎo shī"), "")
        func how(_ t: String, _ w: String, _ r: String) -> WordsPinyin.Check.How { WordsPinyin.check(t, w, r).how }
        XCTAssertEqual(how("ni3hao3", "你好", "nǐ hǎo"), .right); XCTAssertEqual(how("Nǐhǎo", "你好", "nǐ hǎo"), .right); XCTAssertEqual(how("nihao", "你好", "nǐ hǎo"), .withoutTones)
        XCTAssertEqual(how("ni2 hao3", "你好", "nǐ hǎo"), .right); XCTAssertTrue(WordsPinyin.check("ni2 hao3", "你好", "nǐ hǎo").isSpoken)
        XCTAssertEqual(WordsPinyin.check("ni3 hao4", "你好", "nǐ hǎo").places, [1]); XCTAssertEqual(how("li3 hao3", "你好", "nǐ hǎo"), .otherSound)
        XCTAssertTrue(WordsPinyin.check("nu3", "女", "nǚ").withoutDots)
        XCTAssertEqual(how("lü4", "路", "lù"), .otherSound); XCTAssertEqual(how("nv3 li4", "努力", "nǔ lì"), .otherSound); XCTAssertEqual(how("nv3 er2", "女儿", "nǚ ér"), .right)
        XCTAssertEqual(WordsPinyin.spoken("一楼", "yī lóu"), ""); XCTAssertEqual(WordsPinyin.spoken("一年级", "yī nián jí"), ""); XCTAssertEqual(WordsPinyin.spoken("一年", "yī nián"), "yì nián")
        XCTAssertEqual(WordsPinyin.spoken("等一等", "děng yī děng"), "děng yi děng"); XCTAssertEqual(WordsPinyin.spoken("展览馆", "zhǎn lǎn guǎn"), "zhán lán guǎn")
    }

    func testChecksASentence() throws {
        let s = try study()
        func how(_ a: String, _ b: String, spoken: Bool = false) -> WordsCheck { WordsCheck.check(a, [b], s, isSpoken: spoken) }
        XCTAssertEqual(how("我想喝茶", "我想喝茶。").how, .right); XCTAssertEqual(how("我想買書", "我想买书。").how, .right)
        let w = how("我想喝水。", "我想喝茶。"); XCTAssertEqual(w.how, .wrongWord); XCTAssertEqual(w.places.first?.said, "水"); XCTAssertEqual(w.places.first?.want, "茶")
        XCTAssertEqual(how("我想茶喝。", "我想喝茶。").how, .wrongOrder)
        // nobody is told that a sentence is wrong because it begins with something else
        XCTAssertEqual(how("茶我想喝。", "我想喝茶。").how, .otherWay); XCTAssertEqual(how("我想喝水和茶。", "我想喝茶和水。").how, .otherWay)
        XCTAssertEqual(how("他很愉快。", "他很高兴。").how, .otherWay); XCTAssertTrue(how("他很愉快。", "他很高兴。").needsModel)
        XCTAssertEqual(how("老师去银行。", "我想喝茶。").how, .otherWay)
        XCTAssertEqual(how("wo3 xiang3 he1 cha2", "我想喝茶。").how, .right); XCTAssertEqual(how("wo3 xiang3 he1 cha4", "我想喝茶。").how, .wrongTone)
        XCTAssertEqual(how("我有3本书", "我有三本书").how, .right); XCTAssertEqual(how("我有4本书", "我有三本书").how, .wrongWord)
        XCTAssertEqual(["二十", "一百零五", "三千两百万", "十五", "一亿", "20", "一九九八", "书", ""].map(WordsCut.value), [20, 105, 32_000_000, 15, 100_000_000, 20, 1998, nil, nil])
        // the listener wrote another word that sounds the same
        XCTAssertEqual(how("他是女人", "她是女人", spoken: true).how == .wrongWord, false)
        XCTAssertEqual(WordsCheck.check("我想喝水", ["我想喝茶。", "我想喝水。"], s).how, .right)
        XCTAssertEqual(WordsCheck.check("", ["我想喝茶。"], s).how, .otherWay); XCTAssertEqual(WordsCheck.check("我", [], s).how, .otherWay)
    }

    func testSpanish() throws {
        let f = try WordsFile(WordsBox(data: WordsSample.es)), s = LanguageStudy(LanguagePacks.pack("es")!, words: f)
        XCTAssertEqual(f.entries("hablo").first?.text, "hablar"); XCTAssertEqual(f.form("hablo"), "I, present"); XCTAssertEqual(f.form("hablar"), "")
        XCTAssertEqual(s.seen("Los gatos comen pan.").first { $0.text == "gatos" }?.word?.meaning, "cat")
        let c = WordsCheck.check("El gato hablo en casa.", ["El gato habla en casa."], s)
        XCTAssertEqual(c.how, .wrongForm); XCTAssertEqual(c.places.first?.saidForm, "I, present"); XCTAssertEqual(c.places.first?.wantForm, "he or she, present")
        XCTAssertEqual(WordsCheck.check("en casa como pan", ["Como pan en casa."], s).how, .otherWay)
        XCTAssertNil(f.cut(Array("hablo"), with: []))
    }

    func testAPartAndASentence() throws {
        let p = try WordsParts(WordsBox(data: WordsSample.parts))
        XCTAssertEqual(p.character("好")?.parts, ["女", "子"]); XCTAssertEqual(p.character("妈")?.soundPart, "马"); XCTAssertEqual(p.character("女")?.isIn, ["好", "妈"]); XCTAssertNil(p.character("x"))
        XCTAssertEqual(p.characters("好好").count, 1)
        let r = try ReadingSentences(WordsBox(data: WordsSample.sentences)), s = try study(knowing: 40)
        XCTAssertEqual(r.count, 3); XCTAssertEqual(r.find("猫", s).first?.by, "anna"); XCTAssertEqual(r.find("猫", s).first?.meaningBy, "bert"); XCTAssertEqual(r.find("茶", s), [])
        XCTAssertEqual(r.find("长", reading: "cháng", s), []); XCTAssertNil(r[3])
    }

    func testHowATextFits() throws {
        let s = try study(knowing: 36)
        let l = s.level(of: "他很高兴，我很愉快，这个氛围好。")
        XCTAssertEqual(Set(l.new.map(\.text)), Set(l.fit.unknown)); XCTAssertTrue(l.new.contains { $0.text == "氛围" })
        XCTAssertEqual(s.level(of: "我去看书").how, .easy); XCTAssertEqual(s.level(of: "").how, .easy)
        let known = try study(knowing: 42)
        XCTAssertEqual(known.easier("愉快").map(\.text), ["高兴"]); XCTAssertEqual(LanguageAsking.named(["愉快", "氛围"], known), "愉快 (say 高兴), 氛围")
    }

    func testWhereAWordWasMet() throws {
        var l = LanguageLearner("zh")
        let w = LanguageItem.word("猫")
        l.met(w, WordsMet(.chat, of: "a", sentence: WordsMet.sentence("猫", in: "你好。我有一只猫。"), isPrivate: false)); l.met(w, WordsMet(.chat, of: "b", sentence: "secret", isPrivate: true))
        XCTAssertEqual(l.met[w]?.first?.sentence, "我有一只猫。"); XCTAssertEqual(l.met[w]?.last?.sentence, ""); XCTAssertEqual(l.met[w]?.last?.of, "")
        let back = try LanguageLearner.read(l.data())
        XCTAssertEqual(back.met.mapValues { $0.map(\.place) }, [w: [.chat, .chat]])
        l.forgetMet(of: "a"); XCTAssertEqual(l.met[w]?.count, 1)
        l.forget(w); XCTAssertNil(l.met[w])
        XCTAssertEqual(try LanguageLearner.read(Data(#"{"language":"zh"}"#.utf8)).met, [:])
        XCTAssertEqual(try LanguageLearner.read(Data(#"{"language":"zh","met":{"word||猫":[{"place":"sign"},{"at":1},7]}}"#.utf8)).met[w]?.count, 1)
        for _ in 0..<9 { l.met(w, WordsMet(.sign, of: UUID().uuidString, isPrivate: false)) }
        XCTAssertEqual(l.met[w]?.count, 3)
    }

    func testThePacksSayWhereTheirDataIs() {
        for p in ["zh", "es"].map({ LanguagePacks.pack($0)! }) {
            for d in p.data {
                // one fixed commit: the app compares size and checksum, so the file there may never change
                XCTAssertNotNil(d.file.range(of: "^https://raw.githubusercontent.com/u-tek/Flash-iOS/[0-9a-f]{40}/language-data/" + p.short + "-[a-z]+\\.bin$", options: .regularExpression), d.name); XCTAssertEqual(d.sha256.count, 64); XCTAssertGreaterThan(d.bytes, 100_000)
            }
        }
    }
}
