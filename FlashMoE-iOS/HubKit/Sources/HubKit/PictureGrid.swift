/*
 * PictureGrid.swift — the gallery's sums: which picture is under the fingers, and what a pinch
 * does to how many there are across.
 */

import Foundation

public struct PictureGrid: Equatable, Sendable {
    public var across: Int
    public var width: Double
    public var gap: Double

    public init(across: Int, width: Double, gap: Double) { self.across = max(1, across); self.width = width; self.gap = gap }

    /// A picture's side.
    public var side: Double { max(1, (width - gap * Double(across - 1)) / Double(across)) }

    /// The picture at a point of the grid, or the nearest one when it's beside them all.
    public func index(x: Double, y: Double, count: Int) -> Int? {
        guard count > 0 else { return nil }
        let step = side + gap
        let col = min(across - 1, max(0, Int((x / step).rounded(.down)))), row = max(0, Int((y / step).rounded(.down)))
        return min(count - 1, row * across + col)
    }

    public enum Pinch: Equatable, Sendable {
        /// the grid is only drawn this much larger or smaller
        case scale(Double)
        /// as many as this across from here on
        case across(Int)
        /// one picture, by itself
        case one
    }

    /// `k`: how far the fingers went apart (over 1) or together since the grid was last laid out.
    /// `levels`: how many there can be across, from few to many.
    public static func pinch(_ k: Double, across: Int, levels: [Int]) -> Pinch {
        let i = levels.firstIndex(of: across) ?? 0
        if k > 1.45 { return i == 0 ? .one : .across(levels[i - 1]) }
        guard i + 1 < levels.count else { return .scale(k < 1 ? 1 - (1 - max(0, k)) * 0.2 : k) }
        return k < 0.7 ? .across(levels[i + 1]) : .scale(k)
    }
}
