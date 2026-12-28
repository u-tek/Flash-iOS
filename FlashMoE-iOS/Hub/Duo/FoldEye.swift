/*
 * FoldEye.swift — where the iPhone Duo is folded, and how far it's open: the only file that asks
 * iOS for it. Everything else reads `\.fold` from the environment and lays itself out with
 * HubKit's Fold (FoldLayout.swift has the pieces). Flat, shut, on another phone, before iOS 27.1
 * and built with an Xcode that doesn't know the Duo: there is no fold, and nothing moves.
 *
 * The interfaces came with Xcode 27.1. The compiler's version can't tell 27.0 from 27.1, so the
 * SDK's SwiftUI is asked too, and `#available` keeps older phones out. The quick check on Xcode 26
 * only compiles what's outside of the fence.
 */

import SwiftUI
import HubKit

extension EnvironmentValues {
    /// Where the phone is folded now, in the window's coordinates. A view gets it in its own with
    /// `seesFold`, or in a GeometryReader with `sees`.
    @Entry var fold: Fold = .none
    /// Where the pages stand across the window, while it's folded.
    @Entry var foldStage: CGRect? = nil
    /// How wide the list down the left is to end on the fold.
    @Entry var foldPane: CGFloat? = nil
}

// MARK: - the fold

extension GeometryProxy {
    /// Where the phone is folded now, in the window's coordinates.
    fileprivate var foldInWindow: Fold {
#if compiler(>=6.4) && canImport(SwiftUI, _version: 8.0.85)
        // flat, the region is still there but not active
        if #available(iOS 27.1, *), let strip = reservedRegions(kind: .division).first(where: { $0.isActive }) {
            let at = frame(in: .global)
            return Fold(strip.frame.offsetBy(dx: at.minX, dy: at.minY), isActive: true)
        }
#endif
        return .none
    }

    /// The window's fold in this view's own coordinates.
    func sees(_ fold: Fold, on stage: CGRect? = nil) -> Fold {
        fold.isOn ? fold.seen(from: frame(in: .global), on: stage) : .none
    }

    /// This view, in its own coordinates.
    var room: CGRect { CGRect(origin: .zero, size: size) }
}

/// Reads the fold for everything inside, once for a window (Themed has it).
struct KnowsFold: ViewModifier {
    @State private var fold = Fold.none

    func body(content: Content) -> some View {
        content
            .environment(\.fold, fold)
            .background {
                Color.clear
                    .onGeometryChange(for: Fold.self) { $0.foldInWindow } action: { fold = $0 }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

/// The pages stand here. One that slides in is laid out as if it had arrived.
struct FoldStage: ViewModifier {
    @Environment(\.fold) private var fold
    @State private var here: CGRect?

    func body(content: Content) -> some View {
        content
            .environment(\.foldStage, here)
            .onGeometryChange(for: CGRect?.self) { [isOn = fold.isOn] g in
                guard isOn else { return nil }
                let f = g.frame(in: .global)
                return CGRect(x: f.minX, y: 0, width: f.width, height: 0)   // how high it is changes with the keyboard
            } action: { here = $0 }
    }
}

/// The list down the left ends on the fold, so that it's as wide as the page beside it.
struct FoldPane: ViewModifier {
    @Environment(\.fold) private var fold
    @State private var width: CGFloat?

    func body(content: Content) -> some View {
        content
            .environment(\.foldPane, width)
            .onGeometryChange(for: CGFloat?.self) { [fold] g in
                fold.way == .book ? fold.half(.first, of: g.frame(in: .global)) : nil
            } action: { width = $0 }
            .movesWithFold(width)
    }
}

private struct SeesFold: ViewModifier {
    let to: (Fold) -> Void
    @Environment(\.fold) private var fold
    @Environment(\.foldStage) private var stage

    func body(content: Content) -> some View {
        content.onGeometryChange(for: Fold.self) { [fold, stage] g in g.sees(fold, on: stage) } action: { to($0) }
    }
}

// MARK: - the hinge

private struct HingeWatch: ViewModifier {
    let isOn: Bool
    let act: (Hinge) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var activity = ModelActivity.shared

    func body(content: Content) -> some View {
        content.hinge(isOn: isOn && !reduceMotion && !activity.isBusy, act)
    }
}

extension View {
    /// Where the fold is in this view's own coordinates, now and whenever that changes.
    func seesFold(_ to: @escaping (Fold) -> Void) -> some View { modifier(SeesFold(to: to)) }

    /// How far the phone is open, for effects only: where things go follows from `\.fold`. It isn't
    /// asked for while `isOn` is false, with Reduce Motion, or while a model needs the graphics
    /// chip; then, and on a phone without a hinge, it's flat.
    func onHinge(_ isOn: Bool = true, _ act: @escaping (Hinge) -> Void) -> some View { modifier(HingeWatch(isOn: isOn, act: act)) }

    @ViewBuilder fileprivate func hinge(isOn: Bool, _ act: @escaping (Hinge) -> Void) -> some View {
#if compiler(>=6.4) && canImport(SwiftUI, _version: 8.0.85)
        if #available(iOS 27.1, *) {
            // turned off, it says once more that there's no hinge
            onHingeChange(isEnabled: isOn) { _, now in
                guard let h = now.hinge, h.status == .partiallyOpen else { act(.flat); return }
                act(Hinge(partly: h.angle.degrees))
            }
        } else {
            self
        }
#else
        self
#endif
    }
}
