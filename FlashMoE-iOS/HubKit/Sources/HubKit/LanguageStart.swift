/*
 * LanguageStart.swift — the short start: one word after the other, known or not, from common to rare. Each is
 * picked because its answer says the most about how far somebody is. Now and then one is made up; whoever
 * knows it is guessing, and their yes counts for less from then on. It stops as soon as it's sure enough,
 * and somebody who knows nothing is through after a few taps.
 */

import Foundation

public struct LanguageStart: Sendable {
    public struct Ask: Hashable, Sendable {
        public let word: LanguageWord
        /// It doesn't exist. The page shows it like any other.
        public let isMadeUp: Bool
    }

    /// The word to show now; nil: it's over.
    public private(set) var ask: Ask?
    public private(set) var answers: [(ask: Ask, isKnown: Bool)] = []

    /// How often somebody says yes to a word they don't know: each of these may be it, some likelier than others.
    private static let guesses: [Double] = [0.02, 0.1, 0.25, 0.45, 0.65, 0.85, 0.98]
    private static let slip = 0.04
    private var gauges: [LanguageGauge]
    private var weights: [Double] = [0.45, 0.2, 0.12, 0.08, 0.06, 0.05, 0.04]

    private let words: any LanguageLexicon
    private let sizes: LanguageGauge.Sizes
    /// The logarithm of each size: what the questions are to narrow down.
    private let scale: [Double]
    private let most: Int
    private var madeUp: [String]
    private var yesSince = 0, nextFalse = 2
    private var seed: UInt64

    /// `most`: taps at the very most. `seed`: another one shows other words.
    public init(_ words: any LanguageLexicon, madeUp: [String] = [], most: Int = 16, seed: UInt64 = 1) {
        self.words = words; self.most = most
        self.seed = seed &* 0x9E37_79B9_7F4A_7C15 | 1
        sizes = LanguageGauge.Sizes(words)
        gauges = Array(repeating: LanguageGauge(sizes), count: Self.guesses.count)
        scale = sizes.all.map { log($0 + 10) }
        self.madeUp = madeUp
        let own = Self.mixed(words, seed: seed, count: max(0, 8 - madeUp.count))
        self.madeUp = Self.shuffled(madeUp, seed) + own
        ask = words.ranked >= 20 ? next() : nil
    }

    public mutating func answer(_ isKnown: Bool) {
        guard let a = ask else { return }
        answers.append((a, isKnown))
        for i in gauges.indices {
            let g = Self.guesses[i]
            if a.isMadeUp { weights[i] *= isKnown ? g : 1 - g }
            else { weights[i] *= gauges[i].take(a.word.rank ?? 1, ifKnown: isKnown ? 1 - Self.slip : Self.slip, ifNot: isKnown ? g : 1 - g) }
        }
        let sum = weights.reduce(0, +)
        weights = weights.map { $0 / sum }
        if a.isMadeUp { yesSince = 0; nextFalse = isKnown ? 1 : 4 } else if isKnown { yesSince += 1 }
        ask = isDone ? nil : next()
    }

    /// Ends it here; what was answered still counts.
    public mutating func skip() { ask = nil }

    /// How many words the answers speak for so far.
    public var level: LanguageLevel { LanguageLevel(mixedGauge, sizes, seen: answers.filter { !$0.ask.isMadeUp }.count) }

    // MARK: how it decides

    private var mixedGauge: LanguageGauge {
        var g = gauges[0]
        g.mix(gauges, weights)
        return g
    }

    private var isDone: Bool {
        if answers.count >= most { return true }
        guard answers.count >= 2 else { return false }
        let g = mixedGauge
        // nothing, or a handful: there's nothing to find out
        if g.size(0.93, sizes) < 12 { return true }
        // somebody who said yes to a lot and was never tested isn't done
        if yesSince >= nextFalse, !madeUp.isEmpty { return false }
        // sure to within a third or so either way
        return log((g.size(0.9, sizes) + 10) / (g.size(0.1, sizes) + 10)) < 0.6
    }

    private mutating func next() -> Ask? {
        // the first one is a word anybody who has begun knows
        var place = 4, best = Double.infinity
        if !answers.isEmpty {
            var x = 0.7
            while x < log(Double(words.ranked)) { let v = doubt(after: Int(exp(x))); if v < best - 1e-9 { best = v; place = Int(exp(x)) }; x += 0.35 }
        }
        // after a few yeses, and later whenever it says more than any real word would, one that doesn't exist
        if let w = madeUp.first, answers.filter({ $0.isKnown && !$0.ask.isMadeUp }).count >= 2, answers.filter(\.ask.isMadeUp).count < 6,
           yesSince >= nextFalse || doubt(after: nil) < best {
            madeUp.removeFirst()
            return Ask(word: LanguageWord(w, source: .learner), isMadeUp: true)
        }
        // one of the words around there, not one that was shown
        let around = max(2, place / 6), shown = Set(answers.map(\.ask.word.text))
        let near = words.common(from: max(1, place - around / 2), count: around + 6).filter { !shown.contains($0.text) }
        guard !near.isEmpty else { return nil }
        seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
        return Ask(word: near[Int(seed % UInt64(near.count))], isMadeUp: false)
    }

    /// How open it would still be, on average, once a word at `rank` was answered; nil: a made-up one.
    private func doubt(after rank: Int?) -> Double {
        let place = rank.map { log(Double($0)) }
        // of a yes and of a no: how likely, and the sums a spread is made of
        var yes = (0.0, 0.0, 0.0), no = (0.0, 0.0, 0.0), k = 0
        for x in LanguageGauge.xs {
            for e in LanguageGauge.edges {
                let p = place.map { LanguageGauge.chance(x, e, $0) } ?? 0, at = scale[k]
                var a = 0.0, b = 0.0
                for i in gauges.indices {
                    let w = weights[i] * gauges[i].w[k], q = p * (1 - Self.slip) + (1 - p) * Self.guesses[i]
                    a += w * q; b += w * (1 - q)
                }
                yes.0 += a; yes.1 += a * at; yes.2 += a * at * at
                no.0 += b; no.1 += b * at; no.2 += b * at * at
                k += 1
            }
        }
        func left(_ s: (Double, Double, Double)) -> Double { s.0 > 1e-12 ? max(0, s.2 - s.1 * s.1 / s.0) : 0 }
        return left(yes) + left(no)
    }

    // MARK: words that don't exist

    /// Parts of two real words put together, when the pack brings too few.
    static func mixed(_ words: any LanguageLexicon, seed: UInt64, count: Int) -> [String] {
        guard count > 0 else { return [] }
        let base = words.common(from: words.ranked > 200 ? 40 : 1, count: 1500).map(\.text).filter { $0.count >= ($0.unicodeScalars.contains { $0.value >= 0x2E80 } ? 2 : 5) && !$0.contains(" ") }
        guard base.count > 20 else { return [] }
        var out: [String] = [], s = seed &* 0xD129_0A3B_57C1_7E43 | 1
        for _ in 0..<400 where out.count < count {
            s ^= s << 13; s ^= s >> 7; s ^= s << 17
            let a = base[Int(s % UInt64(base.count))], b = base[Int((s >> 20) % UInt64(base.count))]
            let w = String(a.prefix((a.count + 1) / 2) + b.suffix(b.count - b.count / 2))
            if a != b, !words.has(w), !out.contains(w) { out.append(w) }
        }
        return out
    }

    private static func shuffled(_ a: [String], _ seed: UInt64) -> [String] {
        var s = seed &* 0x2545_F491_4F6C_DD1D | 1, out = a
        for i in out.indices.reversed() where i > 0 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; out.swapAt(i, Int(s % UInt64(i + 1))) }
        return out
    }
}
