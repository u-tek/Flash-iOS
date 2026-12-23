import Foundation

/// Anthropic Messages API (https://docs.anthropic.com/en/api/messages-streaming).
public struct AnthropicWire: WireFormat {
    public static let version = "2023-06-01"
    public init() {}

    static func thinkingBudget(_ r: ReasoningEffort?) -> Int? {
        switch r {
        case .low: return 2048
        case .medium: return 8192
        case .high: return 24576
        default: return nil
        }
    }

    public func makeRequest(_ req: ChatRequest, endpoint: Endpoint, loader: AttachmentLoader) throws -> URLRequest {
        let budget = Self.thinkingBudget(req.reasoning)
        var maxTokens = req.maxTokens ?? 8192
        if let b = budget, maxTokens <= b { maxTokens = b + 8192 }
        var body: [String: JSONValue] = [
            "model": .string(req.model),
            "stream": true,
            "max_tokens": .number(Double(maxTokens)),
            "messages": .array(Self.messages(req, loader: loader)),
        ]
        if let s = req.system, !s.isEmpty { body["system"] = .string(s) }
        var tools: [JSONValue] = req.tools.map { t in
            ["name": .string(t.name), "description": .string(t.description), "input_schema": t.parameters]
        }
        if req.nativeWebSearch {
            tools.append(["type": "web_search_20250305", "name": "web_search", "max_uses": 5])
        }
        if !tools.isEmpty { body["tools"] = .array(tools) }
        if let b = budget {
            body["thinking"] = ["type": "enabled", "budget_tokens": .number(Double(b))]
        } else if let t = req.temperature {
            body["temperature"] = .number(t)   // not allowed together with thinking
        }
        var headers = endpoint.extraHeaders
        headers["anthropic-version"] = Self.version
        if let k = endpoint.apiKey, !k.isEmpty { headers["x-api-key"] = k }
        return try Wire.jsonRequest(url: endpoint.baseURL.appendingPathComponent("messages"), body: .object(body), headers: headers)
    }

    static func messages(_ req: ChatRequest, loader: AttachmentLoader) -> [JSONValue] {
        var items: [(role: String, blocks: [JSONValue])] = []
        for m in req.messages {
            var blocks: [JSONValue] = []
            switch m.role {
            case .system:
                continue
            case .user:
                for p in m.parts {
                    switch p {
                    case .text(let t) where !t.isEmpty: blocks.append(["type": "text", "text": .string(t)])
                    case .attachment(let a):
                        guard let d = loader(a) else { blocks.append(["type": "text", "text": .string(Wire.missing(a))]); continue }
                        switch a.kind {
                        case .image:
                            blocks.append(["type": "image", "source": ["type": "base64", "media_type": .string(a.mimeType), "data": .string(d.base64EncodedString())]])
                        case .pdf:
                            blocks.append(["type": "document", "source": ["type": "base64", "media_type": "application/pdf", "data": .string(d.base64EncodedString())]])
                        case .text, .other:
                            blocks.append(["type": "text", "text": .string(Wire.inlineText(a, d))])
                        }
                    default: break
                    }
                }
                items.append((role: "user", blocks: blocks))
            case .assistant:
                for p in m.parts {
                    switch p {
                    case .reasoning(let t, let sig):
                        if let sig, !sig.isEmpty { blocks.append(["type": "thinking", "thinking": .string(t), "signature": .string(sig)]) }
                    case .text(let t) where !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
                        blocks.append(["type": "text", "text": .string(t)])
                    case .toolCall(let c):
                        blocks.append(["type": "tool_use", "id": .string(c.id), "name": .string(c.name), "input": c.arguments.objectValue.map { .object($0) } ?? .object([:])])
                    default: break
                    }
                }
                // Thinking alone is not a valid turn.
                if blocks.allSatisfy({ $0["type"]?.stringValue == "thinking" }) { blocks = [] }
                items.append((role: "assistant", blocks: blocks))
            case .tool:
                for r in m.toolResults {
                    blocks.append(["type": "tool_result", "tool_use_id": .string(r.callId), "content": .string(r.content), "is_error": .bool(r.isError)])
                }
                items.append((role: "user", blocks: blocks))
            }
        }
        return Wire.mergeSameRole(items).map { ["role": .string($0.role), "content": .array($0.blocks)] }
    }

    public func makeDecoder() -> StreamDecoder { Decoder() }

    final class Decoder: StreamDecoder {
        private var toolBlocks: [Int: (id: String, name: String, json: String)] = [:]
        private var inputTokens = 0
        private var outputTokens = 0
        private var stopReason: String?
        private var sawToolUse = false
        private var done = false

        func decode(_ event: SSEEvent) throws -> [ChatEvent] {
            if done { return [] }
            guard let j = JSONValue.parse(event.data) else { return [] }
            let type = j["type"]?.stringValue ?? event.event ?? ""
            switch type {
            case "message_start":
                inputTokens = j["message"]?["usage"]?["input_tokens"]?.intValue ?? 0
                outputTokens = j["message"]?["usage"]?["output_tokens"]?.intValue ?? 0
                return []
            case "content_block_start":
                let idx = j["index"]?.intValue ?? 0
                let block = j["content_block"] ?? .null
                switch block["type"]?.stringValue {
                case "tool_use":
                    toolBlocks[idx] = (block["id"]?.stringValue ?? "toolu_\(idx)", block["name"]?.stringValue ?? "", "")
                    return []
                case "text":
                    if let t = block["text"]?.stringValue, !t.isEmpty { return [.text(t)] }
                    return []
                default:
                    return []
                }
            case "content_block_delta":
                let idx = j["index"]?.intValue ?? 0
                let d = j["delta"] ?? .null
                switch d["type"]?.stringValue {
                case "text_delta": return (d["text"]?.stringValue).map { [.text($0)] } ?? []
                case "thinking_delta": return (d["thinking"]?.stringValue).map { [.reasoning($0)] } ?? []
                case "signature_delta": return (d["signature"]?.stringValue).map { [.reasoningSignature($0)] } ?? []
                case "input_json_delta":
                    guard var b = toolBlocks[idx] else { return [] }
                    let before = b.json.utf8.count / 300
                    b.json += d["partial_json"]?.stringValue ?? ""
                    toolBlocks[idx] = b
                    return b.json.utf8.count / 300 > before ? [.toolDraft(name: b.name, json: b.json)] : []
                default: return []
                }
            case "content_block_stop":
                let idx = j["index"]?.intValue ?? 0
                if let b = toolBlocks.removeValue(forKey: idx) {
                    sawToolUse = true
                    return [.toolCall(ToolCall(id: b.id, name: b.name, argumentsJSON: b.json.isEmpty ? "{}" : b.json))]
                }
                return []
            case "message_delta":
                if let s = j["delta"]?["stop_reason"]?.stringValue { stopReason = s }
                if let o = j["usage"]?["output_tokens"]?.intValue { outputTokens = o }
                return []
            case "message_stop":
                return finish()
            case "error":
                throw ProviderError(j["error"]?["message"]?.stringValue ?? "stream error")
            default:
                return []
            }
        }

        func finish() -> [ChatEvent] {
            if done { return [] }
            done = true
            let reason: StopReason
            switch stopReason {
            case "end_turn", "stop_sequence": reason = sawToolUse ? .toolUse : .endTurn
            case "max_tokens": reason = .maxTokens
            case "tool_use": reason = .toolUse
            case nil: reason = sawToolUse ? .toolUse : .endTurn
            default: reason = .other
            }
            return [.usage(Usage(inputTokens: inputTokens, outputTokens: outputTokens)), .done(reason)]
        }
    }
}
