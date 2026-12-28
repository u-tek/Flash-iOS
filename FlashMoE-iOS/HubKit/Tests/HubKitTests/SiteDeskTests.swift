import XCTest
@testable import HubKit

/// Answers with what it's given, in small pieces, and keeps what it was asked.
private final class Script: ChatProvider, @unchecked Sendable {
    var replies: [(String, [ToolCall], StopReason)]
    var asked: [ChatRequest] = []
    let server: String?
    init(_ r: [(String, [ToolCall], StopReason)] = [], server: String? = nil) { replies = r; self.server = server }

    func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
        asked.append(request)
        let next = server == nil ? replies.removeFirst() : Self.ask(server!, request)
        return AsyncThrowingStream { c in
            var rest = Substring(next.0)
            while !rest.isEmpty { c.yield(.text(String(rest.prefix(60)))); rest = rest.dropFirst(60) }
            for t in next.1 { c.yield(.toolCall(t)) }
            c.yield(.done(next.2))
            c.finish()
        }
    }

    /// llama-server, through curl (no URLSession in the Linux build of these tests).
    static func ask(_ server: String, _ r: ChatRequest) -> (String, [ToolCall], StopReason) {
        #if os(Linux) || os(macOS)
        var list: [JSONValue] = []
        if let s = r.system { list.append(["role": "system", "content": .string(s)]) }
        for m in r.messages { list.append(["role": .string(m.role.rawValue), "content": .string(m.text)]) }
        let body: JSONValue = ["messages": .array(list), "max_tokens": .number(Double(r.maxTokens ?? 2048)), "temperature": 0.6, "top_p": 0.95,
                               "chat_template_kwargs": ["enable_thinking": .bool(false)]]
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("ask-\(UUID().uuidString).json")
        try? Data(body.jsonString.utf8).write(to: f)
        let out = run("/usr/bin/curl", ["-s", "--max-time", "3000", server + "/v1/chat/completions", "-H", "content-type: application/json", "-d", "@" + f.path])
        let j = JSONValue.parse(out), ch = j?["choices"]?[0]
        print("ASKED \(r.messages.count) messages, \(j?["usage"]?["prompt_tokens"]?.intValue ?? 0) tokens in, \(j?["usage"]?["completion_tokens"]?.intValue ?? 0) out, room \(r.maxTokens ?? 0), \(ch?["finish_reason"]?.stringValue ?? out)")
        return (ch?["message"]?["content"]?.stringValue ?? "", [], ch?["finish_reason"]?.stringValue == "length" ? .maxTokens : .endTurn)
        #else
        return ("", [], .endTurn)
        #endif
    }

    #if os(Linux) || os(macOS)
    static func run(_ tool: String, _ args: [String]) -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; p.standardOutput = pipe
        try? p.run()
        let d = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: d, as: UTF8.self)
    }
    #endif
}

private final class Log: @unchecked Sendable { var stages: [SiteDesk.Stage] = []; var opened = 0; var made: [String] = [] }

final class SiteDeskTests: XCTestCase {
    private func folder() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("site-\(UUID().uuidString)") }
    private let fine: JSONValue = ["title": "T", "text": "Hi", "pressed": 1, "width": 390, "errors": .array([])]

    /// One answer, as the chat would show it; no code may ever be visible.
    private func answer(_ p: ChatProvider, _ desk: SiteDesk, _ text: String, before: [Message] = [], tools: [AgentTool] = [], steps: Int = 12, stays: Bool = false) async throws -> [Message] {
        var out: [Message] = []
        let r = ChatRequest(model: "m", system: desk.guidance(), messages: before + [.user(text)], tools: tools.map(\.spec))
        for try await e in Agent.run(provider: p, request: r, tools: tools, modelLabel: "M", context: ToolContext(conversationId: UUID()), maxSteps: steps,
                                     workshop: desk.workshop, saveImage: { _, _ in nil }, approve: { _ in true }) {
            if case .messages(let m) = e {
                out = m
                for x in m where x.role == .assistant && !stays {
                    XCTAssertFalse(x.text.contains("<html") || x.text.contains("<<<<<<<") || x.text.contains("font-size:"), "code in the chat: \(x.text.prefix(300))")
                }
            }
        }
        return out
    }

    private let page = "<!DOCTYPE html>\n<html><head><title>Crumb | Bread</title><link rel=\"stylesheet\" href=\"style.css\"></head>\n<body>\n<h1>Crumb</h1>\n<img src=\"images/sourdough-loaf.jpg\" alt=\"Loaf\">\n<button onclick=\"order()\">Order</button>\n<script src=\"app.js\"></script>\n</body></html>"

    /// A model made for web pages: its own brief, time to think, and a page with no fence around it.
    func testAPageFromAModelMadeForPages() async throws {
        let dir = folder(), log = Log(), fine = self.fine
        defer { try? FileManager.default.removeItem(at: dir) }
        let desk = SiteDesk(id: UUID(), folder: dir, name: "Sites/bakery", way: .reply, context: 32_768, building: true, designer: true, doors: .init(
            open: { _ in (fine, nil) }, made: { t, _ in log.made.append(t) }))
        XCTAssertTrue(desk.guidance()!.contains("polished HTML experiences in React") && desk.guidance()!.contains("images/sourdough-loaf.jpg"))
        let whole = "<!doctype html>\n<html lang=\"en\"><head><title>Crumb | Bread</title></head>\n<body><div id=\"root\"></div>\n<script type=\"text/babel\" data-presets=\"react\">\nconst App = () => <h1>Crumb</h1>;\n</script>\n</body>\n</html>"
        // cut off on the way, and gone on with
        let p = Script([(String(whole.prefix(200)), [], .maxTokens), (String(whole.dropFirst(200)), [], .endTurn)])
        let m = try await answer(p, desk, "make a website for my bakery")
        XCTAssertEqual(SiteDesk.read(dir)["index.html"], whole)
        XCTAssertEqual(log.made, ["Crumb"])
        XCTAssertNil(p.asked[0].reasoning)
        XCTAssertFalse(m.contains { $0.text.contains("doctype") })
        // changes go as with every other model
        let again = SiteDesk(id: desk.id, folder: dir, name: "Sites/bakery", way: .reply, context: 32_768, building: false, designer: true, doors: .init(open: { _ in (fine, nil) }))
        XCTAssertTrue(again.guidance()!.contains("SEARCH"))
        let q = Script([("<<<<<<< SEARCH\n<h1>Crumb</h1>\n=======\n<h1>Crumbs</h1>\n>>>>>>> REPLACE\nDone.", [], .endTurn)])
        _ = try await answer(q, again, "call it Crumbs")
        XCTAssertEqual(q.asked[0].reasoning, .off)
    }

    /// What it thought stays above the site, and everything it puts out can be watched.
    func testThinkingStaysWithTheSite() async throws {
        struct Thinker: ChatProvider {
            func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
                AsyncThrowingStream { c in
                    for e in [ChatEvent.reasoning("A warm palette."), .text("<!doctype html>\n<html><head><title>Crumb</title></head>"), .text("<body><h1>Crumb</h1></body>\n</html>"), .done(.endTurn)] { c.yield(e) }
                    c.finish()
                }
            }
        }
        final class Seen: @unchecked Sendable { let lock = NSLock(); var draft = LiveDraft(), kinds: [LiveDraft.Kind] = []; var starts = 0 }
        let dir = folder(), fine = self.fine, seen = Seen()
        defer { try? FileManager.default.removeItem(at: dir) }
        let desk = SiteDesk(id: UUID(), folder: dir, name: "Sites/bakery", way: .reply, context: 32_768, building: true, designer: true, doors: .init(open: { _ in (fine, nil) }))
        var out: [Message] = []
        for try await e in Agent.run(provider: Thinker(), request: ChatRequest(model: "m", messages: [.user("make a website for my bakery")]), tools: [], modelLabel: "M",
                                     context: ToolContext(conversationId: UUID()), workshop: desk.workshop,
                                     watch: { ev in
                                         seen.lock.lock(); defer { seen.lock.unlock() }
                                         if let ev { seen.draft.add(ev) } else { seen.draft = LiveDraft(); seen.starts += 1 }
                                         if seen.kinds.last != seen.draft.kind { seen.kinds.append(seen.draft.kind) }
                                     },
                                     saveImage: { _, _ in nil }, approve: { _ in true }) {
            if case .messages(let m) = e { out = m }
        }
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].reasoning, "A warm palette.")
        XCTAssertTrue(out[0].parts.contains { if case .artifact = $0 { return true }; return false })
        XCTAssertEqual(seen.starts, 1)
        XCTAssertEqual(seen.kinds, [.words, .thinking, .words])
        XCTAssertTrue(seen.draft.shown.text.hasSuffix("</html>"))
    }

    func testAWebsiteFromAReply() async throws {
        let dir = folder(), log = Log()
        let broken: JSONValue = ["title": "T", "text": "Hi", "pressed": 1, "width": 390,
                                 "errors": .array([["kind": "error", "text": "ReferenceError: total is not defined", "file": "app.js", "line": 2, "doing": "“Order” is pressed"]])]
        let fine = self.fine
        let desk = SiteDesk(id: UUID(), folder: dir, name: "Sites/bakery", way: .reply, context: 16_384, building: true, doors: .init(
            open: { _ in log.opened += 1; return (log.opened == 1 ? broken : fine, nil) },
            pictures: { w in (Dictionary(uniqueKeysWithValues: w.map { ($0.file, Data("jpg".utf8)) }), w.map { "\($0.file): someone" }) },
            made: { t, _ in log.made.append(t) }, stage: { log.stages.append($0) }))
        let css = "body { font-size: 17px; }"
        let whole = "Here's your site:\n\n```html index.html\n\(page)\n```\n\n**style.css**\n```css\n\(css)\n```\n\n```js app.js\nfunction order() {\n  total.x = 1;\n}\n```\nA page for a bakery called Crumb."
        // cut off in the middle, gone on with, broken, fixed
        let p = Script([(String(whole.prefix(330)), [], .maxTokens), (String(whole.dropFirst(330)), [], .endTurn),
                        ("<<<<<<< SEARCH\n  total.x = 1;\n=======\n  alert(1);\n>>>>>>> REPLACE\nFixed the order button.", [], .endTurn)])
        let m = try await answer(p, desk, "make me a website for my bakery")
        XCTAssertEqual(m.count, 1)
        XCTAssertEqual(m[0].parts, [.artifact(id: desk.id, title: "Crumb"), .text("A page for a bakery called Crumb.")])
        XCTAssertEqual(SiteDesk.names(dir), ["app.js", "images/credits.txt", "images/sourdough-loaf.jpg", "index.html", "style.css"])
        let files = SiteDesk.read(dir)
        XCTAssertEqual(files["app.js"], "function order() {\n  alert(1);\n}")
        XCTAssertEqual(files["style.css"], "img { max-width: 100%; height: auto; }\n" + css)
        XCTAssertEqual(files["index.html"], page)
        XCTAssertEqual(p.asked.count, 3)
        XCTAssertTrue(p.asked[2].messages.last!.text.contains("total is not defined, when “Order” is pressed (app.js, line 2):\n   function order() {\n     total.x = 1;"), p.asked[2].messages.last!.text)
        XCTAssertEqual(p.asked[2].reasoning, .off)
        XCTAssertEqual(log.made, ["Crumb"])
        XCTAssertEqual(log.stages.last, .done(problems: 0))
        XCTAssertTrue(log.stages.contains(.pictures(1)) && log.stages.contains(.fixing(1)))

        // the next message changes it, and the model sees the site as it is now
        let again = SiteDesk(id: desk.id, folder: dir, name: "Sites/bakery", way: .reply, context: 16_384, building: false, doors: .init(open: { _ in (fine, nil) }))
        let q = Script([("<<<<<<< SEARCH\n<h1>Crumb</h1>\n=======\n<h1>Crumbs</h1>\n>>>>>>> REPLACE\nThe name is Crumbs now.", [], .endTurn)])
        let n = try await answer(q, again, "call it Crumbs", before: [.user("make me a website for my bakery")] + m)
        XCTAssertEqual(n[0].text, "The name is Crumbs now.")
        XCTAssertTrue(SiteDesk.read(dir)["index.html"]!.contains("<h1>Crumbs</h1>"))
        XCTAssertTrue(q.asked[0].messages.last!.text.contains("alert(1);") && q.asked[0].messages.last!.text.hasSuffix("call it Crumbs"))
        XCTAssertTrue(q.asked[0].messages[1].text.contains("The site “Crumb”"))
        try? FileManager.default.removeItem(at: dir)
    }

    func testThePageIsShownWhileItsWritten() async throws {
        let dir = folder(), fine = self.fine
        final class Seen: @unchecked Sendable { var drafts: [[String: String]] = [] }
        let seen = Seen()
        let desk = SiteDesk(id: UUID(), folder: dir, name: "Sites/bakery", way: .reply, building: true, doors: .init(
            open: { _ in (fine, nil) }, draft: { seen.drafts.append($0) }))
        let long = page.replacingOccurrences(of: "<h1>Crumb</h1>", with: "<h1>Crumb</h1>\n" + (0..<150).map { "<p>Loaf \($0)</p>" }.joined(separator: "\n"))
        let whole = "```html index.html\n\(long)\n```\n```css style.css\nh1 { color: red; }\n```\n```js app.js\nlet a = 1;\n```\nDone."
        // every few letters, as they come in
        for n in stride(from: 40, through: whole.count + 40, by: 40) { _ = desk.workshop.live(Message(role: .assistant, parts: [.text(String(whole.prefix(n)))])) }
        // twice while the page is written, then once for each file that's finished
        XCTAssertEqual(seen.drafts.count, 5)
        XCTAssertFalse(seen.drafts[0]["index.html"]!.contains("</html>"))
        XCTAssertEqual(seen.drafts.map(\.count), [1, 1, 1, 2, 3])
        XCTAssertTrue(seen.drafts[2]["index.html"]!.contains("</html>"))

        _ = try await answer(Script([(whole, [], .endTurn)]), desk, "make me a website for my bakery")

        // a tapped part goes to the model, not into the chat
        let part = try XCTUnwrap(SitePart(selector: "header > h1", tag: "H1", text: "Crumb"))
        let again = SiteDesk(id: desk.id, folder: dir, name: "Sites/bakery", way: .reply, building: false, part: part, doors: .init(open: { _ in (fine, nil) }, draft: { seen.drafts.append($0) }))
        let q = Script([("<<<<<<< SEARCH\n<h1>Crumb</h1>\n=======\n<h1>Crumbs</h1>\n>>>>>>> REPLACE\nDone.", [], .endTurn)])
        let m = try await answer(q, again, part.said("Say it differently"))
        XCTAssertTrue(q.asked[0].messages.last!.text.contains("Headline: say it differently\n\n(The user tapped the headline in the page and means it: the element at `header > h1`, which reads “Crumb”."), q.asked[0].messages.last!.text)
        XCTAssertEqual(m.last?.text, "Done.")
        XCTAssertTrue(seen.drafts.last!["index.html"]!.contains("<h1>Crumbs</h1>"))
        try? FileManager.default.removeItem(at: dir)
    }

    func testOtherAnswersStayAsTheyAre() async throws {
        let dir = folder()
        let desk = SiteDesk(id: UUID(), folder: dir, name: "Sites/x", way: .reply, building: false, doors: .init(open: { _ in nil }))
        XCTAssertNil(desk.guidance())
        let t = "Use a list:\n```html\n<ul><li>One</li></ul>\n```\nand\n```bash\nls\n```"
        let m = try await answer(Script([(t, [], .endTurn)]), desk, "how do I make a list in html")
        XCTAssertEqual(m[0].parts, [.text(t)])
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }

    /// A small demo nobody asked for as a page runs in the reply; one that needs the internet, a
    /// large one and one that was asked for are made as sites.
    func testASmallThingStaysInTheReply() async throws {
        let dir = folder()
        let fine = self.fine
        func desk(_ building: Bool = false) -> SiteDesk { SiteDesk(id: UUID(), folder: dir, name: "Sites/x", way: .reply, building: building, doors: .init(open: { _ in (fine, nil) })) }
        let toy = "Here:\n```html\n<!doctype html><html><head><title>Pendulum</title><style>body{margin:0}</style></head><body><canvas></canvas><script>\(String(repeating: "step();", count: 40))</script></body></html>\n```\nDrag it."
        let m = try await answer(Script([(toy, [], .endTurn)]), desk(), "show me how a pendulum swings", stays: true)
        XCTAssertEqual(m[0].parts, [.text(toy)])
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
        for other in [toy.replacingOccurrences(of: "<script>", with: "<script src=\"https://cdn.example/a.js\"></script><script>"), toy.replacingOccurrences(of: "step();", with: String(repeating: "step();", count: 40))] {
            let m = try await answer(Script([(other, [], .endTurn)]), desk(), "show me how a pendulum swings", stays: true)
            XCTAssertFalse(m[0].text.contains("<html"))
            XCTAssertTrue(m[0].parts.contains { if case .artifact = $0 { true } else { false } })
            try? FileManager.default.removeItem(at: dir)
        }
        let asked = try await answer(Script([(toy, [], .endTurn)]), desk(true), "make a page with a pendulum")
        XCTAssertTrue(asked[0].parts.contains { if case .artifact = $0 { true } else { false } })
        try? FileManager.default.removeItem(at: dir)
    }

    private struct Writer: AgentTool {
        let root: URL
        var spec: ToolSpec { ToolSpec(name: "write_file", description: "", parameters: [:]) }
        func run(_ a: JSONValue, context: ToolContext) async throws -> ToolOutput {
            let u = root.appendingPathComponent(a["path"]!.stringValue!)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            let old = a["append"]?.boolValue == true ? (try? String(contentsOf: u, encoding: .utf8)) ?? "" : ""
            try Data((old + a["content"]!.stringValue!).utf8).write(to: u)
            return ToolOutput("Saved.")
        }
    }

    func testAWebsiteWithFileTools() async throws {
        let root = folder(), dir = root.appendingPathComponent("Sites/bakery"), log = Log(), fine = self.fine
        let shot = Attachment(kind: .image, mimeType: "image/jpeg", fileName: "a.jpg", displayName: "Page", byteCount: 1)
        let desk = SiteDesk(id: UUID(), folder: dir, name: "Sites/bakery", way: .tools, seesPictures: true, building: true, doors: .init(
            open: { _ in log.opened += 1; return (fine, shot) }, made: { t, _ in log.made.append(t) }))
        func write(_ id: String, _ f: String, _ code: String, append: Bool = false) -> ToolCall {
            let j: JSONValue = append ? ["path": .string("Sites/bakery/" + f), "content": .string(code), "append": true] : ["path": .string("Sites/bakery/" + f), "content": .string(code)]
            return ToolCall(id: id, name: "write_file", argumentsJSON: j.jsonString)
        }
        var half = write("2", "index.html", page)
        half.argumentsJSON = "{\"path\":\"Sites/bakery/index.html\",\"content\":" + String(JSONValue.string(page).jsonString.dropLast(60))
        let had = PartialJSON.value(half.argumentsJSON)!["content"]!.stringValue!
        let p = Script([("", [write("1", "style.css", "body{}"), half], .maxTokens), ("", [write("3", "index.html", String(page.dropFirst(had.count)), append: true), write("4", "app.js", "function order() {}")], .toolUse), ("It's a bakery page.", [], .endTurn)])
        let m = try await answer(p, desk, "make me a website for my bakery", tools: [Writer(root: root)])
        XCTAssertEqual(SiteDesk.read(dir)["index.html"], page)
        XCTAssertEqual(log.opened, 1)
        XCTAssertTrue(m[1].toolResults.last!.content.contains("append: true"))
        XCTAssertTrue(m[3].toolResults.last!.content.contains("it works"))
        XCTAssertTrue(m[3].parts.contains(.artifact(id: desk.id, title: "Crumb")))
        XCTAssertEqual(m.last?.text, "It's a bakery page.")
        XCTAssertEqual(p.asked[2].messages.last?.attachments, [shot])   // sees the page, and it isn't in the chat
        XCTAssertFalse(m.contains { $0.role == .user })
        try? FileManager.default.removeItem(at: root)
    }

    /// The card is there from the first line on, once in the answer, and says which file is being written.
    func testTheCardIsThereWhileFilesAreWritten() async throws {
        let dir = folder().appendingPathComponent("Sites/bakery"), log = Log(), id = UUID(), first = UUID()
        let desk = SiteDesk(id: id, folder: dir, name: "Sites/bakery", way: .tools, building: true, doors: .init(open: { _ in nil }, stage: { log.stages.append($0) }))
        let w = desk.workshop
        let m = Message(id: first, role: .assistant, parts: [.text("I'll make it.")])
        XCTAssertEqual(w.live(m), m.parts)
        w.draft("write_file", "{\"path\":\"notes.txt\",\"content\":\"a")   // not the site's
        XCTAssertEqual(w.live(m), m.parts)
        w.draft("write_file", "{\"path\":\"Sites/bakery/index.html\",\"content\":\"<html><head><title>Crumb</title>\\n<body>\\n<h1>")
        XCTAssertEqual(log.stages, [.writing(file: "index.html", lines: 3)])
        XCTAssertEqual(w.live(m), m.parts + [.artifact(id: id, title: "Crumb")])
        w.draft("write_file", "{\"path\":\"Sites/bakery/style.css\",\"content\":\"body {")
        XCTAssertEqual(w.live(Message(role: .assistant, parts: [])), [])
        desk.ended()
        XCTAssertEqual(log.stages.last, .done(problems: 0))
    }

    /// Stopped halfway: the part that's written is kept as a site.
    func testAStoppedSiteIsKept() throws {
        let dir = folder(), log = Log()
        let desk = SiteDesk(id: UUID(), folder: dir, name: "Sites/bakery", way: .reply, building: true, doors: .init(open: { _ in nil }, made: { t, _ in log.made.append(t) }))
        _ = desk.workshop.live(Message(role: .assistant, parts: [.text("```html index.html\n" + page.prefix(200))]))
        desk.stopped()
        XCTAssertEqual(log.made, ["Crumb"])
        XCTAssertTrue(SiteDesk.read(dir)["index.html"]?.contains("<h1>Crumb</h1>") == true)
        try? FileManager.default.removeItem(at: dir)
    }

    /// Nothing in the message says "website": the model calls the builder itself.
    func testAModelOnThePhoneStartsTheBuilder() async throws {
        let dir = folder(), log = Log(), fine = self.fine
        let desk = SiteDesk(id: UUID(), folder: dir, name: "Sites/order", way: .reply, context: 16_384, building: false, system: "Be kind.", doors: .init(
            open: { _ in log.opened += 1; return (fine, nil) }, made: { t, _ in log.made.append(t) }, stage: { log.stages.append($0) }))
        XCTAssertNil(desk.guidance())
        let call = ToolCall(id: "1", name: SiteDesk.toolName, argumentsJSON: "{\"brief\":\"A page where people order bread\",\"kind\":\"app\"}")
        let p = Script([("", [call], .toolUse), ("Shall I add a cart?", [], .endTurn), ("```html index.html\n\(page)\n```\n```css style.css\nbody { font-size: 17px; }\n```\n```js app.js\nfunction order() {}\n```\nPeople can order bread now.", [], .endTurn)])
        let m = try await answer(p, desk, "people should be able to order from me online", tools: [desk.tool])
        XCTAssertEqual(m.last?.parts, [.artifact(id: desk.id, title: "Crumb"), .text("People can order bread now.")])
        XCTAssertEqual(log.made, ["Crumb"])
        XCTAssertEqual(p.asked.count, 3)
        XCTAssertEqual(p.asked[0].tools.map(\.name), [SiteDesk.toolName])
        // what it builds with: the builder's instructions, no tools, and the job in the user's message
        let b = p.asked[1]
        XCTAssertTrue(b.system!.hasPrefix("Be kind.") && b.system!.contains("```html index.html") && b.system!.contains("hub.storage"))
        XCTAssertTrue(b.tools.isEmpty)
        XCTAssertEqual(b.messages.map(\.role), [.user])
        XCTAssertTrue(b.messages[0].text.contains("order from me online") && b.messages[0].text.contains("A page where people order bread"))
        XCTAssertTrue(p.asked[2].messages.last!.text.contains("build it now"))   // a question isn't a site
        XCTAssertEqual(desk.workshop.steps(), 40)

        // the next answer: the old call isn't in the way
        let next = SiteDesk(id: desk.id, folder: dir, name: "Sites/order", way: .reply, context: 16_384, building: false, doors: .init(open: { _ in (fine, nil) }))
        let q = Script([("It's open until six.", [], .endTurn)])
        let n = try await answer(q, next, "until when is it open?", before: [.user("people should be able to order from me online")] + m)
        XCTAssertEqual(n[0].text, "It's open until six.")
        XCTAssertFalse(q.asked[0].messages.contains { !$0.toolCalls.isEmpty || !$0.toolResults.isEmpty })
        try? FileManager.default.removeItem(at: dir)
    }

    /// It says what it's about to do and then calls the builder: the words can't be what the builder answers.
    func testWordsBeforeTheCallDontStopTheBuilder() async throws {
        let dir = folder(), log = Log(), fine = self.fine
        let desk = SiteDesk(id: UUID(), folder: dir, name: "Sites/order", way: .reply, context: 16_384, building: false, doors: .init(
            open: { _ in (fine, nil) }, made: { t, _ in log.made.append(t) }))
        let search = ToolCall(id: "0", name: "write_file", argumentsJSON: "{\"path\":\"notes.txt\",\"content\":\"x\"}")
        let call = ToolCall(id: "1", name: SiteDesk.toolName, argumentsJSON: "{\"brief\":\"A page where people order bread\"}")
        let site = "```html index.html\n\(page)\n```\n```css style.css\nbody { font-size: 17px; }\n```\n```js app.js\nfunction order() {}\n```\nPeople can order bread now."
        let before: [Message] = [.user("hi"), Message(role: .assistant, parts: [.text("Hello.")])]
        let p = Script([("I'll build that for you now.", [call], .toolUse), (site, [], .endTurn)])
        let m = try await answer(p, desk, "make a website for my bakery", before: before, tools: [desk.tool])
        XCTAssertEqual(log.made, ["Crumb"])
        XCTAssertEqual(p.asked[1].messages.map(\.role), [.user, .assistant, .user])
        XCTAssertEqual(p.asked[1].messages[1].text, "Hello.")
        XCTAssertTrue(m.contains { $0.text == "I'll build that for you now." })   // still in the chat

        // something it looked up first stays
        let root = folder()
        let other = SiteDesk(id: UUID(), folder: folder(), name: "Sites/b", way: .reply, building: false, doors: .init(open: { _ in (fine, nil) }))
        let q = Script([("First a note.", [search], .toolUse), ("Now the site.", [call], .toolUse), (site, [], .endTurn)])
        _ = try await answer(q, other, "make a website for my bakery", tools: [other.tool, Writer(root: root)])
        XCTAssertEqual(q.asked[2].messages.map(\.role), [.user, .assistant, .tool])
        for d in [dir, root] { try? FileManager.default.removeItem(at: d) }
    }

    func testAModelWithFileToolsStartsTheBuilder() async throws {
        let root = folder(), dir = root.appendingPathComponent("Sites/order"), fine = self.fine
        let desk = SiteDesk(id: UUID(), folder: dir, name: "Sites/order", way: .tools, building: false, output: 32_000, doors: .init(open: { _ in (fine, nil) }))
        let start = ToolCall(id: "1", name: SiteDesk.toolName, argumentsJSON: "{\"brief\":\"A snake game\"}")
        let file = ToolCall(id: "2", name: "write_file", argumentsJSON: JSONValue.object(["path": "Sites/order/index.html", "content": .string(page)]).jsonString)
        let p = Script([("", [start], .toolUse), ("", [file], .toolUse), ("There.", [], .endTurn)])
        let m = try await answer(p, desk, "I'm bored, let me play something with a snake", tools: [desk.tool, Writer(root: root)])
        let told = m[1].toolResults[0].content
        XCTAssertTrue(told.contains("Sites/order/") && told.contains("requestAnimationFrame"), told)
        XCTAssertNil(p.asked[0].maxTokens)
        XCTAssertEqual(p.asked[1].maxTokens, 32_000)
        XCTAssertTrue(m[2].parts.contains { if case .artifact(let i, _) = $0 { return i == desk.id }; return false })
        XCTAssertEqual(m.filter { $0.parts.contains { if case .artifact = $0 { return true }; return false } }.count, 1)

        // later on the instructions are the chat's, so the old copy goes
        let next = SiteDesk(id: desk.id, folder: dir, name: "Sites/order", way: .tools, building: false, doors: .init(open: { _ in (fine, nil) }))
        var r = ChatRequest(model: "m", system: next.guidance(), messages: [.user("a")] + m)
        next.workshop.prepare(&r)
        XCTAssertEqual(r.messages[2].toolResults[0].content, "Go ahead.")
        try? FileManager.default.removeItem(at: root)
    }

    func testACutCallIsAskedForAgain() async throws {
        let root = folder(), fine = self.fine
        let desk = SiteDesk(id: UUID(), folder: root.appendingPathComponent("Sites/a"), name: "Sites/a", way: .tools, building: true, doors: .init(open: { _ in (fine, nil) }))
        let p = Script([("", [ToolCall(id: "1", name: "write_file", argumentsJSON: "{\"content\":\"<p>")], .maxTokens), ("I'll stop.", [], .endTurn)])
        let m = try await answer(p, desk, "make a site", tools: [Writer(root: root)])
        XCTAssertEqual(m[1].toolResults.first?.isError, true)
        XCTAssertEqual(m[0].toolCalls.first?.argumentsJSON, "{}")
        XCTAssertEqual(m.last?.text, "I'll stop.")
    }

    /// The whole thing with a real model: SITE_SERVER=http://127.0.0.1:8099 SITE_ASK="make a website for my bakery" SITE_OUT=dir
    func testWithARealModel() async throws {
        #if os(Linux)
        let env = ProcessInfo.processInfo.environment
        guard let server = env["SITE_SERVER"], let out = env["SITE_OUT"], let probe = env["SITE_PROBE"] else { throw XCTSkip("SITE_SERVER not set") }
        let ask = env["SITE_ASK"] ?? "hey, can you make a website for my bakery?", context = Int(env["SITE_CONTEXT"] ?? "") ?? 16_384
        let dir = URL(fileURLWithPath: out), log = Log()
        let photo = env["SITE_PHOTO"].flatMap { FileManager.default.contents(atPath: $0) } ?? Data()
        let desk = SiteDesk(id: UUID(), folder: dir, name: "Sites/" + Building.slug(ask), way: .reply, context: context, building: Building.isAsked(ask), doors: .init(
            open: { d in
                log.opened += 1
                let s = Script.run("/usr/bin/env", ["node", probe, d.path, out + "-\(log.opened).png"])
                print("PAGE \(log.opened): \(s.prefix(1500))")
                return JSONValue.parse(s).map { ($0, nil) }
            },
            pictures: { w in print("PICTURES \(w.map { "\($0.file) \($0.words)" })"); return (Dictionary(uniqueKeysWithValues: w.map { ($0.file, photo) }), []) }))
        let t0 = Date()
        let p = Script(server: server)
        let m = try await answer(p, desk, ask)
        for r in p.asked.dropFirst() { print("TOLD: \(r.messages.last?.text.prefix(1200) ?? "")") }
        print("SHOWN \(m.map(\.parts))\nFILES \(SiteDesk.names(dir))\nTOOK \(Int(-t0.timeIntervalSinceNow)) s, \(p.asked.count) goes")
        #endif
    }
}
