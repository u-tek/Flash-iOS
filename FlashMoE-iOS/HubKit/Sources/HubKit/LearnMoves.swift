/*
 * LearnMoves.swift — where things are on the board of the Learn page while they move: a tone's curve and the free place
 * beside it for its word, a character's pieces between together and apart, words that fall beside the fold and never on it.
 * Only numbers; the page draws them.
 */

import Foundation

// MARK: - tones, drawn

public enum LearnCurve {
    /// The course of a tone as a smooth line: along from 0 to 1, and from 0 (high) to 1 (low).
    public static func line(_ course: [Double], points n: Int = 25) -> [StrokePoint] {
        guard let first = course.first else { return [] }
        let all = course.count == 1 ? [first, first] : course, last = all.count - 1
        func at(_ i: Int) -> Double { all[max(0, min(last, i))] }
        return (0..<max(2, n)).map { k in
            let u = Double(k) / Double(max(2, n) - 1), q = u * Double(last), a = min(last - 1, Int(q)), f = q - Double(a)
            let p0 = at(a - 1), p1 = at(a), p2 = at(a + 1), p3 = at(a + 2)
            let one = (p2 - p0) * f, two = (2 * p0 - 5 * p1 + 4 * p2 - p3) * f * f, three = (3 * p1 - p0 - 3 * p2 + p3) * f * f * f
            return StrokePoint(u, 1 - (max(0.95, min(5.05, 0.5 * (2 * p1 + one + two + three))) - 1) / 4)
        }
    }

    /// Several syllables side by side in one box, each with its share of it.
    public static func lines(_ courses: [[Double]], gap: Double = 0.08) -> [[StrokePoint]] {
        let n = Double(max(1, courses.count)), wide = (1 - gap * (n - 1)) / n
        return courses.enumerated().map { i, c in line(c).map { StrokePoint(Double(i) * (wide + gap) + $0.x * wide, $0.y) } }
    }

    /// "dips low"
    public static func how(_ course: [Double]) -> String {
        guard let a = course.first, let b = course.last, let low = course.min(), let high = course.max() else { return "is light" }
        if low < min(a, b) - 0.5 { return "dips low" }
        if high > max(a, b) + 0.5 { return "goes up and down" }
        if b - a > 0.8 { return "rises" }
        if a - b > 0.8 { return a < 3 ? "stays low" : "falls" }
        return a >= 3.5 ? "stays high" : a <= 2 ? "stays low" : "stays level"
    }
    public static func how(_ courses: [[Double]]) -> String { courses.map(how).joined(separator: ", then ") }

    /// Where words of a size can stand in a box without lying on a line or on each other, the first one first. `scale`: how much
    /// smaller they have to be for that. `near`: the lines each belongs to; it stands close to its own if it can.
    public static func places(_ words: [CGSize], in box: CGSize, lines: [[CGPoint]], near: [Int] = [], clear: Double = 24) -> (at: [CGPoint], scale: Double) {
        var best: (at: [CGPoint], scale: Double, room: Double) = ([], 1, -.infinity)
        let all = lines.flatMap { $0 }
        for scale in [1, 0.84, 0.7, 0.58] {
            var out: [CGPoint] = [], taken: [CGRect] = [], room = Double.infinity
            for (k, w) in words.enumerated() {
                let wide = Double(w.width) * scale, high = Double(w.height) * scale, own = near.indices.contains(k) && lines.indices.contains(near[k]) ? lines[near[k]] : []
                var found: (at: CGPoint, score: Double, room: Double)?
                for i in 0...14 { for j in 0...14 {
                    let x = max(0, Double(box.width) - wide) * Double(i) / 14, y = max(0, Double(box.height) - high) * Double(j) / 14
                    let r = CGRect(x: x, y: y, width: wide, height: high)
                    let space = min(all.map { far(r, $0) }.min() ?? 999, (taken.map { far(r, $0) }.min() ?? 999) + clear - 12)
                    // enough is enough: from there on it's better close to its own line
                    let score = min(space, clear) - 0.02 * (own.map { far(r, $0) }.min() ?? 0)
                    if found == nil || score > found!.score { found = (CGPoint(x: x, y: y), score, space) }
                } }
                guard let f = found else { continue }
                out.append(f.at); room = min(room, f.room)
                taken.append(CGRect(x: Double(f.at.x), y: Double(f.at.y), width: wide, height: high))
            }
            if room > best.room { best = (out, scale, room) }
            if room >= clear { break }
        }
        return (best.at, best.scale)
    }
    private static func far(_ r: CGRect, _ p: CGPoint) -> Double {
        let dx = max(Double(r.minX - p.x), 0, Double(p.x - r.maxX)), dy = max(Double(r.minY - p.y), 0, Double(p.y - r.maxY))
        return (dx * dx + dy * dy).squareRoot()
    }
    private static func far(_ r: CGRect, _ o: CGRect) -> Double {
        let dx = max(Double(r.minX - o.maxX), 0, Double(o.minX - r.maxX)), dy = max(Double(r.minY - o.maxY), 0, Double(o.minY - r.maxY))
        return (dx * dx + dy * dy).squareRoot()
    }
}

// MARK: - a character apart

/// Where a character's two halves are, from together to apart.
public struct LearnParting: Hashable, Sendable {
    /// Which part of the character's square a half takes: 0 to 1.
    public struct Half: Hashable, Sendable {
        public var x0, y0, x1, y1: Double
        public init(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) { self.x0 = x0; self.y0 = y0; self.x1 = x1; self.y1 = y1 }
        public static let whole = Half(0, 0, 1, 1)
        public init(_ strokes: [Stroke]) {
            let b = strokes.map(\.bounds)
            self.init(b.map(\.low.x).min() ?? 0, b.map(\.low.y).min() ?? 0, b.map(\.high.x).max() ?? 1, b.map(\.high.y).max() ?? 1)
        }
        var wide: Double { max(0.05, x1 - x0) }
        var high: Double { max(0.05, y1 - y0) }
    }
    /// The middle of a half, and how large the whole character's square would be.
    public struct Place: Hashable, Sendable { public let x, y, side: Double }

    public let left: Half, right: Half
    public init(_ left: Half, _ right: Half) { self.left = left; self.right = right }

    static func soft(_ v: Double) -> Double { let v = max(0, min(1, v)); return v * v * (3 - 2 * v) }
    private static func mix(_ a: Double, _ b: Double, _ q: Double) -> Double { a + (b - a) * q }

    /// How far apart the hinge has it: shut 0, all of the way at a right angle; past that the open phone takes over.
    public static func shut(_ degrees: Double) -> Double { max(0, min(1, degrees / 88)) }
    public static func open(_ degrees: Double) -> Double { soft((degrees - 92) / 88) }

    /// On the folded phone: `q` 0 is the character, 1 its halves at the two edges. `side`: how large it stands there, `top`: where it begins.
    public func shut(_ isRight: Bool, _ q: Double, width: Double, side: Double, top: Double, margin: Double = 18) -> Place {
        let h = isRight ? right : left, q = max(0, min(1, q)), small = min(0.78 * side, (width - 2 * margin - 24) / (left.wide + right.wide))
        let at = (width - side) / 2 + (h.x0 + h.x1) / 2 * side, half = h.wide * small / 2
        return Place(x: Self.mix(at, isRight ? width - margin - half : margin + half, q), y: Self.mix(top + (h.y0 + h.y1) / 2 * side, top + side / 2, q), side: Self.mix(side, small, q))
    }

    /// On the open one: `q` 0 is close to the fold on both sides, 1 the middle of each page, as large as `room` allows.
    public func open(_ isRight: Bool, _ q: Double, fold: ClosedRange<Double>, pages: (left: Double, right: Double), y: Double, small: Double, room: CGSize) -> Place {
        let h = isRight ? right : left, q = max(0, min(1, q)), large = min(Double(room.height) / h.high, Double(room.width) / h.wide), from = min(small, large)
        let beside = isRight ? fold.upperBound + h.wide * from / 2 + 12 : fold.lowerBound - h.wide * from / 2 - 12
        return Place(x: Self.mix(beside, isRight ? pages.right : pages.left, q), y: y, side: Self.mix(from, large, q))
    }

    /// Where a point of the character's square lies then.
    public static func at(_ p: StrokePoint, of h: Half, _ place: Place) -> CGPoint {
        CGPoint(x: place.x + (p.x - (h.x0 + h.x1) / 2) * place.side, y: place.y + (p.y - (h.y0 + h.y1) / 2) * place.side)
    }
}

// MARK: - rain

public enum LearnFalling {
    /// Where the middle of a word that's `wide` comes down: `across` counts over all the ground there is, and no part of it is
    /// ever between two stretches, where the fold is.
    public static func x(_ across: Double, wide: Double, on ground: [ClosedRange<Double>]) -> Double {
        let free = ground.map { r -> (from: Double, long: Double) in (r.lowerBound + wide / 2, max(0, r.upperBound - r.lowerBound - wide)) }
        guard let first = free.first else { return 0 }
        var left = max(0, min(1, across)) * free.reduce(0) { $0 + $1.long }
        for f in free { if left <= f.long { return f.from + left }; left -= f.long }
        return free.last.map { $0.from + $0.long } ?? first.from
    }
    /// Somebody who doesn't want things to move sees it stand there, the same height for the same word.
    public static func stands(_ id: Int) -> Double { 0.24 + 0.52 * Double((id * 5) % 4) / 3 }
}
