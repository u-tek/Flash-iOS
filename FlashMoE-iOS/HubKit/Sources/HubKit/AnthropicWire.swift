import Foundation

/// Anthropic Messages API (https://docs.anthropic.com/en/api/messages-streaming).
public struct AnthropicWire: WireFormat {
    public static let version = "2023-06-01"
    public init() {}

    public func makeRequest(_ req: ChatRequest, endpoint: Endpoint, loader: AttachmentLoader) throws -> URLRequest {
        try start(req, endpoint, loader).exchange.request
    }

    private func start(_ req: ChatRequest, _ endpoint: Endpoint, _ loader: AttachmentLoader, thoughts: Bool = true) throws -> (exchange: Exchange, hasThoughts: Bool) {
        let whole = Self.body(req, host: endpoint.baseURL.host, loader: loader, thoughts: thoughts)
        return (try exchange(whole.body, endpoint, Decoder(after: whole.sum)), whole.hasThoughts)
    }

    public func makeDecoder() -> StreamDecoder { Decoder(after: Sum()) }

    public func exchange(_ req: ChatRequest, endpoint: Endpoint, loader: @escaping AttachmentLoader) throws -> Exchange {
        let first = try start(req, endpoint, loader)
        var x = first.exchange
        guard first.hasThoughts else { return x }
        // should a thought be refused all the same, the question goes out once more without any
        x.instead = { error in
            guard error.status == 400, Self.isAboutThoughts(error.message) else { return nil }
            return try? start(req, endpoint, loader, thoughts: false).exchange
        }
        return x
    }

    static func isAboutThoughts(_ m: String) -> Bool {
        let m = m.lowercased()
        return m.contains("signature") && m.contains("thinking") || m.contains("bound to a different conversation") || m.contains("redacted_thinking")
    }

    /// `rests`: how often the service has already put the answer down halfway.
    private func exchange(_ body: [String: JSONValue], _ endpoint: Endpoint, _ decoder: Decoder, rests: Int = 0) throws -> Exchange {
        var headers = endpoint.extraHeaders
        headers["anthropic-version"] = Self.version
        if let k = endpoint.apiKey, !k.isEmpty { headers["x-api-key"] = k }
        let r = try Wire.jsonRequest(url: endpoint.baseURL.appendingPathComponent("messages"), body: .object(body), headers: headers)
        var x = Exchange(request: r, decoder: decoder)
        x.rest = {
            // searching by itself it stops now and then: what it has so far goes back as it is, and it goes on
            guard decoder.isPaused, rests < 5, !decoder.blocks.isEmpty else { return nil }
            var more = body
            more["messages"] = .array((body["messages"]?.arrayValue ?? []) + [["role": "assistant", "content": .array(decoder.blocks)]])
            return try? exchange(more, endpoint, Decoder(goingOn: decoder), rests: rests + 1)
        }
        return x
    }

    // MARK: What's sent

    private static let mark: JSONValue = ["type": "ephemeral"]   // five minutes

    static func body(_ req: ChatRequest, host: String?, loader: AttachmentLoader, thoughts: Bool = true) -> (body: [String: JSONValue], sum: Sum, hasThoughts: Bool) {
        // others speak this too (Kimi, Z.ai): they get what they always got
        let own = host.map { $0 == "anthropic.com" || $0.hasSuffix(".anthropic.com") } ?? false
        let model = ClaudeModel(req.model) ?? ClaudeModel("claude-sonnet-4-5")!
        var body: [String: JSONValue] = ["model": .string(req.model), "stream": true]

        // in the last step no tool may be called any more. Taken away, everything after them would be new
        let closed = req.tools.isEmpty && own && !req.closedTools.isEmpty
        var tools: [JSONValue] = Wire.ordered(closed ? req.closedTools : req.tools).map { t in
            ["name": .string(t.name), "description": .string(t.description), "input_schema": t.parameters]
        }
        // later versions of it write code to sift what they find, which this app has no use for
        if req.nativeWebSearch { tools.append(["type": "web_search_20250305", "name": "web_search", "max_uses": 5]) }

        var sum = Sum()
        sum.add(req.system ?? "")
        sum.add(.array(tools))
        let messages = Self.messages(req, loader: loader, thoughts: thoughts, sum: &sum)
        body["messages"] = .array(messages)

        // a model with a budget has to have thought at the start of a turn that's still going on
        let r = model.thinking == .budget && Self.isUnderWay(messages) ? nil : req.reasoning
        let asking = model.asking(r)
        body["thinking"] = asking.thinking
        body["output_config"] = asking.output
        if asking.thinking == nil, model.takesTemperature, let t = req.temperature { body["temperature"] = .number(t) }
        body["max_tokens"] = .number(Double(model.room(req.maxTokens, r)))

        let system = req.system.flatMap { $0.isEmpty ? nil : $0 }
        if own, let reuse = req.reuse {
            // the instructions and, before them, the tools; then the conversation, as far as it is
            if let system { body["system"] = [["type": "text", "text": .string(system), "cache_control": mark]] }
            else if case .object(var last)? = tools.last { last["cache_control"] = mark; tools[tools.count - 1] = .object(last) }
            if reuse.talk { body["cache_control"] = mark }
        } else if let system {
            body["system"] = .string(system)
        }
        if !tools.isEmpty { body["tools"] = .array(tools) }
        if closed { body["tool_choice"] = ["type": "none"] }
        return (body, sum, messages.contains { $0["content"]?.arrayValue?.contains(where: isThought) == true })
    }

    private static func isThought(_ b: JSONValue) -> Bool { ["thinking", "redacted_thinking"].contains(b["type"]?.stringValue ?? "") }

    /// Tools have run since the user last said something, and no thought is left of what led there.
    private static func isUnderWay(_ messages: [JSONValue]) -> Bool {
        func blocks(_ m: JSONValue) -> [JSONValue] { m["content"]?.arrayValue ?? [] }
        guard let last = messages.last, last["role"]?.stringValue == "user", blocks(last).contains(where: { $0["type"]?.stringValue == "tool_result" }) else { return false }
        let start = messages.lastIndex { m in m["role"]?.stringValue == "user" && !blocks(m).contains { $0["type"]?.stringValue == "tool_result" } } ?? -1
        return !messages[(start + 1)...].contains { m in m["role"]?.stringValue == "assistant" && blocks(m).first.map(isThought) == true }
    }

    /// `sum`: goes through all of it, and leaves out the thoughts that don't belong any more.
    static func messages(_ req: ChatRequest, loader: AttachmentLoader, thoughts: Bool = true, sum: inout Sum) -> [JSONValue] {
        var items: [(role: String, blocks: [JSONValue])] = []
        for m in req.messages {
            var blocks: [JSONValue] = []
            let role = m.role == .assistant ? "assistant" : "user"
            var after = sum
            after.turn(role)
            func put(_ b: JSONValue) { blocks.append(b); after.add(b) }
            switch m.role {
            case .system:
                continue
            case .user:
                for p in m.parts {
                    switch p {
                    case .text(let t) where !t.isEmpty: put(["type": "text", "text": .string(t)])
                    case .attachment(let a):
                        guard let d = loader(a) else { put(["type": "text", "text": .string(Wire.missing(a))]); continue }
                        switch a.kind {
                        case .image:
                            put(["type": "image", "source": ["type": "base64", "media_type": .string(a.mimeType), "data": .string(d.base64EncodedString())]])
                        case .pdf:
                            put(["type": "document", "source": ["type": "base64", "media_type": "application/pdf", "data": .string(d.base64EncodedString())]])
                        case .text, .other:
                            put(["type": "text", "text": .string(Wire.inlineText(a, d))])
                        }
                    default: break
                    }
                }
            case .assistant:
                for p in m.parts {
                    switch p {
                    case .reasoning(let t, let sig):
                        if thoughts, let b = Sealed.block(t, sig, in: &after) { blocks.append(b) }
                    case .text(let t) where !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
                        put(["type": "text", "text": .string(t)])
                    case .toolCall(let c): put(Self.call(c))
                    default: break
                    }
                }
                // Thinking alone is not a valid turn.
                if blocks.allSatisfy(isThought) { blocks = [] }
            case .tool:
                for r in m.toolResults {
                    put(["type": "tool_result", "tool_use_id": .string(r.callId), "content": .string(r.content), "is_error": .bool(r.isError)])
                }
            }
            guard !blocks.isEmpty else { continue }
            sum = after
            items.append((role: role, blocks: blocks))
        }
        return Wire.mergeSameRole(items).map { ["role": .string($0.role), "content": .array($0.blocks)] }
    }

    private static func call(_ c: ToolCall) -> JSONValue {
        ["type": "tool_use", "id": .string(c.id), "name": .string(c.name), "input": c.arguments.objectValue.map { .object($0) } ?? .object([:])]
    }

    // MARK: What comes back

    final class Decoder: StreamDecoder {
        private struct Open { var start: [String: JSONValue]; var type: String; var text = "", json = "", signature = ""; var cites: [JSONValue] = [] }
        private var open: [Int: Open] = [:]
        /// The finished blocks, as the service wants them back when it stopped for a rest.
        private(set) var blocks: [JSONValue] = []
        private(set) var isPaused = false

        /// Of everything before this answer, and then of the answer. Nil once something came that the chat doesn't keep.
        private var sum: Sum?
        private var plain = 0, output = 0
        private var read: Int?, written: Int?
        private let before: Usage
        private var stopReason: String?
        private static let full = "model_context_window_exceeded"
        private var sawToolUse = false
        private var done = false

        init(after sum: Sum) {
            self.sum = sum
            self.sum?.turn("assistant")
            before = Usage()
        }

        /// The rest of an answer that `d` has the start of.
        init(goingOn d: Decoder) {
            sum = d.sum
            before = d.usage
            sawToolUse = d.sawToolUse
        }

        /// The service counts what came from its cache apart from the rest of the question.
        private var usage: Usage {
            before + Usage(inputTokens: plain + (read ?? 0) + (written ?? 0), outputTokens: output, cacheRead: read, cacheWrite: written)
        }

        private func count(_ u: JSONValue?) {
            guard let u else { return }
            plain = u["input_tokens"]?.intValue ?? plain
            read = u["cache_read_input_tokens"]?.intValue ?? read
            written = u["cache_creation_input_tokens"]?.intValue ?? written
            output = u["output_tokens"]?.intValue ?? output
        }

        func decode(_ event: SSEEvent) throws -> [ChatEvent] {
            if done { return [] }
            guard let j = JSONValue.parse(event.data) else { return [] }
            let type = j["type"]?.stringValue ?? event.event ?? ""
            let idx = j["index"]?.intValue ?? 0
            switch type {
            case "message_start":
                count(j["message"]?["usage"])
                return []
            case "content_block_start":
                let block = j["content_block"] ?? .null
                let b = Open(start: block.objectValue ?? [:], type: block["type"]?.stringValue ?? "", text: block["text"]?.stringValue ?? block["thinking"]?.stringValue ?? "")
                open[idx] = b
                return b.type == "text" && !b.text.isEmpty ? [.text(b.text)] : []
            case "content_block_delta":
                let d = j["delta"] ?? .null
                guard var b = open[idx] else { return [] }
                defer { open[idx] = b }
                switch d["type"]?.stringValue {
                case "text_delta":
                    guard let t = d["text"]?.stringValue else { return [] }
                    b.text += t
                    return [.text(t)]
                case "thinking_delta":
                    guard let t = d["thinking"]?.stringValue, !t.isEmpty else { return [] }   // empty: only a sign of life
                    b.text += t
                    return [.reasoning(t)]
                case "signature_delta": b.signature += d["signature"]?.stringValue ?? ""
                case "citations_delta": if let c = d["citation"] { b.cites.append(c) }
                case "input_json_delta":
                    let before = b.json.utf8.count / 300
                    b.json += d["partial_json"]?.stringValue ?? ""
                    if b.type == "tool_use", b.json.utf8.count / 300 > before { return [.toolDraft(name: b.start["name"]?.stringValue ?? "", json: b.json)] }
                default: break
                }
                return []
            case "content_block_stop":
                return open.removeValue(forKey: idx).map { finished($0, idx) } ?? []
            case "message_delta":
                stopReason = j["delta"]?["stop_reason"]?.stringValue ?? stopReason
                count(j["usage"])
                // it's paid for all the same
                return stopReason == "refusal" || stopReason == Self.full ? [.usage(usage)] : []
            case "message_stop":
                if stopReason == "refusal" { throw ProviderError.declined("Claude") }
                if stopReason == Self.full { throw Stopped(Trouble(.full)) }
                if stopReason == "pause_turn" { isPaused = true; return [] }
                return finish()
            case "error":
                throw ProviderError(j["error"]?["message"]?.stringValue ?? "stream error")
            default:
                return []
            }
        }

        private func finished(_ b: Open, _ idx: Int) -> [ChatEvent] {
            var whole = b.start
            switch b.type {
            case "text":
                whole["text"] = .string(b.text)
                if !b.cites.isEmpty { whole["citations"] = .array(b.cites) }
                if !b.text.isEmpty { blocks.append(.object(whole)) }
                // the chat keeps neither gaps nor where a sentence is from
                if b.cites.isEmpty, !b.text.allSatisfy(\.isWhitespace) { sum?.add(["type": "text", "text": .string(b.text)]) } else { sum = nil }
            case "thinking":
                whole["thinking"] = .string(b.text)
                whole["signature"] = .string(b.signature)
                blocks.append(.object(whole))
                guard !b.signature.isEmpty else { sum = nil; return [] }
                return seal(Sealed.thought(b.text, b.signature), b.signature)
            case "redacted_thinking":
                blocks.append(.object(whole))
                guard let data = b.start["data"]?.stringValue, !data.isEmpty else { sum = nil; return [] }
                return seal(Sealed.locked(data), data, isLocked: true)
            case "tool_use":
                let c = ToolCall(id: b.start["id"]?.stringValue ?? "toolu_\(idx)", name: b.start["name"]?.stringValue ?? "", argumentsJSON: b.json.isEmpty ? "{}" : b.json)
                sawToolUse = true
                blocks.append(AnthropicWire.call(c))
                sum?.add(AnthropicWire.call(c))
                return [.toolCall(c)]
            default:   // the service's own search and what it found
                if let input = JSONValue.parse(b.json) { whole["input"] = input }
                if !b.type.isEmpty { blocks.append(.object(whole)) }
                sum = nil
            }
            return []
        }

        private func seal(_ block: JSONValue, _ signature: String, isLocked: Bool = false) -> [ChatEvent] {
            guard sum != nil else { return [] }
            sum?.add(block)
            return [.reasoningSignature(Sealed(sum: sum?.text ?? "", signature: signature, isLocked: isLocked).kept)]
        }

        func finish() -> [ChatEvent] {
            if done { return [] }
            done = true
            let reason: StopReason
            switch stopReason {
            case "end_turn", "stop_sequence", nil: reason = sawToolUse ? .toolUse : .endTurn
            case "max_tokens", Self.full: reason = .maxTokens
            case "tool_use": reason = .toolUse
            case "pause_turn": reason = .maxTokens   // it rested too often to be waited for
            default: reason = .other
            }
            return [.usage(usage), .done(reason)]
        }
    }
}
