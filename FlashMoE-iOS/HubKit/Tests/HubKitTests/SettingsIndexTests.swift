import XCTest
@testable import HubKit

final class SettingsIndexTests: XCTestCase {
    private func first(_ text: String) -> String? { SettingsIndex.find(text).first?.id }

    func testEveryLineIsUsable() {
        let all = SettingsIndex.all
        XCTAssertEqual(Set(all.map(\.id)).count, all.count, "an id is there twice")
        XCTAssertEqual(Set(all.map { $0.name.lowercased() }).count, all.count, "two settings have the same name")
        let keys = all.compactMap { e -> String? in if case .saved(let k, _) = e.control { k } else { nil } }
        XCTAssertEqual(Set(keys).count, keys.count, "two settings are saved in the same place")
        for e in all { XCTAssertFalse(e.words.isEmpty, e.id) }
        for p in SettingEntry.Page.allCases { XCTAssertTrue(all.contains { $0.page == p }, "nothing is on \(p.name)") }
    }

    func testEachIsFoundByItsOwnName() {
        for e in SettingsIndex.all { XCTAssertEqual(first(e.name), e.id, e.name) }
    }

    func testEverydayWords() {
        let asked = [
            "dark mode": "look.scheme", "night mode": "look.scheme", "how do I turn on dark mode": "look.scheme",
            "bigger text": "look.size", "font size": "look.size", "app icon": "look.colour",
            "api key": "account.add", "add openai key": "account.add", "wifi only": "model.cellular", "mobile data": "model.cellular",
            "how much have I spent": "spend", "cost": "spend", "spending limit": "spend.budget",
            "custom instructions": "answers.instructions", "system prompt": "answers.instructions",
            "read aloud": "voice", "speech to text": "voice.dictation",
            "stop asking before it clicks": "tools.ask.browser", "wikipedia": "files.library",
            "chat is too long": "model.context", "context size": "model.context", "think longer": "model.thinking",
            "remember things about me": "memory", "forget me": "memory", "dynamic island": "app.lock",
            "health app": "journal.health", "apple watch": "journal.health", "promises": "loose",
            "face id": "journal.lock", "chatgpt export": "app.import", "wipe everything": "app.delete",
            "crash": "dev.logs",
            "claude code": "connect.agents", "github token": "connect.github", "plugins": "connect.mcp", "ssh": "connect.computers",
            "new version": "app.updates", "free up space": "model.phone", "hide my phone number": "privacy",
            "test a new model with my own questions": "model.exam", "quiz notification": "quiz.remind",
            "morning brief": "tonight.routines", "negative prompt": "create.options", "chat bubbles": "look.messages",
            // what they were called before
            "outbox": "privacy.outbox", "privacy shield": "privacy", "loose ends": "loose", "one loose end a day": "loose.tell", "work ahead": "answers.ahead",
            "do what I say": "app.itself", "answers you can touch": "answers.touch", "your exam": "model.exam", "offline library": "files.library",
            "mood": AfterDark.setting, "default model": "model.default", "photo search": "photos.search",
        ]
        for (text, id) in asked { XCTAssertEqual(first(text), id, "“\(text)” finds \(SettingsIndex.find(text).map(\.id))") }
    }

    /// Own commands and profiles keep the ids of settings, and other pages name pages.
    func testWhatWasThereBeforeStillLeadsSomewhere() {
        let ids = """
            model.default model.auto model.autoCloud model.thinking model.context model.phone model.find model.exam model.memory model.cellular model.apple
            model.pc model.pc.new model.pc.off model.pc.screen model.pc.asks model.pc.pair model.token account.add account.edit spend spend.budget spend.prices
            spend.clear answers.instructions answers.doubt answers.words answers.touch answers.ahead answers.names style voice voice.dictation voice.speakers
            tools.on tools.each tools.search tools.ask.browser tools.ask.shortcuts tools.ask.computer tools.shortcuts.any tools.python memory skills loose
            loose.find loose.tell photos.search photos.screens privacy privacy.kinds privacy.outbox connect.computers connect.key connect.agents connect.mcp
            connect.github connect.shortcuts connect.pictures look.scheme look.colour look.glow look.size look.font look.messages look.compact look.reset
            app.profiles app.changes app.itself app.touch app.own app.lock quiz.remind app.import app.delete app.updates files.library tonight.routines
            tonight.jobs create.model create.models create.options create.forming create.comfy journal.asks journal.lock journal.companions journal.health
            journal.model journal.export companions dev.logs dev.io dev.clear
            """.split(whereSeparator: \.isWhitespace).map(String.init) + [AfterDark.setting]
        XCTAssertEqual(Set(ids).subtracting(SettingsIndex.all.map(\.id)), [])
        let pages: [SettingEntry.Page] = [.models, .accounts, .spending, .answers, .you, .voice, .tools, .connections, .app, .files, .tonight, .create, .journal, .companions, .developer]
        for p in pages { XCTAssertTrue(SettingEntry.Page.allCases.contains(p)) }
        XCTAssertEqual([SettingEntry.Page.you, .connections, .app, .files], [.memory, .computers, .look, .books])
        // the page with what's remembered is told apart by its old name too (TouchSay)
        if case .you = SettingEntry.Page.memory {} else { XCTFail("the old name isn't the page") }
        XCTAssertEqual(SettingEntry.Page.notifications.name, "Notifications")
    }

    func testWhileTypingAndMistyping() {
        XCTAssertEqual(first("dar"), "look.scheme")
        XCTAssertTrue(SettingsIndex.find("vo").contains { $0.id == "voice" })
        XCTAssertEqual(first("instrutcions"), "answers.instructions")
        XCTAssertEqual(first("privcy"), "privacy")
        XCTAssertEqual(first("wikipeda"), "files.library")
        XCTAssertEqual(first("GITHÜB"), "connect.github")
        XCTAssertEqual(first("Companions' settings"), "companions")   // a straight mark for a curly one
        XCTAssertEqual(SettingsIndex.slips("battery", "baterry"), 2)
        XCTAssertEqual(SettingsIndex.slips("form", "from"), 1)
        XCTAssertEqual(SettingsIndex.slips("", "abc"), 3)
    }

    func testNothingAndNonsense() {
        XCTAssertEqual(SettingsIndex.find(""), [])
        XCTAssertEqual(SettingsIndex.find("  ?! "), [])
        XCTAssertEqual(SettingsIndex.find("xylophone quartz"), [])
        XCTAssertLessThanOrEqual(SettingsIndex.find("settings").count, 8)
        XCTAssertEqual(SettingsIndex.find("a", limit: 3).count, 3)
    }

    func testOneWordThatFitsNowhereStillFindsTheRest() {
        XCTAssertEqual(first("dark mode zebra"), "look.scheme")
        XCTAssertEqual(SettingsIndex.find("zebra memory"), [], "half of it is too little")
    }

    func testSwitchesFlipInTheResults() {
        let e = SettingsIndex.find("mark unsure words").first
        XCTAssertEqual(e?.control, .saved("hub.showDoubt", true))
        XCTAssertEqual(e?.control.flips, true)
        XCTAssertEqual(SettingsIndex.find("spending").first?.control.flips, false)
        // asked to turn something off, a switch comes before a page about the same thing
        XCTAssertEqual(first("turn off tools"), "tools.on")
    }

    func testTheAppsOwnLinesAreFoundToo() {
        let tool = SettingEntry(id: "tool.weather", name: "Weather", page: .tools, control: .looked, words: "forecast rain temperature")
        XCTAssertEqual(SettingsIndex.find("rain", in: SettingsIndex.all + [tool]).first?.id, "tool.weather")
    }
}
