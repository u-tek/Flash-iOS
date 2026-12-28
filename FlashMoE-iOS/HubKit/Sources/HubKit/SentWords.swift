/*
 * SentWords.swift — what a request said, as someone would read it.
 *
 * Every service packs a message its own way. This unpacks them all: who said what, word for
 * word, pictures and files by name and size, and what else went along. A shape it doesn't know is
 * shown as it was sent. Keys never get into it: the request's headers aren't read, and what is or
 * looks like a key anywhere else is struck out.
 */

import Foundation

/// One piece of what was sent.
public struct SentPart: Codable, Equatable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case instructions, you, reply, thinking, call, result, tools, settings, address, text
        public init(from decoder: Decoder) throws { self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .text }
        public var title: String {
            switch self {
            case .instructions: return "Instructions"
            case .you: return "You"
            case .reply: return "Reply"
            case .thinking: return "Thinking"
            case .call: return "Tool call"
            case .result: return "Tool result"
            case .tools: return "Tools"
            case .settings: return "Settings"
            case .address: return "Address"
            case .text: return "Text"
            }
        }
    }
    public var kind: Kind
    public var text: String
    public init(_ kind: Kind, _ text: String) { self.kind = kind; self.text = text }
}

public enum SentWords {
    static let struck = "•••"

    // MARK: what a request said

    /// `secrets`: the keys this request was signed with, struck out wherever they turn up.
    /// `files`: the size of each file that may be in it, to its name.
    public static func parts(of body: Data, type: String? = nil, secrets: [String] = [], files: [Int: String] = [:]) -> [SentPart] {
        guard !body.isEmpty else { return [] }
        let type = type?.lowercased() ?? ""
        var out: [SentPart]
        if type.contains("multipart/form-data"), let b = boundary(type: type, body) { out = form(body, b) }
        else if type.contains("x-www-form-urlencoded") { out = fields(String(decoding: body, as: UTF8.self)) }
        else if let j = JSONValue.parse(body), j.objectValue != nil || j.arrayValue != nil { out = said(j, files) }
        else if let s = String(data: body, encoding: .utf8) { out = [SentPart(.text, s)] }
        else { out = [SentPart(.text, "[\(size(body.count))]")] }
        return out.compactMap {
            let t = clean($0.text, secrets).trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : SentPart($0.kind, t)
        }
    }

    /// The address without what signs it: `https://x.com/search?q=tea&key=•••`.
    public static func address(_ url: String, secrets: [String] = []) -> String {
        guard var c = URLComponents(string: url) else { return clean(url, secrets) }
        c.user = nil; c.password = nil
        guard let q = c.queryItems, !q.isEmpty else { return clean(c.string ?? url, secrets) }
        c.query = nil
        let said = q.map { "\($0.name)=\(isSecret($0.name) ? struck : $0.value ?? "")" }.joined(separator: "&")
        let fragment = c.fragment
        c.fragment = nil
        return clean((c.string ?? url) + "?" + said + (fragment.map { "#" + $0 } ?? ""), secrets)
    }

    /// One short line that says what an entry is about: the last thing asked, or what was looked up.
    public static func line(_ parts: [SentPart]) -> String {
        let last = parts.last { $0.kind == .you } ?? parts.last { $0.kind == .text } ?? parts.last { $0.kind == .result }
            ?? parts.first { $0.kind == .address } ?? parts.first
        let text = last.map { $0.kind == .address ? asked($0.text) : $0.text } ?? ""
        let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.count > 140 ? String(words.prefix(140)) + "…" : words
    }

    /// What was looked up at an address, or where on the site it is.
    private static func asked(_ address: String) -> String {
        let url = address.range(of: "^[A-Z]+ ", options: .regularExpression).map { String(address[$0.upperBound...]) } ?? address   // "GET …"
        guard let c = URLComponents(string: url.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? url) else { return address }
        for k in ["q", "query", "search", "name"] { if let v = c.queryItems?.first(where: { $0.name == k })?.value, !v.isEmpty { return v } }
        let path = c.path == "/" ? "" : c.path
        return (c.host ?? "") + path
    }

    /// The keys a request is signed with, from its headers, so they can be struck out of the rest.
    public static func secrets(in headers: [String: String]) -> [String] {
        headers.compactMap { name, value in
            let n = name.lowercased()
            guard isSecret(n) || ["key", "token", "auth", "secret", "cookie", "session"].contains(where: n.contains) else { return nil }
            let bare = value.split(separator: " ").last.map(String.init) ?? value   // "Bearer …", "Basic …"
            return bare.isEmpty ? nil : bare
        }
    }

    public static func size(_ bytes: Int) -> String {
        if bytes < 1000 { return "\(bytes) bytes" }
        if bytes < 999_500 { return "\(Int((Double(bytes) / 1000).rounded())) KB" }
        let mb = Double(bytes) / 1_000_000
        return mb < 10 ? String(format: "%.1f MB", mb) : "\(Int(mb.rounded())) MB"
    }

    /// A command for another computer, and what goes into it: words, or a file of the user's by its name.
    public static func command(_ command: String, input: Data? = nil, file: String? = nil) -> [SentPart] {
        var out = [SentPart(.call, readable(command))]
        if let input {
            if file == nil, let words = String(data: input, encoding: .utf8) { out.append(SentPart(.text, words)) }
            else { out.append(SentPart(.text, "[\(file ?? "File"), \(size(input.count))]")) }
        }
        return out
    }

    /// PowerShell gets its scripts packed up.
    private static func readable(_ command: String) -> String {
        guard let r = command.range(of: "-EncodedCommand ") else { return command }
        let rest = command[r.upperBound...], packed = rest.prefix { !$0.isWhitespace }
        guard let d = Data(base64Encoded: String(packed)), let script = String(data: d, encoding: .utf16LittleEndian) else { return command }
        return script + rest.dropFirst(packed.count)
    }

    /// Long words in pieces of about `most`, cut where a line or a word ends: put together again they're the same.
    public static func pages(_ text: String, most: Int = 1500) -> [String] {
        var out: [String] = [], rest = Substring(text)
        while rest.utf8.count > most, let far = rest.index(rest.startIndex, offsetBy: most, limitedBy: rest.endIndex), far < rest.endIndex {
            let page = rest[..<far]
            let cut = (page.lastIndex(where: \.isNewline) ?? page.lastIndex(of: " ")).map { rest.index(after: $0) } ?? far
            out.append(String(rest[..<cut]))
            rest = rest[cut...]
        }
        if !rest.isEmpty || out.isEmpty { out.append(String(rest)) }
        return out
    }

    // MARK: JSON

    private static let talks = ["messages", "contents", "input"], rules = ["system", "systemInstruction", "system_instruction", "instructions"]

    private static func said(_ j: JSONValue, _ files: [Int: String]) -> [SentPart] {
        guard var o = j.objectValue else { return [SentPart(.text, pretty(j, files))] }
        guard let key = talks.first(where: { o[$0] != nil }) else {
            // a picture, a search, a call: its words first, as they are
            var out: [SentPart] = []
            for k in ["prompt", "query", "input", "text"] { if let s = o[k]?.stringValue { out.append(SentPart(.you, s)); o[k] = nil } }
            return out + rest(o, files, as: out.isEmpty ? .text : .settings)
        }
        var out: [SentPart] = []
        for k in rules { if let v = o[k] { out += content(v, .instructions, files); o[k] = nil } }
        let talk = o[key]!
        o[key] = nil
        let tools = o["tools"]
        o["tools"] = nil
        if let s = talk.stringValue { out.append(SentPart(.you, s)) } else { for m in talk.arrayValue ?? [talk] { out += message(m, files) } }
        if let tools { out.append(SentPart(.tools, pretty(tools, files))) }
        return out + rest(o, files)
    }

    private static func rest(_ o: [String: JSONValue], _ files: [Int: String], as kind: SentPart.Kind = .settings) -> [SentPart] {
        guard !o.isEmpty else { return [] }
        let lines = o.sorted { $0.key < $1.key }.map { k, v -> String in
            if isSecret(k) { return "\(k): \(struck)" }
            return "\(k): \(v.stringValue.map { named($0, files) } ?? compact(v, files))"
        }
        return [SentPart(kind, lines.joined(separator: "\n"))]
    }

    private static func message(_ m: JSONValue, _ files: [Int: String]) -> [SentPart] {
        guard let o = m.objectValue else { return [SentPart(.text, m.stringValue ?? pretty(m, files))] }
        let kind: SentPart.Kind
        switch o["role"]?.stringValue {
        case "user"?: kind = .you
        case "assistant"?, "model"?: kind = .reply
        case "system"?, "developer"?: kind = .instructions
        case "tool"?, "function"?: kind = .result
        default: return block(m, .text, files)   // an item of its own: a call, its result, a thought
        }
        var out: [SentPart] = []
        for k in ["reasoning_content", "reasoning"] { if let s = o[k]?.stringValue { out.append(SentPart(.thinking, s)) } }
        if let c = o["content"] ?? o["parts"] { out += content(c, kind, files) }
        for c in o["tool_calls"]?.arrayValue ?? [] { out += block(c, kind, files) }
        let known: Set = ["role", "content", "parts", "tool_calls", "reasoning_content", "reasoning", "tool_call_id", "id", "type", "status", "name"]
        let more = o.filter { !known.contains($0.key) && $0.value != .null }
        return out + rest(more, files, as: kind)
    }

    private static func content(_ v: JSONValue, _ kind: SentPart.Kind, _ files: [Int: String]) -> [SentPart] {
        switch v {
        case .null: return []
        case .string(let s): return apart(named(s, files), kind)
        case .array(let a): return a.flatMap { $0.stringValue.map { [SentPart(kind, $0)] } ?? block($0, kind, files) }
        case .object(let o): return (o["parts"] ?? o["content"]).map { content($0, kind, files) } ?? block(v, kind, files)
        default: return [SentPart(kind, compact(v, files))]
        }
    }

    private static func block(_ b: JSONValue, _ kind: SentPart.Kind, _ files: [Int: String]) -> [SentPart] {
        guard let o = b.objectValue else { return [SentPart(kind, b.stringValue ?? compact(b, files))] }
        let type = o["type"]?.stringValue ?? ""
        // words
        if let t = o["text"]?.stringValue, ["", "text", "input_text", "output_text", "summary_text"].contains(type) {
            let seal = o["thoughtSignature"]?.stringValue.map { [SentPart(.thinking, "[\(size($0.utf8.count))]")] } ?? []
            return apart(t, o["thought"]?.boolValue == true ? .thinking : kind) + seal
        }
        // a thought, and the seal that comes with it
        if type.contains("thinking") || type == "reasoning" {
            var out: [SentPart] = []
            if let t = o["thinking"]?.stringValue { out.append(SentPart(.thinking, t)) }
            if let s = o["summary"] { out += content(s, .thinking, files) }
            for k in ["signature", "data", "encrypted_content"] { if let s = o[k]?.stringValue { out.append(SentPart(.thinking, "[\(size(s.utf8.count))]")) } }
            return out
        }
        // a call and what came of it
        if let f = o["function"], f["name"] != nil { return [SentPart(.call, call(f["name"], f["arguments"], files))] }
        if let f = o["functionCall"] { return [SentPart(.call, call(f["name"], f["args"], files))] }
        if type == "tool_use" || type == "function_call" { return [SentPart(.call, call(o["name"], o["input"] ?? o["arguments"], files))] }
        if type == "tool_result", let c = o["content"] { return content(c, .result, files) }
        if type == "function_call_output", let c = o["output"] { return content(c, .result, files) }
        if let f = o["functionResponse"] { return [SentPart(.result, compact(f["response"] ?? f, files))] }
        // a picture or a file
        if let d = o["inlineData"] ?? o["inline_data"] ?? o["source"] ?? o["input_audio"] ?? o["file"] ?? o["image_url"] {
            let name = d["filename"]?.stringValue ?? o["title"]?.stringValue
            let mime = d["mimeType"]?.stringValue ?? d["mime_type"]?.stringValue ?? d["media_type"]?.stringValue
            if let s = d["data"]?.stringValue ?? d["file_data"]?.stringValue ?? d["url"]?.stringValue ?? d.stringValue {
                return [SentPart(kind, file(s, name: name, mime: mime, files) ?? s)]
            }
        }
        return [SentPart(kind, compact(b, files))]
    }

    /// What the app told along with a question (Asides) isn't something the user said.
    private static func apart(_ s: String, _ kind: SentPart.Kind) -> [SentPart] {
        guard kind == .you, s.hasPrefix("<app>\n"), let end = s.range(of: "\n</app>") else { return [SentPart(kind, s)] }
        return [SentPart(.instructions, String(s[..<end.lowerBound].dropFirst(6))), SentPart(.you, String(s[end.upperBound...]))]
    }

    private static func call(_ name: JSONValue?, _ arguments: JSONValue?, _ files: [Int: String]) -> String {
        let a = arguments?.stringValue.flatMap { JSONValue.parse($0) } ?? arguments
        return [name?.stringValue ?? "", a.map { $0.stringValue ?? compact($0, files) } ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func compact(_ v: JSONValue, _ files: [Int: String]) -> String { tidied(v, files).jsonString }
    private static func pretty(_ v: JSONValue, _ files: [Int: String]) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: tidied(v, files).anyValue, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes]) else {
            return compact(v, files)
        }
        return String(decoding: d, as: UTF8.self)
    }

    /// The same, with files by their size and keys struck out.
    private static func tidied(_ v: JSONValue, _ files: [Int: String]) -> JSONValue {
        switch v {
        case .string(let s): return .string(named(s, files))
        case .array(let a): return .array(a.map { tidied($0, files) })
        case .object(let o): return .object(Dictionary(uniqueKeysWithValues: o.map { k, x in (k, isSecret(k) && x.stringValue != nil ? .string(struck) : tidied(x, files)) }))
        default: return v
        }
    }

    // MARK: pictures and files

    private static func named(_ s: String, _ files: [Int: String]) -> String { file(s, name: nil, mime: nil, files) ?? s }

    /// `[Photo.jpg, 312 KB]` for bytes sent as letters, nil for words.
    private static func file(_ s: String, name: String?, mime: String?, _ files: [Int: String]) -> String? {
        var data = Substring(s), mime = mime
        if s.hasPrefix("data:"), let comma = s.prefix(200).firstIndex(of: ",") {
            mime = mime ?? s[s.index(s.startIndex, offsetBy: 5)..<comma].split(separator: ";").first.map(String.init)
            data = s[s.index(after: comma)...]
        } else if mime == nil, name == nil {
            guard s.utf8.count >= 1024 else { return nil }
        }
        let utf8 = data.utf8
        guard !utf8.isEmpty, utf8.allSatisfy({ ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 43 || $0 == 47 || $0 == 61 || $0 == 45 || $0 == 95 }) else { return nil }
        let padding = utf8.suffix(2).filter { $0 == 61 }.count
        let bytes = utf8.count * 3 / 4 - padding
        let what = name ?? files[bytes] ?? (mime.map(kindName) ?? "File")
        return "[\(what), \(size(bytes))]"
    }

    static func kindName(_ mime: String) -> String {
        if mime.hasPrefix("image/") { return "Picture" }
        if mime.hasPrefix("audio/") { return "Sound" }
        if mime.hasPrefix("video/") { return "Video" }
        return mime.hasSuffix("/pdf") ? "PDF" : "File"
    }

    // MARK: forms

    private static func fields(_ s: String) -> [SentPart] {
        s.split(separator: "&").map { f in
            let p = f.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            func plain(_ t: Substring) -> String { t.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String(t) }
            let name = plain(p[0]), value = p.count > 1 ? plain(p[1]) : ""
            if ["q", "query", "text", "prompt"].contains(name) { return SentPart(.you, value) }
            return SentPart(.settings, "\(name): \(isSecret(name) ? struck : value)")
        }
    }

    private static func boundary(type: String, _ body: Data) -> Data? {
        // the header's words are in small letters by now, so the first line says it
        guard body.starts(with: Data("--".utf8)), let end = body.range(of: Data("\r\n".utf8), in: body.startIndex..<min(body.endIndex, body.startIndex + 200)) else { return nil }
        return body[body.startIndex..<end.lowerBound]
    }

    private static func form(_ body: Data, _ boundary: Data) -> [SentPart] {
        var out: [SentPart] = [], at = body.startIndex
        let gap = Data("\r\n\r\n".utf8), end = Data("\r\n".utf8) + boundary
        while let mark = body.range(of: boundary, in: at..<body.endIndex), let head = body.range(of: gap, in: mark.upperBound..<body.endIndex) {
            let header = String(decoding: body[mark.upperBound..<head.lowerBound], as: UTF8.self)
            let stop = body.range(of: end, in: head.upperBound..<body.endIndex)?.lowerBound ?? body.endIndex
            let value = body[head.upperBound..<stop]
            let name = quoted("name", header) ?? ""
            if let file = quoted("filename", header) { out.append(SentPart(.you, "[\(file), \(size(value.count))]")) }
            else {
                let said = String(data: value, encoding: .utf8) ?? "[\(size(value.count))]"
                out.append(name == "prompt" || name == "text" ? SentPart(.you, said) : SentPart(.settings, "\(name): \(isSecret(name) ? struck : said)"))
            }
            at = stop
            if stop == body.endIndex { break }
        }
        return out
    }

    private static func quoted(_ name: String, _ header: String) -> String? {
        guard let r = header.range(of: "[; ]\(name)=\"[^\"]*\"", options: .regularExpression) else { return nil }
        return header[r].split(separator: "\"", omittingEmptySubsequences: false).dropFirst().first.map(String.init)
    }

    // MARK: keys

    private static let secretNames: Set<String> = [
        "key", "apikey", "xapikey", "accesskey", "secretkey", "accesstoken", "refreshtoken", "idtoken", "token", "authtoken", "sessiontoken", "sessionkey",
        "clientsecret", "secret", "password", "passwd", "passphrase", "authorization", "auth", "bearer", "codeverifier", "privatekey", "subscriptiontoken",
        "signature", "sig", "credential", "credentials", "cookie", "jwt",
    ]
    /// The name of something that signs a request.
    public static func isSecret(_ name: String) -> Bool { secretNames.contains(name.lowercased().filter { $0.isLetter || $0.isNumber }) }

    /// The shapes keys come in, wherever they're written.
    private static let shapes: [NSRegularExpression] = [
        #"\b(?:sk|pk|rk|gsk|tvly|xai|hf|r8|glpat|sess)[-_](?=[A-Za-z_\-]*[0-9])[A-Za-z0-9_\-]{16,}"#,
        #"\bAIza[A-Za-z0-9_\-]{20,}"#,
        #"\b(?:gh[pousr]|github_pat)_[A-Za-z0-9_]{16,}"#,
        #"\bxox[abprs]-[A-Za-z0-9\-]{10,}"#,
        #"\bAKIA[A-Z0-9]{12,}"#,
        #"\beyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{6,}"#,
        #"(?<=[Bb]earer )[A-Za-z0-9_\-\.=+/]{12,}"#,
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|\z)"#,
    ].map { try! NSRegularExpression(pattern: $0) }

    static func clean(_ text: String, _ secrets: [String]) -> String {
        var t = text
        for s in secrets where s.count >= 6 { t = t.replacingOccurrences(of: s, with: struck) }
        for re in shapes { t = re.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: struck) }
        return t
    }
}
