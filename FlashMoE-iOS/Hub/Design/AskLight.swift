/*
 * AskLight.swift — the light behind the ask box: one band of soft colour along the bottom
 * of the screen that shows what the model is doing.
 *
 * Three radial gradients (a wide base and a spot on each side) that only ever move, scale
 * and fade, so there is no blur and nothing is redrawn. What each state looks like is in
 * `Pose`; its colours are in `Theme.Glows`. The light is still whenever nothing is
 * happening. With Reduce Motion, in Low Power Mode or when the phone is hot it only
 * changes colour.
 */

import SwiftUI
import Observation
import HubKit

/// What the light shows.
enum LightState: Equatable {
    /// nothing happening: the mode's colours
    case rest
    /// the cursor is in the box, with this many characters typed
    case typing(Int)
    /// loading a model, 0...1 (nil when the engine can't tell)
    case loading(Double?)
    /// reading page `n` of `of` (or the conversation, in fifths)
    case reading(Int, of: Int)
    case thinking
    /// writing, 0...1 for how fast
    case writing(Double)
    case error
    /// your voice, two levels 0...1
    case voice(Double, Double)
    /// making a picture, 0...1
    case image(Double)
    /// the model is downloading, 0...1: your colour fills the band from the left
    case arriving(Double)
    /// how a day was, 1...5 (0: not said yet): higher and warmer the better it was
    case mood(Int)

    /// What a chat is doing.
    @MainActor static func chat(_ c: Conversation?, isActive: Bool) -> LightState {
        if isActive {
            if let l = ModelActivity.shared.light { return l }
            let art = LocalDiffusion.shared
            if art.isBusy { return .image(Double(art.step) / Double(max(1, art.stepCount))) }
            if !SongMaker.shared.isPreparing, let song = SongMaker.shared.light { return song }
            // cloud models report no phase: thinking until words arrive
            return c?.messages.last.map { $0.role == .assistant && !$0.text.isEmpty } == true ? .writing(0.6) : .thinking
        }
        if let last = c?.messages.last, last.role == .assistant, let t = last.problem, !t.isEmpty, last.trouble?.isHalf != true { return .error }
        return .rest
    }

    /// the model is busy
    var isWorking: Bool {
        switch self {
        case .loading, .reading, .thinking, .writing, .image, .arriving: return true
        case .rest, .typing, .error, .voice, .mood: return false
        }
    }

    /// The state's colours; `rest` is the mode's.
    func glow(rest: Theme.Glow) -> Theme.Glow {
        switch self {
        case .rest, .typing, .arriving: return rest
        case .loading: return Theme.Glows.loading
        case .reading: return Theme.Glows.reading
        case .thinking: return Theme.Glows.thinking
        case .writing: return Theme.Glows.writing
        case .error: return Theme.Glows.error
        case .voice: return Theme.Glows.voice
        case .image: return Theme.Glows.image
        case .mood(let n): return n == 0 ? rest : Theme.Glows.moods[min(5, n) - 1]
        }
    }

    /// The kind of state, without its numbers: a change of kind restarts the motion, a
    /// change of number only moves the light.
    var kind: Int {
        switch self {
        case .rest: return 0
        case .typing: return 1
        case .loading: return 2
        case .reading: return 3
        case .thinking: return 4
        case .writing: return 5
        case .error: return 6
        case .voice: return 7
        case .image: return 8
        case .arriving: return 9
        case .mood: return 10
        }
    }
}

/// When the light should hold still: Low Power Mode, or a hot phone.
@MainActor @Observable
final class LightRules {
    static let shared = LightRules()
    private(set) var calm = false

    private init() {
        update()
        let c = NotificationCenter.default
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            c.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { LightRules.shared.update() }
            }
        }
    }

    private func update() {
        let p = ProcessInfo.processInfo
        let now = p.isLowPowerModeEnabled || p.thermalState == .serious || p.thermalState == .critical
        if now != calm { calm = now }
    }
}

struct AskLight: View {
    let state: LightState
    /// the mode's colours, at rest
    let rest: Theme.Glow
    /// goes up by one with every send: a streak runs across once
    var sends = 0
    /// goes up by one when a reply finishes by itself: the light blooms once
    var finishes = 0
    /// goes up by one when a mode is picked: its colour pours out of the + button
    var pours = 0

    /// how tall the band's area is; the light fades out well before its top
    static let height: CGFloat = 340

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rules = LightRules.shared
    @State private var pose = Pose.rest
    @State private var blooming = false
    @State private var motion: Task<Void, Never>?

    private var still: Bool { reduceMotion || rules.calm }

    var body: some View {
        let glow = blooming ? Theme.Glows.done : state.glow(rest: rest)
        let k = Theme.Glows.strength(scheme)
        GeometryReader { g in
            let w = g.size.width
            ZStack {
                spot(glow.b, pose.base, k * 0.7, size: CGSize(width: w * 1.6, height: 340), sinks: 190, w)
                spot(glow.a, pose.a, k, size: CGSize(width: w * 1.26, height: 360), sinks: 190, w)
                spot(glow.b, pose.b, k, size: CGSize(width: w * 1.26, height: 360), sinks: 195, w)
                if !still { Streak(width: w, strength: k, sends: sends) }
                // a trace of noise, so the falloff doesn't band on a dark page
                Grain(opacity: 0.025, blend: .normal)
                    .mask(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .center))
            }
            .frame(width: w, height: g.size.height)
        }
        .frame(height: Self.height)
        // laid over a dark page as it is (added together, the colours would burn out to
        // white); tints a pale one, so the words over it keep their colour
        .blendMode(scheme == .dark ? .normal : .multiply)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { settle(animated: false) }
        .onChange(of: state) { old, new in change(from: old, to: new) }
        .onChange(of: pours) { if state.kind <= 1 { pour() } }
        .onChange(of: finishes) { if !still { bloom() } }   // after the state's own change
        .onChange(of: still) { settle(animated: false) }
        .onDisappear { motion?.cancel() }
    }

    /// One ellipse of light, centred on its pose. Its colour cross-fades; its place, size and
    /// strength are transforms.
    private func spot(_ color: Color, _ p: Pose.Spot, _ k: Double, size: CGSize, sinks: CGFloat, _ w: CGFloat) -> some View {
        ZStack {
            LightSpot(color: color).id(color).transition(.opacity)
        }
        .frame(width: size.width, height: size.height)
        .animation(Theme.Glows.change, value: color)
        .scaleEffect(x: p.sx, y: p.sy)
        .opacity(p.o * k)
        .position(x: w / 2, y: Self.height + sinks - size.height / 2)
        .offset(x: (p.x - 0.5) * w, y: p.y)
    }

    // MARK: motion

    private func change(from old: LightState, to new: LightState) {
        if old.kind == new.kind {
            guard !still else { pose = Pose.of(new); return }
            // the same state with a new number: glide (or, for a page turned, spring) to it
            switch new {
            case .thinking: break   // its own loop is moving it
            case .reading: withAnimation(.spring(duration: 0.42, bounce: 0.3)) { pose = Pose.of(new) }
            case .voice: withAnimation(.linear(duration: 0.14)) { pose = Pose.of(new) }
            case .typing: withAnimation(.easeOut(duration: 0.3)) { pose = Pose.of(new) }
            default: withAnimation(.smooth(duration: 0.6)) { pose = Pose.of(new) }
            }
            return
        }
        blooming = false
        settle(animated: true)
    }

    /// Move to the state's pose and start its motion, if it has one.
    private func settle(animated: Bool) {
        motion?.cancel()
        let target = Pose.of(state)
        guard animated, !still else {
            pose = target
            if !still { loop() }
            return
        }
        withAnimation(.smooth(duration: 0.7)) { pose = target }
        loop()
    }

    private func loop() {
        switch state {
        case .rest:
            // two slow breaths, then still
            motion = Task {
                try? await Task.sleep(for: .seconds(0.7))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 4.5)) { pose = .drift }
                try? await Task.sleep(for: .seconds(4.5))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 4.5)) { pose = .rest }
            }
        case .thinking, .loading(nil):
            // the two sides change places, for as long as it thinks
            motion = Task {
                var swapped = false
                try? await Task.sleep(for: .seconds(0.7))   // it's still settling
                while !Task.isCancelled {
                    swapped.toggle()
                    await drift(to: swapped ? .swapped : .rest, over: 4.6)
                }
            }
        case .error:
            motion = Task {
                withAnimation(.easeOut(duration: 0.16)) { pose = pose.dimmed(0.08) }
                try? await Task.sleep(for: .seconds(0.2))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.5)) { pose = Pose.of(.error) }
            }
        default: break
        }
    }

    /// To another pose in small steps, 24 a second. On something this soft they don't show, and
    /// the graphics chip, which the model needs while it thinks, does a fifth of the work.
    private func drift(to end: Pose, over seconds: Double) async {
        let from = pose, steps = Int(seconds * 24)
        for i in 1...steps {
            try? await Task.sleep(for: .seconds(seconds / Double(steps)))
            guard !Task.isCancelled else { return }
            let t = Double(i) / Double(steps)
            pose = from.mixed(end, t * t * (3 - 2 * t))
        }
    }

    /// A reply finished: one bloom in green, then the mode's colours.
    private func bloom() {
        motion?.cancel()
        blooming = true
        motion = Task {
            withAnimation(.easeOut(duration: 0.48)) { pose = .bloom }
            try? await Task.sleep(for: .seconds(0.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 1.0)) { pose = .rest }
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            blooming = false
        }
    }

    /// A new mode: its colour pours out of the + button and fills the band.
    private func pour() {
        guard !still, !blooming else { return }
        motion?.cancel()
        pose = .poured
        motion = Task {
            try? await Task.sleep(for: .milliseconds(20))   // let the small pose land first
            guard !Task.isCancelled else { return }
            withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.95)) { pose = .rest }
        }
    }
}

/// Where the three ellipses are. `x` is the centre in screen widths, `y` points down from
/// its resting height, `sx`/`sy` its scale, `o` its strength.
private struct Pose: Equatable {
    struct Spot: Equatable {
        var x: CGFloat, y: CGFloat = 0, sx: CGFloat = 1, sy: CGFloat = 1, o: Double = 1
    }
    var base: Spot
    var a: Spot
    var b: Spot

    static let rest = Pose(base: Spot(x: 0.5, o: 0.5), a: Spot(x: 0.15), b: Spot(x: 0.85))
    static let drift = Pose(base: Spot(x: 0.5, o: 0.5), a: Spot(x: 0.26, y: -25, sx: 1.05, sy: 1.05),
                            b: Spot(x: 0.75, y: 18, sx: 0.96, sy: 0.96))
    static let swapped = Pose(base: Spot(x: 0.5, o: 0.5), a: Spot(x: 0.78), b: Spot(x: 0.22))
    static let bloom = Pose(base: Spot(x: 0.5, y: -40, sy: 1.2, o: 0.6), a: Spot(x: 0.15, y: -54, sx: 1.14, sy: 1.3),
                            b: Spot(x: 0.85, y: -54, sx: 1.14, sy: 1.3))
    static let poured = Pose(base: Spot(x: 0.1, y: 70, sx: 0.25, sy: 0.25, o: 0.5), a: Spot(x: 0.05, y: 79, sx: 0.25, sy: 0.25),
                             b: Spot(x: 0.12, y: 79, sx: 0.25, sy: 0.25))

    /// `t` of the way (0...1) to another.
    func mixed(_ to: Pose, _ t: Double) -> Pose {
        func mix(_ a: Spot, _ b: Spot) -> Spot {
            Spot(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t, sx: a.sx + (b.sx - a.sx) * t, sy: a.sy + (b.sy - a.sy) * t, o: a.o + (b.o - a.o) * t)
        }
        return Pose(base: mix(base, to.base), a: mix(a, to.a), b: mix(b, to.b))
    }

    func dimmed(_ o: Double) -> Pose {
        var p = self
        p.base.o = o; p.a.o = o; p.b.o = o
        return p
    }

    static func of(_ s: LightState) -> Pose {
        switch s {
        case .rest, .thinking, .loading(nil):
            return .rest
        case .typing(let n):
            // the sides meet under the words, leaning the way they grow
            let lean = min(20, max(-14, -14 + Double(n) * 1.5)) / 100 * 1.26
            return Pose(base: Spot(x: 0.5, o: 0.8), a: Spot(x: 0.39 + lean, y: -47, sx: 1.02, sy: 1.02),
                        b: Spot(x: 0.61 + lean, y: -47, sx: 1.02, sy: 1.02))
        case .loading(let v?), .arriving(let v):
            // fills from the left like a bar
            let k = min(1, max(0, v)), s = 0.12 + 0.88 * k
            return Pose(base: Spot(x: -0.2 + 0.7 * s, sx: 0.875 * s, o: 0.85), a: Spot(x: -0.21 + 1.1 * k, sx: 0.87),
                        b: Spot(x: -0.27 + 1.03 * k, o: 0.7))
        case .reading(let page, let of):
            // hops one place per page
            let f = of > 1 ? CGFloat(min(max(page, 1), of) - 1) / CGFloat(of - 1) : 0.5
            return Pose(base: Spot(x: 0.5, o: 0.4), a: Spot(x: -0.03 + f, y: -14, sx: 0.6), b: Spot(x: 0.85, o: 0.45))
        case .writing(let v):
            // higher and brighter the faster it writes
            let v = min(1, max(0, v))
            return Pose(base: Spot(x: 0.5, o: 0.3 + 0.7 * v), a: Spot(x: 0.15 + 0.126 * v, y: -58 * v, o: 0.55 + 0.45 * v),
                        b: Spot(x: 0.85 - 0.076 * v, y: -79 * v, o: 0.55 + 0.45 * v))
        case .error:
            return Pose(base: Spot(x: 0.5, y: 40, o: 0.31), a: Spot(x: 0.15, y: 58, o: 0.62), b: Spot(x: 0.85, y: 58, o: 0.62))
        case .voice(let l, let r):
            return Pose(base: Spot(x: 0.5, o: 0.5), a: Spot(x: 0.15, sy: 0.7 + 0.55 * min(1, max(0, l))),
                        b: Spot(x: 0.85, sy: 0.7 + 0.55 * min(1, max(0, r))))
        case .mood(let n):
            return of(.image(n == 0 ? 0 : 0.1 + 0.16 * Double(min(5, n))))
        case .image(let v):
            // the whole band climbs as the picture comes in
            let k = CGFloat(min(1, max(0, v)))
            let up = -94 * k, sx = 1 + 0.12 * k, sy = 1 + 0.5 * k
            return Pose(base: Spot(x: 0.5, y: up, sx: sx, sy: sy, o: 0.5), a: Spot(x: 0.15, y: up, sx: sx, sy: sy),
                        b: Spot(x: 0.85, y: up, sx: sx, sy: sy))
        }
    }
}

/// The streak that runs right to left when you send.
private struct Streak: View {
    let width: CGFloat
    let strength: Double
    let sends: Int

    private struct Frame { var x: CGFloat = 1.3; var scale: CGFloat = 0.35; var o: Double = 0 }

    var body: some View {
        LightSpot(color: Theme.Glows.sending.a)
            .frame(width: width * 0.92, height: 300)
            .keyframeAnimator(initialValue: Frame(), trigger: sends) { view, f in
                view.scaleEffect(f.scale).opacity(f.o * strength).offset(x: (f.x - 0.5) * width)
            } keyframes: { _ in
                KeyframeTrack(\.x) {
                    MoveKeyframe(1.2)
                    CubicKeyframe(0.75, duration: 0.4)
                    CubicKeyframe(-0.3, duration: 0.6)
                }
                KeyframeTrack(\.scale) {
                    MoveKeyframe(0.35)
                    CubicKeyframe(0.9, duration: 0.4)
                    CubicKeyframe(1.5, duration: 0.6)
                }
                KeyframeTrack(\.o) {
                    MoveKeyframe(0)
                    LinearKeyframe(1, duration: 0.18)
                    LinearKeyframe(0.8, duration: 0.42)
                    LinearKeyframe(0, duration: 0.4)
                }
            }
            .position(x: width / 2, y: AskLight.height + 90 - 150)
    }
}

/// A soft round light that fades to nothing at its edge.
struct LightSpot: View {
    let color: Color
    var body: some View {
        Rectangle().fill(EllipticalGradient(stops: [
            .init(color: color.opacity(0.95), location: 0),
            .init(color: color.opacity(0.72), location: 0.28),
            .init(color: color.opacity(0.36), location: 0.52),
            .init(color: color.opacity(0.1), location: 0.76),
            .init(color: color.opacity(0), location: 1),
        ], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5))
    }
}

// MARK: - feel

/// Light taps: when you send, stop, when a reply is finished, and while things move under your
/// finger. (iOS plays nothing when System Haptics are off.)
@MainActor
enum Feel {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let choice = UISelectionFeedbackGenerator()

    /// A drag began: the next taps come without a delay.
    static func ready() { light.prepare(); choice.prepare() }

    static func send() { light.impactOccurred() }
    static func stop() { rigid.impactOccurred(intensity: 0.7) }
    static func done() { soft.impactOccurred() }
    /// one step along a row of choices
    static func tick() { choice.selectionChanged(); choice.prepare() }
    /// a drag went past the point where letting go does something, or came back over it
    static func notch() { light.impactOccurred(intensity: 0.7); light.prepare() }
}
