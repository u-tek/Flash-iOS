/*
 * Pricing.swift — what cloud replies cost. Prices come from OpenRouter's public
 * model list (no key needed), keyed by ids like "openai/gpt-4o"; `price(model:host:)`
 * finds the entry for the ids that providers' own APIs use ("claude-sonnet-4-5-20250929",
 * "models/gemini-2.5-flash", "llama-3.3-70b-versatile"). MeteredChatProvider reports
 * each reply's token usage so the app can add it up.
 */

import Foundation

/// USD per token.
public struct ModelPrice: Codable, Hashable, Sendable {
    public var input: Double
    public var output: Double
    /// What it costs to have input read from what the service kept, and to have it kept. Nil: not listed.
    public var cacheRead: Double?
    public var cacheWrite: Double?
    /// Dearer from a certain length of the question on, for all of it.
    public var longer: [Longer]?

    public struct Longer: Codable, Hashable, Sendable {
        /// Tokens in the question.
        public var from: Int
        public var input: Double
        public var output: Double
        public var cacheRead: Double?
        public var cacheWrite: Double?
    }

    public init(input: Double, output: Double, cacheRead: Double? = nil, cacheWrite: Double? = nil, longer: [Longer]? = nil) {
        self.input = input; self.output = output; self.cacheRead = cacheRead; self.cacheWrite = cacheWrite; self.longer = longer
    }

    /// From prices per million tokens, as providers list them.
    public init(inputPerMillion: Double, outputPerMillion: Double) {
        self.init(input: inputPerMillion / 1_000_000, output: outputPerMillion / 1_000_000)
    }

    public var inputPerMillion: Double { input * 1_000_000 }
    public var outputPerMillion: Double { output * 1_000_000 }

    /// What came from the service's cache and what went into it have prices of their own; both are part of the input.
    public func cost(_ u: Usage) -> Double {
        let read = min(max(u.cacheRead ?? 0, 0), u.inputTokens), written = min(max(u.cacheWrite ?? 0, 0), u.inputTokens - read)
        let p = longer?.filter { u.inputTokens > $0.from }.max { $0.from < $1.from }.map { ModelPrice(input: $0.input, output: $0.output, cacheRead: $0.cacheRead, cacheWrite: $0.cacheWrite) } ?? self
        return Double(u.inputTokens - read - written) * p.input + Double(read) * (p.cacheRead ?? p.input) + Double(written) * (p.cacheWrite ?? p.input)
            + Double(u.outputTokens) * p.output
    }

    /// With what the services' documentation says about reused input, where the list doesn't.
    /// Who isn't known here is taken to charge the full price.
    public func filled(for model: String, host: String?) -> ModelPrice {
        guard let f = PriceBook.reused(model, vendor: PriceBook.vendor(forHost: host)) else { return self }
        var p = self
        p.cacheRead = cacheRead ?? input * f.read
        p.cacheWrite = cacheWrite ?? input * f.write
        p.longer = longer?.map { var l = $0; l.cacheRead = l.cacheRead ?? l.input * f.read; l.cacheWrite = l.cacheWrite ?? l.input * f.write; return l }
        return p
    }
}

public struct PriceBook: Codable, Sendable {
    /// OpenRouter id → price.
    public var prices: [String: ModelPrice]
    public var fetched: Date?

    public init(prices: [String: ModelPrice] = [:], fetched: Date? = nil) { self.prices = prices; self.fetched = fetched }

    public static let sourceURL = URL(string: "https://openrouter.ai/api/v1/models")!

    /// Parses OpenRouter's /api/v1/models. Entries without a fixed price (the router's
    /// "auto" models list -1) are left out.
    public static func parseOpenRouter(_ data: Data) -> [String: ModelPrice] {
        guard let list = JSONValue.parse(data)?["data"]?.arrayValue else { return [:] }
        var out: [String: ModelPrice] = [:]
        for m in list {
            guard let id = m["id"]?.stringValue, let p = m["pricing"] else { continue }
            func num(_ k: String, _ p: JSONValue) -> Double? {
                (p[k]?.stringValue.flatMap { Double($0) } ?? p[k]?.doubleValue).flatMap { $0 >= 0 ? $0 : nil }
            }
            guard let i = num("prompt", p), let o = num("completion", p) else { continue }
            // Google's is only what storing costs, and comes on top of reading it
            func write(_ p: JSONValue, _ input: Double) -> Double? { num("input_cache_write", p).map { $0 < input ? input + $0 : $0 } }
            let longer = (p["overrides"]?.arrayValue ?? []).compactMap { o -> ModelPrice.Longer? in
                guard let from = o["min_prompt_tokens"]?.intValue, let i = num("prompt", o), let out = num("completion", o) else { return nil }
                return .init(from: from, input: i, output: out, cacheRead: num("input_cache_read", o), cacheWrite: write(o, i))
            }
            out[id] = ModelPrice(input: i, output: o, cacheRead: num("input_cache_read", p), cacheWrite: write(p, i), longer: longer.isEmpty ? nil : longer)
        }
        return out
    }

    /// Of the full price: what input costs that's read from the cache, and what it costs to put it there.
    static func reused(_ model: String, vendor: String?) -> (read: Double, write: Double)? {
        let parts = model.lowercased().split(separator: "/")
        let who = vendor ?? (parts.count > 1 ? parts[0].replacingOccurrences(of: "~", with: "") : nil), name = String(parts.last ?? "")
        if let c = ClaudeModel(name) { return (c.cacheRead, ClaudeModel.cacheWrite) }
        switch who {
        case "openai":
            guard OpenAIWire.paysToKeep(name) else { return nil }   // before that, how much less depends on the model: it's in the list
            let least = ["6.1-sol", "6.1-terra", "6.2-sol", "6.2-astra", "6.3-astra"].contains { name.contains($0) }
            return (least ? 0.05 : 0.1, 1.25)
        case "google":
            guard let at = name.range(of: "gemini-") else { return nil }
            let v = Double(name[at.upperBound...].prefix { $0.isNumber || $0 == "." }) ?? 0
            return v >= 4 ? (0.05, 1) : v >= 2.5 ? (0.1, 1) : nil
        case "deepseek": return (0.1, 1)
        case "x-ai", "moonshotai": return (0.25, 1)
        default: return nil
        }
    }

    /// OpenRouter's name for the company behind a provider's API host.
    public static func vendor(forHost host: String?) -> String? {
        guard let h = host?.lowercased() else { return nil }
        let map: [(String, String)] = [("openai.com", "openai"), ("anthropic.com", "anthropic"),
                                       ("generativelanguage.googleapis.com", "google"), ("x.ai", "x-ai"),
                                       ("deepseek.com", "deepseek"), ("mistral.ai", "mistralai"),
                                       ("moonshot", "moonshotai"), ("cohere", "cohere")]
        return map.first { h == $0.0 || h.hasSuffix("." + $0.0) || h.contains($0.0) }?.1
    }

    /// The price for `model` as a provider at `host` names it; nil when no entry fits.
    public func price(model: String, host: String?) -> ModelPrice? {
        if let p = prices[model] { return p }                      // OpenRouter ids, as typed
        let vendor = Self.vendor(forHost: host)
        let ids = prices.keys.sorted { a, b in
            // paid entries before ":free" variants, shorter ids first, then by name
            let ca = a.contains(":"), cb = b.contains(":")
            if ca != cb { return !ca }
            return a.count != b.count ? a.count < b.count : a < b
        }
        let target = Self.norm(model)
        let levels: [(String) -> String] = [{ $0 }, Self.undated, { Self.bare(Self.undated($0)) }]
        for pool in [ids.filter { vendor != nil && $0.hasPrefix(vendor! + "/") }, ids] where !pool.isEmpty {
            for level in levels {
                let want = level(target)
                if let hit = pool.first(where: { level(Self.norm($0)) == want }) { return prices[hit] }
            }
        }
        return nil
    }

    /// "anthropic/claude-3.5-sonnet:beta" → "claude-3-5-sonnet"
    static func norm(_ id: String) -> String {
        var s = id.lowercased().trimmingCharacters(in: .whitespaces)
        if let slash = s.lastIndex(of: "/") { s = String(s[s.index(after: slash)...]) }
        if let colon = s.firstIndex(of: ":") { s = String(s[..<colon]) }
        s = s.replacingOccurrences(of: ".", with: "-").replacingOccurrences(of: "_", with: "-")
        if s.hasSuffix("-latest") { s.removeLast("-latest".count) }
        return s
    }

    /// Drops a release date: "-20250929", "-2024-08-06", "-0613", "-2411".
    static func undated(_ s: String) -> String {
        for pattern in ["-\\d{4}-\\d{2}-\\d{2}$", "-\\d{8}$", "-\\d{4}$"] {
            if let r = s.range(of: pattern, options: .regularExpression) { return String(s[..<r.lowerBound]) }
        }
        return s
    }

    /// Drops hosting suffixes that don't change the model: "-instruct", "-versatile", …
    static func bare(_ s: String) -> String {
        var s = s
        var changed = true
        while changed {
            changed = false
            for suffix in ["-instruct", "-versatile", "-instant", "-chat", "-it", "-hf", "-fp8", "-turbo"] where s.hasSuffix(suffix) {
                s.removeLast(suffix.count); changed = true
            }
        }
        return s
    }
}

/// Passes a provider's stream through and reports the reply's token usage once it
/// ends (also when it fails or is stopped). Providers that send no usage get an
/// estimate from the text (about 4 characters a token), flagged `estimated`.
public struct MeteredChatProvider: ChatProvider {
    public let inner: ChatProvider
    public let report: @Sendable (_ model: String, _ usage: Usage, _ estimated: Bool) -> Void

    public init(_ inner: ChatProvider, report: @escaping @Sendable (_ model: String, _ usage: Usage, _ estimated: Bool) -> Void) {
        self.inner = inner; self.report = report
    }

    public func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
        let inner = self.inner, report = self.report
        return AsyncThrowingStream { continuation in
            let task = Task {
                var usage = Usage()
                var sawUsage = false
                var outChars = 0
                func settle() {
                    if sawUsage {
                        report(request.model, usage, false)
                    } else if outChars > 0 {
                        report(request.model, Usage(inputTokens: Self.estimateInput(request), outputTokens: max(1, outChars / 4)), true)
                    }
                }
                do {
                    for try await ev in inner.stream(request) {
                        switch ev {
                        case .usage(let u):
                            sawUsage = true
                            usage.take(u)
                        case .text(let t), .reasoning(let t): outChars += t.count
                        case .toolCall(let c): outChars += c.argumentsJSON.count + c.name.count
                        default: break
                        }
                        continuation.yield(ev)
                    }
                    settle()
                    continuation.finish()
                } catch {
                    settle()
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func estimateInput(_ r: ChatRequest) -> Int {
        var chars = r.system?.count ?? 0
        for m in r.messages {
            for p in m.parts {
                switch p {
                case .text(let t), .reasoning(let t, _): chars += t.count
                case .toolCall(let c): chars += c.argumentsJSON.count
                case .toolResult(let res): chars += res.content.count
                default: chars += 1000      // an image or file: a rough guess
                }
            }
        }
        chars += r.tools.reduce(0) { $0 + $1.name.count + $1.description.count + 200 }
        return chars / 4
    }
}
