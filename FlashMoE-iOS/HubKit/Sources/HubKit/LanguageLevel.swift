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
    /// Slightly more likely to start from nothing; beyond that, any extent up to the end of the list. To know more than the whole
    /// list is one thing, not many, or a short list would be taken for known after its first few words.
    private static func start(_ most: Int) -> [Double] {
        let top = log(Double(max(20, most)))
        let w = xs.flatMap { x in usual.map { (x < 0 ? 0.5 / 8 : 0.5 / 45 * exp(-(x - 4) * 0.08 - max(0, x - top))) * $0 } }
        let sum = w.reduce(0, +)
        return w.map { $0 / sum }
    }

    private(set) var w: [Double]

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
        guard sum > 0 else { return 1e-300 }
        for k in w.indices { w[k] /= sum }
        return sum
    }

    /// The chance at each place the tally counts in.
    fileprivate static let table: [[Double]] = (0..<LanguageTally.cells).map { c in xs.flatMap { x in edges.map { chance(x, $0, Double(c) * LanguageTally.step) } } }

    /// The same for all words of a tally at once.
    fileprivate init(_ tally: [[LanguageTally.Seen]], _ sizes: Sizes) {
        var logs = sizes.start.map { log($0) }
        for (c, here) in tally.enumerated() {
            let row = Self.table[c]
            for s in here { for i in logs.indices { logs[i] += s.count * log(row[i] * s.known + (1 - row[i]) * s.not) } }
        }
        let top = logs.max()!, all = logs.map { exp($0 - top) }, sum = all.reduce(0, +)
        w = all.map { $0 / sum }
    }
    /// Before anything is known.
    init(_ sizes: Sizes) { w = sizes.start }

    /// The words known for each possibility, when the language has `most` of them.
    struct Sizes: Sendable {
        let all: [Double]
        let most: Int
        fileprivate let order: [Int]
        fileprivate let start: [Double]
        /// Of a list. One that leaves places out ends later than it has words.
        init(_ words: any LanguageLexicon) { self.init(words.ranked, last: words.common(from: words.ranked, count: 1).last?.rank) }
        init(_ most: Int, last: Int? = nil) {
            self.most = most
            let top = log(Double(max(2, most)))
            // the sum over all places, taken in steps of the logarithm
            let steps = stride(from: 0.0, to: top, by: 0.25).map { p -> (at: Double, count: Double) in let d = min(0.25, top - p); return (p + d / 2, exp(p + d) - exp(p)) }
            let sizes = xs.flatMap { x in edges.map { e in steps.reduce(0) { $0 + chance(x, e, $1.at) * $1.count } } }
            start = LanguageGauge.start(max(most, last ?? 0)); all = sizes; order = sizes.indices.sorted { sizes[$0] < sizes[$1] }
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

    /// `bent`: the curve as the words that were seen have it. `learned`: places of words that were learned one by one, on top of what the rest says.
    init(_ g: LanguageGauge, _ sizes: LanguageGauge.Sizes, seen: Int, bent: [Double]? = nil, learned: [Int] = []) {
        let plain = Self.plain(g), curve = bent ?? plain
        self.curve = curve
        let more = learned.reduce(0.0) { $0 + 1 - Self.read(curve, $1) } + Self.sum(curve, sizes.most) - Self.sum(plain, sizes.most)
        func words(_ part: Double) -> Int { max(0, Int((g.size(part, sizes) + more).rounded())) }
        self.words = words(0.5); from = words(0.1); to = words(0.9)
        self.seen = seen
    }

    fileprivate static func plain(_ g: LanguageGauge) -> [Double] { (0..<LanguageTally.cells).map { g.known(Int(exp(Double($0) * step).rounded())) } }

    /// How many words a curve stands for, when the language has `most`.
    private static func sum(_ curve: [Double], _ most: Int) -> Double {
        let top = log(Double(max(2, most)))
        return curve.indices.dropLast().reduce(0.0) { s, i in
            let a = Double(i) * step, b = min(top, a + step)
            return b <= a ? s : s + (exp(b) - exp(a)) * (curve[i] + curve[i + 1]) / 2
        }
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

/// All words that were seen, counted by how common they are, by what their answers say and by what was done with them in texts.
struct LanguageTally {
    enum Text: Int { case none, past, tapped }
    /// So many words, and how likely what was seen of them is when they're known and when they aren't.
    fileprivate typealias Seen = (count: Double, known: Double, not: Double)
    fileprivate static let cells = 47, step = 0.25
    private static let half = 0.5, side = 12
    /// How often somebody taps a word they don't know, before anything is known about that.
    static let usualTaps = 0.55
    private static let habits: [(taps: Double, usual: Double)] = [(0.15, 0.1), (0.35, 0.2), (0.55, 0.3), (0.75, 0.25), (0.92, 0.15)]
    private static let shares = stride(from: 0.01, through: 0.99, by: 0.02).map { $0 }

    /// By text, place and weight.
    private var n = Array(repeating: Array(repeating: Array(repeating: 0.0, count: side * 2 + 1), count: cells), count: 3)
    private var count = 0

    /// `share`: how much it still counts, 0 to 1.
    mutating func add(_ rank: Int, odds: Double, _ text: Text, share: Double = 1) {
        let at = log(Double(max(1, rank))) / Self.step, i = min(Self.cells - 2, Int(at)), part = min(1, at - Double(i))
        let k = Self.side + max(-Self.side, min(Self.side, Int((odds / Self.half).rounded())))
        n[text.rawValue][i][k] += share * (1 - part); n[text.rawValue][i + 1][k] += share * part
        count += 1
    }

    /// How far they are, and how often they tap a word they don't know: somebody who taps them all says a lot by reading past
    /// one, somebody who never does says nothing. Both come out of the same words, the pair that makes them the likeliest.
    func level(_ sizes: LanguageGauge.Sizes, learned: [Int]) -> (level: LanguageLevel, taps: Double) {
        let hasTexts = n[1...].contains { $0.contains { $0.contains { $0 > 0 } } }
        let tried = (hasTexts ? Self.habits : [(Self.usualTaps, 1.0)]).map { h -> (fits: Double, taps: Double, gauge: LanguageGauge, curve: [Double]) in
            let all = seen(h.taps), g = LanguageGauge(all, sizes), (curve, fits) = Self.bent(LanguageLevel.plain(g), all)
            return (fits + log(h.usual), h.taps, g, curve)
        }
        let best = tried.max { $0.fits < $1.fits }!
        let likely = tried.map { exp($0.fits - best.fits) }, taps = zip(tried, likely).reduce(0) { $0 + $1.0.taps * $1.1 } / likely.reduce(0, +)
        return (LanguageLevel(best.gauge, sizes, seen: count, bent: count < 8 ? nil : best.curve, learned: learned), taps)
    }

    /// Everything that was seen, place by place, of somebody who taps that part of the words they don't know.
    private func seen(_ taps: Double) -> [[Seen]] {
        let known = [1, 0.94, 0.06], not = [1, 1 - taps, taps]
        return (0..<Self.cells).map { i in
            (0..<3).flatMap { t in n[t][i].enumerated().compactMap { k, count in count > 0 ? (count, exp(Double(k - Self.side) * Self.half) * known[t], not[t]) : nil } }
        }
    }

    /// Nobody knows words evenly from common to rare: where many of about the same place were seen, those say how many of them
    /// are known, whatever the smooth curve would have. With it, how well that fits what was seen.
    private static func bent(_ plain: [Double], _ all: [[Seen]]) -> (curve: [Double], fits: Double) {
        var curve = plain, fits = 0.0
        for i in all.indices {
            // each word counts in its own place, and half in both beside it
            let near = [(i - 1, 0.5), (i, 1.0), (i + 1, 0.5)].filter { all.indices.contains($0.0) }.flatMap { j, share in all[j].map { ($0.count * share, $0.known, $0.not) } }
            guard !near.isEmpty else { continue }
            let own = min(0.995, max(0.005, plain[i]))
            // the smooth curve counts like six words
            func fit(_ q: Double) -> Double { near.reduce(6 * (own * log(q / own) + (1 - own) * log((1 - q) / (1 - own)))) { $0 + $1.0 * log(q * $1.1 + (1 - q) * $1.2) } }
            let best = shares.map { ($0, fit($0)) }.max { $0.1 < $1.1 }!
            curve[i] = best.0; fits += best.1 / 2
        }
        return (curve, fits)
    }
}
