import Foundation

/// Google Gemini API (generativelanguage.googleapis.com, v1beta streamGenerateContent).
public struct GeminiWire: WireFormat {
    public init() {}

    static func thinkingBudget(_ r: ReasoningEffort?) -> Int? {
        switch r {
        case .off: return 0
        case .low: return 1024
        case .medium: return 8192
        case .high: return 24576
        case nil: return nil
        }
    }

    /// Gemini's `parameters` takes an OpenAPI subset: drop JSON Schema keys it rejects.
    static func sanitizeSchema(_ v: JSONValue) -> JSONValue {
        let allowed: Set<String> = ["type", "description", "properties", "required", "items", "enum", "format",
                                    "nullable", "minimum", "maximum", "minItems", "maxItems", "anyOf", "title"]
        switch v {
        case .object(let o):
            var out: [String: JSONValue] = [:]
            for (k, val) in o where allowed.contains(k) {
                if k == "properties", case .object(let props) = val {
                    out[k] = .object(props.mapValues(sanitizeSchema))
                } else if k == "items" || k == "anyOf" {
                    out[k] = sanitizeSchema(val)
                } else {
                    out[k] = val
                }
            }
            return .object(out)
        case .array(let a): return .array(a.map(sanitizeSchema))
        default: return v
        }
    }

    public func makeRequest(_ req: ChatRequest, endpoint: Endpoint, loader: AttachmentLoader) throws -> URLRequest {
        var body: [String: JSONValue] = ["contents": .array(Self.contents(req, loader: loader))]
        if let s = req.system, !s.isEmpty { body["systemInstruction"] = ["parts": [["text": .string(s)]]] }
        if !req.tools.isEmpty {
            body["tools"] = [["functionDeclarations": .array(Wire.ordered(req.tools).map { t in
                ["name": .string(t.name), "description": .string(t.description), "parameters": Self.sanitizeSchema(t.parameters)]
            })]]
        } else if req.nativeWebSearch {
            body["tools"] = [["googleSearch": [:]]]
        }
        var gen: [String: JSONValue] = [:]
        if let m = req.maxTokens { gen["maxOutputTokens"] = .number(Double(m)) }
        if let t = req.temperature { gen["temperature"] = .number(t) }
        if let b = Self.thinkingBudget(req.reasoning) {
            gen["thinkingConfig"] = ["thinkingBudget": .number(Double(b)), "includeThoughts": .bool(b > 0)]
        }
        if !gen.isEmpty { body["generationConfig"] = .object(gen) }
        // it keeps what it reads by itself, and from Gemini 4 on that costs (aistudio.google.com/docs/caching): not for what's asked once
        if req.reuse == nil, Self.paysToKeep(req.model), endpoint.baseURL.host == "generativelanguage.googleapis.com" { body["cacheControl"] = ["mode": "OFF"] }
        var headers = endpoint.extraHeaders
        if let k = endpoint.apiKey, !k.isEmpty { headers["x-goog-api-key"] = k }
        let model = req.model.hasPrefix("models/") ? String(req.model.dropFirst(7)) : req.model
        var comps = URLComponents(url: endpoint.baseURL.appendingPathComponent("models/\(model):streamGenerateContent"),
                                  resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "alt", value: "sse")]
        return try Wire.jsonRequest(url: comps.url!, body: .object(body), headers: headers)
    }

    static func paysToKeep(_ model: String) -> Bool {
        guard let at = model.range(of: "gemini-") else { return false }
        return (Int(model[at.upperBound...].prefix(while: \.isNumber)) ?? 0) >= 4
    }

    static func contents(_ req: ChatRequest, loader: AttachmentLoader) -> [JSONValue] {
        var items: [(role: String, blocks: [JSONValue])] = []
        for m in req.messages {
            var parts: [JSONValue] = []
            switch m.role {
            case .system:
                continue
            case .user:
                for p in m.parts {
                    switch p {
                    case .text(let t) where !t.isEmpty: parts.append(["text": .string(t)])
                    case .attachment(let a):
                        guard let d = loader(a) else { parts.append(["text": .string(Wire.missing(a))]); continue }
                        switch a.kind {
                        case .image, .pdf:
                            parts.append(["inlineData": ["mimeType": .string(a.mimeType), "data": .string(d.base64EncodedString())]])
                        case .text, .other:
                            parts.append(["text": .string(Wire.inlineText(a, d))])
                        }
                    default: break
                    }
                }
                items.append((role: "user", blocks: parts))
            case .assistant:
                for p in m.parts {
                    switch p {
                    case .text(let t) where !t.isEmpty: parts.append(["text": .string(t)])
                    case .toolCall(let c):
                        var fc: [String: JSONValue] = ["name": .string(c.name), "args": c.arguments.objectValue.map { .object($0) } ?? .object([:])]
                        if c.meta["geminiId"] != nil { fc["id"] = .string(c.id) }
                        var part: [String: JSONValue] = ["functionCall": .object(fc)]
                        if let sig = c.meta["thoughtSignature"] { part["thoughtSignature"] = .string(sig) }
                        parts.append(.object(part))
                    default: break
                    }
                }
                items.append((role: "model", blocks: parts))
            case .tool:
                for r in m.toolResults {
                    var fr: [String: JSONValue] = ["name": .string(r.name),
                                                   "response": r.isError ? ["error": .string(r.content)] : ["result": .string(r.content)]]
                    // ids we made up ("call_...") are not Gemini's; send back only real ones
                    if !r.callId.isEmpty, !r.callId.hasPrefix("call_") { fr["id"] = .string(r.callId) }
                    parts.append(["functionResponse": .object(fr)])
                }
                items.append((role: "user", blocks: parts))
            }
        }
        return Wire.mergeSameRole(items).map { ["role": .string($0.role), "parts": .array($0.blocks)] }
    }

    public func makeDecoder() -> StreamDecoder { Decoder() }

    final class Decoder: StreamDecoder {
        private var finishReason: String?
        private var usage = Usage()
        private var sawCall = false
        private var callCount = 0
        private var done = false

        func decode(_ event: SSEEvent) throws -> [ChatEvent] {
            if done { return [] }
            guard let j = JSONValue.parse(event.data) else { return [] }
            if let err = j["error"] { throw ProviderError(status: err["code"]?.intValue, err["message"]?.stringValue ?? err.jsonString) }
            var out: [ChatEvent] = []
            let cand = j["candidates"]?[0] ?? .null
            for part in cand["content"]?["parts"]?.arrayValue ?? [] {
                if let fc = part["functionCall"] {
                    sawCall = true
                    callCount += 1
                    var meta: [String: String] = [:]
                    if let sig = part["thoughtSignature"]?.stringValue { meta["thoughtSignature"] = sig }
                    let id: String
                    if let gid = fc["id"]?.stringValue, !gid.isEmpty { id = gid; meta["geminiId"] = "1" } else { id = "call_\(callCount)_\(UUID().uuidString.prefix(8))" }
                    out.append(.toolCall(ToolCall(id: id, name: fc["name"]?.stringValue ?? "",
                                                  argumentsJSON: (fc["args"] ?? .object([:])).jsonString, meta: meta)))
                } else if let t = part["text"]?.stringValue {
                    if part["thought"]?.boolValue == true { out.append(.reasoning(t)) } else if !t.isEmpty { out.append(.text(t)) }
                } else if let inline = part["inlineData"] ?? part["inline_data"],
                          let b64 = inline["data"]?.stringValue, let d = Data(base64Encoded: b64) {
                    out.append(.image(data: d, mimeType: inline["mimeType"]?.stringValue ?? inline["mime_type"]?.stringValue ?? "image/png"))
                }
            }
            if let f = cand["finishReason"]?.stringValue { finishReason = f }
            if let u = j["usageMetadata"] {
                usage = Usage(inputTokens: u["promptTokenCount"]?.intValue ?? usage.inputTokens,
                              outputTokens: (u["candidatesTokenCount"]?.intValue ?? 0) + (u["thoughtsTokenCount"]?.intValue ?? 0),
                              cacheRead: u["cachedContentTokenCount"]?.intValue ?? usage.cacheRead)
            }
            if let block = j["promptFeedback"]?["blockReason"]?.stringValue {
                throw ProviderError("Gemini blocked the prompt (\(block))")
            }
            return out
        }

        func finish() -> [ChatEvent] {
            if done { return [] }
            done = true
            let reason: StopReason
            switch finishReason {
            case "MAX_TOKENS": reason = .maxTokens
            case "STOP", nil: reason = sawCall ? .toolUse : .endTurn
            default: reason = sawCall ? .toolUse : .other
            }
            return [.usage(usage), .done(reason)]
        }
    }
}
