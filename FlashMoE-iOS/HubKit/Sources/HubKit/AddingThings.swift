/*
 * AddingThings.swift — what was pasted or typed when something is added: whose key it is, where
 * a server stands, which of its tools change something. And in a computer's console, whether
 * it's a command or a question.
 */

import Foundation

public enum AddingThings {

    // MARK: accounts

    /// The service a key belongs to, from how it begins (a ProviderPreset's id).
    public static func service(of key: String) -> String? {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let starts: [(String, String)] = [("sk-ant-", "anthropic"), ("sk-or-", "openrouter"), ("AIza", "gemini"), ("AQ.", "gemini"),
                                          ("gsk_", "groq"), ("xai-", "xai"), ("tgp_", "together"),
                                          ("csk-", "cerebras"), ("fw_", "fireworks"), ("nvapi-", "nvidia"), ("hf_", "huggingface")]
        if let s = starts.first(where: { k.hasPrefix($0.0) }) { return s.1 }
        guard k.hasPrefix("sk-") else { return nil }
        // DeepSeek's are sk- and 32 hex digits; OpenAI's are longer and mixed
        let rest = k.dropFirst(3)
        return rest.count == 32 && rest.allSatisfy { $0.isHexDigit && !$0.isUppercase } ? "deepseek" : "openai"
    }

    /// The same, when a service was picked first: only a key that says itself where it belongs goes against that.
    public static func service(of key: String, picked: String?) -> String? {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let says = ["sk-ant-", "sk-or-", "sk-proj-", "AIza", "gsk_", "xai-", "tgp_", "csk-", "fw_", "nvapi-", "hf_"].contains { k.hasPrefix($0) }
        return says ? service(of: k) : picked ?? service(of: k)
    }

    /// An account's best-known models, one of each kind and the newest of it, to pick from.
    public static func suggested(_ models: [String], most: Int = 8) -> [String] {
        if models.count <= most { return models }
        let not = ["embed", "whisper", "tts", "dall-e", "moderation", "transcribe", "realtime", "audio", "image", "imagen", "veo", "sora", "guard", "rerank", "babbage", "davinci", "search", "instruct-0", "ocr", "speech", "voice", "video", "lyria", "aqa", "robotics", "computer-use", "live"]
        struct One { var id: String; var family: String; var maker: String; var version: [Int]; var isDated: Bool }
        let all: [One] = models.compactMap { id in
            let low = id.lowercased()
            guard !not.contains(where: low.contains) else { return nil }
            let parts = low.split(separator: "/").map(String.init)
            var family: [String] = [], version: [Int] = [], isDated = false
            for w in (parts.last ?? low).split(whereSeparator: { "-_: @".contains($0) }).map(String.init) {
                if ["latest", "preview", "exp", "beta", "free", "it", "chat"].contains(w) { isDated = isDated || w != "chat"; continue }
                let numbers = w.split(separator: ".").map { Int($0) }
                if numbers.allSatisfy({ $0 != nil }) {
                    // 20261101, 1106, 001: a date or a build, not a version
                    if w.count >= 3, !w.contains(".") { isDated = true } else if !isDated { version += numbers.compactMap { $0 } }
                } else if let cut = w.firstIndex(where: \.isNumber), cut != w.startIndex, w[cut...].allSatisfy({ $0.isNumber || $0 == "." }), w[..<cut].allSatisfy(\.isLetter), !["v", "r"].contains(String(w[..<cut])) {
                    family.append(String(w[..<cut])); version = w[cut...].split(separator: ".").compactMap { Int($0) } + version
                } else { family.append(w) }
            }
            return One(id: id, family: family.joined(separator: " "), maker: parts.count > 1 ? parts[0] : "", version: version, isDated: isDated)
        }
        func newer(_ a: One, _ b: One) -> Bool {
            if a.version != b.version { return b.version.lexicographicallyPrecedes(a.version) }
            if a.isDated != b.isDated { return !a.isDated }
            return a.id.count != b.id.count ? a.id.count < b.id.count : a.id < b.id
        }
        var best: [String: One] = [:]
        for m in all {
            let key = m.maker + "/" + m.family
            if let b = best[key], !newer(m, b) { continue }
            best[key] = m
        }
        // the short names are the main ones: "sonnet" before "sonnet thinking turbo"
        let kinds = best.values.sorted { a, b in
            if a.version.first != b.version.first { return (a.version.first ?? 0) > (b.version.first ?? 0) }
            let x = a.family.split(separator: " ").count, y = b.family.split(separator: " ").count
            return x != y ? x < y : newer(a, b)
        }
        let makers = ["anthropic", "openai", "google", "qwen", "deepseek", "x-ai", "moonshotai", "z-ai", "meta-llama", "mistralai", "minimax"]
        guard kinds.contains(where: { !$0.maker.isEmpty }) else { return Array(kinds.prefix(most).map(\.id)) }
        // many makers: one of each
        var out: [String] = []
        for m in makers { if let k = kinds.first(where: { $0.maker == m }) { out.append(k.id) } }
        for k in kinds where out.count < most && !out.contains(k.id) { out.append(k.id) }
        return Array(out.prefix(most))
    }

    /// It's an address, not a key.
    public static func isAddress(_ said: String) -> Bool {
        let t = said.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !t.isEmpty, !t.contains(where: \.isWhitespace) else { return false }
        if t.hasPrefix("http://") || t.hasPrefix("https://") { return host(of: t) != nil }
        guard let h = host(of: "http://" + t) else { return false }
        return h == "localhost" || h.contains(".") && service(of: said) == nil || t.range(of: #"^[a-z0-9-]+:\d{2,5}(/|$)"#, options: .regularExpression) != nil
    }

    /// The whole address: http at home, https everywhere else.
    public static func url(_ said: String) -> URL? {
        var t = said.trimmingCharacters(in: .whitespacesAndNewlines)
        while t.hasSuffix("/") { t.removeLast() }
        guard !t.isEmpty, !t.contains(where: \.isWhitespace) else { return nil }
        if !t.lowercased().hasPrefix("http://"), !t.lowercased().hasPrefix("https://") {
            guard !t.contains("://"), let h = host(of: "http://" + t) else { return nil }
            t = (isAtHome(h) ? "http://" : "https://") + t
        }
        guard let u = URL(string: t), u.host() != nil else { return nil }
        return u
    }

    /// Where a model server could answer: what was typed, and the usual places when no port or path was.
    public static func modelServers(_ said: String) -> [String] {
        guard let u = url(said) else { return [] }
        let t = u.absoluteString
        if u.path().split(separator: "/").last.map({ $0.hasPrefix("v") && $0.dropFirst().first?.isNumber == true }) == true { return [t] }
        if u.port == nil, let h = u.host(), isAtHome(h), u.path().isEmpty || u.path() == "/" {
            return [1234, 11434, 8080, 8000].map { "http://\(bracketed(h)):\($0)/v1" }
        }
        return [t + "/v1", t]
    }

    /// On your own network, or in your Tailscale one.
    public static func isAtHome(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h == "localhost" || !h.contains(".") || h.hasSuffix(".local") || h.hasSuffix(".lan") || h.hasSuffix(".home") || h.hasSuffix(".fritz.box") || h.hasSuffix(".ts.net") { return true }
        let n = h.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) ?? -1 }
        guard n.count == 4, n.allSatisfy({ (0...255).contains($0) }) else { return false }
        return n[0] == 10 || n[0] == 127 || n[0] == 192 && n[1] == 168 || n[0] == 172 && (16...31).contains(n[1]) || n[0] == 100 && (64...127).contains(n[1]) || n[0] == 169 && n[1] == 254
    }

    /// A name from an address: "https://mcp.linear.app/sse" is Linear, "pc.tail1234.ts.net" is Pc.
    public static func name(from address: String) -> String {
        guard let h = url(address)?.host() else { return "" }
        let bare = h.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if bare.contains(":") || bare.split(separator: ".").allSatisfy({ Int($0) != nil }) { return "" }
        var parts = bare.split(separator: ".").map(String.init)
        if isAtHome(bare) { parts = Array(parts.prefix(1)) }
        else {
            while parts.count > 2, ["mcp", "www", "api", "app", "sse"].contains(parts[0].lowercased()) { parts.removeFirst() }
            if parts.count > 1 { parts = [parts[max(0, parts.count - (parts.count > 2 && parts[parts.count - 2].count <= 3 ? 3 : 2))]] }
        }
        return parts.first.map(tidy) ?? ""
    }

    // MARK: computers

    public struct Computer: Equatable, Sendable {
        public var user: String?
        public var host: String
        public var port: Int?
    }

    /// "sam@192.168.1.20:2222", "ssh sam@pc", "pc.tail1234.ts.net"
    public static func computer(_ said: String) -> Computer? {
        var t = said.trimmingCharacters(in: .whitespacesAndNewlines)
        for p in ["ssh://", "ssh "] where t.lowercased().hasPrefix(p) { t = String(t.dropFirst(p.count)).trimmingCharacters(in: .whitespaces) }
        var c = Computer(host: "")
        if let r = t.range(of: #"\s+-p\s*(\d{1,5})$"#, options: .regularExpression) { c.port = Int(t[r].filter(\.isNumber)); t.removeSubrange(r) }
        if let at = t.lastIndex(of: "@") { c.user = String(t[..<at]); t = String(t[t.index(after: at)...]) }
        while t.hasSuffix("/") { t.removeLast() }
        if t.filter({ $0 == ":" }).count == 1, let colon = t.firstIndex(of: ":") {
            guard let p = Int(t[t.index(after: colon)...]), (1...65_535).contains(p) else { return nil }
            c.port = p; t = String(t[..<colon])
        }
        guard t.count > 1, t.allSatisfy({ $0.isLetter || $0.isNumber || ".-_:[]".contains($0) }), c.user?.isEmpty != true else { return nil }
        c.host = t
        return c
    }

    // MARK: tools

    /// A tool that changes something: the server says so, or its name does.
    public static func changes(_ tool: String, readOnly: Bool?, destructive: Bool?) -> Bool {
        if let readOnly { return !readOnly }
        if destructive == true { return true }
        let words = split(tool)
        let looks: Set<String> = ["get", "list", "search", "read", "find", "fetch", "query", "lookup", "view", "show", "describe", "count", "check", "status", "resolve", "browse"]
        let acts: Set<String> = ["create", "update", "delete", "remove", "add", "set", "send", "write", "edit", "post", "put", "patch", "move", "rename", "archive", "merge", "close",
                                 "open", "run", "execute", "call", "turn", "toggle", "start", "stop", "restart", "book", "buy", "pay", "order", "cancel", "upload", "publish", "invite",
                                 "assign", "save", "insert", "replace", "make", "push", "commit", "deploy", "reply", "comment", "submit", "trigger", "control", "clear"]
        if let first = words.first(where: { looks.contains($0) || acts.contains($0) }) { return acts.contains(first) }
        return false
    }

    /// "list_issues" and "listIssues" are "List issues".
    public static func title(of tool: String) -> String {
        let t = split(tool).joined(separator: " ")
        return t.isEmpty ? tool : t.prefix(1).uppercased() + t.dropFirst()
    }

    private static func split(_ name: String) -> [String] {
        var out: [String] = [], word = "", before: Character = " "
        for c in name {
            if !c.isLetter && !c.isNumber { if !word.isEmpty { out.append(word); word = "" } }
            else {
                if c.isUppercase, before.isLowercase, !word.isEmpty { out.append(word); word = "" }
                word.append(c)
            }
            before = c
        }
        if !word.isEmpty { out.append(word) }
        return out.map { $0.lowercased() }
    }

    // MARK: the console

    /// What was typed at a computer is a question, not a command.
    public static func isQuestion(_ said: String) -> Bool {
        let t = said.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = t.split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count > 1, let first = words.first else { return false }
        if t.hasPrefix("./") || t.hasPrefix("/") || t.hasPrefix("~") || t.hasPrefix("$") { return false }
        if t.contains(" | ") || t.contains(" && ") || t.contains(" > ") || words.dropFirst().contains(where: { $0.hasPrefix("-") && $0.count > 1 }) { return false }
        if t.hasSuffix("?") { return true }
        let asks: Set<String> = ["how", "what", "what's", "whats", "which", "why", "is", "are", "does", "do", "can", "could", "show", "tell", "give", "please", "when", "check", "list", "update", "restart", "stop", "start", "delete", "remove", "clean", "free", "install",
                                 "wie", "was", "welche", "welcher", "welches", "warum", "ist", "sind", "kann", "kannst", "zeig", "zeige", "sag", "wann", "wo", "läuft", "bitte", "lösche", "starte", "stoppe"]
        return asks.contains(first.lowercased()) || first.first?.isUppercase == true && words.count > 2 && !first.contains("-") && !first.contains(".")
    }

    public static func commandSystem(_ system: String?) -> String {
        """
        You turn what someone wants to know or do on their computer into one command for its shell. \
        The computer runs \(system ?? "an unknown system"). \
        Reply with the command alone, on one line: no explanation, no code fences, no prompt sign. \
        Pick one that finishes by itself and prints a short result. Never add sudo unless it can't work without it. \
        If it can't be done with a command, reply with NONE.
        """
    }

    /// The command in a reply, or nil when there's none.
    public static func command(in reply: String) -> String? {
        var t = reply
        if let end = t.range(of: "</think>") { t = String(t[end.upperBound...]) }
        var lines = t.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        if let open = lines.firstIndex(where: { $0.hasPrefix("```") }) {
            lines = Array(lines[(open + 1)...].prefix { !$0.hasPrefix("```") })
        }
        guard var c = lines.first(where: { !$0.isEmpty && !$0.hasPrefix("#") }) else { return nil }
        if c.count > 2, c.hasPrefix("`"), c.hasSuffix("`") { c = String(c.dropFirst().dropLast()) }
        for p in ["$ ", "> ", "PS> "] where c.hasPrefix(p) { c = String(c.dropFirst(p.count)) }
        c = c.trimmingCharacters(in: .whitespaces)
        return c.isEmpty || c.uppercased() == "NONE" || c.uppercased() == "NONE." || c.count > 2_000 ? nil : c
    }

    // MARK: small things

    private static func bracketed(_ h: String) -> String { h.contains(":") && !h.hasPrefix("[") ? "[\(h)]" : h }

    private static func host(of url: String) -> String? {
        guard let h = URL(string: url)?.host(), !h.isEmpty, h.allSatisfy({ $0.isLetter || $0.isNumber || ".-_:[]".contains($0) }), !h.hasPrefix("."), !h.hasSuffix(".") else { return nil }
        return h
    }

    private static func tidy(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst().replacingOccurrences(of: "-", with: " ") }
}
