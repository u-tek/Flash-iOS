/*
 * AutoModel.swift — which model answers when the app may pick: the smallest one that will do,
 * and why. A chat that has stayed on the phone or the user's computer stays there.
 */

import Foundation

public enum AutoModel {
    public struct Candidate: Equatable, Sendable {
        public var id: String
        public var place: SendPlan.Place
        /// how clever it is (ModelWit)
        public var wit: Double
        /// words it writes a second, nil when it isn't known
        public var speed: Double?
        /// tokens it can hold, nil when that's plenty
        public var context: Int?
        public var sees: Bool
        public var tools: Bool
        /// it's in memory already, so it starts right away
        public var isReady: Bool
        /// US dollars for a reply like this
        public var price: Double?

        public init(id: String, place: SendPlan.Place, wit: Double, speed: Double? = nil, context: Int? = nil, sees: Bool = false,
                    tools: Bool = true, isReady: Bool = false, price: Double? = nil) {
            self.id = id; self.place = place; self.wit = wit; self.speed = speed; self.context = context
            self.sees = sees; self.tools = tools; self.isReady = isReady; self.price = price
        }
    }

    public enum Kind: String, Sendable, Equatable { case small, usual, hard }

    public struct Need: Equatable, Sendable {
        public var kind: Kind
        /// what makes it that ("some code", "a short question")
        public var because: String
        public var sees: Bool
        public var tools: Bool
        /// tokens the chat has so far
        public var tokens: Int

        public init(kind: Kind, because: String, sees: Bool = false, tools: Bool = false, tokens: Int = 0) {
            self.kind = kind; self.because = because; self.sees = sees; self.tools = tools; self.tokens = tokens
        }

        /// How clever a model has to be.
        var wit: Double { switch kind { case .small: 0.8; case .usual: 2.6; case .hard: ModelWit.hard + 1.2 } }
    }

    public struct Pick: Equatable, Sendable {
        public var id: String
        public var why: String
    }

    // MARK: what's asked

    private static func has(_ t: String, _ pattern: String) -> Bool { t.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }

    /// Reads the question by its words: nothing is sent anywhere, and no model has to load for it.
    public static func need(_ text: String, pictures: Int = 0, files: Int = 0, tokens: Int = 0, tools: Bool = false) -> Need {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines), n = t.split(whereSeparator: \.isWhitespace).count
        func need(_ k: Kind, _ why: String) -> Need { Need(kind: k, because: why, sees: pictures > 0, tools: tools, tokens: tokens + t.count / 3) }
        if t.contains("```") || has(t, #"\b(code|function|bug|debug|compile|regex|refactor|script|swift|python|javascript|sql|stack trace|exception)\b"#) { return need(.hard, "it’s about code") }
        if has(t, #"\b(prove|proof|integral|derivative|equation|theorem|probability|solve for)\b|\d\s*[\^√∫=]\s*\d"#) { return need(.hard, "it’s maths") }
        if has(t, #"\b(think (hard|carefully)|in depth|step by step|pros and cons|trade-?offs?|strategy|analy[sz]e|essay|business plan|contract|review (this|my))\b"#) { return need(.hard, "it needs thinking through") }
        if files > 0 { return need(.usual, "there’s a file to read") }
        if pictures > 0 { return need(.usual, "there’s a picture to look at") }
        if n > 180 { return need(.hard, "it’s a long one") }
        if n <= 12, !has(t, #"\b(why|how|explain|compare|difference|plan|write|should i)\b"#) { return need(.small, "it’s a short question") }
        if n <= 40, has(t, #"\b(translate|spell|synonym|rephrase|reword|fix (the )?(grammar|spelling)|convert|define)\b"#) { return need(.small, "it’s a quick job") }
        return need(.usual, "it’s an everyday question")
    }

    // MARK: who gets it

    /// `last`: where the chat was answered so far (nil: it's new). `mayCloud`: the user lets it use cloud models.
    public static func pick(_ need: Need, from all: [Candidate], last: SendPlan.Place?, mayCloud: Bool) -> Pick? {
        func isCloud(_ c: Candidate) -> Bool { if case .cloud = c.place { return true }; return false }
        let allowed = all.filter { c in
            guard isCloud(c) else { return true }
            return mayCloud && (last.map { Comparing.mayGo(from: $0, to: c.place) } ?? true)
        }
        guard !allowed.isEmpty else { return nil }
        var could = allowed
        // what it can't do without, unless nobody has it
        func only(_ f: (Candidate) -> Bool) { let k = could.filter(f); if !k.isEmpty { could = k } }
        if need.sees { only(\.sees) }
        only { c in c.context.map { need.tokens + 700 < $0 } ?? true }
        if need.tools { only(\.tools) }

        var able = could.filter { $0.wit >= need.wit }
        // the cloud is for what's hard: anything else stays, when somebody here can do it
        if need.kind != .hard, able.contains(where: { !isCloud($0) }) { able.removeAll(where: isCloud) }
        guard !able.isEmpty else {
            // nobody is clever enough: the best there is
            let c = could.max { ($0.wit, $0.isReady ? 1 : 0) < ($1.wit, $1.isReady ? 1 : 0) }!
            let kept = !isCloud(c) && all.contains { isCloud($0) && $0.wit > c.wit }
            return Pick(id: c.id, why: capital(need.because) + ", and this is the best one here" + (kept && last != nil ? ". The chat stays off the cloud" : ""))
        }
        // what waiting for it costs: a cloud model counts for more than its price, for leaving
        func cost(_ c: Candidate) -> Double {
            let words = need.kind == .small ? 80.0 : need.kind == .usual ? 300 : 700
            var s = words / max(1, c.speed ?? (isCloud(c) ? 60 : 12))
            if !c.isReady, !isCloud(c) { s += c.place == .phone ? 6 + max(0, c.wit) * 1.5 : 3 }
            if isCloud(c) { s += 25 + (c.price ?? 0.01) * 400 }
            return s - min(2, c.wit - need.wit) * (need.kind == .hard ? 12 : 1.5)
        }
        let c = able.min { cost($0) < cost($1) }!
        let how = need.kind == .hard ? "a strong model" : c.isReady ? "this one is ready" : need.kind == .small ? "a small model will do" : "this one will do"
        return Pick(id: c.id, why: "\(capital(need.because)): \(how)")
    }

    /// A cloud model's size isn't told: its name says whether it's the quick one of its family.
    public static func cloudWit(_ name: String) -> Double {
        let known = ModelWit.of(name: name)
        if known > 0 { return known }
        return name.range(of: #"(?i)(^|[-_. ])(mini|nano|lite|flash|haiku|small|fast|instant|air|turbo)([-_. ]|$)"#, options: .regularExpression) != nil ? 6 : 8
    }

    private static func capital(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
}
