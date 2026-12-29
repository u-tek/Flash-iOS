/*
 * StrokeShapes.swift — how characters are written: each stroke's outline to fill and its middle line, in order. The
 * file is made by tools/language/strokes/strokes.py and downloaded; its licence is inside it. A character is read when it's
 * asked for, so the file can stay on the disk (Data(contentsOf: url, options: .mappedIfSafe)).
 *
 *     let strokes = try StrokeBook(data), rain = strokes["雨"]!
 *     for s in rain.strokes { path(s.outline) }     // points from 0 to 1, down is more: times the size of the square
 *     rain.dots                                     // which of them are a dot 丶
 */

import Foundation

public struct StrokePoint: Hashable, Sendable {
    /// From the left and from the top of the square the character stands in: 0 to 1.
    public var x: Double, y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }

    func distance(_ o: StrokePoint) -> Double { ((x - o.x) * (x - o.x) + (y - o.y) * (y - o.y)).squareRoot() }
    static func + (a: StrokePoint, b: StrokePoint) -> StrokePoint { .init(a.x + b.x, a.y + b.y) }
    static func - (a: StrokePoint, b: StrokePoint) -> StrokePoint { .init(a.x - b.x, a.y - b.y) }
    static func * (a: StrokePoint, k: Double) -> StrokePoint { .init(a.x * k, a.y * k) }
}

/// A step of an outline, named as a path's are.
public enum StrokeStep: Hashable, Sendable {
    case move(StrokePoint)
    case line(StrokePoint)
    case quad(StrokePoint, control: StrokePoint)
    case curve(StrokePoint, control1: StrokePoint, control2: StrokePoint)
    case close

    /// Where it ends.
    var end: StrokePoint? {
        switch self {
        case .move(let p), .line(let p), .quad(let p, _), .curve(let p, _, _): p
        case .close: nil
        }
    }
}

public struct Stroke: Hashable, Sendable {
    /// To fill.
    public let outline: [StrokeStep]
    /// Down the middle, from where the pen is set down to where it's lifted.
    public let middle: [StrokePoint]
    /// A dot that falls to the right, 丶.
    public let isDot: Bool

    /// The box round it.
    public var bounds: (low: StrokePoint, high: StrokePoint) {
        let p = outline.compactMap(\.end), x = p.map(\.x), y = p.map(\.y)
        return (StrokePoint(x.min() ?? 0, y.min() ?? 0), StrokePoint(x.max() ?? 0, y.max() ?? 0))
    }
    /// How wide a line along the middle has to be to cover the stroke: draw that line through the outline, trimmed, and it's written.
    public var width: Double {
        let line = Self.along(middle, 40)
        return 2 * (outline.compactMap(\.end).map { p in line.map { $0.distance(p) }.min() ?? 0 }.max() ?? 0) + 0.02
    }
    public var length: Double { Self.length(middle) }

    // MARK: lines

    static func length(_ p: [StrokePoint]) -> Double { zip(p, p.dropFirst()).reduce(0) { $0 + $1.0.distance($1.1) } }

    /// A line as `count` points the same way apart.
    static func along(_ p: [StrokePoint], _ count: Int) -> [StrokePoint] {
        guard let first = p.first, count > 1 else { return [] }
        let all = length(p)
        guard all > 0 else { return [StrokePoint](repeating: first, count: count) }
        var out: [StrokePoint] = [], i = 0, gone = 0.0
        for k in 0..<count {
            let at = all * Double(k) / Double(count - 1)
            while i < p.count - 2, gone + p[i].distance(p[i + 1]) < at { gone += p[i].distance(p[i + 1]); i += 1 }
            let d = p[i].distance(p[i + 1]), f = d > 0 ? min(1, max(0, (at - gone) / d)) : 0
            out.append(p[i] + (p[i + 1] - p[i]) * f)
        }
        return out
    }
}

public struct StrokeCharacter: Hashable, Sendable, Identifiable {
    public let character: Character
    /// In the order they're written.
    public let strokes: [Stroke]
    public var id: Character { character }
    /// Which strokes are dots, counted from 0.
    public var dots: [Int] { strokes.indices.filter { strokes[$0].isDot } }

    public init(_ character: Character, _ strokes: [Stroke]) { self.character = character; self.strokes = strokes }
}

/// The downloaded file.
public struct StrokeBook: Sendable {
    public struct About: Codable, Hashable, Sendable {
        public var name: String, made: String, count: Int, changed: String, credit: String, source: String, licenceName: String, licence: String
    }
    public enum Trouble: Error, Hashable, Sendable { case notStrokes, broken }

    /// Where it's from, how it was changed, and the whole licence, to be shown on the credits page.
    public let about: About
    public var count: Int { about.count }
    private let data: Data, index: Int, body: Int

    public init(_ data: Data) throws {
        let d = data.startIndex == 0 ? data : Data(data)
        guard d.count > 9, d.prefix(5).elementsEqual([0x53, 0x54, 0x52, 0x4B, 1]) else { throw Trouble.notStrokes }
        let n = Self.number(d, 5)
        guard n > 0, 9 + n <= d.count, let a = try? JSONDecoder().decode(About.self, from: d.subdata(in: 9..<(9 + n))), a.count >= 0, a.count <= (d.count - 9 - n) / 8 else { throw Trouble.broken }
        self.data = d; about = a; index = 9 + n; body = 9 + n + a.count * 8
    }

    private static func number(_ d: Data, _ i: Int) -> Int { Int(d[i]) | Int(d[i + 1]) << 8 | Int(d[i + 2]) << 16 | Int(d[i + 3]) << 24 }

    /// Nil: it isn't in there.
    private func place(_ c: Character) -> Int? {
        guard c.unicodeScalars.count == 1, let u = c.unicodeScalars.first.map({ Int($0.value) }) else { return nil }
        var a = 0, b = about.count
        while a < b {
            let m = (a + b) / 2, v = Self.number(data, index + m * 8)
            if v == u { return body + Self.number(data, index + m * 8 + 4) }
            if v < u { a = m + 1 } else { b = m }
        }
        return nil
    }
    public func has(_ c: Character) -> Bool { place(c) != nil }
    /// Every character in it.
    public var all: [Character] { (0..<about.count).compactMap { Unicode.Scalar(UInt32(Self.number(data, index + $0 * 8))).map(Character.init) } }

    public subscript(_ c: Character) -> StrokeCharacter? {
        guard let at = place(c) else { return nil }
        var r = Reader(data: data, at: at)
        guard let n = r.number(), (1...80).contains(n) else { return nil }
        var out: [Stroke] = []
        for _ in 0..<n { guard let s = r.stroke() else { return nil }; out.append(s) }
        return StrokeCharacter(c, out)
    }

    private struct Reader {
        let data: Data
        var at: Int
        mutating func byte() -> Int? { guard at < data.count else { return nil }; defer { at += 1 }; return Int(data[at]) }
        mutating func number() -> Int? {
            var n = 0, shift = 0
            while shift < 35, let b = byte() { n |= (b & 127) << shift; if b < 128 { return n }; shift += 7 }
            return nil
        }
        mutating func step() -> Int? { number().map { $0 & 1 == 0 ? $0 / 2 : -($0 + 1) / 2 } }
        mutating func stroke() -> Stroke? {
            guard let flags = byte(), let runs = number(), runs < 500 else { return nil }
            var x = 0, y = 0, out: [StrokeStep] = [], line: [StrokePoint] = []
            func point(_ r: inout Reader) -> StrokePoint? {
                guard let a = r.step(), let b = r.step() else { return nil }
                x += a; y += b
                return StrokePoint(Double(x) / 1024, Double(y) / 1024)
            }
            for _ in 0..<runs {
                guard let h = number(), h >> 3 < 2000 else { return nil }
                for _ in 0..<(h >> 3) {
                    switch h & 7 {
                    case 0: guard let p = point(&self) else { return nil }; out.append(.move(p))
                    case 1: guard let p = point(&self) else { return nil }; out.append(.line(p))
                    case 2: guard let c = point(&self), let p = point(&self) else { return nil }; out.append(.quad(p, control: c))
                    case 3: guard let c = point(&self), let e = point(&self), let p = point(&self) else { return nil }; out.append(.curve(p, control1: c, control2: e))
                    case 4: out.append(.close)
                    default: return nil
                    }
                }
            }
            x = 0; y = 0
            guard let n = number(), (2...200).contains(n) else { return nil }
            for _ in 0..<n { guard let p = point(&self) else { return nil }; line.append(p) }
            return Stroke(outline: out, middle: line, isDot: flags & 1 == 1)
        }
    }
}
