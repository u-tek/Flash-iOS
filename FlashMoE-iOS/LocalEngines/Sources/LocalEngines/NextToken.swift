/*
 * NextToken.swift — picks the next token from a model's scores, and says how sure the model was.
 *
 * Gives what llama.cpp's own steps give (repetition penalty, top-k, top-p, min-p, temperature,
 * a draw), without sorting the whole vocabulary for every token: one pass finds the best score
 * and the sum, and only the tokens that can still be chosen are looked at.
 */

import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

struct NextToken {
    struct Settings: Equatable {
        var temperature: Float = 0.7
        var topP: Float = 0.95
        /// 0: no limit.
        var topK = 0
        var minP: Float = 0
        /// 1: none. Counts the last `penaltyLast` tokens written.
        var penalty: Float = 1
        var penaltyLast = 64
    }
    typealias Scored = (id: Int, score: Float)

    let settings: Settings
    private var written: [Int] = []
    private var scratch: [Float] = []

    // the row looked at last
    private var row = UnsafeBufferPointer<Float>(start: nil, count: 0)
    private var best: Float = 0
    private var total: Double = 0
    /// Its tokens scoring at least `cut`.
    private var top: [Scored] = []
    private var cut: Float = .infinity

    init(_ settings: Settings) { self.settings = settings }

    /// Picks from one row of scores, which has to stay in place for `odds`.
    mutating func pick(_ scores: UnsafeBufferPointer<Float>) -> Int {
        look(scores)
        let list = choices()
        guard list.count > 1 else { return list.first?.id ?? 0 }
        var u = Double.random(in: 0..<1)
        for c in list {
            u -= c.odds
            if u < 0 { return c.id }
        }
        return list[0].id
    }

    /// Remembers a token that was written, for the repetition penalty.
    mutating func wrote(_ id: Int) {
        guard settings.penalty != 1, settings.penaltyLast > 0 else { return }
        written.append(id)
        if written.count > settings.penaltyLast { written.removeFirst() }
    }

    /// The chosen token's probability in the row picked from last, before temperature, and the likeliest others.
    mutating func odds(_ chosen: Int, rivals count: Int) -> (probability: Double, rivals: [(id: Int, probability: Double)])? {
        guard row.indices.contains(chosen), total > 0 else { return nil }
        widen { found, _ in found.count > count }
        let list = top.sorted { $0.score > $1.score }.filter { $0.id != chosen }.prefix(count)
        return (Double(exp(row[chosen] - best)) / total, list.map { ($0.id, Double(exp($0.score - best)) / total) })
    }

    /// The natural logarithm of a token's chance in the row looked at last, before temperature.
    func logarithm(_ id: Int) -> Double {
        guard row.indices.contains(id), total > 0 else { return -.infinity }
        return Double(row[id] - best) - log(total)
    }

    // MARK: One row

    /// The best score and the sum of all of them.
    mutating func look(_ scores: UnsafeBufferPointer<Float>) {
        row = scores
        top = []
        cut = .infinity
        guard let base = scores.baseAddress, !scores.isEmpty else { best = 0; total = 0; return }
        #if canImport(Accelerate)
        if scratch.count != scores.count { scratch = [Float](repeating: 0, count: scores.count) }
        let n = vDSP_Length(scores.count)
        var most: Float = 0
        vDSP_maxv(base, 1, &most, n)
        best = most
        var down = -most, sum: Float = 0
        var count = Int32(scores.count)
        scratch.withUnsafeMutableBufferPointer { s in
            vDSP_vsadd(base, 1, &down, s.baseAddress!, 1, n)
            vvexpf(s.baseAddress!, s.baseAddress!, &count)
            vDSP_sve(s.baseAddress!, 1, &sum, n)
        }
        total = Double(sum)
        #else
        var most = -Float.infinity
        for i in 0..<scores.count where base[i] > most { most = base[i] }
        best = most
        var sum = 0.0
        for i in 0..<scores.count where base[i] - most > -20 { sum += Double(exp(base[i] - most)) }
        total = sum
        #endif
    }

    /// Takes in lower and lower scores until there are enough for `done`, or no more.
    private mutating func widen(until done: ([Scored], Float) -> Bool) {
        while cut == .infinity || !done(top, cut) {
            if cut == -.infinity { return }
            let down: Float = cut == .infinity ? 5 : (best - cut) * 1.3 + 0.5
            collect(from: down > 60 ? -.infinity : best - down)
        }
    }

    private mutating func collect(from low: Float) {
        cut = low
        top.removeAll(keepingCapacity: true)
        guard let base = row.baseAddress else { return }
        let raw = UnsafeRawPointer(base)
        let step = SIMD16<Float>(repeating: low)
        var i = 0
        while i + 16 <= row.count {
            let v = raw.loadUnaligned(fromByteOffset: i * 4, as: SIMD16<Float>.self)
            if any(v .>= step) {
                for k in 0..<16 where v[k] >= low { top.append((i + k, v[k])) }
            }
            i += 16
        }
        while i < row.count {
            if base[i] >= low { top.append((i, base[i])) }
            i += 1
        }
    }

    /// The tokens that may come next in the row looked at, likeliest first, with their odds.
    mutating func choices() -> [(id: Int, odds: Double)] {
        guard !row.isEmpty else { return [] }
        let s = settings
        var lower: [Int: Float] = [:]   // the tokens held back for having been written already
        if s.penalty != 1 {
            for id in written where lower[id] == nil && row.indices.contains(id) {
                lower[id] = row[id] > 0 ? row[id] / s.penalty : row[id] * s.penalty
            }
        }
        var all = total
        for (id, v) in lower { all += Double(exp(v - best)) - Double(exp(row[id] - best)) }

        var list: [Scored] = []
        let greedy = s.temperature <= 0, best = best
        widen { found, cut in
            // below the cut are tokens not looked at yet: what the penalty moved there has to wait
            list = lower.isEmpty ? found : found.map { ($0.id, lower[$0.id] ?? $0.score) }.filter { $0.score >= cut }
            if greedy { return !list.isEmpty }
            if s.topK > 0 { return list.count >= s.topK }
            return list.reduce(0.0) { $0 + Double(exp($1.score - best)) } >= Double(s.topP) * all
        }
        if greedy { return list.max { $0.score < $1.score }.map { [($0.id, 1)] } ?? [] }
        list.sort { $0.score > $1.score }
        if s.topK > 0 {
            list = Array(list.prefix(s.topK))
            all = list.reduce(0.0) { $0 + Double(exp($1.score - best)) }
        }
        if s.topP < 1 {
            var sum = 0.0
            for (i, t) in list.enumerated() {
                sum += Double(exp(t.score - best))
                if sum >= Double(s.topP) * all { list = Array(list.prefix(i + 1)); break }
            }
        }
        guard let first = list.first?.score else { return [] }
        if s.minP > 0 { list = Array(list.prefix { $0.score - first >= log(s.minP) }) }
        let weights = list.map { Double(exp(($0.score - first) / s.temperature)) }
        let sum = weights.reduce(0, +)
        return zip(list, weights).map { ($0.id, $1 / sum) }
    }
}
