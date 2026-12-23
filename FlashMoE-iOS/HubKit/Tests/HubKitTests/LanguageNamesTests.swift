import XCTest
@testable import HubKit

final class LanguageNamesTests: XCTestCase {
    private let en = Locale(identifier: "en_AU")

    func testNamesAndCodes() {
        for (s, want) in [("Spanish", "es"), ("spanish", "es"), ("es", "es"), ("es-mx", "es-MX"), ("ES_419", "es-419"), ("Deutsch", "de"), ("Français", "fr"),
                          ("francais", "fr"), ("Español", "es"), ("日本語", "ja"), ("Japanese", "ja"), ("Chinese", "zh-Hans"), ("zh-TW", "zh-Hant"),
                          ("Traditional Chinese", "zh-Hant"), ("zh-Hans", "zh-Hans"), ("Brazilian Portuguese", "pt-BR"), ("Portuguese (Brazil)", "pt-BR"),
                          ("pt-br", "pt-BR"), ("Mexican Spanish", "es-MX"), ("Spanish (Mexico)", "es"), ("the Italian language", "it"), ("Ukrainian", "uk"),
                          ("Hindi", "hi"), ("Vietnamese", "vi"), ("Thai", "th"), ("Indonesian", "id"), ("Tagalog", "fil"), ("Norwegian", "nb"),
                          ("Russian.", "ru"), ("Türkçe", "tr"), ("Korean", "ko"), ("한국어", "ko"), ("Arabic", "ar"), ("Dutch", "nl"), ("Polish", "pl")] {
            XCTAssertEqual(LanguageNames.code(s, locale: en), want, s)
        }
        for s in ["", "   ", "klingonish", "xx", "blue", "12"] {
            XCTAssertNil(LanguageNames.code(s, locale: en), s)
        }
        XCTAssertEqual(LanguageNames.code("Spanisch", locale: Locale(identifier: "de_DE")), "es")
        XCTAssertEqual(LanguageNames.name("es", locale: en), "Spanish")
        XCTAssertTrue(LanguageNames.name("pt-BR", locale: en).contains("Portuguese"))
    }

    func testSame() {
        XCTAssertTrue(LanguageNames.same("en", "en-AU"))
        XCTAssertTrue(LanguageNames.same("pt-BR", "pt"))
        XCTAssertFalse(LanguageNames.same("es", "pt"))
        XCTAssertFalse(LanguageNames.same("zh-Hans", "zh-Hant"))
        XCTAssertTrue(LanguageNames.same("zh-Hant", "zh-TW"))
        XCTAssertTrue(LanguageNames.same("zh", "zh-Hans"))
    }

    func testBest() {
        let offered = ["ar", "de", "en", "en-GB", "es", "fr", "pt", "zh", "zh-TW"]
        XCTAssertEqual(LanguageNames.best("es-MX", among: offered), "es")
        XCTAssertEqual(LanguageNames.best("en-GB", among: offered), "en-GB")
        XCTAssertEqual(LanguageNames.best("en-US", among: offered), "en")
        XCTAssertEqual(LanguageNames.best("en-AU", among: offered), "en")
        XCTAssertEqual(LanguageNames.best("pt-BR", among: offered), "pt")
        XCTAssertEqual(LanguageNames.best("zh-Hans", among: offered), "zh")
        XCTAssertEqual(LanguageNames.best("zh-Hant", among: offered), "zh-TW")
        XCTAssertEqual(LanguageNames.best("pt-PT", among: ["pt-BR"]), "pt-BR")
        XCTAssertNil(LanguageNames.best("sw", among: offered))
    }
}
