import XCTest
@testable import HubKit

/// A cloud service reads again only what's new when a request begins with the letters of the one
/// before it. Here whole chats go through each service's format, with answers as it sends them.
final class PromptCacheTests: XCTestCase {
    private enum Says { case think(String), words(String), call(String, String, String) }

    private enum Service: CaseIterable {
        case anthropic, openAI, claudeThroughOpenRouter, gemini, plan

        var wire: WireFormat {
            switch self {
            case .anthropic: return AnthropicWire()
            case .openAI, .claudeThroughOpenRouter: return OpenAIWire(options: .init(streamUsage: true, supportsReasoningEffort: true))
            case .gemini: return GeminiWire()
            case .plan: return ResponsesWire()
            }
        }
        var base: String {
            switch self {
            case .anthropic: return "https://api.anthropic.com/v1"
            case .openAI, .plan: return "https://api.openai.com/v1"
            case .claudeThroughOpenRouter: return "https://openrouter.ai/api/v1"
            case .gemini: return "https://generativelanguage.googleapis.com/v1beta"
            }
        }
        var model: String {
            switch self {
            case .anthropic: return "claude-opus-5-6"
            case .openAI, .plan: return "gpt-5.6"
            case .claudeThroughOpenRouter: return "anthropic/claude-sonnet-5.6"
            case .gemini: return "gemini-4-flash"
            }
        }
        /// Where the conversation is in a request.
        var talk: String { self == .gemini ? "contents" : self == .plan ? "input" : "messages" }

        /// An answer the way it comes in.
        func stream(_ says: [Says]) -> String {
            func line(_ v: JSONValue) -> String { "data: \(v.jsonString)\n\n" }
            func text(_ s: String) -> JSONValue { .string(s) }
            let calls = says.contains { if case .call = $0 { return true }; return false }
            var out = ""
            switch self {
            case .anthropic:
                out += line(["type": "message_start", "message": ["usage": ["input_tokens": 10, "output_tokens": 1]]])
                for (i, s) in says.enumerated() {
                    let at = JSONValue.number(Double(i))
                    switch s {
                    case .think(let t):
                        out += line(["type": "content_block_start", "index": at, "content_block": ["type": "thinking", "thinking": "", "signature": ""]])
                        if !t.isEmpty { out += line(["type": "content_block_delta", "index": at, "delta": ["type": "thinking_delta", "thinking": text(t)]]) }
                        out += line(["type": "content_block_delta", "index": at, "delta": ["type": "signature_delta", "signature": text("sig-\(i)-\(t.count)")]])
                    case .words(let t):
                        out += line(["type": "content_block_start", "index": at, "content_block": ["type": "text", "text": ""]])
                        for half in [t.prefix(t.count / 2), t.suffix(t.count - t.count / 2)] { out += line(["type": "content_block_delta", "index": at, "delta": ["type": "text_delta", "text": text(String(half))]]) }
                    case .call(let id, let name, let args):
                        out += line(["type": "content_block_start", "index": at, "content_block": ["type": "tool_use", "id": text(id), "name": text(name), "input": .object([:])]])
                        out += line(["type": "content_block_delta", "index": at, "delta": ["type": "input_json_delta", "partial_json": text(args)]])
                    }
                    out += line(["type": "content_block_stop", "index": at])
                }
                out += line(["type": "message_delta", "delta": ["stop_reason": text(calls ? "tool_use" : "end_turn")], "usage": ["output_tokens": 20]])
                out += line(["type": "message_stop"])
            case .openAI, .claudeThroughOpenRouter:
                for (i, s) in says.enumerated() {
                    switch s {
                    case .think(let t): out += line(["choices": [["delta": ["reasoning": text(t)]]]])
                    case .words(let t): out += line(["choices": [["delta": ["content": text(t)]]]])
                    case .call(let id, let name, let args): out += line(["choices": [["delta": ["tool_calls": [["index": .number(Double(i)), "id": text(id), "function": ["name": text(name), "arguments": text(args)]]]]]]])
                    }
                }
                out += line(["choices": [["delta": .object([:]), "finish_reason": text(calls ? "tool_calls" : "stop")]]]) + "data: [DONE]\n\n"
            case .gemini:
                for s in says {
                    switch s {
                    case .think(let t): out += line(["candidates": [["content": ["parts": [["text": text(t), "thought": true]]]]]])
                    case .words(let t): out += line(["candidates": [["content": ["parts": [["text": text(t)]]]]]])
                    case .call(let id, let name, let args):
                        out += line(["candidates": [["content": ["parts": [["functionCall": ["id": text(id), "name": text(name), "args": JSONValue.parse(args)!], "thoughtSignature": "sg"]]]]]])
                    }
                }
                out += line(["candidates": [["finishReason": "STOP"]]])
            case .plan:
                for (i, s) in says.enumerated() {
                    switch s {
                    case .think(let t): out += line(["type": "response.reasoning_summary_text.delta", "delta": text(t)])
                    case .words(let t): out += line(["type": "response.output_text.delta", "delta": text(t)])
                    case .call(let id, let name, let args):
                        out += line(["type": "response.output_item.done", "output_index": .number(Double(i)), "item": ["type": "function_call", "call_id": text(id), "name": text(name), "arguments": text(args)]])
                    }
                }
                out += line(["type": "response.completed", "response": .object([:])])
            }
            return out
        }
    }

    /// Stands in for a service: keeps what it's sent, and answers from a list.
    private final class Line: ChatProvider, @unchecked Sendable {
        let service: Service, loader: AttachmentLoader
        var answers: [[Says]]
        var bodies: [String] = []
        init(_ s: Service, _ answers: [[Says]], loader: @escaping AttachmentLoader) { service = s; self.answers = answers; self.loader = loader }

        func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> { stream(request, loader) }

        func stream(_ request: ChatRequest, _ loader: @escaping AttachmentLoader) -> AsyncThrowingStream<ChatEvent, Error> {
            AsyncThrowingStream { c in
                do {
                    let x = try service.wire.exchange(request, endpoint: Endpoint(baseURL: URL(string: service.base)!, apiKey: "k"), loader: loader)
                    bodies.append(String(decoding: x.request.httpBody!, as: UTF8.self))
                    for e in try decodeSSE(service.stream(answers.removeFirst()), with: x.decoder) { c.yield(e) }
                    c.finish()
                } catch { c.finish(throwing: error) }
            }
        }
    }

    /// What's behind a shield asks the same line, with the loader the shield gives it.
    private struct Behind: ChatProvider {
        let line: Line, loader: AttachmentLoader
        func stream(_ r: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> { line.stream(r, loader) }
    }

    private struct Weather: AgentTool {
        var spec: ToolSpec { ToolSpec(name: "weather", description: "The weather", parameters: ["type": "object", "properties": ["place": ["type": "string"], "days": ["type": "number"], "at": ["type": "string"]]]) }
        func run(_ a: JSONValue, context: ToolContext) async throws -> ToolOutput { ToolOutput("Rain in \(a["place"]?.stringValue ?? "?")") }
    }

    private let photo = Attachment(kind: .image, mimeType: "image/jpeg", fileName: "a.jpg", displayName: "a.jpg", byteCount: 3)
    private let notes = Attachment(kind: .text, mimeType: "text/plain", fileName: "n.txt", displayName: "n.txt", byteCount: 3)
    private var tools: [ToolSpec] { [Weather().spec, EchoTool().spec] }
    private var loader: AttachmentLoader {
        let photo = photo.id
        return { a in a.id == photo ? Data([1, 2, 3, 4, 5]) : Data("Anna's number is 030 1234567, write to anna@example.com".utf8) }
    }

    /// The request without the conversation, and the conversation as it stands there, up to its last bracket.
    private func parts(_ body: String, _ key: String) throws -> (rest: String, talk: String) {
        let start = try XCTUnwrap(body.range(of: "\"\(key)\":["))
        var depth = 0, quoted = false, escaped = false, end = start.upperBound
        for i in body[start.upperBound...].indices {
            let c = body[i]
            if escaped { escaped = false; continue }
            if quoted { if c == "\\" { escaped = true } else if c == "\"" { quoted = false }; continue }
            if c == "\"" { quoted = true } else if c == "[" || c == "{" { depth += 1 } else if c == "]" || c == "}" { depth -= 1 }
            if depth < 0 { end = i; break }
        }
        return (String(body[..<start.upperBound] + body[end...]), String(body[start.upperBound..<end]))
    }

    /// Asks one after the other, with what the app tells the model along with each. Returns the chat.
    private func talk(_ p: ChatProvider, _ s: Service, _ asked: [Message], from before: [Message] = [], reuse: Reuse? = Reuse(key: "r")) async throws -> [Message] {
        var chat = before
        for (i, m) in asked.enumerated() {
            chat.append(m)
            chat.tell(Aside(.time, "It's 28 December 2026 at 1\(i):57."))
            chat.tell(Aside(.skill, "Forecasts: always say when it stops."))
            var r = ChatRequest(model: s.model, system: "You help.", messages: chat, tools: i % 2 == 0 ? tools : tools.reversed(), reasoning: .medium)
            r.reuse = reuse
            var made: [Message] = []
            for try await ev in Agent.run(provider: p, request: r, tools: [Weather(), EchoTool()], modelLabel: "M", context: ToolContext(conversationId: UUID()),
                                          saveImage: { _, _ in nil }, approve: { _ in true }) { if case .messages(let m) = ev { made = m } }
            chat += made
        }
        return try JSONDecoder().decode([Message].self, from: JSONEncoder().encode(chat))   // as it's kept on the phone
    }

    private var answers: [[Says]] {
        [[.think("Rain? I'll look."), .words("Let me look. "), .call("c1", "weather", #"{"place":"Oslo","days":2,"at":"noon/later"}"#), .call("c2", "echo", #"{"text":"anna@example.com"}"#)],
         [.think("So it rains."), .words("It rains, tell anna@example.com.")],
         [.think(""), .call("c3", "weather", #"{"place":"Rome"}"#)],
         [.words("Rain there too.")],
         [.think("Thanks, then."), .words("You're welcome \u{1F327} \u{2028} \"bye\"")]]
    }

    func testEachRequestBeginsWithTheOneBefore() async throws {
        for s in Service.allCases {
            for shielded in [false, true] {
                let line = Line(s, answers, loader: loader)
                let p: ChatProvider = shielded ? ShieldedChatProvider(kinds: ShieldKind.defaults, loader: loader, make: { Behind(line: line, loader: $0) }) : line
                _ = try await talk(p, s, [.user("Will it rain? My mail is anna@example.com", attachments: [photo, notes]), .user("And in Rome?"), .user("Thanks! I'm at bob@example.com now")])
                XCTAssertEqual(line.bodies.count, 5, "\(s)")
                let all = try line.bodies.map { try parts($0, s.talk) }
                for (a, b) in zip(all, all.dropFirst()) {
                    XCTAssertEqual(a.rest, b.rest, "\(s)")
                    XCTAssertTrue(b.talk.hasPrefix(a.talk) && b.talk.count > a.talk.count, "\(s) \(shielded)\n\(a.talk)\n\(b.talk)")
                }
                if shielded { XCTAssertFalse(line.bodies.joined().contains("anna@example.com") || line.bodies.joined().contains("bob@example"), "\(s)") }
                XCTAssertEqual(line.bodies[4].components(separatedBy: "always say when it stops").count, 2, "said once")
                // the time is the newest message's, and the older ones keep theirs
                XCTAssertTrue(all[4].talk.contains("10:57") && all[4].talk.contains("11:57") && all[4].talk.contains("12:57"))
                XCTAssertFalse(all[0].rest.contains(":57"))
            }
        }
    }

    /// What it's for, in numbers: a chat of twelve questions with the app's own instructions.
    func testMostOfItIsReadAgain() async throws {
        let names = ["build_website", "web_search", "fetch_page", "run_python", "generate_image", "read_file", "write_file", "calendar_add", "weather", "app_find", "remember", "skill_save"]
        let line = Line(.anthropic, (0..<12).map { i in [.think("Let me think about \(i)."), .words(String(repeating: "A sentence of an answer, number \(i). ", count: 40))] }, loader: loader)
        var chat: [Message] = []
        for i in 0..<12 {
            chat.append(.user("Question \(i): what do you make of that, and what would you do in my place?"))
            chat.tell(Aside(.time, "It's Monday, 28 December 2026 at 14:\(10 + i)."))
            var r = ChatRequest(model: "claude-opus-5-6", system: Prompts.chat(day: nil) + "\n\n" + Prompts.tools(names)!, messages: chat, tools: tools, reasoning: .medium)
            r.reuse = Reuse(key: "r")
            for try await ev in Agent.run(provider: line, request: r, tools: [], modelLabel: "M", context: ToolContext(conversationId: UUID()),
                                          saveImage: { _, _ in nil }, approve: { _ in true }) { if case .messages(let m) = ev { chat = chat.filter { $0.id != m[0].id } + m } }
        }
        let sizes = try line.bodies.map { let p = try parts($0, "messages"); return Double(p.rest.count + p.talk.count) }
        let all = sizes.reduce(0, +), new = sizes.last!, m = ClaudeModel("claude-opus-5-6")!
        let price = (new * ClaudeModel.cacheWrite + (all - new) * m.cacheRead) / all
        print("reuse: \(sizes.count) requests, \(Int(all)) letters sent, \(Int(new)) of them new, the input costs \(Int((price * 100).rounded())) % of the full price")
        XCTAssertEqual(sizes.count, 12)
        XCTAssertLessThan(price, 0.3)
    }

    /// All thoughts go back to Claude as long as nothing before them changed.
    func testThoughtsGoBack() async throws {
        let line = Line(.anthropic, answers, loader: loader)
        _ = try await talk(line, .anthropic, [.user("Will it rain?", attachments: [photo]), .user("And in Rome?"), .user("Thanks!")])
        let last = JSONValue.parse(line.bodies[4])!
        XCTAssertEqual(thoughts(last), ["Rain? I'll look.", "So it rains.", ""])
        XCTAssertEqual(last["messages"]?[1]?["content"]?[0]?["signature"], "sig-0-16")
    }

    private func thoughts(_ b: JSONValue) -> [String] {
        (b["messages"]?.arrayValue ?? []).flatMap { $0["content"]?.arrayValue ?? [] }.filter { $0["type"]?.stringValue == "thinking" }.compactMap { $0["thinking"]?.stringValue }
    }

    private func body(_ chat: [Message], system: String = "You help.", tools t: [ToolSpec]? = nil, model: String = "claude-opus-5-6", thoughts: Bool = true) -> JSONValue {
        let r = ChatRequest(model: model, system: system, messages: chat.flatMap(\.told), tools: t ?? tools, reasoning: .medium)
        return .object(AnthropicWire.body(r, host: "api.anthropic.com", loader: loader, thoughts: thoughts).body)
    }

    /// What was thought behind something that's different now is left out, and all after it, never one from the middle.
    func testThoughtsThatNoLongerBelongStayOut() async throws {
        let line = Line(.anthropic, answers, loader: loader)
        var chat = try await talk(line, .anthropic, [.user("Will it rain?"), .user("And in Rome?"), .user("Thanks!")])
        let all = ["Rain? I'll look.", "So it rains.", "", "Thanks, then."]
        chat.append(.user("One more"))
        XCTAssertEqual(thoughts(body(chat)), all)
        // the order of the tools and another model change nothing in what it was thought behind
        XCTAssertEqual(thoughts(body(chat, tools: tools.reversed())), all)
        XCTAssertEqual(thoughts(body(chat, model: "claude-sonnet-5-6")), all)

        // the reply is asked for again: all before it is as it was
        XCTAssertEqual(thoughts(body(chat.dropLast(2))), Array(all.prefix(3)))
        // the second question is edited: what follows it is gone from the chat, what's before it stays
        let second = try XCTUnwrap(chat.firstIndex { $0.text == "And in Rome?" })
        XCTAssertEqual(thoughts(body(chat[..<second] + [.user("And in Bern?")])), Array(all.prefix(2)))

        // an old result is cut to fit: only what was thought before it
        var cut = chat
        let first = try XCTUnwrap(cut.firstIndex { $0.role == .tool })
        cut[first].parts = cut[first].parts.map { p in
            guard case .toolResult(var r) = p else { return p }
            r.content = String(r.content.prefix(4))
            return .toolResult(r)
        }
        XCTAssertEqual(thoughts(body(cut)), [all[0]])
        // other instructions, a tool that's gone: none
        XCTAssertEqual(thoughts(body(chat, system: "You help a lot.")), [])
        XCTAssertEqual(thoughts(body(chat, tools: [EchoTool().spec])), [])
        // a memory that was told is taken back
        var forgot = chat
        forgot.asides { $0.kind == .skill ? nil : $0 }
        XCTAssertEqual(thoughts(body(forgot)), [])
        // the thought itself isn't what was signed
        var changed = chat
        let i = try XCTUnwrap(changed.firstIndex { $0.role == .assistant })
        changed[i].parts[0] = .reasoning("Rain? I'll look!", signature: { if case .reasoning(_, let s) = chat[i].parts[0] { return s }; return nil }())
        XCTAssertEqual(thoughts(body(changed)), [])
        // and every request still says all of the rest
        for b in [body(cut), body(forgot), body(changed), body(chat, thoughts: false)] { XCTAssertEqual(b["messages"]?.arrayValue?.count, body(chat)["messages"]?.arrayValue?.count) }
    }

    /// Should the service refuse a thought all the same, the question goes out once more without any.
    func testWithoutThoughtsWhenTheyreRefused() async throws {
        let line = Line(.anthropic, answers, loader: loader)
        let chat = try await talk(line, .anthropic, [.user("Will it rain?"), .user("And in Rome?"), .user("Thanks!")])
        let r = ChatRequest(model: "claude-opus-5-6", system: "You help.", messages: (chat + [.user("More")]).flatMap(\.told), tools: tools, reasoning: .medium)
        let x = try AnthropicWire().exchange(r, endpoint: Endpoint(baseURL: URL(string: "https://api.anthropic.com/v1")!, apiKey: "k"), loader: loader)
        let no = ProviderError(status: 400, "messages.1.content.0: Invalid `signature` in `thinking` block. The block is bound to a different conversation.")
        let bare = try XCTUnwrap(x.instead?(no))
        XCTAssertEqual(thoughts(JSONValue.parse(bare.request.httpBody!)!), [])
        XCTAssertNil(bare.instead)
        XCTAssertNil(x.instead?(ProviderError(status: 400, "max_tokens: too large")))
        XCTAssertNil(x.instead?(ProviderError(status: 529, "Overloaded")))
    }

    // MARK: asked for, and only where it's of use

    private func sent(_ s: Service, model: String? = nil, base: String? = nil, _ change: (inout ChatRequest) -> Void) throws -> JSONValue {
        var r = ChatRequest(model: model ?? s.model, system: "You help.", messages: [.user("hi")], tools: tools)
        change(&r)
        return JSONValue.parse(try s.wire.makeRequest(r, endpoint: Endpoint(baseURL: URL(string: base ?? s.base)!, apiKey: "k"), loader: loader).httpBody!)!
    }

    func testMarks() throws {
        let mark: JSONValue = ["type": "ephemeral"], chat = { (r: inout ChatRequest) in r.reuse = Reuse(key: "3F2A") }
        var b = try sent(.anthropic, chat)
        XCTAssertEqual(b["system"]?[0]?["cache_control"], mark)
        XCTAssertEqual(b["cache_control"], mark)
        b = try sent(.anthropic) { $0.reuse = Reuse(key: "3F2A"); $0.system = nil }
        XCTAssertEqual(b["tools"]?[1]?["cache_control"], mark)
        XCTAssertNil(b["tools"]?[0]?["cache_control"])
        // a conversation that's new every time: only what comes before it
        b = try sent(.anthropic) { $0.reuse = Reuse(key: "3F2A", talk: false) }
        XCTAssertEqual(b["system"]?[0]?["cache_control"], mark)
        XCTAssertNil(b["cache_control"])
        // others that speak it don't get a field they may not know
        b = try sent(.anthropic, model: "kimi-k2", base: "https://api.moonshot.ai/anthropic/v1", chat)
        XCTAssertEqual(b["system"], "You help.")
        XCTAssertFalse(b.jsonString.contains("cache_control") || b.jsonString.contains("3F2A"))

        b = try sent(.claudeThroughOpenRouter, chat)
        XCTAssertEqual(b["messages"]?[0]?["content"]?[0]?["cache_control"], mark)
        XCTAssertEqual(b["cache_control"], mark)
        XCTAssertEqual(b["session_id"], "3F2A")
        b = try sent(.claudeThroughOpenRouter, model: "deepseek/deepseek-v4", chat)
        XCTAssertEqual(b["session_id"], "3F2A")
        XCTAssertFalse(b.jsonString.contains("cache_control"))

        b = try sent(.openAI, chat)
        XCTAssertEqual(b["prompt_cache_key"], "3F2A")
        XCTAssertNil(b["prompt_cache_options"])
        XCTAssertEqual(try sent(.plan, chat)["prompt_cache_key"], "3F2A")
        b = try sent(.openAI, model: "llama-3.3-70b", base: "https://api.groq.com/openai/v1", chat)
        XCTAssertFalse(b.jsonString.contains("3F2A") || b.jsonString.contains("cache"))
        b = try sent(.gemini, chat)
        XCTAssertFalse(b.jsonString.contains("3F2A") || b.jsonString.contains("cache"))
    }

    /// Naming a chat, a question about a page: nothing is kept, and nothing is paid for keeping it.
    func testAskedOnce() throws {
        for s in [Service.anthropic, .claudeThroughOpenRouter] { XCTAssertFalse(try sent(s) { _ in }.jsonString.contains("cache"), "\(s)") }
        XCTAssertEqual(try sent(.openAI) { _ in }["prompt_cache_options"], ["mode": "explicit"])
        XCTAssertEqual(try sent(.claudeThroughOpenRouter, model: "openai/gpt-6.2-sol") { _ in }["prompt_cache_options"], ["mode": "explicit"])
        XCTAssertEqual(try sent(.gemini) { _ in }["cacheControl"], ["mode": "OFF"])
        // services and models for which that doesn't exist, or costs nothing
        XCTAssertNil(try sent(.openAI, model: "gpt-4o") { _ in }["prompt_cache_options"])
        XCTAssertNil(try sent(.openAI, base: "http://192.168.1.10:1234/v1") { _ in }["prompt_cache_options"])
        XCTAssertNil(try sent(.gemini, model: "gemini-2.5-flash") { _ in }["cacheControl"])
        XCTAssertNil(try sent(.gemini, base: "https://example.com/v1beta") { _ in }["cacheControl"])
        for (m, pays) in [("gpt-5.6", true), ("gpt-5.6-mini", true), ("gpt-6", true), ("gpt-6.2-sol", true), ("openai/gpt-5.10", true), ("gpt-5.5", false), ("gpt-5", false), ("gpt-4o", false),
                          ("gpt-4.1", false), ("gpt-oss-120b", false), ("o3", false), ("qwen/gpt-7", false), ("claude-opus-5-6", false)] { XCTAssertEqual(OpenAIWire.paysToKeep(m), pays, m) }
    }

    /// In the last step no tool may be called, but they stay where they are.
    func testLastStepKeepsTheTools() throws {
        let last = { (r: inout ChatRequest) in r.closedTools = r.tools; r.tools = []; r.reuse = Reuse(key: "k") }
        func all(_ s: Service, _ m: String? = nil, _ base: String? = nil) throws -> (JSONValue, JSONValue) { (try sent(s, model: m, base: base) { $0.reuse = Reuse(key: "k") }, try sent(s, model: m, base: base, last)) }
        for s in [Service.anthropic, .openAI, .claudeThroughOpenRouter, .plan] {
            let (before, now) = try all(s)
            XCTAssertEqual(before["tools"], now["tools"], "\(s)")
            XCTAssertEqual(now["tool_choice"], s == .anthropic ? ["type": "none"] : "none", "\(s)")
        }
        let other = try all(.openAI, "llama-3.3-70b", "https://api.groq.com/openai/v1").1
        XCTAssertNil(other["tools"])
        XCTAssertNil(other["tool_choice"])
    }

    // MARK: counted right

    func testWhatWasReused() throws {
        func usage(_ s: Service, _ events: [String]) throws -> Usage? {
            try decodeSSE(events.map { "data: \($0)\n\n" }.joined(), with: s.wire.makeDecoder()).compactMap { if case .usage(let u) = $0 { return u }; return nil }.last
        }
        // Anthropic counts what was kept beside the rest, the others as part of it
        XCTAssertEqual(try usage(.anthropic, [#"{"type":"message_start","message":{"usage":{"input_tokens":12,"cache_read_input_tokens":9000,"cache_creation_input_tokens":400,"output_tokens":1}}}"#,
                                              #"{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":50}}"#, #"{"type":"message_stop"}"#]),
                       Usage(inputTokens: 9412, outputTokens: 50, cacheRead: 9000, cacheWrite: 400))
        XCTAssertEqual(try usage(.openAI, [#"{"choices":[],"usage":{"prompt_tokens":9412,"completion_tokens":50,"prompt_tokens_details":{"cached_tokens":9000,"cache_write_tokens":400}}}"#]),
                       Usage(inputTokens: 9412, outputTokens: 50, cacheRead: 9000, cacheWrite: 400))
        XCTAssertEqual(try usage(.openAI, [#"{"choices":[],"usage":{"prompt_tokens":9412,"completion_tokens":50,"prompt_cache_hit_tokens":9000,"prompt_cache_miss_tokens":412}}"#])?.cacheRead, 9000)
        XCTAssertEqual(try usage(.plan, [#"{"type":"response.completed","response":{"usage":{"input_tokens":9412,"output_tokens":50,"input_tokens_details":{"cached_tokens":9000}}}}"#]),
                       Usage(inputTokens: 9412, outputTokens: 50, cacheRead: 9000))
        XCTAssertEqual(try usage(.gemini, [#"{"usageMetadata":{"promptTokenCount":9412,"candidatesTokenCount":40,"thoughtsTokenCount":10,"cachedContentTokenCount":9000}}"#]),
                       Usage(inputTokens: 9412, outputTokens: 50, cacheRead: 9000))
        XCTAssertEqual(try usage(.gemini, [#"{"usageMetadata":{"promptTokenCount":10,"candidatesTokenCount":5}}"#]), Usage(inputTokens: 10, outputTokens: 5))
    }
}
