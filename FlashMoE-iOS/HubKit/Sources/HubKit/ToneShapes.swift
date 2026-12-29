/*
 * ToneShapes.swift — which tone a syllable sounds like, and how sure that is. Each tone has a shape it usually
 * takes, measured from many people's recordings where there are some (ToneMeasured.swift) and otherwise drawn from
 * the language's own description, and how far people stray from it. How deep a voice is and how far it moves is
 * worked out along with the tones, so nobody is measured on somebody else's voice.
 */

import Foundation

/// What's known about how somebody speaks: how deep, and how far their voice goes up and down. Keep one for the
/// learner and one for each voice that's played; it gets better with every word.
public struct ToneVoice: Codable, Hashable, Sendable {
    /// The middle of the voice, in hertz.
    public private(set) var middle: Double
    /// 1: moves as far as most people do.
    public private(set) var range: Double
    /// Words it was learned from.
    public private(set) var words: Int

    public init() { middle = 0; range = 1; words = 0 }
    public init(middle: Double, range: Double = 1, words: Int = 8) { self.middle = middle; self.range = range; self.words = words }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let m = (try? c.decodeIfPresent(Double.self, forKey: .middle)) ?? 0, r = (try? c.decodeIfPresent(Double.self, forKey: .range)) ?? 1, w = (try? c.decodeIfPresent(Int.self, forKey: .words)) ?? 0
        self.init(middle: m, range: r > 0 ? r : 1, words: m > 0 ? max(0, w) : 0)
    }
    public var isKnown: Bool { words > 0 && middle > 0 }

    /// Takes in what one more word showed. The last twenty or so count.
    mutating func learn(_ middle: Double, _ range: Double) {
        let n = Double(min(words, 20))
        self.middle = isKnown ? ToneTrack.hertz((ToneTrack.semitones(self.middle) * n + middle) / (n + 1)) : ToneTrack.hertz(middle)
        self.range = isKnown ? exp((log(self.range) * n + log(range)) / (n + 1)) : range
        words += 1
    }
}

/// The shapes of a language's tones.
struct ToneShapes: Sendable {
    static let points = ToneCourse.count, size = points + 3, beside = 12
    struct Shape: Sendable {
        var number: Int
        /// What each thing beside a syllable does to it: a row for each of `beside`, `size` numbers in it.
        var rows: [[Double]]
        /// How far people stray, as the inverse of the covariance, and half the logarithm of its determinant.
        var tight: [[Double]]
        var weight: Double
        /// A light syllable that's hardly ever said for another one.
        var isLight = false
    }
    var shapes: [Shape]
    /// How fast it stops mattering how far off something is.
    static let tail = 6.0

    static let steps = (-12...12).map { Double($0) / 4 }
    static let ranges = (-3...3).map { exp(Double($0) / 4) }

    // MARK: a syllable as numbers

    static func row(_ c: ToneCourse) -> [Double] { c.points + [max(-1.2, min(1.2, c.long)) * 3, max(-15, min(10, c.loud)) / 3, max(0, min(1, c.creak)) * 4] }

    /// What's beside syllable i, seen from the middle of the voice: where the voice came from and where it goes on.
    static func beside(_ all: [ToneCourse?], _ gaps: [Bool], _ i: Int, _ middle: Double) -> [Double] {
        let n = all.count, a = i > 0 ? all[i - 1] : nil, b = i + 1 < n ? all[i + 1] : nil
        func from(_ c: ToneCourse?, _ k: Int) -> Double { c.map { max(-9, min(9, $0.points[k] - middle)) } ?? 0 }
        func yes(_ b: Bool) -> Double { b ? 1 : 0 }
        return [1, yes(i == 0), yes(i == n - 1), yes(n == 1), yes(i > 0 && a == nil), yes(i + 1 < n && b == nil), from(a, 5), from(a, 3), from(b, 0), from(b, 2), yes(i > 0 && gaps[i]), yes(i + 1 < n && gaps[i + 1])]
    }

    /// The shape a tone takes there, from the middle of the voice.
    static func usual(_ s: Shape, _ beside: [Double]) -> [Double] {
        var out = [Double](repeating: 0, count: size)
        for (k, b) in beside.enumerated() where b != 0 { for j in 0..<size { out[j] += b * s.rows[k][j] } }
        return out
    }

    // MARK: listening

    struct Heard: Sendable {
        /// For each syllable, how likely each shape is; nil: nothing was heard there.
        var likely: [[Double]?]
        /// The middle of the voice in semitones, and how far it moves.
        var middle: Double, range: Double
    }

    /// `expect`: the shapes it should have. They're believed half for the others' sake, never for a syllable's own.
    func hear(_ all: [ToneCourse?], gaps: [Bool], expect: [Int?], voice: ToneVoice = .init()) -> Heard? {
        let there = all.compactMap { $0 }
        guard !there.isEmpty, !shapes.isEmpty else { return nil }
        let mean = there.map { $0.points.reduce(0, +) / Double(Self.points) }.reduce(0, +) / Double(there.count)
        let alone = hear(all, gaps, expect, from: mean, by: [3.5, 2.2, 1.7][min(all.count, 3) - 1], range: 1, by: 0.3)
        guard voice.isKnown else { return alone.heard }
        // somebody else may be speaking: then what's known about the voice doesn't count
        let known = hear(all, gaps, expect, from: ToneTrack.semitones(voice.middle), by: (1 + 4.8 / Double(min(voice.words, 20))).squareRoot(), range: voice.range, by: 0.2)
        return known.fits > alone.fits - 5 ? known.heard : alone.heard
    }

    private func hear(_ all: [ToneCourse?], _ gaps: [Bool], _ expect: [Int?], from middle: Double, by wide: Double, range: Double, by apart: Double) -> (heard: Heard, fits: Double) {
        let g = Self.steps.map { middle + $0 * wide }, r = Self.ranges, cells = g.count * r.count, tones = shapes.count
        // how likely each middle and each range is to begin with
        var before = [Double](repeating: 0, count: cells)
        for a in g.indices { for b in r.indices {
            let x = Self.steps[a], y = (log(r[b]) - log(range)) / apart
            before[a * r.count + b] = -0.5 * (x * x + y * y)
        } }
        let scale = Self.sum(before)
        before = before.map { $0 - scale }
        var fit = [[[Double]]?](), start = [[Double]](), whole = [[Double]](), sum = before
        for (i, c) in all.enumerated() {
            // a light syllable isn't what a wrong tone sounds like, unless one was asked for
            let light = expect[i].map { shapes[$0].isLight } ?? false
            let p = shapes.map { $0.isLight && !light ? 0.04 : 0.25 }, s = p.reduce(0, +)
            start.append(p.map { log($0 / s) })
            guard let c else { fit.append(nil); whole.append([]); continue }
            let y = Self.row(c)
            var f = [[Double]](repeating: [Double](repeating: 0, count: cells), count: tones)
            var d = [Double](repeating: 0, count: Self.size)
            for a in g.indices {
                let near = Self.beside(all, gaps, i, g[a])
                for t in 0..<tones {
                    let u = Self.usual(shapes[t], near)
                    for b in r.indices {
                        for j in 0..<Self.size { d[j] = j < Self.points ? y[j] - g[a] - u[j] * r[b] : y[j] - u[j] }
                        var q = 0.0
                        for j in 0..<Self.size { var s = 0.0; let row = shapes[t].tight[j]; for k in 0..<Self.size { s += row[k] * d[k] }; q += s * d[j] }
                        f[t][a * r.count + b] = shapes[t].weight - (Self.tail + Double(Self.size)) / 2 * log(1 + max(0, q) / Self.tail)
                    }
                }
            }
            fit.append(f)
            let lean = (0..<tones).map { t in log(exp(start[i][t]) * (expect[i] == nil ? 1 : 0.5) + (expect[i] == t ? 0.5 : 0)) }
            let w = (0..<cells).map { k in Self.sum((0..<tones).map { f[$0][k] + lean[$0] }) }
            whole.append(w)
            for k in 0..<cells { sum[k] += w[k] }
        }
        let likely = all.indices.map { i -> [Double]? in
            guard let f = fit[i] else { return nil }
            var l = (0..<tones).map { t in start[i][t] + Self.sum((0..<cells).map { f[t][$0] + sum[$0] - whole[i][$0] }) }
            let s = Self.sum(l)
            for t in 0..<tones { l[t] = exp(l[t] - s) }
            return l
        }
        let total = Self.sum(sum)
        var m = 0.0, w = 0.0
        for a in g.indices { for b in r.indices { let p = exp(sum[a * r.count + b] - total); m += p * g[a]; w += p * log(r[b]) } }
        return (Heard(likely: likely, middle: m, range: exp(w)), total)
    }

    /// The logarithm of a sum of things given as logarithms.
    static func sum(_ v: [Double]) -> Double {
        guard let top = v.max(), top.isFinite else { return -.infinity }
        return top + log(v.reduce(0) { $0 + exp($1 - top) })
    }

    // MARK: where the shapes come from

    /// Measured ones: a line for each tone, its number and then `beside` rows of `size` and the upper half of how far people stray.
    init(measured text: String, light: Set<Int>) {
        shapes = text.split(separator: "\n").compactMap { l in
            let v = l.split(separator: " ").compactMap { Double($0) }, n = Self.size
            guard v.count == 2 + Self.beside * n + n * (n + 1) / 2 else { return nil }
            let rows = (0..<Self.beside).map { k in Array(v[(2 + k * n)..<(2 + (k + 1) * n)]) }
            var tight = [[Double]](repeating: [Double](repeating: 0, count: n), count: n), at = 2 + Self.beside * n
            for i in 0..<n { for j in i..<n { tight[i][j] = v[at]; tight[j][i] = v[at]; at += 1 } }
            return Shape(number: Int(v[0]), rows: rows, tight: tight, weight: v[1], isLight: light.contains(Int(v[0])))
        }
    }

    /// Drawn from how the language describes its tones: 1 low to 5 high. People stray from them as they do in Mandarin.
    init(drawn: [(number: Int, course: [Double])], as other: ToneShapes) {
        guard let o = other.shapes.first else { shapes = []; return }
        shapes = drawn.map { d in
            let c = d.course.isEmpty ? [2.5, 2] : d.course.count == 1 ? [d.course[0], d.course[0]] : d.course
            let along = (0..<Self.points).map { k -> Double in
                let x = (Double(k) + 0.5) / Double(Self.points) * Double(c.count - 1), i = min(c.count - 2, Int(x))
                return (c[i] + (c[i + 1] - c[i]) * (x - Double(i)) - 3) * 2.4
            }
            var rows = [[Double]](repeating: [Double](repeating: 0, count: Self.size), count: Self.beside)
            rows[0] = along + [d.course.isEmpty ? -1 : 0, 0, 0.3]
            return Shape(number: d.number, rows: rows, tight: o.tight, weight: o.weight, isLight: d.course.isEmpty)
        }
    }
}
