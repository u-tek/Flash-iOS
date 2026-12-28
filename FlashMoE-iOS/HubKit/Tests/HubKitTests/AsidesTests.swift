import XCTest
@testable import HubKit

final class AsidesTests: XCTestCase {
    func testToldAheadOfTheirWords() {
        var m = Message.user("Rain?")
        XCTAssertEqual(m.told, [m])
        m.aside = [Aside(.time, "It's noon."), Aside(.memory, "- lives in Oslo")]
        XCTAssertEqual(m.told.map(\.parts), [[.text("<app>\nIt's noon.\n\n- lives in Oslo\n</app>"), .text("Rain?")]])
        XCTAssertEqual(m.text, "Rain?")
        // after a tool, what the app has to say comes behind the results
        let p = Attachment(kind: .image, mimeType: "image/jpeg", fileName: "p", displayName: "p", byteCount: 1)
        var t = Message(role: .tool, parts: [.toolResult(ToolResult(callId: "1", name: "a", content: "ok"))])
        t.aside = [Aside(.look, "This is how it looks", picture: p)]
        XCTAssertEqual(t.told.map(\.role), [.tool, .user])
        XCTAssertEqual(t.told[1].parts, [.attachment(p), .text("<app>\nThis is how it looks\n</app>")])
    }

    func testSaidAgainOnlyWhenItsDifferent() {
        var c: [Message] = [.user("a"), Message(role: .assistant, parts: [.text("b")])]
        c.insert(.user("0"), at: 0)
        func ask(_ files: String) {
            c.append(.user("next"))
            c.tell(Aside(.time, "now"))
            c.tell(Aside(.files, files))
        }
        ask("index.html (2 KB)"); ask("index.html (2 KB)"); ask("index.html (3 KB)"); ask("index.html (2 KB)")
        XCTAssertEqual(c.suffix(4).map { $0.aside!.map(\.kind) }, [[.time, .files], [.time], [.time, .files], [.time, .files]])
        // going on with a reply says nothing new
        let was = c
        c.tell(Aside(.files, "index.html (9 KB)"))
        XCTAssertEqual(c, was)
    }

    /// It was changed and the change taken back: it's as it was told, but not as the model left it.
    func testSaidAgainAfterAChange() {
        func chat(_ kind: Aside.Kind, _ reply: ContentPart) -> [Aside.Kind]? {
            var c = [Message.user("a")]
            c.tell(Aside(kind, "one"))
            c += [Message(role: .assistant, parts: [reply]), .user("b")]
            c.tell(Aside(kind, "one"))
            return c[2].aside?.map(\.kind)
        }
        let call = ContentPart.toolCall(ToolCall(id: "1", name: "edit", argumentsJSON: "{}"))
        XCTAssertEqual(chat(.files, call), [.files])
        XCTAssertNil(chat(.files, .text("Fine.")))
        XCTAssertEqual(chat(.state, call), [.state])
        XCTAssertEqual(chat(.state, .text("Changed")), [.state])
        XCTAssertNil(chat(.skill, call))
    }

    func testKeptWithTheChat() throws {
        var m = Message.user("a")
        m.aside = [Aside(.time, "noon")]
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: JSONEncoder().encode(m)), m)
        let old = Message.user("old"), data = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("aside"))
        XCTAssertNil(try JSONDecoder().decode(Message.self, from: data).aside)
        XCTAssertEqual(try JSONDecoder().decode(Aside.self, from: Data(#"{"kind":"fromLater","text":"x"}"#.utf8)).kind, .other)
        XCTAssertEqual([old].told(like: [{ var o = old; o.aside = m.aside; return o }()])[0].aside, m.aside)
    }

    func testMemories() {
        var all = Memories()
        let long = Date(timeIntervalSince1970: 1_790_000_000), now = long.addingTimeInterval(90_000)
        all.open = [Remembered(text: "lives in Oslo", learned: long, weight: 3), Remembered(text: "sister Mia", learned: now, weight: 3)]
        all.closed = [Remembered(text: "has asthma", learned: long, weight: 3)]
        // the chat's instructions: what was known when it began, and the same for as long as it goes on
        let start = all.section(isPrivate: false, at: long.addingTimeInterval(60), most: 40)!
        XCTAssertTrue(start.contains("Oslo") && !start.contains("Mia") && !start.contains("asthma"))
        // what was learned since comes with the next question, once
        let more = all.more(isPrivate: false, about: "Mia's birthday", had: start, at: now.addingTimeInterval(60))
        XCTAssertEqual(more?.text, "More of what you know about the user:\n- sister Mia")
        XCTAssertNil(all.more(isPrivate: false, about: "Mia's birthday", had: start + "\n" + more!.text, at: now.addingTimeInterval(120)))
        XCTAssertEqual(all.still(more!, isPrivate: false), more)
        XCTAssertEqual(all.given(in: start + "\n" + more!.text).map(\.text).sorted(), ["lives in Oslo", "sister Mia"])
        // and is gone from the chat when it's forgotten
        all.open.removeLast()
        XCTAssertNil(all.still(more!, isPrivate: false))
        let time = Aside(.time, "noon")
        XCTAssertEqual(all.still(time, isPrivate: false), time)
    }

    func testTheSiteDeskTellsOnce() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func desk(_ way: SiteDesk.Way = .tools) -> SiteDesk { SiteDesk(id: UUID(), folder: dir, name: "Sites/a", way: way, building: true, doors: .init(open: { _ in nil })) }
        var c: [Message] = [.user("make a site")]
        XCTAssertEqual(desk().asides(after: []).map(\.kind), [.site])
        XCTAssertEqual(desk(.reply).asides(after: []), [])
        for a in desk().asides(after: []) { c.tell(a) }
        try Data("<html>".utf8).write(to: dir.appendingPathComponent("index.html"))
        XCTAssertEqual(desk().asides(after: c).map(\.kind), [.files])
        // or the model called the builder, and has it from there
        let told = Message(role: .tool, parts: [.toolResult(ToolResult(callId: "1", name: SiteDesk.toolName, content: "Website builder. You're building in Sites/a/, now"))])
        XCTAssertEqual(desk().asides(after: [told]).map(\.kind), [.files])
        XCTAssertEqual(desk().asides(after: []).map(\.kind), [.site, .files])
    }

    /// In the outbox it doesn't stand under the user's name, whichever way a service packs it.
    func testTheOutboxTellsThemApart() throws {
        var c: [Message] = [.user("Rain?")]
        c.tell(Aside(.time, "It's noon."))
        let wires: [(WireFormat, String)] = [(AnthropicWire(), "https://api.anthropic.com/v1"), (OpenAIWire(), "https://api.openai.com/v1"),
                                             (OpenAIWire(), "http://192.168.1.9:1234/v1"), (GeminiWire(), "https://generativelanguage.googleapis.com/v1beta"), (ResponsesWire(), "https://chatgpt.com/backend-api/codex")]
        for (wire, url) in wires {
            let r = try wire.makeRequest(ChatRequest(model: "some-model", system: "Be short.", messages: c.flatMap(\.told)), endpoint: Endpoint(baseURL: URL(string: url)!, apiKey: "k"), loader: { _ in nil })
            let said = SentWords.parts(of: r.httpBody!, type: "application/json")
            XCTAssertEqual(said.filter { $0.kind == .you }.map(\.text), ["Rain?"], url)
            XCTAssertTrue(said.contains(SentPart(.instructions, "It's noon.")), url)
        }
    }

    func testInstructionsWithoutTheTime() {
        let s = Prompts.chat(day: nil)
        XCTAssertTrue(s.contains("<app>") && s.contains("12 words at most"))
        XCTAssertFalse(s.contains("Current date"))
    }
}
