import Foundation

/// OpenAI Chat Completions, as spoken by OpenAI and most other servers
/// (OpenRouter, Groq, Together, DeepSeek, Mistral, xAI, LM Studio, Ollama, llama.cpp...).
public struct OpenAIWire: WireFormat {
    public struct Options: Codable, Hashable, Sendable {
        /// Ask for a usage chunk at the end (`stream_options.include_usage`).
        public var streamUsage: Bool
        /// "max_tokens" or "max_completion_tokens" (OpenAI's newer models want the latter).
        public var maxTokensField: String
        /// Send `reasoning_effort` when the request sets one.
        public var supportsReasoningEffort: Bool
        /// Speak the Responses API instead (ResponsesWire): a ChatGPT plan.
        public var usesResponses: Bool?
        public init(streamUsage: Bool = false, maxTokensField: String = "max_tokens", supportsReasoningEffort: Bool = false) {
            self.streamUsage = streamUsage; self.maxTokensField = maxTokensField
            self.supportsReasoningEffort = supportsReasoningEffort
        }
    }

    public var options: Options
    /// For a server that writes the model's prompt from its template (llama.cpp and those built on it):
    /// the template's own switch, for a question that wants no thinking.
    public var switchesThinking = false
    public init(options: Options = Options()) { self.options = options }

    public func makeRequest(_ req: ChatRequest, endpoint: Endpoint, loader: AttachmentLoader) throws -> URLRequest {
        var body: [String: JSONValue] = [
            "model": .string(req.model),
            "stream": true,
            "messages": .array(Self.messages(req, loader: loader)),
        ]
        if options.streamUsage { body["stream_options"] = ["include_usage": true] }
        if !req.tools.isEmpty {
            body["tools"] = .array(req.tools.map { t in
                ["type": "function", "function": ["name": .string(t.name), "description": .string(t.description), "parameters": t.parameters]]
            })
        }
        if let m = req.maxTokens { body[options.maxTokensField] = .number(Double(m)) }
        if let t = req.temperature { body["temperature"] = .number(t) }
        if options.supportsReasoningEffort, let r = req.reasoning {
            body["reasoning_effort"] = .string(r == .off ? "minimal" : r.rawValue)
        }
        if switchesThinking, req.reasoning == .off { body["chat_template_kwargs"] = ["enable_thinking": false] }
        var headers = endpoint.extraHeaders
        if let k = endpoint.apiKey, !k.isEmpty { headers["Authorization"] = "Bearer \(k)" }
        return try Wire.jsonRequest(url: endpoint.baseURL.appendingPathComponent("chat/completions"),
                                    body: .object(body), headers: headers)
    }

    static func messages(_ req: ChatRequest, loader: AttachmentLoader) -> [JSONValue] {
        var out: [JSONValue] = []
        if let s = req.system, !s.isEmpty { out.append(["role": "system", "content": .string(s)]) }
        for m in req.messages {
            switch m.role {
            case .system:
                out.append(["role": "system", "content": .string(m.text)])
            case .user:
                var blocks: [JSONValue] = []
                var onlyText = true
                for p in m.parts {
                    switch p {
                    case .text(let t): blocks.append(["type": "text", "text": .string(t)])
                    case .attachment(let a):
                        guard let d = loader(a) else { blocks.append(["type": "text", "text": .string(Wire.missing(a))]); continue }
                        switch a.kind {
                        case .image:
                            onlyText = false
                            blocks.append(["type": "image_url", "image_url": ["url": .string("data:\(a.mimeType);base64,\(d.base64EncodedString())")]])
                        case .pdf:
                            onlyText = false
                            blocks.append(["type": "file", "file": ["filename": .string(a.displayName),
                                                                     "file_data": .string("data:application/pdf;base64,\(d.base64EncodedString())")]])
                        case .text, .other:
                            blocks.append(["type": "text", "text": .string(Wire.inlineText(a, d))])
                        }
                    default: break
                    }
                }
                if blocks.isEmpty { continue }
                if onlyText {
                    let joined = blocks.compactMap { $0["text"]?.stringValue }.joined(separator: "\n\n")
                    out.append(["role": "user", "content": .string(joined)])
                } else {
                    out.append(["role": "user", "content": .array(blocks)])
                }
            case .assistant:
                let text = m.text
                let calls = m.toolCalls
                if text.isEmpty && calls.isEmpty { continue }
                var msg: [String: JSONValue] = ["role": "assistant", "content": text.isEmpty ? .null : .string(text)]
                if !calls.isEmpty {
                    msg["tool_calls"] = .array(calls.map { c in
                        ["id": .string(c.id), "type": "function", "function": ["name": .string(c.name), "arguments": .string(c.argumentsJSON)]]
                    })
                }
                out.append(.object(msg))
            case .tool:
                for r in m.toolResults {
                    out.append(["role": "tool", "tool_call_id": .string(r.callId), "content": .string(r.content)])
                }
            }
        }
        return out
    }

    public func makeDecoder() -> StreamDecoder { Decoder() }

    final class Decoder: StreamDecoder {
        private struct PendingCall { var id = ""; var name = ""; var args = "" }
        private var calls: [Int: PendingCall] = [:]
        private var finishReason: String?
        private var done = false

        func decode(_ event: SSEEvent) throws -> [ChatEvent] {
            if done { return [] }
            let data = event.data.trimmingCharacters(in: .whitespaces)
            if data == "[DONE]" { return finish() }
            guard let j = JSONValue.parse(data) else { return [] }
            if let err = j["error"] {
                throw ProviderError(err["message"]?.stringValue ?? err.stringValue ?? err.jsonString)
            }
            var out: [ChatEvent] = []
            if let choice = j["choices"]?[0] {
                let delta = choice["delta"] ?? choice["message"] ?? .null
                if let r = delta["reasoning_content"]?.stringValue ?? delta["reasoning"]?.stringValue, !r.isEmpty {
                    out.append(.reasoning(r))
                }
                if let t = delta["content"]?.stringValue, !t.isEmpty { out.append(.text(t)) }
                for tc in delta["tool_calls"]?.arrayValue ?? [] {
                    let idx = tc["index"]?.intValue ?? calls.count
                    var p = calls[idx] ?? PendingCall()
                    if let id = tc["id"]?.stringValue, !id.isEmpty { p.id = id }
                    if let n = tc["function"]?["name"]?.stringValue { p.name += n }
                    let before = p.args.utf8.count / 300
                    if let a = tc["function"]?["arguments"]?.stringValue { p.args += a }
                    calls[idx] = p
                    if p.args.utf8.count / 300 > before { out.append(.toolDraft(name: p.name, json: p.args)) }
                }
                if let f = choice["finish_reason"]?.stringValue { finishReason = f }
            }
            if let u = j["usage"], u != .null {
                out.append(.usage(Usage(inputTokens: u["prompt_tokens"]?.intValue ?? 0,
                                        outputTokens: u["completion_tokens"]?.intValue ?? 0)))
            }
            return out
        }

        func finish() -> [ChatEvent] {
            if done { return [] }
            done = true
            var out: [ChatEvent] = []
            for idx in calls.keys.sorted() {
                let p = calls[idx]!
                let id = p.id.isEmpty ? "call_\(idx)_\(UUID().uuidString.prefix(8))" : p.id
                out.append(.toolCall(ToolCall(id: id, name: p.name, argumentsJSON: p.args.isEmpty ? "{}" : p.args)))
            }
            let reason: StopReason
            switch finishReason {
            case "length": reason = .maxTokens
            case "tool_calls", "function_call": reason = .toolUse
            default: reason = calls.isEmpty ? .endTurn : .toolUse
            }
            out.append(.done(reason))
            return out
        }
    }
}
