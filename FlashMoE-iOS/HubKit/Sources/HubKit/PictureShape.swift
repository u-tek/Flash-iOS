/*
 * PictureShape.swift — the shapes a picture can be drawn in, and the size in pixels each one
 * comes to. A size is an area, not a side: a 16:9 picture at 1024 has as many pixels as a
 * 1024 × 1024 one, so it takes the same time and memory.
 */

import Foundation

public enum PictureShape: String, CaseIterable, Codable, Sendable, Identifiable {
    case square = "1:1"
    case classicTall = "3:4", tall = "2:3", phone = "9:16"
    case classicWide = "4:3", wide = "3:2", screen = "16:9"

    public var id: String { rawValue }

    /// Width divided by height.
    public var ratio: Double {
        let p = rawValue.split(separator: ":").compactMap { Double($0) }
        return p[0] / p[1]
    }

    /// Its size with about `side` × `side` pixels, never more.
    public func size(_ side: Int) -> PictureSize { PictureSize.fitting(width: ratio, height: 1, side: side) }

    /// The shape nearest a picture's own.
    public static func nearest(width: Double, height: Double) -> PictureShape {
        guard width > 0, height > 0 else { return .square }
        let r = log(width / height)
        return allCases.min { abs(log($0.ratio) - r) < abs(log($1.ratio) - r) } ?? .square
    }
}

public struct PictureSize: Equatable, Hashable, Codable, Sendable {
    public var width: Int
    public var height: Int
    public init(_ width: Int, _ height: Int) { self.width = width; self.height = height }

    /// "1024x768", as the picture engines take it.
    public var name: String { "\(width)x\(height)" }
    /// "1024 × 768"
    public var text: String { "\(width) × \(height)" }
    public var ratio: Double { Double(width) / Double(max(1, height)) }

    /// Reads "1024x768" or "1024 × 768".
    public init?(_ text: String) {
        let p = text.lowercased().split { $0 == "x" || $0 == "×" }.map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard p.count == 2, let w = p[0], let h = p[1], w > 0, h > 0 else { return nil }
        self.init(w, h)
    }

    /// The models draw in blocks of 16 pixels; 32 keeps the picture whole for all of them.
    static let step = 32

    /// The size with these proportions and about `side` × `side` pixels, never more. Nothing
    /// longer than 1:3, which the models can't draw well.
    public static func fitting(width: Double, height: Double, side: Int) -> PictureSize {
        guard width > 0, height > 0, side > 0 else { return PictureSize(max(step, side), max(step, side)) }
        let ratio = min(3, max(1.0 / 3, width / height)), area = Double(side * side)
        func round(_ v: Double) -> Int { max(1, Int((v / Double(step)).rounded())) * step }
        var w = round((area * ratio).squareRoot()), h = round((area / ratio).squareRoot())
        while w * h > side * side {
            // the side that is furthest over its share gives way
            if Double(w) / Double(h) > ratio { w -= step } else { h -= step }
        }
        return PictureSize(max(step, w), max(step, h))
    }

    /// The size asked for, or the nearest one with its proportions that has between
    /// `least` × `least` and `most` × `most` pixels.
    public static func allowed(_ asked: PictureSize, least: Int = 512, most: Int = 1024) -> PictureSize {
        let side = (Double(asked.width) * Double(asked.height)).squareRoot()
        return fitting(width: Double(asked.width), height: Double(asked.height),
                       side: min(most, max(least, Int(side.rounded()))))
    }
}
