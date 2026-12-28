import Foundation

/// OpenAI's Responses API. A ChatGPT plan can only be used through this one; accounts with a key
/// go on with Chat Completions (OpenAIWire), which nearly every other server speaks too.
///
/// No temperature and no limit on length are sent: the models a plan has think first and refuse
/// the one, and a plan isn't paid by the word. Nothing is kept at OpenAI (`store: false`).
public struct ResponsesWire: WireFormat {
    public init() {}

    public func makeRequest(_ req: ChatRequest, endpoint: Endpoint, loader: AttachmentLoader) throws -> URLRequest {
        var body: [String: JSONValue] = [
            "model": .string(req.model),
            "stream": true,
            "store": false,
            "input": .array(Self.input(req, loader: loader)),
        ]
        let system = ([req.system ?? ""] + req.messages.filter { $0.role == .system }.map(\.text)).filter { !$0.isEmpty }.joined(separator: "\n\n")
        if !system.isEmpty { body["instructions"] = .string(system) }
        let closed = req.tools.isEmpty && !req.closedTools.isEmpty
        let tools = Wire.ordered(closed ? req.closedTools : req.tools)
        if !tools.isEmpty {
            body["tools"] = .array(tools.map { t in
                ["type": "function", "name": .string(t.name), "description": .string(t.description), "parameters": t.parameters, "strict": false]
            })
            if closed { body["tool_choice"] = "none" }
        }
        // finds again what it read for this chat's last message
        if let key = req.reuse?.key { body["prompt_cache_key"] = .string(key) }
        if let r = req.reasoning {
            body["reasoning"] = ["effort": .string(r == .off ? "minimal" : r.rawValue), "summary": "auto"]
        }
        var headers = endpoint.extraHeaders
        if let k = endpoint.apiKey, !k.isEmpty { headers["Authorization"] = "Bearer \(k)" }
        return try Wire.jsonRequest(url: endpoint.baseURL.appendingPathComponent("responses"), body: .object(body), headers: headers)
    }

    static func input(_ req: ChatRequest, loader: AttachmentLoader) -> [JSONValue] {
        var out: [JSONValue] = []
        for m in req.messages {
            switch m.role {
            case .system: continue   // in the instructions
            case .user:
                var blocks: [JSONValue] = []
                for p in m.parts {
                    switch p {
                    case .text(let t): if !t.isEmpty { blocks.append(["type": "input_text", "text": .string(t)]) }
                    case .attachment(let a):
                        guard let d = loader(a) else { blocks.append(["type": "input_text", "text": .string(Wire.missing(a))]); continue }
                        switch a.kind {
                        case .image:
                            blocks.append(["type": "input_image", "image_url": .string("data:\(a.mimeType);base64,\(d.base64EncodedString())")])
                        case .pdf:
                            blocks.append(["type": "input_file", "filename": .string(a.displayName), "file_data": .string("data:application/pdf;base64,\(d.base64EncodedString())")])
                        case .text, .other:
                            blocks.append(["type": "input_text", "text": .string(Wire.inlineText(a, d))])
                        }
                    default: break
                    }
                }
                if !blocks.isEmpty { out.append(["type": "message", "role": "user", "content": .array(blocks)]) }
            case .assistant:
                if !m.text.isEmpty { out.append(["type": "message", "role": "assistant", "content": [["type": "output_text", "text": .string(m.text)]]]) }
                for c in m.toolCalls {
                    out.append(["type": "function_call", "call_id": .string(c.id), "name": .string(c.name), "arguments": .string(c.argumentsJSON)])
                }
            case .tool:
                for r in m.toolResults { out.append(["type": "function_call_output", "call_id": .string(r.callId), "output": .string(r.content)]) }
            }
        }
        return out
    }

    public func makeDecoder() -> StreamDecoder { Decoder() }

    final class Decoder: StreamDecoder {
        private struct Pending { var id: String; var name: String; var args = "" }
        /// by the place in the answer
        private var calls: [Int: Pending] = [:]
        private var reason: StopReason?
        private var done = false
        private var hasThought = false

        func decode(_ event: SSEEvent) throws -> [ChatEvent] {
            if done { return [] }
            guard let j = JSONValue.parse(event.data.trimmingCharacters(in: .whitespaces)) else { return [] }
            let at = j["output_index"]?.intValue ?? 0
            switch j["type"]?.stringValue ?? "" {
            case "response.output_text.delta", "response.refusal.delta":
                return j["delta"]?.stringValue.map { [.text($0)] } ?? []
            case "response.reasoning_summary_part.added":
                defer { hasThought = true }
                return hasThought ? [.reasoning("\n\n")] : []
            case "response.reasoning_summary_text.delta", "response.reasoning_text.delta":
                return j["delta"]?.stringValue.map { [.reasoning($0)] } ?? []
            case "response.output_item.added":
                if let i = j["item"], i["type"]?.stringValue == "function_call" {
                    calls[at] = Pending(id: i["call_id"]?.stringValue ?? "", name: i["name"]?.stringValue ?? "", args: i["arguments"]?.stringValue ?? "")
                }
            case "response.function_call_arguments.delta":
                guard var c = calls[at], let d = j["delta"]?.stringValue else { return [] }
                let before = c.args.utf8.count / 300
                c.args += d
                calls[at] = c
                if c.args.utf8.count / 300 > before { return [.toolDraft(name: c.name, json: c.args)] }
            case "response.output_item.done":
                // the whole call once more: that one counts
                if let i = j["item"], i["type"]?.stringValue == "function_call" {
                    let c = calls[at]
                    calls[at] = Pending(id: i["call_id"]?.stringValue ?? c?.id ?? "", name: i["name"]?.stringValue ?? c?.name ?? "", args: i["arguments"]?.stringValue ?? c?.args ?? "")
                }
            case "response.completed", "response.incomplete":
                let r = j["response"]
                if r?["incomplete_details"]?["reason"]?.stringValue == "max_output_tokens" { reason = .maxTokens }
                var out: [ChatEvent] = []
                if let u = r?["usage"], u != .null {
                    let from = u["input_tokens_details"]
                    out.append(.usage(Usage(inputTokens: u["input_tokens"]?.intValue ?? 0, outputTokens: u["output_tokens"]?.intValue ?? 0,
                                            cacheRead: from?["cached_tokens"]?.intValue, cacheWrite: from?["cache_write_tokens"]?.intValue)))
                }
                return out + finish()
            case "response.failed":
                throw ProviderError(j["response"]?["error"]?["message"]?.stringValue ?? "The answer broke off")
            case "error":
                throw ProviderError(j["message"]?.stringValue ?? j["error"]?["message"]?.stringValue ?? "The answer broke off")
            default: break
            }
            return []
        }

        func finish() -> [ChatEvent] {
            if done { return [] }
            done = true
            var out: [ChatEvent] = calls.keys.sorted().map { i in
                let c = calls[i]!
                return .toolCall(ToolCall(id: c.id.isEmpty ? "call_\(i)_\(UUID().uuidString.prefix(8))" : c.id, name: c.name, argumentsJSON: c.args.isEmpty ? "{}" : c.args))
            }
            out.append(.done(reason ?? (calls.isEmpty ? .endTurn : .toolUse)))
            return out
        }
    }
}
