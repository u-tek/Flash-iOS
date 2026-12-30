import XCTest
@testable import HubKit

final class AppProfileTests: XCTestCase {
    private let known = AppProfile.Known(isSymbol: { !$0.contains("nope") }, isFont: { $0 == "Futura" },
                                         settings: ["look.scheme": ["system", "light", "dark"], "look.font": ["standard", "rounded", "mono"], "look.messages": ["heading", "bubble", "outline", "plain"],
                                                    "look.glow": nil, "look.compact": nil, "privacy": nil],
                                         models: ["Qwen3.5-9B", "claude-opus"])

    private func make(_ json: String) -> (profile: AppProfile, problems: [String]) {
        AppProfile().changed(by: JSONValue.parse(json)!, known: known)
    }

    func testALook() {
        let r = make(##"{"name": "Night Terminal", "symbol": "terminal", "look": {"scheme": "dark", "colors": {"background": "#000", "text": "#33ff66", "accent": {"light": "#0a0", "dark": "#33FF66"}}, "font": "mono", "corners": 0, "motion": "still", "backdrop": {"kind": "lines", "strength": 0.2}}}"##)
        XCTAssertEqual(r.problems, [])
        XCTAssertEqual(r.profile.name, "Night Terminal")
        XCTAssertEqual(r.profile.look.colors[.background], .init(0x000000))
        XCTAssertEqual(r.profile.look.colors[.accent], .init(0x00AA00, 0x33FF66))
        XCTAssertEqual(r.profile.look.corners, 0)
        XCTAssertEqual(r.profile.settings["look.scheme"], "dark")
        XCTAssertEqual(r.profile.settings["look.font"], "mono")
        XCTAssertEqual(r.profile.look.backdrop?.kind, .lines)
    }

    /// Written down and read again, it's the same.
    func testRoundTrip() {
        let p = make(##"{"name": "A", "look": {"colors": {"background": "#101820"}, "glow": ["#fff", "#000000"], "font": "Futura", "size": 1.1}, "home": {"greeting": "Yo", "show": ["clock", "page:plants", "text: be kind"], "start": "plants"}, "places": {"hide": ["tonight"], "names": {"journal": "Logbook"}, "order": ["plants"]}, "pages": {"Plants": {"title": "Plants", "symbol": "leaf"}}, "buttons": {"limerick": {"title": "Limerick", "does": {"ask": "As a limerick: {answer}"}}}, "tools": {"water-plant": {"says": "x", "takes": {"plant": "its name"}, "run": "return 1"}}, "rules": {"eve": {"when": "21:30", "days": "mon tue", "does": {"open": "journal"}}}, "phrases": {"Focus time": "think less"}, "allow": ["ai", "weather"], "chat": {"instructions": "Be brief", "model": "opus"}, "wishes": ["A watch app"]}"##)
        XCTAssertEqual(p.problems, [])
        let again = AppProfile.read(p.profile.doc, id: p.profile.id, known: known)
        XCTAssertEqual(again.problems, [])
        XCTAssertEqual(again.profile, p.profile)
        XCTAssertEqual(p.profile.home.show, [.clock, .page("plants"), .text("be kind")])
        XCTAssertEqual(p.profile.shownPlaces, ["plants", "journal", "companions", "learn", "create", "browser", "files"])
        XCTAssertEqual(p.profile.chat.model, "claude-opus")
        XCTAssertEqual(p.profile.rules.first?.when, .time(21 * 60 + 30, days: [2, 3]))
        XCTAssertEqual(p.profile.tools.first?.id, "water_plant")
        XCTAssertEqual(p.profile.title(of: "journal"), "Logbook")
        XCTAssertEqual(ProfileGuide.lines(p.profile).first { $0.part == "start" }?.text, "opens on Plants, 3 things on it, its own greeting")
    }

    func testOnlyWhatsDifferent() {
        let a = make(##"{"look": {"colors": {"background": "#000000", "text": "#ffffff"}, "corners": 0.5}, "pages": {"plants": {"title": "Plants"}}}"##).profile
        let b = a.changed(by: JSONValue.parse(##"{"look": {"colors": {"text": "#ffcc00"}}, "pages": {"plants": null}}"##)!, known: known)
        XCTAssertEqual(b.problems, [])
        XCTAssertEqual(b.profile.look.colors[.background], .init(0))
        XCTAssertEqual(b.profile.look.colors[.text], .init(0xFFCC00))
        XCTAssertEqual(b.profile.look.corners, 0.5)
        XCTAssertTrue(b.profile.pages.isEmpty)
        XCTAssertEqual(b.profile.id, a.id)
    }

    /// A model is told what didn't work, and the rest is kept.
    func testWhatsWrongIsSaid() {
        let r = make(##"{"look": {"shadow": 3, "colors": {"background": "sort of blue", "text": "#fff"}, "font": "Wingdings"}, "home": {"start": "garage"}, "symbol": "nope.fill", "buttons": {"x": {"title": "X", "does": {"dance": true}}}, "sound": 1}"##)
        XCTAssertEqual(r.profile.look.colors, [.text: .init(0xFFFFFF)])
        XCTAssertTrue(r.profile.buttons.isEmpty)
        for word in ["shadow", "look.colors.background", "Wingdings", "garage", "nope.fill", "buttons.x.does", "sound"] {
            XCTAssertTrue(r.problems.contains { $0.contains(word) }, "\(word) in \(r.problems)")
        }
    }

    /// What guards you can't be turned off by a profile.
    func testGuards() {
        let r = make(#"{"settings": {"privacy": false, "look.compact": true, "tools.shortcuts.any": true}, "places": {"hide": ["browser"]}}"#)
        XCTAssertNil(r.profile.settings["privacy"])
        XCTAssertNil(r.profile.settings["tools.shortcuts.any"])
        XCTAssertEqual(r.profile.settings["look.compact"], true)
        XCTAssertEqual(r.profile.places.hide, ["browser"])
        XCTAssertEqual(r.problems.count, 2)
    }

    /// Whatever it puts away, the way to another profile and to Settings stays.
    func testWhatCantBeHidden() {
        let r = make(#"{"places": {"hide": ["settings", "profiles", "journal", "companions", "learn", "create", "browser", "files", "tonight"], "names": {"settings": "Garage"}}}"#)
        XCTAssertEqual(r.profile.places.hide, Set(AppProfile.placeNames))
        XCTAssertEqual(r.profile.shownPlaces, [])
        XCTAssertNil(r.profile.places.names["settings"])
        for word in ["settings", "profiles"] { XCTAssertTrue(r.problems.contains { $0.contains("“\(word)”") }, word) }
    }

    /// Pages had "internet" to ask for once, and any of the app's tools. What was saved then loads without.
    func testPagesHaveNoInternet() {
        let saved = JSONValue.parse(#"{"pages": {"news": {"title": "News"}}, "allow": ["internet", "ai", "fetch_page", "weather", "calendar_events", "ssh_run"]}"#)!
        let p = AppProfile.read(saved).profile
        XCTAssertEqual(p.allow, ["ai", "weather"])
        XCTAssertEqual(p.doc["allow"], ["ai", "weather"])
        XCTAssertEqual(p.pages.map(\.id), ["news"])
        let r = make(#"{"allow": ["internet", "web_search", "calendar", "calendar_events"]}"#)
        XCTAssertTrue(r.profile.allow.isEmpty)
        XCTAssertEqual(r.problems.count, 2)
        XCTAssertTrue(r.problems[0].contains("no internet"))
        XCTAssertFalse(ProfileGuide.text().contains("hub.fetch"))
        XCTAssertFalse(ProfileGuide.text().contains("\"internet\""))
    }

    /// Read back from its file, where the models and tools aren't known.
    func testWhatItUsesIsStillThereAfterARestart() {
        let p = make(#"{"allow": ["ai", "timer_start"], "chat": {"model": "opus"}}"#).profile
        XCTAssertEqual(AppProfile.read(p.doc, id: p.id).profile, p)
    }

    func testTheGuideKnowsTheUsersData() {
        XCTAssertTrue(ProfileGuide.parts(for: "make me a page with my week and my mood").isSuperset(of: [.pages, .data]))
        XCTAssertTrue(ProfileGuide.parts(for: "a button that sums up my calendar").isSuperset(of: [.buttons, .data]))
        XCTAssertFalse(ProfileGuide.parts(for: "a page to keep track of my plants").contains(.data))
        XCTAssertFalse(ProfileGuide.parts(for: "make it look like my old journal").contains(.pages))
        let t = ProfileGuide.text([.data])
        for k in PageData.Kind.allCases { XCTAssertTrue(t.contains("\(k.rawValue) "), k.rawValue) }
        for t in PageData.tools where t != "offline_lookup" && t != "alarm_cancel" { XCTAssertTrue(ProfileGuide.text([.pages]).contains(t), t) }
    }

    func testTextCanAlwaysBeRead() {
        // pale yellow on white, grey on grey, red on red
        for (bg, text, accent) in [(0xFFFFFF, 0xFFFFAA, 0xFFFF00), (0x777777, 0x808080, 0x7A7A7A), (0x990000, 0xAA0000, 0x990000), (0x000000, 0x111111, 0x000000), (0x33FF66, 0x33FF66, 0x33FF66)] as [(UInt32, UInt32, UInt32)] {
            var l = AppProfile.Look()
            l.colors = [.background: .init(bg), .text: .init(text), .accent: .init(accent), .quiet: .init(text)]
            for dark in [true, false] {
                let s = ProfilePaint.shades(l, dark: dark)
                XCTAssertGreaterThanOrEqual(ProfilePaint.contrast(s[.text]!.rgb, s[.background]!.rgb), 4.5)
                XCTAssertGreaterThanOrEqual(ProfilePaint.contrast(s[.textSecondary]!.rgb, s[.background]!.rgb), 4.4)
                XCTAssertGreaterThanOrEqual(ProfilePaint.contrast(s[.onProminent]!.rgb, s[.prominent]!.rgb), 4.4)
                XCTAssertGreaterThanOrEqual(ProfilePaint.contrast(s[.prominent]!.rgb, s[.background]!.rgb), 1.7)
            }
        }
        XCTAssertTrue(ProfilePaint.shades(.init(), dark: true).isEmpty)
    }

    /// Only an accent: the page stays the app's own.
    func testOneColour() {
        var l = AppProfile.Look()
        l.colors = [.accent: .init(0xE5484D)]
        let s = ProfilePaint.shades(l, dark: true)
        XCTAssertNil(s[.background])
        XCTAssertEqual(s[.prominent]?.rgb, 0xE5484D)
    }

    func testColours() {
        XCTAssertEqual(AppProfile.Reader.color("#abc"), 0xAABBCC)
        XCTAssertEqual(AppProfile.Reader.color("rgb(255, 128, 0)"), 0xFF8000)
        XCTAssertEqual(AppProfile.Reader.color("Black"), 0)
        XCTAssertEqual(AppProfile.Reader.color("#11223344"), 0x112233)
        XCTAssertNil(AppProfile.Reader.color("#12345"))
        XCTAssertNil(AppProfile.Reader.color("bluish"))
    }

    func testAReplyWithoutTools() {
        let r = ProfileGuide.read("""
        Here it is:
        ```json
        {"name": "Garden", "pages": {"plants": {"title": "Plants"}}}
        ```
        ```html
        <!doctype html><h1>Plants</h1>
        ```
        """)
        XCTAssertEqual(r?.change["name"], "Garden")
        XCTAssertEqual(r?.pages["plants"], "<!doctype html><h1>Plants</h1>")
        XCTAssertEqual(ProfileGuide.read(#"Sure. {"look": {"corners": 0}} Done."#)?.change["look"]?["corners"], 0)
        XCTAssertEqual(ProfileGuide.read("```json\n{\"a\": 1}\n```\n```html garden-log\n<p>x</p>\n```")?.pages.keys.first, "garden-log")
        XCTAssertNil(ProfileGuide.read("I can't do that."))
    }

    func testOnlyThePartsItsAbout() {
        XCTAssertEqual(ProfileGuide.parts(for: "make everything green on black like a terminal"), [.look])
        XCTAssertTrue(ProfileGuide.parts(for: "I want a page to keep track of my plants").contains(.pages))
        XCTAssertTrue(ProfileGuide.parts(for: "every evening at 9 pm remind me to write").contains(.rules))
        XCTAssertEqual(ProfileGuide.parts(for: "surprise me"), [.look, .home])
        XCTAssertLessThan(ProfileGuide.text([.look]).count, ProfileGuide.text().count / 2)
        for p in ProfileGuide.Part.allCases { XCTAssertTrue(ProfileGuide.text().contains(p.rawValue + ":")) }
    }

    /// Everything the guide teaches is something the reader knows.
    func testTheGuideIsTrue() {
        let r = make(##"{"look": {"scheme": "auto", "messages": "title", "light": false, "states": {"thinking": ["#fff"]}, "weight": "thin", "glass": "solid", "space": 1.2}, "home": {"align": "middle", "mode": "chat", "hint": "Hm?"}, "places": {"symbols": {"files": "tray"}}, "settings": {"look.compact": true}, "buttons": {"b": {"title": "B", "symbol": "star", "on": "home", "does": {"run": "return 'x'", "then": "copy"}}}, "rules": {"r": {"when": "page:journal", "does": {"say": ["think less"]}}}}"##)
        XCTAssertEqual(r.problems, [])
        XCTAssertEqual(r.profile.settings["look.scheme"], "system")
    }

    func testWhenARuleIsDue() {
        let cal = Calendar.gregorian()
        let monday = cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 22))!
        let r = AppProfile.Rule(id: "r", when: .time(21 * 60, days: []), does: .open("journal"))
        XCTAssertEqual(r.next(after: monday, calendar: cal), cal.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 21)))
        let w = AppProfile.Rule(id: "r", when: .time(21 * 60, days: [2]), does: .open("journal"))
        XCTAssertEqual(w.next(after: monday, calendar: cal), cal.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: 21)))
    }

    func testSwitchingByVoice() {
        let s = AppSpeech(profiles: [.init("1", ["Night Terminal"]), .init("2", ["Garden"])], pages: [.init("plants", ["Plants"])])
        XCTAssertEqual(s.read("switch to my night terminal profile")?.steps, [.wear("1")])
        XCTAssertEqual(s.read("Use Garden")?.steps, [.wear("2")])
        XCTAssertEqual(s.read("back to the standard look")?.steps, [.wear("")])
        XCTAssertEqual(s.read("open my plants")?.steps, [.page("plants")])
        XCTAssertNil(s.read("use garden tools safely"))
        XCTAssertNil(s.read("what is a garden"))
    }
}
