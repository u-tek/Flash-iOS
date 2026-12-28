import XCTest
@testable import HubKit

final class SealingTests: XCTestCase {
    func testWhereASealedChatMayGo() {
        for act in [Sealing.Act.model, Sealing.Act.picture, Sealing.Act.voice, Sealing.Act.send] {
            XCTAssertTrue(Sealing.may(true, act(.phone))); XCTAssertTrue(Sealing.may(true, act(.pc)))
            XCTAssertFalse(Sealing.may(true, act(.near))); XCTAssertFalse(Sealing.may(true, act(.cloud)))
        }
        XCTAssertFalse(Sealing.may(true, .share))
        XCTAssertFalse(Sealing.may(true, .remember(open: true))); XCTAssertTrue(Sealing.may(true, .remember(open: false)))
    }

    func testAnOpenChatMayDoItAll() {
        for p in SentPlace.allCases { XCTAssertTrue(Sealing.may(false, .model(p))); XCTAssertTrue(Sealing.may(false, .send(p))) }
        for a in [Sealing.Act.share, .remember(open: true), .tool("web_search"), .tool("server__anything")] { XCTAssertTrue(Sealing.may(false, a)) }
    }

    func testToolsThatReachTheInternetAreLeftOut() {
        for t in ["web_search", "fetch_page", "browser_open", "browser_read", "browser_click", "browser_type", "github_api", "github_push", "github_clone", "ssh_run", "ssh_upload", "pc_agent_start",
                  "run_shortcut", "weather", "places_search", "directions", "message_draft", "email_draft", "calendar_add", "reminders_add", "run_python", "run_javascript", "build_website",
                  "generate_image", "widget_edit", "write_file", "edit_file", "scan_document", "server__tool", "profile_make", "something_new"] {
            XCTAssertFalse(Sealing.may(true, .tool(t)), t)
        }
        for t in ["read_file", "calendar_events", "offline_lookup", "remember", "app_find", "find", "timer_start", "skill_save", "skill_read"] { XCTAssertTrue(Sealing.may(true, .tool(t)), t) }
    }

    /// The last word: whatever asked for it, nothing leaves from a sealed chat but to the PC.
    func testAPageCanNeitherLoadNorSend() {
        let rule = "default-src 'none'"
        let whole = Sealing.closed("<!doctype html><html lang=\"en\"><head><title>A</title></head><body><header>B</header></body></html>")
        XCTAssertTrue(whole.contains("<head><meta http-equiv=\"Content-Security-Policy\" content=\"\(rule)")); XCTAssertTrue(whole.hasSuffix("<title>A</title></head><body><header>B</header></body></html>"))
        XCTAssertTrue(Sealing.closed("<html><body>A</body></html>").hasPrefix("<html><head><meta"))
        let bare = Sealing.closed("<header>A</header>")
        XCTAssertTrue(bare.contains(rule)); XCTAssertTrue(bare.contains("<body><header>A</header></body>"))
    }

    func testARequestFromASealedChatIsTurnedBack() async throws {
        let log = SentLog(), chat = UUID()
        log.own(["100.90.1.2"])
        log.seal(chat, true)
        try SentFrom.$now.withValue(SentFrom(chat: chat)) {
            for h in ["api.openai.com", "192.168.1.5", "html.duckduckgo.com"] {
                XCTAssertThrowsError(try log.leaves(.model, to: h) { [] }, h) { XCTAssertEqual(($0 as? ProviderError)?.message, "This chat is sealed.") }
            }
            XCTAssertNoThrow(try log.leaves(.model, to: "100.90.1.2") { [] })
            XCTAssertNoThrow(try log.leaves(.model, to: "127.0.0.1") { [] })
        }
        try SentFrom.$now.withValue(SentFrom(chat: UUID())) { XCTAssertNoThrow(try log.leaves(.model, to: "api.openai.com") { [] }) }
        XCTAssertNoThrow(try log.leaves(.model, to: "api.openai.com") { [] })
        log.seal(chat, false)
        try SentFrom.$now.withValue(SentFrom(chat: chat)) { XCTAssertNoThrow(try log.leaves(.model, to: "api.openai.com") { [] }) }
        log.seal([chat])
        XCTAssertTrue(log.isSealed(chat))
        log.seal([])
        XCTAssertFalse(log.isSealed(chat))
    }

    /// It's still known in what a task starts.
    func testTheChatIsKnownInWhatItStarts() async {
        let chat = UUID()
        let t = SentFrom.$now.withValue(SentFrom(chat: chat)) { Task { await withTaskGroup(of: UUID?.self) { g in g.addTask { SentFrom.now?.chat }; return await g.next() ?? nil } } }
        let found = await t.value
        XCTAssertEqual(found, chat)
        let s = SentFrom.$now.withValue(SentFrom(chat: chat)) { AsyncStream<UUID?> { c in Task { c.yield(SentFrom.now?.chat); c.finish() } } }
        for await x in s { XCTAssertEqual(x, chat) }
    }
}
