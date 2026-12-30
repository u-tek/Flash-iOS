/*
 * FoldEye.swift — where the iPhone Duo is folded, how far it's open, and the screen on its back:
 * the only file that asks iOS for them. Everything else reads `\.fold` from the environment and lays itself out with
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
    /// Where it would be folded, flat as well: a border between two things stands there once the
    /// phone is open. None on a phone without a fold.
    @Entry var crease: Fold = .none
    /// Where the pages stand across the window, while it's folded.
    @Entry var foldStage: CGRect? = nil
    /// How wide the list down the left is to end on the fold.
    @Entry var foldPane: CGFloat? = nil
    /// The phone can be folded, and has a screen on its back once it's open.
    @Entry var hasHinge = false
}

// MARK: - the fold

extension GeometryProxy {
    /// Where the phone is folded now, and where it would be, in the window's coordinates.
    fileprivate func foldInWindow(isMirrored: Bool) -> Creased {
#if compiler(>=6.4) && canImport(SwiftUI, _version: 8.0.85)
        // flat, the region is only told when it's asked for. `.fixed`: where it is on the glass, like `.global`
        if #available(iOS 27.1, *) {
            let all = reservedRegions(kind: .division, options: .includeInactive, layoutDirectionBehavior: .fixed)
            if let strip = all.first(where: { $0.isActive }) ?? all.first {
                let at = frame(in: .global), here = strip.frame.offsetBy(dx: at.minX, dy: at.minY)
                return Creased(fold: Fold(here, isActive: strip.isActive, isMirrored: isMirrored), crease: Fold(here, isActive: true, isMirrored: isMirrored))
            }
        }
#endif
        return Creased()
    }

    /// The window's fold in this view's own coordinates, counted from its leading edge like a Layout's.
    func sees(_ fold: Fold, on stage: CGRect? = nil) -> Fold {
        fold.isOn ? fold.seen(from: frame(in: .global), on: stage) : .none
    }

    /// This view, in its own coordinates.
    var room: CGRect { CGRect(origin: .zero, size: size) }
}

private struct Creased: Equatable, Sendable {
    var fold = Fold.none
    var crease = Fold.none
}

/// Reads the fold for everything inside, once for a window (Themed has it).
struct KnowsFold: ViewModifier {
    @Environment(\.layoutDirection) private var direction
    @State private var at = Creased()
    @State private var hasHinge = false

    func body(content: Content) -> some View {
        content
            .environment(\.fold, at.fold)
            .environment(\.crease, at.crease)
            .environment(\.hasHinge, hasHinge)
            .background {
                Color.clear
                    .findsHinge(!hasHinge) { hasHinge = true }
                    .onGeometryChange(for: Creased.self) { [isMirrored = direction == .rightToLeft] g in
                        g.foldInWindow(isMirrored: isMirrored)
                    } action: { at = $0 }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

/// The pages stand here. One that slides in is laid out as if it had arrived.
struct FoldStage: ViewModifier {
    @Environment(\.crease) private var crease
    @State private var here: CGRect?

    func body(content: Content) -> some View {
        content
            .environment(\.foldStage, here)
            .onGeometryChange(for: CGRect?.self) { [isOn = crease.isOn] g in
                guard isOn else { return nil }
                let f = g.frame(in: .global)
                return CGRect(x: f.minX, y: 0, width: f.width, height: 0)   // how high it is changes with the keyboard
            } action: { here = $0 }
    }
}

/// The list down the left ends where the phone folds, so that it's as wide as the page beside it.
struct FoldPane: ViewModifier {
    @Environment(\.crease) private var crease
    @State private var width: CGFloat?

    func body(content: Content) -> some View {
        content
            .environment(\.foldPane, width)
            .onGeometryChange(for: CGFloat?.self) { [crease] g in
                crease.way == .book ? g.sees(crease).half(.first, of: g.room) : nil
            } action: { width = $0 }
            .movesWithFold(width)
    }
}

private struct FromFold<T: Equatable & Sendable>: ViewModifier {
    let flat: Bool
    let make: @Sendable (Fold, CGSize) -> T
    let to: (T) -> Void
    @Environment(\.fold) private var folded
    @Environment(\.crease) private var crease
    @Environment(\.foldStage) private var stage
    @State private var isNew = true

    func body(content: Content) -> some View {
        content.onGeometryChange(for: T.self) { [fold = flat ? crease : folded, stage, make] g in
            make(g.sees(fold, on: stage), g.size)
        } action: { now in
            guard isNew else { to(now); return }
            // what has just come stands where it belongs, it doesn't go there
            isNew = false
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { to(now) }
        }
    }
}

// MARK: - the hinge

private struct HingeWatch: ViewModifier {
    let isOn: Bool
    let always: Bool
    let act: (Hinge) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var activity = ModelActivity.shared

    func body(content: Content) -> some View {
        content.hinge(isOn: isOn && (always || !reduceMotion && !activity.isBusy), act)
    }
}

extension View {
    /// Where the fold is in this view's own coordinates, now and whenever that changes.
    func seesFold(_ to: @escaping (Fold) -> Void) -> some View { fromFold(Fold.self, { fold, _ in fold }, to: to) }

    /// The same, boiled down to what's needed: `to` only hears about it when that changes.
    /// - flat: where it would be folded counts as well while the phone lies flat.
    func fromFold<T: Equatable & Sendable>(_ type: T.Type, flat: Bool = false, _ make: @escaping @Sendable (Fold, CGSize) -> T, to: @escaping (T) -> Void) -> some View {
        modifier(FromFold(flat: flat, make: make, to: to))
    }

    /// How far the phone is open, for effects only: where things go follows from `\.fold`. It isn't
    /// asked for while `isOn` is false, with Reduce Motion, or while a model needs the graphics
    /// chip; then, and on a phone without a hinge, it's flat.
    /// - always: for what isn't drawn, like a sound: neither of the two matters to it.
    func onHinge(_ isOn: Bool = true, always: Bool = false, _ act: @escaping (Hinge) -> Void) -> some View {
        modifier(HingeWatch(isOn: isOn, always: always, act: act))
    }

    /// Whether the phone is shut, partly or all the way open, for what only works in one of these.
    @ViewBuilder func onPose(_ act: @escaping (Hinge.Pose) -> Void) -> some View {
#if compiler(>=6.4) && canImport(SwiftUI, _version: 8.0.85)
        if #available(iOS 27.1, *) {
            onHingeChange { _, now in
                guard let h = now.hinge else { act(.none); return }
                act(h.status == .closed ? .shut : h.status == .fullyOpen ? .open : .partly)
            }
        } else {
            self
        }
#else
        self
#endif
    }

    /// Whether there is one at all. Asked until it's found.
    @ViewBuilder fileprivate func findsHinge(_ isLooking: Bool, _ found: @escaping () -> Void) -> some View {
#if compiler(>=6.4) && canImport(SwiftUI, _version: 8.0.85)
        if #available(iOS 27.1, *) {
            onHingeChange(isEnabled: isLooking) { _, now in if now.hinge != nil { found() } }
        } else {
            self
        }
#else
        self
#endif
    }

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

// MARK: - the screen on the back

extension View {
    /// What stands on the back of the open phone, for as long as `isOn` and iOS lets it: that takes
    /// a running camera, whose picture this view shows. `available` hears whether it does. The other
    /// screen gets nothing from this one's environment.
    @ViewBuilder func backScreen<Back: View>(isOn: Binding<Bool>, available: @escaping (Bool) -> Void, @ViewBuilder _ back: @escaping () -> Back) -> some View {
#if compiler(>=6.4) && canImport(SwiftUI, _version: 8.0.85)
        if #available(iOS 27.1, *) {
            sceneAccessory {
                CameraCaptureAccessory(isEnabled: isOn) { back() }
                    .onAvailabilityChange { available($0) }
            }
        } else {
            self
        }
#else
        self
#endif
    }
}
