/*
 * LearnShapes.swift — the teacher of the Learn page, as a shape: a line of 18 points, each with its own half width. A drop,
 * a tilde, a line under a word, one through it, a ring around it: all have the same number of points, so she turns from one
 * into the other. The page only fills the outline.
 */

import Foundation

public struct LearnShape: Hashable, Sendable {
    public struct Point: Hashable, Sendable {
        public var x, y, w: Double
        public init(_ x: Double, _ y: Double, _ w: Double) { self.x = x; self.y = y; self.w = w }
    }
    public static let count = 18
    public var points: [Point]

    public init(_ f: (Double) -> Point) { points = (0..<Self.count).map { f(Double($0) / Double(Self.count - 1)) } }

    // MARK: the shapes

    /// The dot of 雨: thin where the brush comes down, round where it stops.
    public static func drop(_ x: Double, _ y: Double, _ size: Double) -> LearnShape {
        let s = size * 1.14, round = 0.185, turn = 0.771
        return LearnShape { u in
            let t = 1 - pow(1 - u, 1.8), v = 1 - t
            let w = t < turn ? 0.035 + (round - 0.035) * pow(sin(.pi / 2 * t / turn), 1.15) : round * (max(0, 1 - pow((t - turn) / (1 - turn), 2))).squareRoot()
            return Point(x + s * (-0.36 * v * v + 0.08 * t * v + 0.36 * t * t), y + s * (-0.17 * v * v - 0.24 * t * v + 0.19 * t * t), s * w)
        }
    }

    public static func tilde(_ x: Double, _ y: Double, _ size: Double) -> LearnShape {
        LearnShape { u in Point(x + size * (-0.52 + 1.04 * u), y - size * 0.17 * sin(2 * .pi * (0.94 * u + 0.03)), size * (0.035 + 0.075 * sin(.pi * u))) }
    }

    /// Under a word. `dy`: how far below it.
    public static func under(_ x: Double, _ y: Double, _ width: Double, _ height: Double, dy: Double = 4) -> LearnShape {
        LearnShape { u in Point(x - 3 + (width + 6) * u, y + height + dy + 2.2 * sin(1.7 * .pi * u), 1.3 + 2.3 * sin(.pi * (0.12 + 0.8 * u))) }
    }

    /// Through a word that was wrong.
    public static func strike(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> LearnShape {
        LearnShape { u in Point(x + 2 + (width - 4) * u, y + height * (0.92 - 0.8 * u) + 3 * sin(.pi * u), 1.2 + 2.8 * sin(.pi * (0.15 + 0.7 * u))) }
    }

    /// Around what's right.
    public static func ring(_ x: Double, _ y: Double, _ width: Double, _ height: Double, pad: Double = 14) -> LearnShape {
        let rx = width / 2 + pad, ry = height / 2 + 0.7 * pad, cx = x + width / 2, cy = y + height / 2
        return LearnShape { u in
            let a = -0.62 * .pi - 2.16 * .pi * u, k = 1 - 0.05 * (1 - u) + 0.05 * u
            return Point(cx + rx * k * cos(a), cy + ry * k * sin(a), 1.2 + 3.6 * sin(.pi * (0.1 + 0.62 * u)))
        }
    }

    /// Any line, such as a stroke of a character or the course of a voice, spread evenly over the points.
    public static func along(_ line: [(x: Double, y: Double)], width: Double) -> LearnShape {
        guard line.count > 1 else { let p = line.first ?? (0, 0); return LearnShape { _ in Point(p.x, p.y, width) } }
        var far = [0.0]
        for (a, b) in zip(line, line.dropFirst()) { far.append(far.last! + hypot(b.x - a.x, b.y - a.y)) }
        return LearnShape { u in
            let at = far.last! * u, i = min(line.count - 1, max(1, far.firstIndex { $0 >= at } ?? line.count - 1))
            let step = far[i] - far[i - 1], f = step == 0 ? 0 : (at - far[i - 1]) / step
            return Point(line[i - 1].x + (line[i].x - line[i - 1].x) * f, line[i - 1].y + (line[i].y - line[i - 1].y) * f, width * (0.45 + 0.55 * sin(.pi * (0.12 + 0.76 * u))))
        }
    }

    // MARK: turning into another

    public func mixed(_ to: LearnShape, _ part: Double) -> LearnShape {
        var out = self
        for i in points.indices where to.points.indices.contains(i) {
            let a = points[i], b = to.points[i]
            out.points[i] = Point(a.x + (b.x - a.x) * part, a.y + (b.y - a.y) * part, max(0.3, a.w + (b.w - a.w) * part))
        }
        return out
    }

    public var middle: (x: Double, y: Double) {
        let n = Double(max(1, points.count))
        return (points.reduce(0) { $0 + $1.x } / n, points.reduce(0) { $0 + $1.y } / n)
    }

    /// The line around her: along one side, back along the other.
    public var outline: [(x: Double, y: Double)] {
        guard points.count > 1 else { return [] }
        var one: [(x: Double, y: Double)] = [], other = one
        for i in points.indices {
            let a = points[max(0, i - 1)], b = points[min(points.count - 1, i + 1)], p = points[i]
            let long = max(0.0001, hypot(b.x - a.x, b.y - a.y)), nx = -(b.y - a.y) / long, ny = (b.x - a.x) / long, w = max(0.4, p.w)
            one.append((p.x + nx * w, p.y + ny * w)); other.append((p.x - nx * w, p.y - ny * w))
        }
        return one + other.reversed()
    }
}

extension LearnShape: CustomStringConvertible {
    public var description: String { "\(Int(middle.x)),\(Int(middle.y))" }
}
