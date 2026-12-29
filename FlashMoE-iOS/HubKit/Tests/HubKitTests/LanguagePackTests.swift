import XCTest
@testable import HubKit

final class LanguagePackTests: XCTestCase {
    /// A language that doesn't exist, as somebody would write its pack: no code of its own anywhere.
    static let vashti = #"""
    { "id": "art-x-vashti", "name": "Vashti", "own": "ვაშტი", "script": "Geor", "has": ["readingAid", "tones", "characters"],
      "aid": { "name": "latin", "same": { "q": "k" } },
      "tones": [ { "number": 1, "name": "rising", "mark": "\u0301", "course": [1, 5] }, { "number": 2, "name": "falling", "mark": "\u0300" }, { "number": 0, "name": "flat" } ],
      "toneChanges": [ { "of": "ბ", "from": 1, "to": [2] } ],
      "names": ["ნინო"], "always": ["ჰო"], "scenes": [ { "id": "market", "title": "At the market", "partner": "a loud fishmonger", "learner": "a cook", "phrases": ["თევზი"] }, { "id": "shop", "phrases": ["ფული"] } ],
      "rules": [ { "id": "last", "title": "The verb comes first", "words": ["ბა"], "asks": ["verb"], "note": "The verb always comes first.", "right": [["ბა ნინო", "Nino is here"]] }, { "title": "a rule without a name is left out" } ],
      "someday": { "a field": "from a later version" } }
    """#

    func testThePacksThatComeAlongCanBeRead() {
        XCTAssertEqual(LanguagePacks.all.map(\.id), ["zh-Hans", "es", "ja"])
        for p in LanguagePacks.all {
            XCTAssertGreaterThanOrEqual(p.rules.count, 8, p.name); XCTAssertEqual(Set(p.rules.map(\.id)).count, p.rules.count, p.name)
            XCTAssertGreaterThanOrEqual(p.madeUp.count, 10); XCTAssertFalse(p.names.isEmpty); XCTAssertFalse(p.always.isEmpty)
            for r in p.rules { XCTAssertFalse(r.note.isEmpty || r.title.isEmpty, r.id); XCTAssertFalse(r.right.isEmpty, r.id); XCTAssertFalse(r.words.isEmpty && r.asks.isEmpty, r.id) }
            XCTAssertGreaterThanOrEqual(p.scenes.count, LanguageScene.usual.count)
            for s in p.scenes { XCTAssertFalse(s.partner.isEmpty || s.title.isEmpty) }
        }
        let zh = LanguagePacks.pack("zh-Hans")!, es = LanguagePacks.pack("es")!, ja = LanguagePacks.pack("ja")!
        XCTAssertEqual(zh.has, [.readingAid, .tones, .characters]); XCTAssertEqual(zh.tones.count, 5); XCTAssertEqual(zh.tones.filter { !$0.mark.isEmpty }.count, 4)
        XCTAssertEqual(es.has, [.spaces, .forms]); XCTAssertNil(es.aid); XCTAssertTrue(es.tones.isEmpty); XCTAssertEqual(es.script, "Latn")
        XCTAssertEqual(ja.has, [.readingAid, .characters, .forms]); XCTAssertTrue(ja.tones.isEmpty)
        XCTAssertTrue(zh.data.allSatisfy { !$0.licence.isEmpty && !$0.credit.isEmpty && $0.link.hasPrefix("https://") }); XCTAssertEqual(zh.data.count, 4)
        XCTAssertEqual(zh.scene("restaurant").partner, LanguageScene.usual.first { $0.id == "restaurant" }?.partner, "a pack may only add the words")
        XCTAssertTrue(zh.scene("restaurant").phrases.contains("服务员"))
    }

    func testAPackKeepsEverythingThroughJSON() throws {
        for p in LanguagePacks.all { XCTAssertEqual(try JSONDecoder().decode(LanguagePack.self, from: JSONEncoder().encode(p)), p) }
    }

    func testAMadeUpLanguageIsOnlyData() throws {
        let p = try XCTUnwrap(LanguagePacks.read(Self.vashti))
        XCTAssertEqual(p.own, "ვაშტი"); XCTAssertEqual(p.voice, "art-x-vashti"); XCTAssertEqual(p.rules.map(\.id), ["last"], "one that can't be read is left out, not the pack")
        XCTAssertEqual(p.scene("market").partner, "a loud fishmonger"); XCTAssertEqual(p.scene("shop").partner, "a shopkeeper in a small shop")
        XCTAssertTrue(p.way.has("ბ")); XCTAssertFalse(p.way.has("b")); XCTAssertFalse(p.hasSpaces, "the pack said what it has")
        XCTAssertEqual(LanguagePacks.pack("art-x-vashti", among: LanguagePacks.all + [p])?.name, "Vashti")
        XCTAssertEqual(LanguageReading.compare("ba2", to: "bá", of: "ბ", p), .same, "its own change of tone")
        XCTAssertEqual(LanguageReading.compare("ba2", to: "bá", of: "დ", p), .otherTone)
        XCTAssertEqual(LanguageReading.compare("qa1", to: "ká", p), .same)
    }

    func testAnyOtherLanguageWorksWithABarePack() throws {
        let it = try XCTUnwrap(LanguagePacks.pack("Italian"))
        XCTAssertEqual(it.id, "it"); XCTAssertEqual(it.name, "Italian"); XCTAssertEqual(it.own, "italiano"); XCTAssertEqual(it.has, [.spaces]); XCTAssertEqual(it.scenes, LanguageScene.usual)
        let ar = try XCTUnwrap(LanguagePacks.pack("ar")); XCTAssertEqual(ar.script, "Arab"); XCTAssertEqual(ar.has, [.spaces, .rightToLeft])
        let th = try XCTUnwrap(LanguagePacks.pack("Thai")); XCTAssertEqual(th.script, "Thai"); XCTAssertFalse(th.hasSpaces)
        XCTAssertEqual(LanguagePacks.pack("ko")?.script, "Kore"); XCTAssertEqual(LanguagePacks.pack("ru")?.script, "Cyrl")
        XCTAssertEqual(LanguagePacks.pack("Mandarin")?.id, "zh-Hans"); XCTAssertEqual(LanguagePacks.pack("es-MX")?.id, "es")
        XCTAssertEqual(LanguagePacks.pack("zh-Hant")?.script, "Hant", "traditional isn't the pack for simplified"); XCTAssertEqual(LanguagePacks.pack("zh-Hant")?.rules, [])
        XCTAssertNil(LanguagePacks.pack("a sandwich"))
        XCTAssertEqual(LanguagePacks.read(#"{"id": "ko"}"#), LanguagePack(code: "ko")); XCTAssertNil(LanguagePacks.read("{}"))
    }

    func testTheRightNoteForAQuestion() {
        let zh = LanguagePacks.pack("zh-Hans")!
        func ids(_ q: String, focus: String = "", near: String = "") -> [String] { zh.rules(for: q, focus: focus, near: near).map(\.id) }
        XCTAssertEqual(ids("Why is it 两个人 and not 二个人?").first, "two")
        XCTAssertEqual(ids("你好 is written nǐ hǎo. Why do people say ní hǎo?").first, "third")
        XCTAssertEqual(ids("What is the difference between 不 and 没?").first, "not")
        XCTAssertEqual(ids("What is the difference between 会 and 能?").first, "can")
        XCTAssertEqual(ids("Why is it 他跑得很快 with 得, and not 的?").first, "de")
        XCTAssertEqual(ids("Why is 一个 said yí gè and not yī gè?").first, "yi")
        XCTAssertEqual(ids("Why do I need a measure word there?").first, "measure")
        XCTAssertEqual(ids("why?", focus: "了", near: "下雨了").first, "le")
        XCTAssertEqual(ids("where does the time go?"), ["order"])
        XCTAssertEqual(ids("What's the weather like?"), [])
        XCTAssertEqual(LanguagePacks.pack("es")!.rules(for: "why is it me gustan and not me gusta?").first?.id, "gustar")
        XCTAssertEqual(LanguagePacks.pack("es")!.rules(for: "why is the subjunctive used here").first?.id, "que")
        XCTAssertTrue(zh.rules[0].plain.hasSuffix("我要两杯茶。 (I'd like two cups of tea.)"))
    }

    func testNeedsAreAPlainWordInJSON() throws {
        XCTAssertEqual(String(decoding: try JSONEncoder().encode([LanguageNeed.voice]), as: UTF8.self), #"["voice"]"#)
        XCTAssertEqual(LanguageNeed.listener.words, "something that writes down speech"); XCTAssertEqual(LanguageNeed(rawValue: "a pencil").words, "a pencil")
    }
}
