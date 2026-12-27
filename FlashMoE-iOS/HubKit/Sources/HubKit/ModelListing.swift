/*
 * ModelListing.swift — the Models page's list: the three orders, what a model is good for,
 * and what the search looks through. The page's rows are Hub/Views/ModelsPage.swift.
 */

import Foundation

/// What a model is good for: the chips over the list.
public enum ModelUse: String, CaseIterable, Identifiable, Sendable {
    case all = "All", quick = "Quick", chats = "Chats", photos = "Photos", code = "Code", maths = "Maths", tools = "Tools", hard = "Hard questions"
    public var id: String { rawValue }
}

/// The orders; the button goes from one to the next.
public enum ModelOrder: String, CaseIterable, Sendable {
    case fastest = "Fastest", smartest = "Smartest", smallest = "Smallest"
    public var next: ModelOrder {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}

/// A model in the list: what it's sorted, filtered and found by.
public struct ModelListing: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    /// "Qwen", "unsloth"; nil for what isn't from Hugging Face
    public var owner: String?
    /// in the app's own words: "Photos", "Everyday chats"
    public var goodFor: [String]
    /// "GGUF", "MLX", "Flash-MoE", "Apple"
    public var format: String
    public var vision: Bool
    /// of the download
    public var bytes: Double?
    /// tokens a second here
    public var speed: Double?
    /// nil: not known
    public var runs: Bool?
    /// see `ModelWit`
    public var wit: Double
    public var uses: Set<ModelUse>

    public init(id: String, name: String, owner: String? = nil, goodFor: [String] = [], format: String, vision: Bool = false,
                bytes: Double? = nil, speed: Double? = nil, runs: Bool? = nil, wit: Double = 0) {
        self.id = id; self.name = name; self.owner = owner; self.goodFor = goodFor; self.format = format; self.vision = vision
        self.bytes = bytes; self.speed = speed; self.runs = runs; self.wit = wit
        uses = Self.uses(name: name, goodFor: goodFor, vision: vision, speed: speed, wit: wit)
    }

    private static func uses(name: String, goodFor: [String], vision: Bool, speed: Double?, wit: Double) -> Set<ModelUse> {
        let said = goodFor.joined(separator: " ").lowercased(), n = name.lowercased()
        func any(_ s: String, _ words: [String]) -> Bool { words.contains { s.contains($0) } }
        var u: Set<ModelUse> = [.all]
        if (speed ?? 0) >= 20 { u.insert(.quick) }
        let codes = any(said, ["code"]) || any(n, ["code", "coder", "devstral", "mellum"])
        if codes { u.insert(.code) }
        if any(said, ["chats", "instructions", "questions"]) || (goodFor.isEmpty && !codes) { u.insert(.chats) }
        if vision || any(said, ["photo", "chart"]) { u.insert(.photos) }
        if any(said, ["maths", "science"]) || any(n, ["math"]) { u.insert(.maths) }
        if any(said, ["tools"]) || any(n, ["tool", "function"]) { u.insert(.tools) }
        if wit >= ModelWit.hard { u.insert(.hard) }
        return u
    }

    /// What can't run here comes last in every order, then what isn't known.
    public static func sorted(_ all: [ModelListing], by order: ModelOrder) -> [ModelListing] {
        func rank(_ m: ModelListing) -> Int { m.runs == false ? 1 : 0 }
        return all.enumerated().sorted { a, b in
            let x = a.element, y = b.element
            if rank(x) != rank(y) { return rank(x) < rank(y) }
            switch order {
            case .fastest: if (x.speed ?? -1) != (y.speed ?? -1) { return (x.speed ?? -1) > (y.speed ?? -1) }
            case .smartest: if x.wit != y.wit { return x.wit > y.wit }
            case .smallest: if (x.bytes ?? .infinity) != (y.bytes ?? .infinity) { return (x.bytes ?? .infinity) < (y.bytes ?? .infinity) }
            }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// Every word typed is somewhere in its name, owner, format or what it's good for.
    public func matches(_ query: String) -> Bool {
        let here = ([name, owner ?? "", format] + goodFor + uses.filter { $0 != .all }.map(\.rawValue)).joined(separator: " ").lowercased()
        return query.lowercased().split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" }).allSatisfy { here.contains($0) }
    }
}

/// How clever a model is likely to be, on a scale where one more is a model twice the size.
/// It starts from the size, takes off what a small file loses, and moves by how the model did
/// against others in the same published tests.
public enum ModelWit {
    /// From here on it's for hard questions: about a 13B model.
    public static let hard = 3.7

    public static func of(repo: String? = nil, name: String, spec: ModelSpec? = nil, year: Int? = nil) -> Double {
        let named = ModelFit.params(fromName: name)
        guard let size = size(total: spec?.totalParams ?? named.total, active: spec?.activeParams ?? named.active) else { return 0 }
        var wit = size
        switch spec.flatMap(ModelFit.quality) {
        case .someLoss: wit -= 0.3
        case .bigLoss: wit -= 0.8
        case .heavyLoss: wit -= 1.5
        default: break
        }
        // the same size has got better every year
        if let year { wit += 0.4 * Double(max(-4, min(0, year - 2026))) }
        return wit + (repo.map { edge($0, size) } ?? 0)
    }

    /// The size that counts, in billions, as a power of two. Of a mixture of experts most of it does.
    static func size(total: Double?, active: Double?) -> Double? {
        guard let total, total > 0 else { return nil }
        let t = total / 1e9, a = min(t, (active ?? total) / 1e9)
        return log2(max(0.1, pow(t, 0.7) * pow(a, 0.3)))
    }

    /// How much better it did in tests than its size says, against the others in the same table.
    static func edge(_ repo: String, _ mine: Double) -> Double {
        var sum = 0.0, n = 0.0
        for t in ModelScores.of(repo) {
            guard let me = t.line(repo) else { continue }
            for other in t.lines where other.repo != repo {
                let p = ModelFit.params(fromName: other.name)
                guard let theirs = size(total: p.total, active: p.active) else { continue }
                for i in t.tests.indices {
                    guard let x = me.scores[i], let y = other.scores[i] else { continue }
                    sum += tanh((x - y) / 12) - tanh(mine - theirs)
                    n += 1
                }
            }
        }
        return n == 0 ? 0 : 0.6 * sum / n
    }
}
