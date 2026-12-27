/*
 * Moment.swift — the few small shows, each played once on things that are on the page anyway:
 * a model that has come in, a report that's done, a companion's first picture. (Days in a row
 * are in JournalPieces.swift, the first launch in StartView.swift.) When one is due is worked
 * out in HubKit's Moments.
 */

import Observation
import SwiftUI
import HubKit

@MainActor @Observable
final class Moment {
    static let shared = Moment()

    /// The model that has just come in, by its row's id.
    private(set) var model: String?
    /// The report that has just come in, by its message.
    private(set) var report: UUID?

    static var mayPlay: Bool {
        let p = ProcessInfo.processInfo
        return Moments.mayPlay(saving: p.isLowPowerModeEnabled, heat: p.thermalState.rawValue, still: UIAccessibility.isReduceMotionEnabled)
    }

    func landed(_ id: String) {
        guard Self.mayPlay else { return }
        model = id
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            if model == id { withAnimation(Theme.Motion.quick) { model = nil } }
        }
    }

    /// It plays if its chat is on the screen now.
    func finished(_ message: UUID) {
        guard Self.mayPlay else { return }
        report = message
        Task {
            try? await Task.sleep(for: .seconds(2))
            if report == message { report = nil }
        }
    }

    // MARK: a companion's first picture

    private static let key = "moments.firstPicture"
    private static var shown: Set<String> { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }

    static func isFirstPicture(of companion: UUID, sent: Int) -> Bool { mayPlay && Moments.isFirstPicture(of: companion, sent: sent, shown: shown) }
    static func showed(_ companion: UUID) { UserDefaults.standard.set(Array(shown.union([companion.uuidString])), forKey: key) }
}

// MARK: - a model has come in

/// A model's square with its letter. When it lands, the ring closes into it, the letter drops
/// in and the square gives a little.
struct LandingTile<Inside: View>: View {
    let lands: Bool
    @ViewBuilder let inside: Inside
    @State private var plays = 0

    private struct Drop { var y: CGFloat = 0, scale: CGFloat = 1, there = 1.0 }
    private struct Give { var x: CGFloat = 1, y: CGFloat = 1 }
    private struct Ring { var scale: CGFloat = 0.2, there = 0.0 }

    var body: some View {
        inside
            .keyframeAnimator(initialValue: Drop(), trigger: plays) { v, d in
                v.scaleEffect(d.scale).offset(y: d.y).opacity(d.there)
            } keyframes: { _ in
                KeyframeTrack(\.y) {
                    MoveKeyframe(-30)
                    LinearKeyframe(-30, duration: 0.09)
                    SpringKeyframe(0, duration: 0.6, spring: Spring(response: 0.38, dampingRatio: 0.74))
                }
                KeyframeTrack(\.scale) {
                    MoveKeyframe(0.5)
                    LinearKeyframe(0.5, duration: 0.09)
                    SpringKeyframe(1, duration: 0.6, spring: Spring(response: 0.38, dampingRatio: 0.74))
                }
                KeyframeTrack(\.there) {
                    MoveKeyframe(0)
                    LinearKeyframe(0, duration: 0.09)
                    LinearKeyframe(1, duration: 0.14)
                }
            }
            .frame(width: Theme.Size.tile, height: Theme.Size.tile)
            .background(Theme.Palette.surfaceStrong, in: RoundedRectangle(cornerRadius: Theme.Radius.tileSmall, style: .continuous))
            .overlay {
                if lands {
                    StateRing(progress: 1).keyframeAnimator(initialValue: Ring(), trigger: plays) { v, r in
                        v.scaleEffect(r.scale).opacity(r.there)
                    } keyframes: { _ in
                        KeyframeTrack(\.scale) {
                            MoveKeyframe(1)
                            SpringKeyframe(0.2, duration: 0.45, spring: Spring(response: 0.4, dampingRatio: 1))
                        }
                        KeyframeTrack(\.there) {
                            MoveKeyframe(1)
                            LinearKeyframe(0, duration: 0.3)
                        }
                    }
                }
            }
            .keyframeAnimator(initialValue: Give(), trigger: plays) { v, g in
                v.scaleEffect(x: g.x, y: g.y)
            } keyframes: { _ in
                KeyframeTrack(\.x) {
                    LinearKeyframe(1, duration: 0.17)
                    CubicKeyframe(1.18, duration: 0.17)
                    SpringKeyframe(1, duration: 0.4, spring: Spring(response: 0.38, dampingRatio: 0.6))
                }
                KeyframeTrack(\.y) {
                    LinearKeyframe(1, duration: 0.17)
                    CubicKeyframe(0.86, duration: 0.17)
                    SpringKeyframe(1, duration: 0.4, spring: Spring(response: 0.38, dampingRatio: 0.6))
                }
            }
            .sensoryFeedback(.success, trigger: plays)
            .onChange(of: lands, initial: true) { _, on in if on { plays += 1 } }
    }
}

/// Its part of the storage line, turning from the colour of what's coming to the others'.
struct LandedPart: View {
    @State private var plays = 0
    private struct Look { var tall: CGFloat = 1, blue = 0.0 }

    var body: some View {
        Rectangle().fill(Theme.Palette.text)
            .keyframeAnimator(initialValue: Look(), trigger: plays) { v, l in
                v.overlay { Rectangle().fill(Theme.Palette.working).opacity(l.blue) }.scaleEffect(x: 1, y: l.tall)
            } keyframes: { _ in
                KeyframeTrack(\.tall) {
                    CubicKeyframe(1.9, duration: 0.21)
                    SpringKeyframe(1, duration: 0.49, spring: Spring(response: 0.4, dampingRatio: 0.7))
                }
                KeyframeTrack(\.blue) {
                    MoveKeyframe(1)
                    LinearKeyframe(1, duration: 0.21)
                    LinearKeyframe(0, duration: 0.49)
                }
            }
            .onAppear { plays += 1 }
            .accessibilityHidden(true)
    }
}

// MARK: - a report is done

/// The marks of the pages that were read, running together into the sources.
struct MarksRun: View {
    let marks: [Moments.Mark]
    /// the middle of each source, in this view
    let sources: [CGPoint]
    /// how far down the line of marks was
    var top: CGFloat = 36
    @State private var gone = false

    var body: some View {
        GeometryReader { g in
            let w = g.size.width / CGFloat(max(1, marks.count))
            ForEach(marks) { m in
                Capsule().fill(Theme.Palette.text)
                    .frame(width: max(2, w - 3), height: 6)
                    .opacity(gone ? 0 : 1)
                    .animation(.easeIn(duration: 0.16).delay(m.delay + 0.24), value: gone)
                    .scaleEffect(gone ? 0.6 : 1)
                    .position(gone ? sources[m.to % sources.count] : CGPoint(x: g.size.width * m.from, y: top))
                    .animation(.spring(response: 0.42, dampingFraction: 0.95).delay(m.delay), value: gone)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { gone = true }
    }
}

/// While pages are being read: a mark for each, bright once it's read. More than fit are one line.
struct PagesLine: View {
    let pages: PageMarks

    var body: some View {
        Group {
            if pages.isBar { ProgressLine(value: pages.share) } else {
                HStack(spacing: 3) {
                    ForEach(0..<pages.of, id: \.self) { i in
                        Capsule().fill(i < pages.done ? Theme.Palette.text : Theme.Palette.surfaceStrong).frame(height: 6)
                    }
                }
            }
        }
        .animation(Theme.Motion.quick, value: pages)
        .accessibilityElement()
        .accessibilityLabel("\(pages.done) of \(pages.of) pages read")
    }
}

// MARK: - a first picture

/// Their first picture is laid down like a print, a little turned, with a white edge. Once it's
/// all there it straightens and the edge goes.
struct Print: ViewModifier {
    var isOn: Bool
    /// it lies there already
    var settles = false
    var done: () -> Void = {}
    @State private var place: Place

    private enum Place { case above, lying, straight }

    init(isOn: Bool, settles: Bool = false, done: @escaping () -> Void = {}) {
        self.isOn = isOn; self.settles = settles; self.done = done
        _place = State(initialValue: !isOn ? .straight : settles ? .lying : .above)
    }

    func body(content: Content) -> some View {
        let edge = place != .straight
        content
            .background {
                RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.white)
                    .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
                    .padding(-7)
                    .opacity(edge ? 1 : 0)
            }
            .scaleEffect(place == .above ? 1.12 : 1)
            .rotationEffect(.degrees(place == .above ? -7 : place == .lying ? -3.4 : 0))
            .offset(y: place == .above ? -70 : 0)
            .opacity(place == .above ? 0 : 1)
            .padding(.vertical, isOn ? Theme.Space.l : 0)
            .task {
                guard isOn else { return }
                if !settles {
                    Feel.notch()
                    withAnimation(.spring(response: 0.5, dampingFraction: 0.72)) { place = .lying }
                    return
                }
                try? await Task.sleep(for: .seconds(0.7))
                Feel.done()
                withAnimation(.spring(response: 0.42, dampingFraction: 0.5)) { place = .straight }
                try? await Task.sleep(for: .seconds(0.62))
                withAnimation(Theme.Motion.page) { done() }
            }
    }
}
