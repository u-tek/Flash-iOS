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
            "crash": "dev.logs", "benchmark": "dev.speed", "tokens per second": "dev.speed",
            "claude code": "connect.agents", "github token": "connect.github", "plugins": "connect.mcp", "ssh": "connect.computers",
            "new version": "app.updates", "free up space": "model.phone", "hide my phone number": "privacy",
            "test a new model with my own questions": "model.exam", "quiz notification": "quiz.remind",
            "morning brief": "tonight.routines", "negative prompt": "create.options", "chat bubbles": "look.messages",
        ]
        for (text, id) in asked { XCTAssertEqual(first(text), id, "“\(text)” finds \(SettingsIndex.find(text).map(\.id))") }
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
