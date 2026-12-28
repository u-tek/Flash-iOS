/*
 * ReadingPlace.swift — the paragraph at the top of the screen while you read a reply. When the
 * Duo opens or closes the lines break anew, so TurnsScroll goes back to that paragraph, not to
 * how far down the page was.
 */

import SwiftUI

@MainActor
final class ReadingPlace {
    struct Spot: Hashable { let reply: UUID; let block: Int }

    /// The paragraph at the top; nil in a question, or between turns.
    private(set) var now: Spot?
    private var width: CGFloat = 0
    /// the paragraph before the screen changed, and when that was
    private var before: Spot?
    private var changed = Date.distantPast

    func note(_ spot: Spot, isTop: Bool, width w: CGFloat) {
        if w != width {
            // opening can take several steps: the place is the one before the first
            if Date().timeIntervalSince(changed) > 1 { before = now }
            changed = Date()
            width = w
        }
        if isTop { now = spot } else if now == spot { now = nil }
    }

    /// The page has just become wider or narrower.
    var isTurned: Bool { Date().timeIntervalSince(changed) < 1.5 }

    /// Where it was before the change that's going on, or where it is.
    var kept: Spot? { isTurned ? before : now }
}

extension EnvironmentValues {
    @Entry var readingPlace: ReadingPlace? = nil
}

/// Tells the reading place when this paragraph is the one at the top.
struct NotesPlace: ViewModifier {
    let reply: UUID?
    let block: Int
    @Environment(\.readingPlace) private var place

    private struct Look: Equatable, Sendable { var isTop: Bool; var width: CGFloat }

    func body(content: Content) -> some View {
        if let reply, let place {
            let spot = ReadingPlace.Spot(reply: reply, block: block), gap = Theme.Space.l
            content
                .onGeometryChange(for: Look?.self) { g in
                    guard let page = g.bounds(of: .scrollView) else { return nil }
                    let y = page.minY + 8
                    return Look(isTop: y >= 0 && y < g.size.height + gap, width: page.width)
                } action: { l in
                    if let l { place.note(spot, isTop: l.isTop, width: l.width) }
                }
                .id(spot)
        } else {
            content
        }
    }
}
