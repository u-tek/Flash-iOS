/*
 * Fold.swift — the iPhone Duo's fold as plain numbers: the two halves of a page, where something
 * goes that would lie on the fold, where the border between two things stands, and how many
 * columns a grid has. Nothing in here knows the phone: Hub/Duo asks it where the fold is and lays
 * the app out with these. Flat, shut, another phone, or too small to split: there is no fold, and
 * everything stays where it is.
 */

import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public struct Fold: Equatable, Sendable {
    public enum Way: Equatable, Sendable {
        case none
        /// upright, down the middle: left and right
        case book
        /// lying, across the middle: above and below
        case laptop
    }

    /// What a thing on the page is for: Apple puts what you touch on the half that lies on the table.
    public enum Use: Equatable, Sendable { case controls, looks }

    public enum Half: Equatable, Sendable {
        /// left of the fold, or above it
        case first
        /// right of it, or below it
        case second
    }

    public let way: Way
    /// The strip to keep free, the fold in the middle of it, in the coordinates of whoever asked.
    public let frame: CGRect
    /// The window's own fold on a phone that reads from right to left: `frame` counts from the left,
    /// but a view lays itself out from its right. `seen` turns it round, so nobody else has to know.
    public let isMirrored: Bool

    /// Nothing smaller than this gets a page of its own on one side.
    public static let least = CGSize(width: 260, height: 200)

    public static let none = Fold(way: .none, frame: .zero)

    private init(way: Way, frame: CGRect, isMirrored: Bool = false) { self.way = way; self.frame = frame; self.isMirrored = isMirrored }

    /// What the phone says: the strip, and whether it's folded there now (flat, the strip is still told).
    public init(_ strip: CGRect?, isActive: Bool, isMirrored: Bool = false) {
        guard isActive, let s = strip, s.width > 0 || s.height > 0, s.width != s.height else { self = .none; return }
        self.init(way: s.height > s.width ? .book : .laptop, frame: s, isMirrored: isMirrored)
    }

    public var isOn: Bool { way != .none }

    /// The fold for a view that stands at `view` (in the coordinates this one is in), in that view's
    /// own ones, from its leading edge. Only its place across the fold counts, so neither scrolling
    /// along it nor the keyboard changes anything.
    ///
    /// `stage`: where the app's pages stand. A page on its way in or out hangs over the stage's side:
    /// it's taken to be where it stands when it's there, or it would be laid out anew on the way.
    public func seen(from view: CGRect, on stage: CGRect? = nil) -> Fold {
        switch way {
        case .none: return .none
        case .book:
            var x = view.minX
            if let s = stage, view.width >= s.width * 0.8, view.width <= s.width + 1 { x = max(s.minX, min(x, s.maxX - view.width)) }
            guard view.width > 0, frame.maxX > x, frame.minX < x + view.width else { return .none }
            let at = isMirrored ? x + view.width - frame.maxX : frame.minX - x
            return Fold(way: way, frame: CGRect(x: at, y: 0, width: frame.width, height: frame.height))
        case .laptop:
            guard view.height > 0, frame.maxY > view.minY, frame.minY < view.maxY else { return .none }
            return Fold(way: way, frame: CGRect(x: 0, y: frame.minY - view.minY, width: frame.width, height: frame.height))
        }
    }

    /// The same fold for something with a margin of its own around it: the margin may lie on the
    /// strip, what's in it may not.
    public func thinner(by margin: CGFloat) -> Fold {
        guard isOn, margin > 0 else { return self }
        let by = min(margin, (way == .book ? frame.width : frame.height) / 2)
        return Fold(way: way, frame: way == .book ? frame.insetBy(dx: by, dy: 0) : frame.insetBy(dx: 0, dy: by), isMirrored: isMirrored)
    }

    // MARK: the halves

    public struct Sides: Equatable, Sendable {
        public let way: Way
        public let first: CGRect
        public let second: CGRect

        public subscript(_ h: Half) -> CGRect { h == .first ? first : second }

        /// Where something goes that's for this: the right half of the book, the lower half of the
        /// laptop, but what's looked at stands on its upper one.
        public func side(for use: Use) -> CGRect { self[Fold.half(for: use, way)] }
    }

    public static func half(for use: Use, _ way: Way) -> Half { way == .laptop && use == .looks ? .first : .second }

    /// What `room` has left on either side of the strip; nothing where it doesn't reach.
    private func cut(_ room: CGRect) -> Sides {
        if way == .laptop {
            let a = min(room.maxY, max(room.minY, frame.minY)), b = min(room.maxY, max(room.minY, frame.maxY))
            return Sides(way: way, first: CGRect(x: room.minX, y: room.minY, width: room.width, height: a - room.minY),
                         second: CGRect(x: room.minX, y: b, width: room.width, height: room.maxY - b))
        }
        let a = min(room.maxX, max(room.minX, frame.minX)), b = min(room.maxX, max(room.minX, frame.maxX))
        return Sides(way: way, first: CGRect(x: room.minX, y: room.minY, width: a - room.minX, height: room.height),
                     second: CGRect(x: b, y: room.minY, width: room.maxX - b, height: room.height))
    }

    private func length(_ r: CGRect) -> CGFloat { way == .laptop ? r.height : r.width }

    /// The two halves of a page. Nil when the fold isn't in it, or a half would be too small to use.
    public func sides(of room: CGRect, least: CGSize = Fold.least) -> Sides? {
        guard isOn else { return nil }
        let s = cut(room), need = way == .laptop ? least.height : least.width
        guard length(s.first) >= need, length(s.second) >= need else { return nil }
        return s
    }

    /// Two things side by side (or one above the other): how much of `room` one of them has when the
    /// border between them stands on the fold, its half of the strip included. Nil: leave it.
    public func half(_ h: Half, of room: CGRect, least: CGSize = Fold.least) -> CGFloat? {
        guard sides(of: room, least: least) != nil else { return nil }
        switch (way, h) {
        case (.laptop, .first): return frame.midY - room.minY
        case (.laptop, .second): return room.maxY - frame.midY
        case (_, .first): return frame.midX - room.minX
        case (_, .second): return room.maxX - frame.midX
        }
    }

    // MARK: something that floats

    /// The part of `room` that `box` may use. All of it when it doesn't touch the fold where it is;
    /// else one side: the one nearest to `near` (what it belongs to), or the one for its use, or
    /// the other when it doesn't fit there. When it fits on neither it stays.
    /// `least`: how small it can be made. Unsaid, it may get narrower but not lower.
    public func room(for box: CGRect, in room: CGRect, use: Use = .controls, near: CGPoint? = nil, least: CGSize? = nil) -> CGRect {
        guard touches(box) else { return room }
        let s = cut(room)
        let need = way == .laptop ? least?.height ?? box.height : least?.width ?? min(box.width, Fold.least.width)
        var first = Fold.half(for: use, way)
        if let p = near { first = way == .laptop ? (p.y < frame.midY ? .first : .second) : (p.x < frame.midX ? .first : .second) }
        for h in [first, first == .first ? Half.second : .first] where length(s[h]) >= need && length(s[h]) > 0 { return s[h] }
        return room
    }

    public func touches(_ box: CGRect) -> Bool {
        switch way {
        case .none: return false
        case .book: return box.minX < frame.maxX && box.maxX > frame.minX
        case .laptop: return box.minY < frame.maxY && box.maxY > frame.minY
        }
    }

    // MARK: a grid

    /// A grid with as many columns left of the fold as right of it, all as wide, and nothing on it.
    public struct Columns: Equatable, Sendable {
        /// on each side
        public let each: Int
        public let width: CGFloat
        /// kept free at the grid's two ends, so that both sides are as wide
        public let leading: CGFloat
        public let trailing: CGFloat
        /// between the two middle columns
        public let middle: CGFloat

        /// The thing at a point of the grid when they're all as high as wide, or the nearest one.
        public func index(x: CGFloat, y: CGFloat, count: Int, gap: CGFloat) -> Int? {
            guard count > 0 else { return nil }
            let step = width + gap, right = leading + step * CGFloat(each) - gap + middle, isRight = x > right - middle / 2
            let col = min(each - 1, max(0, Int(((x - (isRight ? right : leading)) / step).rounded(.down)))) + (isRight ? each : 0)
            return min(count - 1, max(0, Int((y / step).rounded(.down))) * each * 2 + col)
        }
    }

    /// `least`: the narrowest a column gets. `count`: how many there are flat, when that's fixed; an
    /// odd number gets one more. Nil: the grid isn't on the fold.
    public func columns(across room: CGRect, least: CGFloat = 0, count: Int? = nil, gap: CGFloat) -> Columns? {
        guard way == .book, let s = sides(of: room, least: CGSize(width: max(1, least), height: 0)) else { return nil }
        let side = min(s.first.width, s.second.width)
        let each = max(1, count.map { ($0 + 1) / 2 } ?? Int(((side + gap) / max(1, least + gap)).rounded(.down)))
        let width = (side - gap * CGFloat(each - 1)) / CGFloat(each)
        guard width > 0 else { return nil }
        return Columns(each: each, width: width, leading: s.first.width - side, trailing: s.second.width - side, middle: frame.width)
    }
}

/// How far the phone is open, for things that move with the hinge. Never for where things go: that's
/// the fold's.
public struct Hinge: Equatable, Sendable {
    /// 180 is flat, 0 is shut
    public let degrees: Double
    /// somewhere between the two
    public let isPartly: Bool

    public static let flat = Hinge(degrees: 180, isPartly: false)

    private init(degrees: Double, isPartly: Bool) { self.degrees = degrees; self.isPartly = isPartly }

    /// Half degrees are fine enough to look smooth, and spare a drawing for every tremble.
    public init(partly degrees: Double) {
        self.init(degrees: (min(180, max(0, degrees)) * 2).rounded() / 2, isPartly: true)
    }

    /// 0 flat, 1 shut
    public var bend: Double { 1 - degrees / 180 }
}
