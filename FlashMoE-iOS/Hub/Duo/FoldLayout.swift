/*
 * FoldLayout.swift — the pieces that keep clear of the iPhone Duo's fold: something that floats
 * (`clearOfFold`), two things beside each other (`TwoSides`) and a grid (`FoldGrid`). With no
 * fold each of them is what it stands for: a frame, the layout it was given, a LazyVGrid. The
 * same views only get other places, so what's typed, the cursor and the scrolling stay as they are.
 */

import SwiftUI
import HubKit

private struct MovesWithFold<V: Equatable>: ViewModifier {
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View { content.animation(reduceMotion ? nil : Theme.Motion.page, value: value) }
}

extension View {
    /// Out of the fold's way and back, when `value` changes. With Reduce Motion it's there at once.
    func movesWithFold<V: Equatable>(_ value: V) -> some View { modifier(MovesWithFold(value: value)) }
}

// MARK: - what floats

extension View {
    /// Instead of `.frame(maxWidth: .infinity, maxHeight: .infinity, alignment:)`: the same, but
    /// what would lie on the fold goes to one side of it, narrower if it has to. That's the right
    /// one of a book and the lower one of a laptop; `.looks`, for what isn't touched, goes to its
    /// upper one.
    /// - margin: the padding it has left and right already; that may lie on the fold.
    /// - near: what it belongs to, in the coordinates of what it's in: it goes to that side.
    /// - least: how small it can be made. Unsaid, it may get narrower but not lower.
    /// - tall: false for something in a column: only as high as it is, like `.frame(maxWidth: .infinity, alignment:)`.
    ///   It goes to a side of a book, and stays where it is on a laptop.
    /// - flat: it has its side on the open phone as well when it lies flat.
    func clearOfFold(_ use: Fold.Use = .controls, at place: UnitPoint = .bottom, margin: CGFloat = 0,
                     near: CGPoint? = nil, least: CGSize? = nil, tall: Bool = true, flat: Bool = false) -> some View {
        modifier(ClearOfFold(use: use, place: place, margin: margin, near: near, least: least, fillsHeight: tall, flat: flat))
    }

    /// Instead of `.readableWidth()`, for a bar or a player on a page as wide as the screen.
    func readableOffFold(_ width: CGFloat = Theme.Size.readableWidth, margin: CGFloat = 0, near: CGPoint? = nil, flat: Bool = false) -> some View {
        frame(maxWidth: width).clearOfFold(at: .center, margin: margin, near: near, tall: false, flat: flat)
    }
}

private struct ClearOfFold: ViewModifier {
    let use: Fold.Use
    let place: UnitPoint
    let margin: CGFloat
    let near: CGPoint?
    let least: CGSize?
    let fillsHeight: Bool
    let flat: Bool
    @State private var here = Fold.none

    func body(content: Content) -> some View {
        OffFold(fold: here.way == .book ? here.thinner(by: margin) : here, use: use, place: place, near: near, least: least, fillsHeight: fillsHeight) { content }
            // only as high as it is, it can't go above or below a lying fold; and in a page that
            // scrolls, where that is changes with every step
            .fromFold(Fold.self, flat: flat, { [fillsHeight] own, _ in own.way == .book || fillsHeight ? own : .none }, to: { here = $0 })
            .movesWithFold(here)
    }
}

/// A frame that's as large as it may be, with one view at a place in it, but not on the fold.
private struct OffFold: Layout {
    let fold: Fold
    let use: Fold.Use
    let place: UnitPoint
    let near: CGPoint?
    let least: CGSize?
    let fillsHeight: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        var size = CGSize.zero
        for v in subviews {
            let s = v.sizeThatFits(proposal)
            size.width = max(size.width, s.width); size.height = max(size.height, s.height)
        }
        let height = fillsHeight ? proposal.height ?? 0 : 0
        guard fold.isOn, !fillsHeight, let w = proposal.width, w.isFinite else {
            return CGSize(width: max(size.width, proposal.width ?? 0), height: max(size.height, height))
        }
        // on one side it's narrower, and may be higher for it
        let whole = CGSize(width: max(w, size.width), height: size.height)
        for v in subviews { size.height = max(size.height, v.sizeThatFits(ProposedViewSize(width: spot(v, in: whole).width, height: proposal.height)).height) }
        return CGSize(width: whole.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for v in subviews {
            guard fold.isOn else {
                v.place(at: CGPoint(x: bounds.minX + bounds.width * place.x, y: bounds.minY + bounds.height * place.y), anchor: place, proposal: proposal)
                continue
            }
            let r = spot(v, in: bounds.size)
            v.place(at: CGPoint(x: bounds.minX + r.minX + r.width * place.x, y: bounds.minY + r.minY + r.height * place.y),
                    anchor: place, proposal: ProposedViewSize(width: r.width, height: fillsHeight ? r.height : proposal.height))
        }
    }

    /// The part of it the view gets.
    private func spot(_ v: LayoutSubview, in size: CGSize) -> CGRect {
        let all = CGRect(origin: .zero, size: size), s = v.sizeThatFits(ProposedViewSize(size))
        let box = CGRect(x: (size.width - s.width) * place.x, y: (size.height - s.height) * place.y, width: s.width, height: s.height)
        return fold.room(for: box, in: all, use: use, near: near, least: least)
    }
}

extension GeometryProxy {
    /// For a column in a page that scrolls: how far in from the left it begins to be on the right
    /// side of the fold. 0 with none. `margin` is the column's own.
    func pastFold(_ fold: Fold, margin: CGFloat) -> CGFloat {
        let own = sees(fold)
        guard own.way == .book, let s = own.thinner(by: margin).sides(of: room) else { return 0 }
        return s.second.minX
    }
}

// MARK: - two sides

/// Two things that belong together: one on either side of the fold, both as large as their side
/// allows, and the way `flat` has them when there's none (or when a side would be too small).
///
///     TwoSides(AnyLayout(HStackLayout(spacing: Theme.Space.xxl))) { way in
///         Picture().frame(width: way == .none ? 420 : nil)
///     } second: { way in
///         Settings()
///     }
///
/// Both are told how it's folded, so that a width of their own goes when they have a side.
/// `open`: they have their sides on the open phone as well when it lies flat.
struct TwoSides<First: View, Second: View>: View {
    private let flat: AnyLayout
    /// one above the other when it's folded like a laptop; else that leaves it as it is
    private let laptop: Bool
    private let open: Bool
    /// they meet on the fold itself, for pages with a colour of their own; else the strip stays free
    private let meets: Bool
    private let place: UnitPoint
    private let least: CGSize
    private let first: (Fold.Way) -> First
    private let second: (Fold.Way) -> Second
    /// none unless it's split
    @State private var here = Fold.none

    init(_ flat: AnyLayout = AnyLayout(HStackLayout(spacing: 0)), laptop: Bool = false, open: Bool = false, meets: Bool = false, at place: UnitPoint = .center,
         least: CGSize = Fold.least, @ViewBuilder first: @escaping (Fold.Way) -> First, @ViewBuilder second: @escaping (Fold.Way) -> Second) {
        self.flat = flat
        self.laptop = laptop
        self.open = open
        self.meets = meets
        self.place = place
        self.least = least
        self.first = first
        self.second = second
    }

    var body: some View {
        // AnyLayout, so that both keep their state when it changes
        let layout = here.isOn ? AnyLayout(FoldHalves(fold: here, meets: meets, place: place)) : flat
        layout {
            first(here.way).layoutValue(key: SideKey.self, value: .first)
            second(here.way).layoutValue(key: SideKey.self, value: .second)
        }
        .fromFold(Fold.self, flat: open, { [laptop, least] own, size in
            (own.way == .book || laptop) && own.sides(of: CGRect(origin: .zero, size: size), least: least) != nil ? own : .none
        }, to: { here = $0 })
        .movesWithFold(here)
    }
}

private struct SideKey: LayoutValueKey { static let defaultValue = Fold.Half.first }

private struct FoldHalves: Layout {
    let fold: Fold
    let meets: Bool
    let place: UnitPoint

    private func half(_ h: Fold.Half, of size: CGSize) -> CGRect {
        let all = CGRect(origin: .zero, size: size)
        return (meets ? fold.thinner(by: .infinity) : fold).sides(of: all, least: .zero)?[h] ?? all
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? fold.frame.maxX
        if fold.way == .laptop, let height = proposal.height { return CGSize(width: width, height: height) }
        // as high as the higher one, like a row; or, one above the other, as the lower one ends
        var height: CGFloat = 0
        for v in subviews {
            let h = v[SideKey.self]
            if fold.way == .laptop {
                let own = v.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
                height = max(height, h == .first ? fold.frame.maxY : fold.frame.maxY + own)
            } else {
                let w = half(h, of: CGSize(width: width, height: 1)).width
                height = max(height, v.sizeThatFits(ProposedViewSize(width: w, height: proposal.height)).height)
            }
        }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for v in subviews {
            let r = half(v[SideKey.self], of: bounds.size)
            v.place(at: CGPoint(x: bounds.minX + r.minX + r.width * place.x, y: bounds.minY + r.minY + r.height * place.y),
                    anchor: place, proposal: ProposedViewSize(r.size))
        }
    }
}

// MARK: - a grid

/// A LazyVGrid with as many columns on one side of the fold as on the other, all as wide, also on
/// the open phone when it lies flat. `least` is the narrowest a column gets then; `count` is how many
/// there are without a fold, when that's fixed.
struct FoldGrid<Content: View>: View {
    private let columns: [GridItem]
    private let least: CGFloat
    private let count: Int?
    private let gap: CGFloat
    private let alignment: HorizontalAlignment
    private let rows: CGFloat?
    private let parted: (Fold.Columns?) -> Void
    private let content: Content
    @State private var split: Fold.Columns?

    /// `gap` is the one between its columns, `spacing` the one between its rows. `parted` hears
    /// how it's split, for a page that has to know which thing is where.
    init(columns: [GridItem], least: CGFloat = 0, count: Int? = nil, gap: CGFloat, alignment: HorizontalAlignment = .center,
         spacing: CGFloat? = nil, parted: @escaping (Fold.Columns?) -> Void = { _ in }, @ViewBuilder content: () -> Content) {
        self.columns = columns
        self.least = least
        self.count = count
        self.gap = gap
        self.alignment = alignment
        self.rows = spacing
        self.parted = parted
        self.content = content()
    }

    var body: some View {
        LazyVGrid(columns: split.map { $0.items(gap: gap, as: columns.first?.alignment) } ?? columns, alignment: alignment, spacing: rows) { content }
            .padding(.leading, split?.leading ?? 0)
            .padding(.trailing, split?.trailing ?? 0)
            .fromFold(Fold.Columns?.self, flat: true, { [least, count, gap] own, size in
                own.columns(across: CGRect(origin: .zero, size: size), least: least, count: count, gap: gap)
            }, to: { split = $0; parted($0) })
            .movesWithFold(split)
    }
}

extension Fold.Columns {
    /// For a LazyVGrid, with `leading` and `trailing` as its padding.
    func items(gap: CGFloat, as alignment: Alignment? = nil) -> [GridItem] {
        (0..<each * 2).map { GridItem(.fixed(width), spacing: $0 == each - 1 ? middle : gap, alignment: alignment) }
    }
}
