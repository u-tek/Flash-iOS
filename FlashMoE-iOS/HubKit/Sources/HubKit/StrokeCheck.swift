/*
 * StrokeCheck.swift — whether a stroke drawn with a finger is the right one. It's set against the middle line of the
 * stroke that comes next, and against the others too: that's what tells a stroke out of turn from a bad one, and
 * whether it was drawn from its end. Fingers are rough, so it's forgiving, less so once a character is known.
 *
 *     var pen = StrokeWriting(character, strict: StrokeWriting.strict(study.known(item, .writing)))
 *     switch pen.draw(points) { case .right: … case .backwards: … case .early(let n): … }   // points from 0 to 1
 *     pen.isDone, pen.next, pen.result(…)
 */

import Foundation

/// What a drawn stroke was.
public enum StrokeFound: Hashable, Sendable {
    case right
    /// The right one, drawn from its end to its beginning.
    case backwards
    /// A later stroke (counted from 0) before its turn: the one that comes next is still missing.
    case early(Int)
    /// One that's there already.
    case again(Int)
    /// In the right place and direction, but far too short or too long.
    case short, long
    /// The right shape in the wrong place.
    case place
    /// Something else: a bend that's missing, another direction.
    case shape

    /// What to say about it. `next`: the stroke that was asked for, counted from 0.
    public func words(_ next: Int) -> String {
        switch self {
        case .right: "Right."
        case .backwards: "The other way round."
        case .early(let n): "That's stroke \(n + 1). Stroke \(next + 1) comes first."
        case .again: "That one is there already."
        case .short: "Longer."
        case .long: "Shorter."
        case .place: "Not there."
        case .shape: "Not that shape."
        }
    }
}

enum StrokeMatch {
    static let points = 24

    /// Two lines set against each other.
    struct Fit {
        /// How far apart they are on the whole, and at their ends.
        var apart: Double, start: Double, end: Double
        /// How much their shapes differ once they lie on each other, and how well they go the same way: 1 the same, -1 the opposite.
        var shape: Double, way: Double
        /// How long the drawn one is, set against the right one.
        var long: Double
        /// How far it goes round the corner the right one has: 0 straight across, 1 as far. 1 when there's no corner.
        var bent: Double
    }

    static func fit(_ drawn: [StrokePoint], _ right: [StrokePoint]) -> Fit {
        let a = Stroke.along(drawn, points), b = Stroke.along(right, points), n = Double(points), la = max(Stroke.length(a), 0.001), lb = max(Stroke.length(b), 0.001)
        let apart = zip(a, b).reduce(0) { $0 + $1.0.distance($1.1) } / n
        func middle(_ p: [StrokePoint]) -> StrokePoint { p.reduce(StrokePoint(0, 0), +) * (1 / n) }
        let ma = middle(a), mb = middle(b)
        // laid on each other and made the same size
        let shape = zip(a, b).reduce(0) { $0 + (($1.0 - ma) * (lb / la)).distance($1.1 - mb) } / n / lb
        // the way it goes, a quarter at a time
        var way = 0.0
        let parts = [0, 6, 11, 17]
        for k in parts {
            let u = a[k + 6] - a[k], v = b[k + 6] - b[k], l = u.distance(.init(0, 0)) * v.distance(.init(0, 0))
            way += l > 0 ? (u.x * v.x + u.y * v.y) / l : 0
        }
        return Fit(apart: apart, start: a[0].distance(b[0]), end: a[points - 1].distance(b[points - 1]), shape: shape, way: way / Double(parts.count), long: la / lb, bent: bent(a, b, la, lb))
    }

    /// How far each point lies beside the straight way from the beginning to the end.
    private static func beside(_ p: [StrokePoint], _ length: Double) -> [StrokePoint] {
        let way = p[p.count - 1] - p[0], far = way.distance(.init(0, 0))
        return p.enumerated().map { k, q in
            let d = q - p[0]
            // one that nearly comes back has no straight way: then it's where a hand would be that went evenly
            guard far > length * 0.3 else { return d - way * (Double(k) / Double(p.count - 1)) }
            return d - way * ((d.x * way.x + d.y * way.y) / (far * far))
        }
    }
    private static func bent(_ a: [StrokePoint], _ b: [StrokePoint], _ la: Double, _ lb: Double) -> Double {
        let zero = StrokePoint(0, 0), right = beside(b, lb), far = right.map { $0.distance(zero) }
        // a hook at the end may be left out, and a falling stroke that's only curved may be straight
        guard let most = far.max(), most > lb * 0.15, b[0].distance(b[b.count - 1]) < lb * 0.82, let at = far.firstIndex(of: most), at * 3 < points * 2 else { return 1 }
        let v = right[at] * (1 / most)
        return max(0, beside(a, la).map { $0.x * v.x + $0.y * v.y }.max() ?? 0) / la / (most / lb)
    }

    /// One number to choose between strokes: how far off it is all in all.
    static func off(_ f: Fit) -> Double { f.apart + 0.5 * (f.start + f.end) * 0.5 + 0.12 * (1 - f.way) + 0.15 * min(1, f.shape) + 0.04 * abs(log(f.long)) }

    /// How far off a stroke may be: long ones more than short ones. `strict` from 0 to 1.
    static func room(_ length: Double, _ strict: Double) -> Double { (0.10 + 0.10 * min(1, length)) * (1.35 - 0.6 * strict) }

    /// How far the shape may differ: a short stroke shakes more for its size. A corner cut off is more than this.
    static func bend(_ length: Double) -> Double { 0.13 + 0.015 / max(length, 0.04) }

    /// A dot can be a tap, but not the long one of 不.
    static func isTapped(_ s: Stroke) -> Bool { s.length < (s.isDot ? 0.33 : 0.12) }

    /// A corner that's there is drawn as one.
    static func isBent(_ f: Fit, _ strict: Double) -> Bool { f.bent > 0.4 + 0.2 * strict }

    static func passes(_ f: Fit, _ length: Double, _ strict: Double) -> Bool {
        let r = room(length, strict), isTiny = length < 0.12
        return f.apart < r && max(f.start, f.end) < r * 2 && f.way > (isTiny ? 0.35 : 0.55) + 0.15 * strict && f.long > (isTiny ? 0.3 : 0.5) + 0.1 * strict && f.long < (isTiny ? 3.4 : 1.9) - 0.2 * strict
            && f.shape < bend(length) * (1.1 - 0.3 * strict) && isBent(f, strict)
    }
}

/// A character being written, stroke by stroke.
public struct StrokeWriting: Sendable {
    public let character: StrokeCharacter
    /// 0 very forgiving, for a character that's new; 1 for one that's known well.
    public let strict: Double
    /// The stroke that comes next, counted from 0.
    public private(set) var next = 0
    /// What went wrong so far, with the stroke it was at.
    public private(set) var slips: [(at: Int, found: StrokeFound)] = []
    /// Strokes that were shown because they weren't known.
    public private(set) var shown: Set<Int> = []
    /// How far the whole character is moved: whoever writes it a little to the left does so with every stroke.
    private var moved: [StrokePoint] = []

    public init(_ character: StrokeCharacter, strict: Double = 0.3) { self.character = character; self.strict = max(0, min(1, strict)) }

    public var isDone: Bool { next >= character.strokes.count }
    /// The strokes that aren't written yet, counted from 0.
    public var missing: Range<Int> { min(next, character.strokes.count)..<character.strokes.count }

    /// Takes a drawn stroke, points from 0 to 1 in the square. A right one counts as written.
    @discardableResult public mutating func draw(_ drawn: [StrokePoint]) -> StrokeFound {
        guard !isDone else { return .again(character.strokes.count - 1) }
        let f = judge(drawn)
        if f == .right {
            let a = Stroke.along(drawn, 9), b = Stroke.along(character.strokes[next].middle, 9)
            moved.append((zip(a, b).map { $0 - $1 }.reduce(StrokePoint(0, 0), +)) * (1 / 9))
            next += 1
        } else { slips.append((next, f)) }
        return f
    }

    /// Shows the next stroke and counts it as written: "I don't know".
    public mutating func show() { if !isDone { shown.insert(next); next += 1 } }
    public mutating func again() { next = 0; slips = []; shown = []; moved = [] }

    /// What a stroke is, without taking it.
    public func judge(_ drawn: [StrokePoint]) -> StrokeFound {
        guard !isDone else { return .again(character.strokes.count - 1) }
        let want = character.strokes[next], length = want.length
        var d = drawn.filter { $0.x.isFinite && $0.y.isFinite }
        // a tap is a dot
        if let p = d.first, Stroke.length(d) < 0.02 {
            guard StrokeMatch.isTapped(want) else { return .short }
            d = want.middle.map { $0 - Self.middle(want.middle) + p }
        }
        guard d.count > 1 else { return .shape }
        // half of what the strokes before were off counts for this one
        if let m = usualMove { d = d.map { $0 - m * 0.7 } }
        let mine = StrokeMatch.fit(d, want.middle), back = StrokeMatch.fit(d.reversed(), want.middle)
        let off = StrokeMatch.off(mine)
        func others(_ r: Range<Int>) -> (at: Int, fit: StrokeMatch.Fit, off: Double)? {
            r.map { i in let f = StrokeMatch.fit(d, character.strokes[i].middle); return (i, f, StrokeMatch.off(f)) }.min { $0.2 < $1.2 }
        }
        let later = others((next + 1)..<character.strokes.count), before = others(0..<next)
        func isClearly(_ o: (at: Int, fit: StrokeMatch.Fit, off: Double)) -> Bool {
            o.off < off * 0.55 && off - o.off > 0.035 && StrokeMatch.passes(o.fit, character.strokes[o.at].length, strict)
        }
        if StrokeMatch.passes(mine, length, strict) {
            // near enough to the right one, but it lies on another
            if let l = later, isClearly(l), l.off < (before?.off ?? 9) { return .early(l.at) }
            if let b = before, isClearly(b) { return .again(b.at) }
            return .right
        }
        if StrokeMatch.passes(back, length, strict), StrokeMatch.off(back) < off * 0.8 { return .backwards }
        if let l = later, l.off < (before?.off ?? 9), StrokeMatch.passes(l.fit, character.strokes[l.at].length, strict) { return .early(l.at) }
        if let b = before, StrokeMatch.passes(b.fit, character.strokes[b.at].length, strict) { return .again(b.at) }
        let room = StrokeMatch.room(length, strict)
        if mine.way > 0.6, mine.shape < StrokeMatch.bend(length) * 1.1, StrokeMatch.isBent(mine, strict) {
            if mine.long < 0.62, mine.apart < room * 2 { return .short }
            if mine.long > 1.6, mine.apart < room * 2.5 { return .long }
            return .place
        }
        return .shape
    }

    private static func middle(_ p: [StrokePoint]) -> StrokePoint { Stroke.along(p, 9).reduce(StrokePoint(0, 0), +) * (1 / 9) }
    private var usualMove: StrokePoint? {
        guard moved.count > 1 else { return nil }
        let x = moved.map(\.x).sorted(), y = moved.map(\.y).sorted()
        return StrokePoint(x[x.count / 2], y[y.count / 2])
    }

    // MARK: all at once

    /// A character that was written without being told anything in between.
    public struct Whole: Hashable, Sendable {
        /// For each drawn stroke the one it is, counted from 0; nil: none of them.
        public var found: [Int?]
        /// Those that aren't there.
        public var missing: [Int]
        /// Drawn from the end, and drawn before one that comes first.
        public var backwards: [Int], early: [Int]
        public var isRight: Bool { missing.isEmpty && backwards.isEmpty && early.isEmpty && found.allSatisfy { $0 != nil } }
    }

    /// Finds out which stroke is which, wherever the whole was drawn and however large.
    public static func whole(_ drawn: [[StrokePoint]], of c: StrokeCharacter, strict: Double = 0.3) -> Whole {
        let lines = drawn.map { $0.filter { $0.x.isFinite && $0.y.isFinite } }, all = lines.flatMap { $0 }, right = c.strokes.flatMap(\.middle)
        guard !all.isEmpty, !right.isEmpty else { return Whole(found: [], missing: Array(c.strokes.indices), backwards: [], early: []) }
        // as it lies there, and laid over the right one: whichever fits more of them
        func box(_ p: [StrokePoint]) -> (StrokePoint, Double) {
            let x = p.map(\.x), y = p.map(\.y)
            return (StrokePoint((x.min()! + x.max()!) / 2, (y.min()! + y.max()!) / 2), max(x.max()! - x.min()!, y.max()! - y.min()!, 0.05))
        }
        let (ca, sa) = box(all), (cb, sb) = box(right), k = max(0.5, min(3, sb / sa))
        let tries = [lines, lines.map { $0.map { ($0 - ca) * k + cb } }].map { match($0, c, strict) }
        return tries.max { score($0) < score($1) }!
    }
    private static func score(_ w: Whole) -> Int { w.found.compactMap { $0 }.count * 3 - w.missing.count - w.early.count - w.backwards.count }

    private static func match(_ lines: [[StrokePoint]], _ c: StrokeCharacter, _ strict: Double) -> Whole {
        var pairs: [(drawn: Int, stroke: Int, off: Double, isBack: Bool)] = []
        for (i, l) in lines.enumerated() {
            for (j, s) in c.strokes.enumerated() {
                guard let first = l.first else { continue }
                let isTap = Stroke.length(l) < 0.02
                if isTap && !StrokeMatch.isTapped(s) { continue }
                let d = isTap ? s.middle.map { $0 - middle(s.middle) + first } : l
                let f = StrokeMatch.fit(d, s.middle), b = StrokeMatch.fit(d.reversed(), s.middle)
                if StrokeMatch.passes(f, s.length, strict) { pairs.append((i, j, StrokeMatch.off(f), false)) }
                else if StrokeMatch.passes(b, s.length, strict) { pairs.append((i, j, StrokeMatch.off(b) + 0.05, true)) }
            }
        }
        var found = [Int?](repeating: nil, count: lines.count), back = Set<Int>(), taken = Set<Int>()
        for p in pairs.sorted(by: { ($0.off, $0.stroke) < ($1.off, $1.stroke) }) where found[p.drawn] == nil && !taken.contains(p.stroke) {
            found[p.drawn] = p.stroke; taken.insert(p.stroke)
            if p.isBack { back.insert(p.stroke) }
        }
        // out of turn: those that have to be taken out for the rest to be in order, as few as possible
        let order = found.compactMap { $0 }
        var best = order.map { [$0] }
        for i in order.indices { for j in 0..<i where order[j] < order[i] && best[j].count + 1 > best[i].count { best[i] = best[j] + [order[i]] } }
        let inTurn = Set(best.max { $0.count < $1.count } ?? [])
        return Whole(found: found, missing: c.strokes.indices.filter { !taken.contains($0) }, backwards: back.sorted(), early: order.filter { !inTurn.contains($0) }.sorted())
    }
}
