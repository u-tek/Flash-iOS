/*
 * ToneCut.swift — a said word cut into its syllables, each with the course of its pitch. How many there are is
 * known, it's a word somebody was asked to say. The cut goes where the mouth closes: at a gap in the voice, or
 * where the sound gets duller at an m, n or l. Times from a recogniser are taken as a first guess.
 */

import Foundation

/// A piece of a recording, in seconds.
public struct ToneSpan: Codable, Hashable, Sendable {
    public var start: Double, end: Double
    public init(_ start: Double, _ end: Double) { self.start = start; self.end = end }
}

/// The pitch of one syllable, measured but not judged.
public struct ToneCourse: Hashable, Sendable {
    public static let count = 6
    /// Six points from its beginning to its end, in semitones above 100 Hz.
    public var points: [Double]
    /// The part of the recording the tone is on.
    public var span: ToneSpan
    /// How long and how loud it is, set against the whole word: 0 is as the others are.
    public var long: Double, loud: Double
    /// How much of it is said without a voice that can be followed: a creak.
    public var creak: Double
    /// Moments with a pitch.
    public var heard: Int
}

enum ToneCut {
    /// What's known about a syllable before it's heard.
    struct Known: Hashable, Sendable {
        /// It begins without a voice (b, t, s), so there's a gap; nil: nobody knows.
        var isGapped: Bool?
        /// It's said shorter than the others.
        var isLight = false
    }

    /// Where the voice is: from the first to the last moment that belongs to the word. Said twice, it's the last time.
    static func voice(_ t: ToneTrack, of count: Int = 1) -> Range<Int>? {
        let m = t.moments, peak = m.filter { $0.hertz != nil }.map(\.loud).max() ?? t.quiet, floor = max(peak - 30, t.quiet + 5)
        guard let a = m.firstIndex(where: { $0.hertz != nil && $0.loud > floor }), var b = m.lastIndex(where: { $0.hertz != nil && $0.loud > floor }) else { return nil }
        // a last syllable that's only creaked has no pitch, but it's there
        if let c = m.lastIndex(where: { isVowel($0, max(peak - 16, t.quiet + 10)) }), c > b { b = c }
        let all = a..<(b + 1), soft = max(peak - 24, t.quiet + 6)
        // parted by a pause nobody makes inside a word
        var parts: [Range<Int>] = [], last = a
        for i in all where m[i].hertz != nil || m[i].loud > soft {
            if i - last > 32, let p = parts.popLast() { parts += [p.lowerBound..<(last + 1), i..<(i + 1)] }
            if parts.isEmpty { parts = [i..<(i + 1)] } else { parts[parts.count - 1] = parts[parts.count - 1].lowerBound..<(i + 1) }
            last = i
        }
        // a knock or a breath isn't one
        func size(_ r: Range<Int>) -> Int { r.filter { m[$0].hertz != nil }.count }
        let most = parts.map(size).max() ?? 0
        parts = parts.filter { size($0) * 2 > most }
        guard parts.count > 1, let end = parts.last else { return parts.first.map { size($0) == most && $0.count * 2 > all.count ? all : $0 } ?? all }
        // the mouth closes inside each of them: then each is more than one syllable
        func isSeveral(_ r: Range<Int>) -> Bool {
            r.dropFirst(5).dropLast(5).contains { i in
                let l = m[max(r.lowerBound, i - 18)...i].map(\.open).max()!, right = m[i...min(r.upperBound - 1, i + 18)].map(\.open).max()!
                return min(l, right) - m[i].open > 9
            }
        }
        if count == 1 { return end }
        if parts.count < count {
            // half of a long word, or all of it: whichever makes syllables of a usual length, a quarter of a second
            let one = Double(end.count) / Double(count) / 24, sum = Double(parts.reduce(0) { $0 + $1.count }) / Double(count) / 24
            return abs(log(one)) < abs(log(sum)) ? end : all
        }
        if parts.allSatisfy(isSeveral) { return end }
        return parts.count == count ? all : parts[parts.count - count].lowerBound..<end.upperBound
    }

    /// Loud and not a hiss: a vowel, also one that creaks.
    private static func isVowel(_ m: ToneTrack.Moment, _ floor: Double) -> Bool { m.hertz != nil || m.loud > floor && m.open < m.loud }

    /// The moments each syllable takes. Nil: there's too little voice for so many.
    static func cut(_ t: ToneTrack, _ known: [Known], times: [ToneSpan] = []) -> [Range<Int>]? {
        let n = known.count
        guard n > 0, let all = voice(t, of: n), all.count >= n * 6 else { return nil }
        if n == 1 { return [all] }
        let m = t.moments, a = all.lowerBound, size = all.count
        // the mouth closing, as a dip between two louder places
        let open = (0..<size).map { i in (max(0, a + i - 1)...min(m.count - 1, a + i + 1)).reduce(0.0) { $0 + m[$1].open } / Double(min(m.count - 1, a + i + 1) - max(0, a + i - 1) + 1) }
        let dip = (0..<size).map { i -> Double in
            let l = open[max(0, i - 18)...i].max()!, r = open[i...min(size - 1, i + 18)].max()!
            return max(0, min(30, min(l, r) - open[i])) / 8
        }
        let weight = known.enumerated().map { $1.isLight ? 0.65 : $0 == n - 1 ? 1.15 : 1.0 }, sum = weight.reduce(0, +)
        let usual = weight.map { Double(size) * $0 / sum }
        // a recogniser's times say where to look
        let near: [Int]? = times.count == n ? times.dropFirst().map { Int($0.start / ToneTrack.step) - a } : nil
        func cost(_ k: Int, _ from: Int, _ to: Int) -> Double {
            let d = log(Double(to - from) / usual[k])
            return (near == nil ? 1.6 : 0.4) * d * d
        }
        // what a cut before syllable k is worth at i
        let floor = max((0..<size).map { m[a + $0].loud }.max()! - 16, t.quiet + 10)
        func worth(_ k: Int, _ i: Int) -> Double {
            let gap = !isVowel(m[a + i], floor)
            var w = dip[i]
            if let g = known[k].isGapped { w += g == gap ? 0.6 : g ? -0.8 : -1.2 }
            if let c = near?[k - 1] { let off = Double(i - c) / 8; w -= off * off }
            return w
        }
        let least = 6
        var best = [[Double]](repeating: [Double](repeating: -.infinity, count: size + 1), count: n), from = [[Int]](repeating: [Int](repeating: 0, count: size + 1), count: n)
        for e in least...size { best[0][e] = -cost(0, 0, e) }
        for k in 1..<n {
            for e in stride(from: least * (k + 1), through: size, by: 1) {
                for s in stride(from: least * k, through: e - least, by: 1) where best[k - 1][s] > -.infinity {
                    let v = best[k - 1][s] + worth(k, s) - cost(k, s, e)
                    if v > best[k][e] { best[k][e] = v; from[k][e] = s }
                }
                if k == n - 1 && e < size { best[k][e] = -.infinity }
            }
        }
        guard best[n - 1][size] > -.infinity else { return nil }
        var cuts = [size], e = size
        for k in (1..<n).reversed() { e = from[k][e]; cuts.insert(e, at: 0) }
        return zip([0] + cuts, cuts).map { a + $0..<(a + $1) }
    }

    /// Each syllable's course. A syllable with hardly any voice has none.
    static func courses(_ t: ToneTrack, _ parts: [Range<Int>]) -> [ToneCourse?] {
        let m = t.moments
        // the part that carries the tone: from where the vowel is open to where it dies away
        let cores = parts.map { r -> Range<Int>? in
            let v = r.filter { m[$0].hertz != nil }
            guard v.count >= 4, let top = v.map({ m[$0].loud }).max(), let wide = v.map({ m[$0].open }).max() else { return nil }
            var a = v[0], b = v[v.count - 1]
            while a < v[v.count * 2 / 5], m[a].open < wide - 12 { a += 1 }
            while b > v[v.count * 3 / 5], m[b].loud < top - 20 { b -= 1 }
            return whole(m, a...b, top)
        }
        let there = cores.compactMap { $0 }
        guard !there.isEmpty else { return cores.map { _ in nil } }
        let long = there.map { log(Double($0.count)) }.reduce(0, +) / Double(there.count)
        let louds = there.map { r in r.map { m[$0].loud }.max()! }, loud = louds.reduce(0, +) / Double(louds.count)
        let out = zip(parts, cores).map { part, core -> ToneCourse? in
            guard let c = core else { return nil }
            // what was left out in between isn't part of it either
            var v: [(at: Double, high: Double)] = []
            for i in c { if let h = m[i].high, (v.last.map { abs(h - $0.high) <= 7 } ?? true) { v.append((Double(i - c.lowerBound), h)) } }
            // the voice breaks off into a creak: still loud, no pitch
            let top = c.map { m[$0].loud }.max()!, on = (c.lowerBound..<part.upperBound).filter { m[$0].loud > top - 18 }
            let creak = on.isEmpty ? 0 : Double(on.filter { m[$0].hertz == nil }.count) / Double(on.count)
            return ToneCourse(points: points(v, over: Double(c.count)), span: ToneSpan(Double(c.lowerBound) * ToneTrack.step, Double(c.upperBound) * ToneTrack.step),
                              long: log(Double(c.count)) - long, loud: top - loud, creak: creak, heard: v.count)
        }
        return same(out)
    }

    /// A whole syllable an octave off the others was followed at half or twice its pitch: a creaky one mostly.
    private static func same(_ all: [ToneCourse?]) -> [ToneCourse?] {
        guard all.count > 1 else { return all }
        return all.indices.map { i in
            guard var c = all[i] else { return nil }
            let others = all.indices.filter { $0 != i }.compactMap { all[$0] }.flatMap(\.points).sorted()
            guard !others.isEmpty else { return c }
            let off = c.points.reduce(0, +) / Double(c.points.count) - others[others.count / 2]
            if abs(off) > 9 { c.points = c.points.map { $0 - (off > 0 ? 12 : -12) } }
            return c
        }
    }

    /// The part of a syllable that hangs together. A creak falls an octave at once, a hiss before the vowel or a
    /// breath after it can look like a voice: such pieces aren't part of the course.
    private static func whole(_ m: [ToneTrack.Moment], _ r: ClosedRange<Int>, _ top: Double) -> Range<Int>? {
        var pieces: [(from: Int, to: Int, count: Int)] = [], last: Int?
        for i in r {
            guard let h = m[i].high else { continue }
            if let l = last, i - l <= 2, abs(h - m[l].high!) <= 4 { pieces[pieces.count - 1].to = i; pieces[pieces.count - 1].count += 1 } else { pieces.append((i, i, 1)) }
            last = i
        }
        guard var k = pieces.indices.max(by: { pieces[$0].count < pieces[$1].count }) else { return nil }
        // a long creak repeats at half its pitch or less: then the voice around it is what counts
        func level(_ i: Int) -> Double { let h = (pieces[i].from...pieces[i].to).compactMap { m[$0].high }.sorted(); return h[h.count / 2] }
        let low = level(k)
        if low < -3, let v = pieces.indices.filter({ pieces[$0].count >= max(6, pieces[k].count * 2 / 5) && level($0) > low + 9 }).max(by: { pieces[$0].count < pieces[$1].count }) { k = v }
        // the next one that fits, over a gap and over what doesn't belong: a third tone creaks in the middle and comes back
        func next(_ from: Int, _ by: Int) -> Int? {
            var i = from + by
            while pieces.indices.contains(i) {
                let (l, r) = by > 0 ? (pieces[from].to, pieces[i].from) : (pieces[i].to, pieces[from].from)
                if r - l > 32 { return nil }
                if pieces[i].count >= 3, abs(m[l].high! - m[r].high!) <= (r - l > 6 ? 7 : 5.5), (pieces[i].from...pieces[i].to).contains(where: { m[$0].loud > top - 14 }) { return i }
                i += by
            }
            return nil
        }
        var a = k, b = k
        while let i = next(a, -1) { a = i }
        while let i = next(b, 1) { b = i }
        let out = pieces[a].from..<(pieces[b].to + 1)
        return out.count >= 4 ? out : nil
    }

    /// Six means along the way; where nothing was heard it goes straight across.
    static func points(_ v: [(at: Double, high: Double)], over length: Double, count: Int = ToneCourse.count) -> [Double] {
        func at(_ x: Double) -> Double {
            guard let i = v.firstIndex(where: { $0.at >= x }) else { return v[v.count - 1].high }
            guard i > 0 else { return v[0].high }
            let l = v[i - 1], r = v[i]
            return l.high + (r.high - l.high) * (x - l.at) / (r.at - l.at)
        }
        return (0..<count).map { k in
            let from = length * Double(k) / Double(count), s = length / Double(count) / 4
            return (0..<4).map { at(from + (Double($0) + 0.5) * s) }.reduce(0, +) / 4
        }
    }
}
