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
    public init(input: Double, output: Double) { self.input = input; self.output = output }

    /// From prices per million tokens, as providers list them.
    public init(inputPerMillion: Double, outputPerMillion: Double) {
        self.init(input: inputPerMillion / 1_000_000, output: outputPerMillion / 1_000_000)
    }

    public var inputPerMillion: Double { input * 1_000_000 }
    public var outputPerMillion: Double { output * 1_000_000 }

    public func cost(_ u: Usage) -> Double { Double(u.inputTokens) * input + Double(u.outputTokens) * output }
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
            func num(_ k: String) -> Double? {
                if let s = p[k]?.stringValue { return Double(s) }
                return p[k]?.doubleValue
            }
            guard let i = num("prompt"), let o = num("completion"), i >= 0, o >= 0 else { continue }
            out[id] = ModelPrice(input: i, output: o)
        }
        return out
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
                            if u.inputTokens > 0 { usage.inputTokens = u.inputTokens }
                            if u.outputTokens > 0 { usage.outputTokens = u.outputTokens }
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
