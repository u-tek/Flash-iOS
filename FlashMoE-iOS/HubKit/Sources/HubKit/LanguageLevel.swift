/*
 * LanguageLevel.swift — how many words somebody knows, worked out from single words. Nobody is asked for a
 * level: common words are known sooner than rare ones, so each word that's known or not says something about
 * all the others. The same sum serves the short start (LanguageStart) and everything that happens later.
 */

import Foundation

/// What the words seen so far say about all of them: how likely each possible extent of knowledge is.
struct LanguageGauge: Sendable {
    /// Places, as logarithms: at `x` half of the words that common are known. The first few stand for none at all.
    static let xs: [Double] = stride(from: -2.0, through: 11.0, by: 0.25).map { $0 }
    /// How sharp the edge is between known and not. A wide one is somebody who knows odd corners of the language.
    static let edges: [Double] = [0.3, 0.6, 1.0, 1.8]
    private static let usual: [Double] = [0.25, 0.45, 0.2, 0.1]
    /// Slightly more likely to start from nothing; beyond that, any extent.
    private static let start: [Double] = {
        let w = xs.flatMap { x in usual.map { (x < 0 ? 0.5 / 8 : 0.5 / 45 * exp(-(x - 4) * 0.08)) * $0 } }
        let sum = w.reduce(0, +)
        return w.map { $0 / sum }
    }()

    private(set) var w = Self.start

    static func chance(_ x: Double, _ edge: Double, _ place: Double) -> Double { 1 / (1 + exp((place - x) / edge)) }

    /// How likely a word at `rank` is known.
    func known(_ rank: Int) -> Double {
        let place = log(Double(max(1, rank)))
        var s = 0.0, i = 0
        for x in Self.xs { for e in Self.edges { if w[i] > 1e-9 { s += w[i] * Self.chance(x, e, place) }; i += 1 } }
        return s
    }

    /// Takes in one word: how likely what was seen is when it's known, and when it isn't. Gives back how likely it was altogether.
    @discardableResult
    mutating func take(_ rank: Int, ifKnown a: Double, ifNot b: Double) -> Double {
        let place = log(Double(max(1, rank)))
        var sum = 0.0, i = 0
        for x in Self.xs { for e in Self.edges { let p = Self.chance(x, e, place); w[i] *= p * a + (1 - p) * b; sum += w[i]; i += 1 } }
        guard sum > 0 else { w = Self.start; return 1e-300 }
        for k in w.indices { w[k] /= sum }
        return sum
    }

    /// The words known for each possibility, when the language has `most` of them.
    struct Sizes: Sendable {
        let all: [Double]
        fileprivate let order: [Int]
        init(_ most: Int) {
            let top = log(Double(max(2, most)))
            // the sum over all places, taken in steps of the logarithm
            let steps = stride(from: 0.0, to: top, by: 0.25).map { p -> (at: Double, count: Double) in let d = min(0.25, top - p); return (p + d / 2, exp(p + d) - exp(p)) }
            let sizes = xs.flatMap { x in edges.map { e in steps.reduce(0) { $0 + chance(x, e, $1.at) * $1.count } } }
            all = sizes; order = sizes.indices.sorted { sizes[$0] < sizes[$1] }
        }
    }

    /// The size that stands at `part` of what's likely: 0.5 is the middle.
    func size(_ part: Double, _ sizes: Sizes) -> Double {
        var sum = 0.0
        for k in sizes.order { sum += w[k]; if sum >= part { return sizes.all[k] } }
        return sizes.all.max() ?? 0
    }

    /// Several of them as one, each as likely as its weight.
    mutating func mix(_ all: [LanguageGauge], _ weights: [Double]) {
        let sum = max(1e-300, weights.reduce(0, +))
        w = w.indices.map { k in zip(all, weights).reduce(0) { $0 + $1.0.w[k] * $1.1 } / sum }
    }
}

/// How far somebody is, in words. A page may say "about 340 words"; it never needs a grade.
public struct LanguageLevel: Hashable, Sendable {
    /// How many words are known, by the best guess, and what it lies between, four times in five.
    public let words: Int
    public let from: Int
    public let to: Int
    /// How many words it stands on.
    public let seen: Int
    /// How likely a word is known by how common it is, at even steps of the logarithm.
    private let curve: [Double]
    private static let step = 0.25

    /// `learned`: places of words that were learned one by one, on top of what the gauge says.
    init(_ g: LanguageGauge, _ sizes: LanguageGauge.Sizes, seen: Int, learned: [Int] = []) {
        let curve = stride(from: 0.0, through: 11.5, by: Self.step).map { g.known(Int(exp($0).rounded())) }
        self.curve = curve
        let more = learned.reduce(0.0) { $0 + 1 - Self.read(curve, $1) }
        func words(_ part: Double) -> Int { Int((g.size(part, sizes) + more).rounded()) }
        self.words = words(0.5); from = words(0.1); to = words(0.9)
        self.seen = seen
    }

    private static func read(_ curve: [Double], _ rank: Int) -> Double {
        let at = log(Double(max(1, rank))) / step, i = min(curve.count - 2, Int(at)), part = min(1, at - Double(i))
        return curve[i] * (1 - part) + curve[i + 1] * part
    }

    /// How likely a word that common is known, before anything is known about it.
    public func known(_ rank: Int) -> Double { Self.read(curve, rank) }

    /// Nothing at all, or as good as nothing.
    public var isNew: Bool { words < 12 }

    /// For a model: "about 340 of the most common words".
    public var line: String { isNew ? "no words yet" : "about \(words < 100 ? words : (words / 10) * 10) of the most common words" }
}
