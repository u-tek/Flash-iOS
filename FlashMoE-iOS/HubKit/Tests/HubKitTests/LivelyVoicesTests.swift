import XCTest
@testable import HubKit

final class LivelyVoicesTests: XCTestCase {
    func testWhoSpeaks() {
        XCTAssertEqual(LivelyVoices.speaker(nil, for: nil)?.name, "Savannah")
        XCTAssertEqual(LivelyVoices.speaker("Wyatt_en-American_M_1", for: nil)?.name, "Wyatt")
        XCTAssertEqual(LivelyVoices.speaker("Wyatt_en-American_M_1", for: "zh-Hans")?.name, "Haoran")
        XCTAssertEqual(LivelyVoices.speaker("Savannah_en-American_F_1", for: "de")?.name, "Liesel")
        XCTAssertEqual(LivelyVoices.speaker("Savannah_en-American_F_1", for: "fr")?.name, "Gaspard", "the only French one")
        XCTAssertEqual(LivelyVoices.speaker("Meilin_zh-energetic_F_1", for: "zh-Hant")?.name, "Meilin")
        XCTAssertEqual(LivelyVoices.speaker("Meilin_zh-energetic_F_1", for: "en")?.name, "Savannah")
        XCTAssertNil(LivelyVoices.speaker(nil, for: "nl"))
        XCTAssertEqual(LivelyVoices.speaker("gone", for: nil)?.name, "Savannah")
    }

    func testTellsLanguage() {
        for t in ["你好！", "안녕하세요", "नमस्ते", "Das ist ein ganzer Satz."] { XCTAssertTrue(LivelyVoices.tellsLanguage(t), t) }
        for t in ["Oh, nice!", "5 Ω", "", "好", "π is fine", "42 !!"] { XCTAssertFalse(LivelyVoices.tellsLanguage(t), t) }
    }

    func testEveryVoiceSaysHelloInItsLanguage() {
        for v in LivelyVoices.all where v.language != "en" { XCTAssertFalse(LivelyVoices.hello(v.language).contains("this is me"), v.id) }
    }

    func testFiles() {
        XCTAssertEqual(LivelyVoices.files.count, 3 + LivelyVoices.all.count)
        XCTAssertEqual(Set(LivelyVoices.files.map(\.name)).count, LivelyVoices.files.count)
        for f in LivelyVoices.files { XCTAssertNotNil(URL(string: f.url), f.url); XCTAssertFalse(f.url.contains(" ")) }
        XCTAssertTrue(LivelyVoices.files.contains { $0.url.hasSuffix("/gguf/voices/Mandarin%20Chinese/Haoran_zh-energetic_M_1.embedding.npy") })
        XCTAssertEqual(LivelyVoices.voice("Willow_en-asrm_F_1").title, "Willow (very soft)")
    }
}
