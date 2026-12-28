import XCTest
@testable import HubKit

final class InterpreterTests: XCTestCase {
    private let translator = ["ar", "de", "en", "en-GB", "es", "fr", "it", "ja", "nb", "nl", "pt", "th", "zh", "zh-TW"]
    private let speech = ["de-DE", "en-AU", "en-GB", "en-US", "es-ES", "es-MX", "es-US", "fr-CA", "fr-FR", "it-IT", "ja-JP", "pt-BR", "pt-PT", "yue-CN", "zh-CN", "zh-HK", "zh-TW"]
    private let dictation = ["ar-SA", "de-DE", "en-US", "nl-BE", "nl-NL", "no-NO"]
    private let voices = ["ar-001", "de-DE", "en-AU", "en-GB", "en-US", "es-ES", "es-MX", "fr-FR", "it-IT", "ja-JP", "nb-NO", "nl-NL", "pt-BR", "zh-CN", "zh-HK", "zh-TW"]

    private func offered(_ phone: [String] = ["en-US"]) -> [InterpreterLanguage] {
        InterpreterLanguages.offered(translator: translator, speech: speech, dictation: dictation, voices: voices, phone: phone)
    }
    private func one(_ id: String, _ phone: [String] = ["en-US"]) -> InterpreterLanguage? { offered(phone).first { $0.id == id } }

    // MARK: languages

    func testEachPartsName() {
        XCTAssertEqual(one("de")?.hear, "de-DE")
        XCTAssertEqual(one("de")?.dictation, false)
        XCTAssertEqual(one("pt")?.hear, "pt-BR")
        XCTAssertEqual(one("pt")?.voice, "pt-BR")
        XCTAssertEqual(one("es")?.hear, "es-ES")
        XCTAssertEqual(one("zh")?.hear, "zh-CN")
        XCTAssertEqual(one("zh")?.voice, "zh-CN")
        XCTAssertEqual(one("zh-TW")?.hear, "zh-TW", "not Hong Kong, that's Cantonese")
        XCTAssertEqual(one("zh-TW")?.voice, "zh-TW")
    }

    func testTheSimplerRecognizer() {
        XCTAssertEqual(one("nl")?.hear, "nl-NL")
        XCTAssertEqual(one("nl")?.dictation, true)
        XCTAssertEqual(one("nb")?.hear, "no-NO", "Norwegian under its other name")
        XCTAssertEqual(one("nb")?.voice, "nb-NO")
        XCTAssertEqual(one("ar")?.hear, "ar-SA")
        XCTAssertEqual(one("ar")?.voice, "ar-001")
        XCTAssertNil(one("th"), "nothing here hears it")
    }

    func testOneEnglish() {
        XCTAssertEqual(offered().filter { $0.name == "English" }.map(\.id), ["en"])
        XCTAssertEqual(one("en")?.hear, "en-US")
        let mine = offered(["en-AU", "de-DE"]).filter { $0.name == "English" }
        XCTAssertEqual(mine.map(\.id), ["en-GB"], "it's spelled the British way there")
        XCTAssertEqual(mine.first?.hear, "en-AU", "and heard the Australian")
        XCTAssertEqual(mine.first?.voice, "en-AU")
        XCTAssertEqual(offered(["fr-FR"]).filter { $0.name == "English" }.map(\.id), ["en"])
    }

    func testTheOwnersCountry() {
        XCTAssertEqual(one("es", ["en-US", "es-MX"])?.hear, "es-MX")
        XCTAssertEqual(one("pt", ["pt-PT"])?.hear, "pt-PT")
        XCTAssertEqual(one("pt", ["pt-PT"])?.voice, "pt-BR", "no other voice")
        XCTAssertEqual(one("fr", ["fr_CA"])?.hear, "fr-CA")
    }

    func testNames() {
        XCTAssertEqual(one("pt")?.name, "Português")
        XCTAssertEqual(one("de")?.name, "Deutsch")
        XCTAssertEqual(one("zh")?.name, "简体中文")
        XCTAssertEqual(one("zh-TW")?.name, "繁體中文")
        XCTAssertEqual(one("ja")?.name, "日本語")
        let two = InterpreterLanguages.offered(translator: ["pt", "pt-PT"], speech: speech, dictation: [], voices: [], phone: ["en-US"])
        XCTAssertEqual(two.map(\.name), ["Português (Brasil)", "Português (Portugal)"])
        XCTAssertEqual(two.map(\.hear), ["pt-BR", "pt-PT"])
        XCTAssertNil(two[0].voice)
        XCTAssertEqual(offered().prefix(3).map(\.name), ["Deutsch", "English", "Español"])
        XCTAssertTrue(one("ar")!.isRightToLeft)
        XCTAssertFalse(one("ja")!.isRightToLeft)
        let en = Locale(identifier: "en_AU")
        XCTAssertEqual(["en-GB", "pt", "zh-TW", "nb"].map { InterpreterLanguages.plainName($0, locale: en) }, ["English", "Portuguese", "Chinese", "Norwegian Bokmål"])
    }

    // MARK: who has which

    func testFirstTime() {
        var s = InterpreterSetup()
        s.fit(offered(["en-AU"]), phone: ["en-AU"])
        XCTAssertEqual(s.near, "en-GB")
        XCTAssertNil(s.far, "that's asked")
        var t = InterpreterSetup()
        t.fit(offered(), phone: ["th-TH", "de-AT"])
        XCTAssertEqual(t.near, "de", "the first of the owner's that's there")
        var u = InterpreterSetup()
        u.fit([], phone: ["en-US"])
        XCTAssertNil(u.near)
    }

    func testTheSameLanguageSwaps() {
        var s = InterpreterSetup()
        s.choose("en", .near); s.choose("pt", .far)
        s.choose("en", .far)
        XCTAssertEqual(s.far, "en"); XCTAssertEqual(s.near, "pt")
        s.choose("de", .near)
        XCTAssertEqual(s.near, "de"); XCTAssertEqual(s.far, "en")
        var t = InterpreterSetup()
        t.choose("en", .near)
        t.choose("en", .far)
        XCTAssertEqual(t.far, "en"); XCTAssertNil(t.near, "now that one's asked")
        t.choose("en", .far)
        XCTAssertEqual(t.far, "en")
    }

    func testRemembered() throws {
        var s = InterpreterSetup()
        s.choose("en", .near); s.choose("ja", .far); s.choose("pt", .far); s.setAloud(false, .near)
        XCTAssertEqual(try JSONDecoder().decode(InterpreterSetup.self, from: JSONEncoder().encode(s)), s)
        let old = try JSONDecoder().decode(InterpreterSetup.self, from: Data(#"{"far":"fr"}"#.utf8))
        XCTAssertEqual(old.far, "fr"); XCTAssertTrue(old.nearAloud && old.farAloud); XCTAssertEqual(old.recent, [])
        XCTAssertEqual(s.ordered(offered(), for: .far).prefix(4).map(\.id), ["pt", "ja", "en", "de"])
        XCTAssertEqual(s.ordered(offered(), for: .far).count, offered().count)
        // a language that's gone is asked for again, one under another code is found
        s.fit(offered(["en-AU"]).filter { $0.id != "pt" }, phone: ["en-AU"])
        XCTAssertEqual(s.near, "en-GB"); XCTAssertNil(s.far)
    }

    // MARK: turns

    /// A turn from the tap to the words, without holding.
    private func talk(_ t: inout InterpreterTurns, _ side: InterpreterSide, _ text: String, at: Double) -> [InterpreterTurns.Order] {
        XCTAssertEqual(t.press(side, at: at), [.listen(side)])
        XCTAssertEqual(t.release(side, at: at + 0.1), [])
        t.opened(at: at + 0.2)
        t.heard(text, at: at + 1)
        XCTAssertEqual(t.press(side, at: at + 2), [.finish])
        _ = t.release(side, at: at + 2.1)
        return t.read(text, from: "en", to: "pt", at: at + 2.2)
    }

    func testATurn() {
        var t = InterpreterTurns()
        XCTAssertEqual(talk(&t, .near, "Is there a  pharmacy?", at: 0), [.translate(0)])
        XCTAssertEqual(t.mic, .off)
        XCTAssertEqual(t.shown(.near).map(\.text), ["Is there a pharmacy?"])
        XCTAssertEqual(t.shown(.far), [], "nothing until it's translated")
        XCTAssertEqual(t.translated(0, "Há uma farmácia?", aloud: true), [.say(0)])
        XCTAssertEqual(t.saying, 0)
        XCTAssertEqual(t.shown(.far), [.init(id: 0, text: "Há uma farmácia?", large: true, failed: false)])
        t.said()
        XCTAssertNil(t.saying)
        XCTAssertEqual(t.shown(.near).first?.large, false)
    }

    func testOwnWordsWhileTalking() {
        var t = InterpreterTurns()
        _ = t.press(.far, at: 0); _ = t.release(.far, at: 0.1); t.opened(at: 0.3)
        t.heard("Sim, há", at: 1)
        XCTAssertEqual(t.shown(.far), [.init(id: 0, text: "Sim, há", large: false, failed: false)])
        XCTAssertEqual(t.shown(.near), [])
        XCTAssertEqual(t.read("Sim, há uma.", from: "pt", to: "en", at: 2), [.translate(0)], "it stopped by itself")
        XCTAssertEqual(t.shown(.far).map(\.id), [0], "the same line, now whole")
    }

    func testHolding() {
        var t = InterpreterTurns()
        _ = t.press(.near, at: 0); t.opened(at: 0.2)
        t.heard("Hello.", at: 1)
        XCTAssertEqual(t.tick(at: 9), [], "held: silence doesn't end it")
        XCTAssertEqual(t.press(.far, at: 9.5), [], "and the other has to wait")
        XCTAssertEqual(t.release(.near, at: 10), [.finish])
        XCTAssertEqual(t.mic, .reading(.near))
        XCTAssertEqual(t.release(.near, at: 10.1), [])
        // let go before it was open
        var u = InterpreterTurns()
        _ = u.press(.near, at: 0)
        XCTAssertEqual(u.release(.near, at: 0.8), [.drop])
        XCTAssertEqual(u.mic, .off)
        u.opened(at: 1)
        XCTAssertEqual(u.mic, .off, "it opened too late")
    }

    func testBothAtOnce() {
        var t = InterpreterTurns()
        XCTAssertEqual(t.press(.near, at: 0), [.listen(.near)])
        XCTAssertEqual(t.press(.far, at: 0.05), [], "the first one has it")
        XCTAssertEqual(t.release(.near, at: 0.1), [])
        XCTAssertEqual(t.release(.far, at: 0.15), [])
        XCTAssertEqual(t.press(.far, at: 0.3), [], "still the same moment")
        t.opened(at: 0.35)
        XCTAssertEqual(t.mic, .on(.near))
        XCTAssertEqual(t.release(.far, at: 0.4), [])
        // later it's theirs: what the first said is read to the end first
        XCTAssertEqual(t.press(.far, at: 3), [.finish])
        XCTAssertEqual(t.release(.far, at: 3.1), [])
        XCTAssertEqual(t.read("Wait", from: "en", to: "pt", at: 3.3), [.translate(0), .listen(.far)])
        XCTAssertEqual(t.mic, .opening(.far))
        XCTAssertEqual(t.translated(0, "Espere", aloud: true), [], "not read aloud while they talk")
        XCTAssertEqual(t.shown(.far).map(\.text), ["Espere"])
    }

    func testTakingOver() {
        var t = InterpreterTurns()
        _ = t.press(.near, at: 0); _ = t.release(.near, at: 0.1)
        XCTAssertEqual(t.press(.far, at: 1), [.drop, .listen(.far)], "it wasn't even open yet")
        _ = t.release(.far, at: 1.1)
        t.opened(at: 1.2)
        XCTAssertEqual(t.mic, .on(.far))
        // a waiting turn that's held is given up when it's let go too early
        XCTAssertEqual(t.press(.near, at: 3), [.finish])
        XCTAssertEqual(t.release(.near, at: 4), [])
        XCTAssertEqual(t.read("", from: "pt", to: "en", at: 4.2), [])
        XCTAssertEqual(t.mic, .off)
        // asked for while the last words are read
        _ = t.press(.near, at: 5); _ = t.release(.near, at: 5.1); t.opened(at: 5.2); t.heard("Yes", at: 6)
        _ = t.press(.near, at: 7); _ = t.release(.near, at: 7.1)
        XCTAssertEqual(t.press(.far, at: 7.2), [])
        XCTAssertEqual(t.release(.far, at: 7.3), [])
        XCTAssertEqual(t.read("Yes", from: "en", to: "pt", at: 7.4), [.translate(0), .listen(.far)])
    }

    func testSilence() {
        var t = InterpreterTurns()
        _ = t.press(.near, at: 0); _ = t.release(.near, at: 0.1); t.opened(at: 1)
        XCTAssertEqual(t.tick(at: 8.5), [])
        XCTAssertEqual(t.tick(at: 9.1), [.finish], "nobody said anything")
        XCTAssertEqual(t.tick(at: 9.2), [])
        XCTAssertEqual(t.read(" ", from: "en", to: "pt", at: 9.3), [])
        XCTAssertTrue(t.isEmpty)
        XCTAssertEqual(t.mic, .off)

        _ = t.press(.near, at: 20); _ = t.release(.near, at: 20.1); t.opened(at: 20.2)
        t.heard("I'd like", at: 21)
        XCTAssertEqual(t.tick(at: 22.9), [], "looking for a word")
        t.heard("I'd like, ", at: 23)
        XCTAssertEqual(t.tick(at: 23.3), [.finish], "a comma isn't a new word")
        var u = InterpreterTurns()
        _ = u.press(.far, at: 0); _ = u.release(.far, at: 0.1); u.opened(at: 0.2)
        u.heard("はい、そうです。", at: 1)
        XCTAssertEqual(u.tick(at: 2.4), [])
        XCTAssertEqual(u.tick(at: 2.6), [.finish], "a whole sentence doesn't wait as long")
    }

    func testNothingRecognized() {
        var t = InterpreterTurns()
        for text in ["", "  \n", "…", "."] {
            _ = t.press(.near, at: 0); _ = t.release(.near, at: 0.1); t.opened(at: 0.2)
            _ = t.press(.near, at: 2); _ = t.release(.near, at: 2.1)
            XCTAssertEqual(t.read(text, from: "en", to: "pt", at: 2.5), [], text)
        }
        XCTAssertTrue(t.isEmpty)
        XCTAssertEqual(t.read("late", from: "en", to: "pt", at: 3), [], "nobody was talking")
        _ = t.press(.near, at: 4)
        t.failed()
        XCTAssertEqual(t.mic, .off)
        XCTAssertEqual(t.release(.near, at: 5), [])
    }

    func testATapTwice() {
        var t = InterpreterTurns()
        _ = t.press(.near, at: 0); _ = t.release(.near, at: 0.05)
        XCTAssertEqual(t.press(.near, at: 0.2), [], "a double tap is one tap")
        XCTAssertEqual(t.release(.near, at: 0.25), [])
        XCTAssertEqual(t.mic, .opening(.near))
        XCTAssertEqual(t.press(.near, at: 2), [.drop], "a second one takes it back")
        XCTAssertEqual(t.mic, .off)
    }

    func testTalkingStopsTheVoice() {
        var t = InterpreterTurns()
        _ = talk(&t, .near, "Hello", at: 0)
        _ = t.translated(0, "Olá", aloud: true)
        XCTAssertEqual(t.press(.far, at: 5), [.hush, .listen(.far)])
        XCTAssertNil(t.saying)
        _ = t.release(.far, at: 5.1)
        t.opened(at: 5.2)
        XCTAssertEqual(t.tapped(0), [], "not while someone talks")
    }

    func testTurnedOffAndAgain() {
        var t = InterpreterTurns()
        _ = talk(&t, .near, "Hello", at: 0)
        XCTAssertEqual(t.translated(0, "Olá", aloud: false), [])
        XCTAssertEqual(t.tapped(0), [.say(0)])
        XCTAssertEqual(t.tapped(0), [.hush])
        XCTAssertEqual(t.tapped(0), [.say(0)])
        XCTAssertEqual(t.hush(), [.hush])
        XCTAssertEqual(t.hush(), [])
        XCTAssertEqual(t.tapped(7), [])
    }

    func testNotTranslated() {
        var t = InterpreterTurns()
        _ = talk(&t, .near, "Hello", at: 0)
        t.untranslated(0)
        XCTAssertEqual(t.shown(.near).map(\.failed), [true])
        XCTAssertEqual(t.shown(.far), [])
        XCTAssertEqual(t.tapped(0), [.translate(0)])
        XCTAssertEqual(t.shown(.near).map(\.failed), [false])
        XCTAssertEqual(t.translated(0, "Olá", aloud: true), [.say(0)])
        t.said()
        // one that comes late isn't read over the newer one
        _ = talk(&t, .far, "Sim", at: 10)
        XCTAssertEqual(t.translated(0, "Olá!", aloud: true), [])
    }

    func testACall() {
        var t = InterpreterTurns()
        let lang: (InterpreterSide) -> String = { $0 == .near ? "en" : "pt" }, other: (InterpreterSide) -> String = { lang($0.other) }
        _ = t.press(.near, at: 0); t.opened(at: 0.2)
        t.heard("I'll be there", at: 1)
        XCTAssertEqual(t.stop(from: lang, to: other), [.drop, .translate(0)], "what was said counts")
        XCTAssertEqual(t.mic, .off)
        XCTAssertEqual(t.lines.first?.to, "pt")
        XCTAssertEqual(t.release(.near, at: 2), [])
        XCTAssertEqual(t.translated(0, "Eu vou", aloud: true), [], "not into the call")
        _ = t.press(.near, at: 5)
        XCTAssertEqual(t.stop(from: lang, to: other), [.drop])
        XCTAssertEqual(t.stop(from: lang, to: other), [])
        XCTAssertEqual(t.lines.count, 1)
        // one that was being translated, and one that was being read out
        _ = talk(&t, .near, "Bye", at: 10)
        XCTAssertEqual(t.stop(from: lang, to: other), [])
        XCTAssertEqual(t.translated(1, "Tchau", aloud: true), [])
        XCTAssertEqual(t.tapped(1), [.say(1)])
        XCTAssertEqual(t.stop(from: lang, to: other), [.hush])
    }

    func testKept() {
        var t = InterpreterTurns()
        _ = talk(&t, .near, "Hello", at: 0)
        _ = t.translated(0, "Olá", aloud: false)
        _ = talk(&t, .near, "Bye", at: 5)
        let name: (String) -> String = { ["en": "English", "pt": "Portuguese"][$0] ?? $0 }
        XCTAssertEqual(InterpreterLog.markdown(t.lines, name: name), "**English:** Hello\n\n> Olá\n\n**English:** Bye")
    }

    func testTheButtonGoesAwayUnderTheFinger() {
        var t = InterpreterTurns()
        XCTAssertEqual(t.press(.near, at: 0), [.listen(.near)])
        t.failed()   // the recognizer gave up while it was held
        XCTAssertEqual(t.press(.far, at: 2), [])
        t.left(.near)
        XCTAssertEqual(t.press(.far, at: 3), [.listen(.far)])
        t.opened(at: 3.1)
        XCTAssertEqual(t.release(.far, at: 3.2), [])
        t.heard("Bom dia", at: 4)
        // the other one waits for the turn, then chooses a language instead
        XCTAssertEqual(t.press(.near, at: 5), [.finish])
        t.left(.near)
        XCTAssertEqual(t.read("Bom dia", from: "pt", to: "en", at: 5.2), [.translate(0)])
        XCTAssertEqual(t.mic, .off)
    }

    func testSaid() {
        XCTAssertEqual(InterpreterVoice.pieces("Yes, there's one. It closes at eight.", in: "en-GB"), ["Yes, there's one.", "It closes at eight."])
        XCTAssertEqual(InterpreterVoice.pieces("8", in: "en-US").count, 1)
        // a day, a floor, a second sentence: a voice in that language knows how they're said
        for x in ["3. Mai wäre gut.", "2. Stock", "Ja, am Platz ist eine. Sie schließt um acht."] { XCTAssertEqual(InterpreterVoice.pieces(x, in: "de-DE"), [x]) }
        XCTAssertEqual(InterpreterVoice.pieces("…", in: "en-US"), ["…"])
    }

    func testPieces() {
        var h = HeardPieces()
        h.add("Is there", final: false); h.add("Is there a", final: false)
        XCTAssertEqual(h.text, "Is there a"); XCTAssertEqual(h.settled, "")
        h.add("Is there a pharmacy?", final: true)
        h.add("Near", final: false)
        XCTAssertEqual(h.text, "Is there a pharmacy? Near"); XCTAssertEqual(h.settled, "Is there a pharmacy?")
        h.add(" Near here?", final: true)
        XCTAssertEqual(h.text, "Is there a pharmacy? Near here?", "it brings its own space")
        XCTAssertEqual(HeardPieces.join("はい。", "そうです"), "はい。そうです")
        XCTAssertEqual(HeardPieces.join("네.", "맞아요"), "네. 맞아요", "Korean has spaces")
        XCTAssertEqual(HeardPieces.join("Sim", ", há"), "Sim, há")
        XCTAssertEqual(HeardPieces.join("", "Sim"), "Sim")
    }

    // MARK: the halves

    func testStandingUp() {
        let h = InterpreterHalves(width: 669, height: 951, insets: .init(top: 50, left: 1, bottom: 20, right: 84))
        XCTAssertEqual(h.turn, 0)
        XCTAssertEqual(h.width, 669); XCTAssertEqual(h.height, 951)
        XCTAssertEqual(h.near, .init(top: 0, left: 1, bottom: 20, right: 84))
        XCTAssertEqual(h.far, .init(top: 0, left: 84, bottom: 50, right: 1), "their left is our right")
    }

    func testLyingDown() {
        let i = InterpreterHalves.Edges(top: 10, left: 2, bottom: 20, right: 84)
        let h = InterpreterHalves(width: 951, height: 669, insets: i)
        XCTAssertEqual(h.turn, -90)
        XCTAssertEqual(h.width, 669); XCTAssertEqual(h.height, 951)
        XCTAssertEqual(h.near, .init(left: 20, bottom: 84, right: 10))
        XCTAssertEqual(h.far, .init(left: 10, bottom: 2, right: 20))
        let l = InterpreterHalves(width: 951, height: 669, insets: i, leftDown: true)
        XCTAssertEqual(l.turn, 90)
        XCTAssertEqual(l.near, .init(left: 10, bottom: 2, right: 20))
        XCTAssertEqual(l.far, h.near)
    }

    func testSwapped() {
        let i = InterpreterHalves.Edges(top: 50, left: 1, bottom: 20, right: 84)
        for (w, h) in [(669.0, 951.0), (951.0, 669.0)] {
            let a = InterpreterHalves(width: w, height: h, insets: i), b = InterpreterHalves(width: w, height: h, insets: i, swapped: true)
            XCTAssertEqual(b.turn, a.turn + 180)
            XCTAssertEqual(b.near, a.far); XCTAssertEqual(b.far, a.near)
        }
    }

    func testSizes() {
        XCTAssertEqual(InterpreterHalves.size(of: "Sim.", width: 669), 32)
        XCTAssertEqual(InterpreterHalves.size(of: "Sim.", width: 390), 28)
        XCTAssertEqual(InterpreterHalves.size(of: String(repeating: "a", count: 150), width: 669), 27)
        XCTAssertEqual(InterpreterHalves.size(of: String(repeating: "漢", count: 150), width: 669), 23)
    }
}
