import Foundation

/// Which on-device Qwen chat template to follow.
public enum QwenStyle: String, Sendable {
    /// Qwen3.5 MoE (its Hugging Face chat_template.jinja).
    case qwen35
    /// Qwen4 (the reference encoder, encoding_qwen4.py).
    case qwen4
}

/// Prompt text for Qwen models run by the on-device engine, written the way their
/// chat templates write it: system turn, tool definitions, past tool calls and tool
/// results, and the generation prompt.
public struct QwenChatFormat: Sendable {
    public var style: QwenStyle
    /// "off", "low", "high" or "xhigh". Qwen4 states it in the first system turn;
    /// for Qwen3.5 only "off" matters (thinking disabled).
    public var effort: String
    public var system: String?
    public var tools: [ToolSpec]
    /// Tool results longer than this many characters are cut (the context is small).
    public var toolResultLimit: Int
    /// The text the model sees for a user message (lets the app inline text files).
    public var userText: @Sendable (Message) -> String

    public init(style: QwenStyle, effort: String, system: String?, tools: [ToolSpec] = [],
                toolResultLimit: Int = 6000, userText: @escaping @Sendable (Message) -> String = { $0.text }) {
        self.style = style; self.effort = effort; self.system = system; self.tools = tools
        self.toolResultLimit = toolResultLimit; self.userText = userText
    }

    public var thinkingOff: Bool { effort == "off" }

    // MARK: Whole prompt

    /// The prompt for a conversation, ending with the assistant generation prompt.
    public func prompt(_ messages: [Message]) -> String {
        var p = header()
        let lastQuery = messages.lastIndex { $0.role == .user } ?? -1
        var i = 0
        while i < messages.count {
            let m = messages[i]
            switch m.role {
            case .user: p += user(m)
            case .assistant: p += assistant(m, afterLastQuery: i > lastQuery)
            case .tool:
                // Qwen3.5 puts a run of tool results in one user turn.
                var run = [m]
                while style == .qwen35, i + 1 < messages.count, messages[i + 1].role == .tool { i += 1; run.append(messages[i]) }
                p += toolTurns(run)
            case .system: break
            }
            i += 1
        }
        return p + generationPrompt
    }

    /// Text to feed after a context that ends inside the last assistant turn, whose
    /// end marker the model has written but not yet read: closes that turn, then adds
    /// `newMessages` (user or tool messages) and the generation prompt.
    public func continuation(_ newMessages: [Message]) -> String {
        var p = "<|im_end|>\n"
        var i = 0
        while i < newMessages.count {
            let m = newMessages[i]
            if m.role == .user { p += user(m) }
            else if m.role == .tool {
                var run = [m]
                while style == .qwen35, i + 1 < newMessages.count, newMessages[i + 1].role == .tool { i += 1; run.append(newMessages[i]) }
                p += toolTurns(run)
            }
            i += 1
        }
        return p + generationPrompt
    }

    public var generationPrompt: String {
        switch style {
        case .qwen4: return "<|im_start|>assistant\n" + (thinkingOff ? "<think></think>" : "<think>")
        case .qwen35: return "<|im_start|>assistant\n" + (thinkingOff ? "<think>\n\n</think>\n\n" : "<think>\n")
        }
    }

    /// Ends a think block that was stopped halfway; goes before the `continuation`.
    public var thinkEnd: String { style == .qwen4 ? "</think>" : "\n</think>\n\n" }

    /// Whether generated text starts inside a think block.
    public var startsInsideThink: Bool { !thinkingOff }

    // MARK: Pieces

    func header() -> String {
        let sys = (system ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch style {
        case .qwen4:
            var p = "<|im_start|>system\nReasoning effort is set to \(effort)."
            if !tools.isEmpty { p += "\n\n" + Self.toolsBlock4(tools) }
            p += "<|im_end|>\n"
            if !sys.isEmpty { p += "<|im_start|>system\n\(sys)<|im_end|>\n" }
            return p
        case .qwen35:
            if tools.isEmpty { return sys.isEmpty ? "" : "<|im_start|>system\n\(sys)<|im_end|>\n" }
            var p = "<|im_start|>system\n" + Self.toolsBlock35(tools)
            if !sys.isEmpty { p += "\n\n" + sys }
            return p + "<|im_end|>\n"
        }
    }

    func user(_ m: Message) -> String {
        var t = userText(m)
        if style == .qwen35 { t = t.trimmingCharacters(in: .whitespacesAndNewlines) }
        return "<|im_start|>user\n\(t)<|im_end|>\n"
    }

    func assistant(_ m: Message, afterLastQuery: Bool) -> String {
        let content = m.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let reasoning = m.reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
        let calls = m.toolCalls
        if content.isEmpty && reasoning.isEmpty && calls.isEmpty { return "" }
        switch style {
        case .qwen4:
            var p = "<|im_start|>assistant\n<think>\(reasoning)</think>\(content)"
            for c in calls { p += "<tool_call>\n" + Self.callBody(c) + "</tool_call>" }
            return p + "<|im_end|>\n"
        case .qwen35:
            var p = "<|im_start|>assistant\n"
            if afterLastQuery { p += "<think>\n\(reasoning)\n</think>\n\n" }
            p += content
            for (k, c) in calls.enumerated() {
                if k == 0 { p += content.isEmpty ? "<tool_call>\n" : "\n\n<tool_call>\n" } else { p += "\n<tool_call>\n" }
                p += Self.callBody(c) + "</tool_call>"
            }
            return p + "<|im_end|>\n"
        }
    }

    func toolTurns(_ messages: [Message]) -> String {
        let results = messages.flatMap(\.toolResults)
        guard !results.isEmpty else { return "" }
        switch style {
        case .qwen4:
            return results.map { "<|im_start|>tool\n\(clip($0.content))\n<|im_end|>\n" }.joined()
        case .qwen35:
            return "<|im_start|>user" + results.map { "\n<tool_response>\n\(clip($0.content))\n</tool_response>" }.joined() + "<|im_end|>\n"
        }
    }

    func clip(_ s: String) -> String {
        guard s.count > toolResultLimit else { return s }
        return String(s.prefix(toolResultLimit)) + "\n[… cut: \(s.count - toolResultLimit) more characters]"
    }

    // MARK: Tool definitions and calls

    /// One tool as the templates list it: {"type": "function", "function": {...}}.
    public static func toolJSON(_ t: ToolSpec) -> String {
        "{\"type\": \"function\", \"function\": {\"name\": \(PyJSON.string(t.name)), \"description\": \(PyJSON.string(t.description)), \"parameters\": \(PyJSON.dump(t.parameters))}}"
    }

    static func toolsBlock4(_ tools: [ToolSpec]) -> String {
        "# Tools\n\nYou may call one or more functions to assist with the user query.\n\n"
        + "You are provided with function signatures within <tools></tools> XML tags:\n<tools>\n"
        + tools.map { toolJSON($0) + "\n" }.joined()
        + "</tools>\n\nIf you choose to call a function, use exactly this format:\n"
        + "<tool_call>\n<function={function-name}>\n<parameter={parameter-name}>\n{parameter-value}\n</parameter>\n</function>\n</tool_call>"
    }

    static func toolsBlock35(_ tools: [ToolSpec]) -> String {
        "# Tools\n\nYou have access to the following functions:\n\n<tools>"
        + tools.map { "\n" + toolJSON($0) }.joined()
        + "\n</tools>"
        + "\n\nIf you choose to call a function ONLY reply in the following format with NO suffix:\n\n<tool_call>\n<function=example_function_name>\n<parameter=example_parameter_1>\nvalue_1\n</parameter>\n<parameter=example_parameter_2>\nThis is the value for the second parameter\nthat can span\nmultiple lines\n</parameter>\n</function>\n</tool_call>\n\n<IMPORTANT>\nReminder:\n- Function calls MUST follow the specified format: an inner <function=...></function> block must be nested within <tool_call></tool_call> XML tags\n- Required parameters MUST be specified\n- You may provide optional reasoning for your function call in natural language BEFORE the function call, but NOT after\n- If there is no function call available, answer the question like normal with your current knowledge and do not tell the user about function calls\n</IMPORTANT>"
    }

    /// "<function=name>\n<parameter=k>\nv\n</parameter>\n…</function>\n"
    static func callBody(_ c: ToolCall) -> String {
        var s = "<function=\(c.name)>\n"
        if case .object(let o) = c.arguments {
            for k in o.keys.sorted() {
                let v = o[k]!
                s += "<parameter=\(k)>\n" + (v.stringValue ?? PyJSON.dump(v)) + "\n</parameter>\n"
            }
        }
        return s + "</function>\n"
    }
}

/// Picks tool calls out of streamed Qwen output ("<tool_call>…</tool_call>"), turning
/// them into `.toolCall` events and passing everything else through.
public struct QwenToolCallParser: Sendable {
    private let specs: [String: ToolSpec]
    private var inside = false
    private var pending = ""
    private var body = ""
    private var drafted = 0
    private var afterCall = false
    public private(set) var calls: [ToolCall] = []
    private static let open = "<tool_call>"
    private static let close = "</tool_call>"

    public init(tools: [ToolSpec]) {
        specs = Dictionary(tools.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
    }

    public mutating func feed(_ events: [ChatEvent]) -> [ChatEvent] {
        var out: [ChatEvent] = []
        for ev in events {
            if case .text(let t) = ev, !specs.isEmpty { scan(t, &out) } else { out.append(ev) }
        }
        return out
    }

    public mutating func finish() -> [ChatEvent] {
        var out: [ChatEvent] = []
        if inside {
            // stopped mid-call (token limit): use it if it is complete enough
            if let c = Self.parse(body, specs: specs) { record(c, &out) } else { emitText(Self.open + body, &out) }
            inside = false; body = ""
        } else if !pending.isEmpty {
            emitText(pending, &out)
        }
        pending = ""
        return out
    }

    private mutating func scan(_ s: String, _ out: inout [ChatEvent]) {
        var buf = pending + s
        pending = ""
        while !buf.isEmpty {
            if inside {
                body += buf
                buf = ""
                guard let r = body.range(of: Self.close) else {
                    let n = body.utf8.count / 120
                    if n > drafted { drafted = n; out.append(.toolDraft(name: "", json: body)) }
                    return
                }
                drafted = 0
                let rest = String(body[r.upperBound...])
                let callText = String(body[..<r.lowerBound])
                body = ""
                inside = false
                if let c = Self.parse(callText, specs: specs) { record(c, &out) }
                else { emitText(Self.open + callText + Self.close, &out) }
                buf = rest
                continue
            }
            if let r = buf.range(of: Self.open) {
                emitText(String(buf[..<r.lowerBound]), &out)
                inside = true
                buf = String(buf[r.upperBound...])
                continue
            }
            var keep = 0
            for n in stride(from: min(Self.open.count - 1, buf.count), to: 0, by: -1) where buf.hasSuffix(String(Self.open.prefix(n))) {
                keep = n; break
            }
            emitText(String(buf.dropLast(keep)), &out)
            pending = String(buf.suffix(keep))
            buf = ""
        }
    }

    private mutating func emitText(_ s: String, _ out: inout [ChatEvent]) {
        var t = s
        if afterCall {
            // the whitespace between consecutive calls is not part of the reply
            t = String(t.drop { $0.isWhitespace })
            if t.isEmpty { return }
            afterCall = false
        }
        guard !t.isEmpty else { return }
        out.append(.text(t))
    }

    private mutating func record(_ c: ToolCall, _ out: inout [ChatEvent]) {
        calls.append(c)
        out.append(.toolCall(c))
        afterCall = true
    }

    /// Parse the inside of a <tool_call> block: Qwen's XML form, or the older JSON form.
    public static func parse(_ text: String, specs: [String: ToolSpec]) -> ToolCall? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = "call_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
        if t.hasPrefix("{") {
            guard let j = JSONValue.parse(t), let name = j["name"]?.stringValue, !name.isEmpty else { return nil }
            var args = j["arguments"] ?? j["parameters"] ?? .object([:])
            if let s = args.stringValue { args = JSONValue.parse(s) ?? .object([:]) }
            return ToolCall(id: id, name: name, argumentsJSON: args.jsonString)
        }
        guard let f = t.range(of: "<function=") else { return nil }
        guard let gt = t[f.upperBound...].firstIndex(of: ">") else { return nil }
        let name = t[f.upperBound..<gt].trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        let props = specs[name]?.parameters["properties"]?.objectValue ?? [:]
        var args: [String: JSONValue] = [:]
        var rest = t[t.index(after: gt)...]
        while let p = rest.range(of: "<parameter=") {
            guard let pgt = rest[p.upperBound...].firstIndex(of: ">") else { break }
            let key = rest[p.upperBound..<pgt].trimmingCharacters(in: .whitespaces)
            let after = rest[rest.index(after: pgt)...]
            // the value runs to </parameter>, or (if that is missing) to the next tag
            let end = [after.range(of: "</parameter>"), after.range(of: "<parameter="), after.range(of: "</function>")]
                .compactMap { $0?.lowerBound }.min() ?? after.endIndex
            var value = String(after[..<end])
            if value.hasPrefix("\n") { value.removeFirst() }
            if value.hasSuffix("\n") { value.removeLast() }
            if !key.isEmpty { args[key] = typed(value, schema: props[key]) }
            rest = after[end...]
            if rest.hasPrefix("</parameter>") { rest = rest.dropFirst("</parameter>".count) }
        }
        return ToolCall(id: id, name: name, argumentsJSON: JSONValue.object(args).jsonString)
    }

    /// Parameter values arrive as text; give them the type the tool's schema asks for.
    static func typed(_ v: String, schema: JSONValue?) -> JSONValue {
        let type = schema?["type"]?.stringValue ?? schema?["type"]?.arrayValue?.compactMap(\.stringValue).first { $0 != "null" }
        let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
        switch type {
        case "string": return .string(v)
        case "integer", "number":
            if let d = Double(trimmed) { return .number(d) }
            return .string(v)
        case "boolean":
            switch trimmed.lowercased() {
            case "true", "1", "yes": return .bool(true)
            case "false", "0", "no": return .bool(false)
            default: return .string(v)
            }
        case "object", "array":
            return JSONValue.parse(trimmed) ?? .string(v)
        default:
            // no type given: take JSON values as JSON, anything else as text
            if let j = JSONValue.parse(trimmed), j.stringValue == nil { return j }
            return .string(v)
        }
    }
}

/// JSON text as Python's json.dumps(..., ensure_ascii=False) writes it (", " and ": "
/// separators), which is how the chat templates print tool schemas. Keys are sorted.
public enum PyJSON {
    public static func dump(_ v: JSONValue) -> String {
        switch v {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let n):
            if n.rounded() == n, abs(n) < 1e15 { return String(Int64(n)) }
            return "\(n)"
        case .string(let s): return string(s)
        case .array(let a): return "[" + a.map(dump).joined(separator: ", ") + "]"
        case .object(let o):
            return "{" + o.keys.sorted().map { string($0) + ": " + dump(o[$0]!) }.joined(separator: ", ") + "}"
        }
    }

    public static func string(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                if u.value < 0x20 { out += String(format: "\\u%04x", u.value) } else { out.unicodeScalars.append(u) }
            }
        }
        return out + "\""
    }
}
