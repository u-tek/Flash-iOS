/*
 * ClaudeModels.swift — how a Claude model wants to be asked, going by its name. Up to 4.6 thinking
 * has a budget in tokens; from Opus 4.7, Sonnet 5, Haiku 5.5 and Fable 5 on the model decides itself
 * how much, a budget and a temperature are refused, and the thoughts have to be asked for in a form
 * that can be read. A name that isn't known yet is asked like the newest: new models have only
 * ever taken away ways of asking.
 */

import Foundation

public struct ClaudeModel: Equatable, Sendable {
    public enum Thinking: Sendable {
        /// Before 3.7.
        case never
        /// `thinking: enabled` with a budget, up to 4.6.
        case budget
        /// `thinking: adaptive`, with an effort beside it.
        case adaptive
    }
    /// How thinking is switched off.
    public enum Off: Sendable {
        /// It only thinks when it's asked to.
        case unasked
        case disabled
        /// Sonnet 5.5: no thinking before the answer, only short notes between tools.
        case betweenTools
        /// It always thinks: the least it does is a low effort.
        case never
    }

    public let thinking: Thinking
    public let off: Off
    public var takesTemperature: Bool { thinking != .adaptive }
    /// The longest reply it can give, thinking included, in tokens.
    public let most: Int
    /// What a token from the cache costs, of the full price.
    public let cacheRead: Double
    /// What a token costs that's kept for five minutes, of the full price.
    public static let cacheWrite = 1.25

    /// Nil: not a Claude model. Takes the names of Anthropic, OpenRouter and others:
    /// "claude-opus-4-7", "claude-3-5-sonnet-20241022", "~anthropic/claude-haiku-latest", "anthropic/claude-4.7-opus:batch".
    public init?(_ name: String) {
        guard let at = name.range(of: "claude", options: [.caseInsensitive, .backwards]) else { return nil }
        let rest = name[at.upperBound...].lowercased().prefix { $0 != ":" && $0 != "@" }
        let words = rest.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        // a date isn't a version. 4.6 is 406
        let numbers = words.enumerated().filter { $1.allSatisfy(\.isNumber) && $1.count <= 2 }.compactMap { i, w in Int(w).map { (at: i, n: $0) } }
        let version = numbers.first.map { first in first.n * 100 + (numbers.dropFirst().first.flatMap { $0.at == first.at + 1 ? $0.n : nil } ?? 0) }
        let family = ["opus", "sonnet", "haiku", "fable", "mythos", "instant"].first(where: words.contains)
        self.init(family: family, version: version ?? (family == "instant" ? 100 : 9900))
    }

    private init(family: String?, version v: Int) {
        if v < 407 {
            thinking = v < 307 ? .never : .budget
            off = .unasked
            most = v < 305 ? 4096 : v < 307 ? 8192 : v == 406 ? 128_000 : family == "opus" && v < 405 ? 32_000 : 64_000
            cacheRead = 0.1
            return
        }
        thinking = .adaptive
        most = 128_000
        switch family {
        case "opus": off = v < 500 ? .unasked : v < 505 ? .disabled : .never
        case "sonnet": off = v < 505 ? .disabled : v == 505 ? .betweenTools : .never
        case "haiku": off = v < 506 ? .disabled : .never
        default: off = .never
        }
        switch family {
        case "opus", "sonnet": cacheRead = v < 505 ? 0.1 : 0.05
        case "fable", "mythos": cacheRead = v < 501 ? 0.1 : 0.025
        default: cacheRead = 0.1
        }
    }

    // MARK: asking

    /// A budget for the models that want one.
    static func budget(_ r: ReasoningEffort?) -> Int? {
        switch r {
        case .low: return 2048
        case .medium: return 8192
        case .high: return 24576
        case .off, nil: return nil
        }
    }

    /// It'll think about this, whether it was asked to or not.
    func thinks(_ r: ReasoningEffort?) -> Bool {
        switch thinking {
        case .never: return false
        case .budget: return Self.budget(r) != nil
        case .adaptive: return r == .off ? off == .never : r != nil || off != .unasked
        }
    }

    /// Room for a reply of `wanted` tokens. Thinking counts too, so there's more for a model that does:
    /// a limit made for a title would be used up before the first word of it.
    func room(_ wanted: Int?, _ r: ReasoningEffort?) -> Int {
        switch thinking {
        case .never: return min(wanted ?? 8192, most)
        case .budget:
            let n = wanted ?? 8192
            return min(Self.budget(r).map { n <= $0 ? $0 + 8192 : n } ?? n, most)
        case .adaptive:
            guard thinks(r) else { return min(wanted ?? 32_000, most) }
            let more = r == .off || r == .low ? 4096 : r == .medium ? 16_384 : 32_768
            return min(wanted.map { $0 + more } ?? 64_000, most)
        }
    }

    /// `thinking` and `output_config` of a request to Anthropic, or nil to leave them out.
    func asking(_ r: ReasoningEffort?) -> (thinking: JSONValue?, output: JSONValue?) {
        switch thinking {
        case .never: return (nil, nil)
        case .budget: return (Self.budget(r).map { ["type": "enabled", "budget_tokens": .number(Double($0))] }, nil)
        case .adaptive:
            guard r == .off else {
                guard thinks(r) else { return (nil, nil) }
                // without this the thoughts come back empty
                return (["type": "adaptive", "display": "summarized"], r.map { ["effort": .string($0.rawValue)] })
            }
            switch off {
            case .unasked: return (nil, nil)
            case .disabled: return (["type": "disabled"], nil)
            case .betweenTools: return (["type": "between_tools"], nil)
            case .never: return (["type": "adaptive"], ["effort": "low"])   // its thoughts weren't wanted: they stay empty
            }
        }
    }

    /// The same for OpenRouter's `reasoning`, for the models that don't take a budget. Nil: leave it out.
    func routed(_ r: ReasoningEffort?) -> JSONValue? {
        guard thinking == .adaptive else { return nil }
        guard r == .off else { return r.map { ["effort": .string($0.rawValue)] } ?? (thinks(nil) ? ["enabled": true] : nil) }
        switch off {
        case .unasked, .disabled: return ["enabled": false]
        case .betweenTools, .never: return ["effort": "low", "exclude": true]   // it refuses to be told not to
        }
    }
}
