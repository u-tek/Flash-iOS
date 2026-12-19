// ModelActivity — what an on-phone model is doing right now, for the bar above the
// chat's composer: loading it, reading the conversation (with progress), thinking,
// writing (with speed). Engines report from any thread; the bar reads on the main one.

import SwiftUI
import Observation

@MainActor
@Observable
final class ModelActivity {
    static let shared = ModelActivity()

    enum Phase: Equatable { case loading, reading, thinking, writing }

    private(set) var phase: Phase?
    private(set) var title = ""
    /// 0...1, or nil when the engine can't tell (the bar then just moves).
    private(set) var progress: Double?
    private(set) var detail: String?
    /// The short number on the status pill: "120/340", "18.4 tok/s".
    private(set) var readout: String?
    private(set) var since = Date()

    func set(_ phase: Phase?, _ title: String = "", progress: Double? = nil, detail: String? = nil, readout: String? = nil) {
        if phase != self.phase { since = Date() }
        self.phase = phase
        self.title = title
        self.progress = progress.map { max(0, min(1, $0)) }
        self.detail = detail
        self.readout = readout
    }

    /// From any thread, in order.
    nonisolated static func post(_ phase: Phase?, _ title: String = "", progress: Double? = nil, detail: String? = nil,
                                 readout: String? = nil) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { shared.set(phase, title, progress: progress, detail: detail, readout: readout) }
        }
    }

    /// "Reading the conversation" from the engine's "[prefill 12/340]" note.
    nonisolated static func prefill(_ note: String) {
        let nums = note.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard nums.count >= 2, nums[1] > 0 else { return }
        post(.reading, "Reading the conversation", progress: Double(nums[0]) / Double(nums[1]),
             detail: "\(nums[0]) of \(nums[1]) tokens", readout: "\(nums[0])/\(nums[1])")
    }

    /// Thinking or writing, after each piece of the reply.
    nonisolated static func generating(thinking: Bool, tokens: Int, tokensPerSecond: Double) {
        var d = "\(tokens) tokens"
        if tokensPerSecond > 0 { d += String(format: " · %.1f tok/s", tokensPerSecond) }
        let r = !thinking && tokensPerSecond > 0 ? String(format: "%.1f tok/s", tokensPerSecond) : "\(tokens)"
        post(thinking ? .thinking : .writing, thinking ? "Thinking" : "Writing", detail: d, readout: r)
    }
}

/// What the model is doing, above the chat's composer: a status pill lit in the state's
/// colour with a dot-matrix readout ("READING 120/340", "WRITING 18.4 tok/s"), a progress
/// line when there's a number, and how long it's taken. Updates once a second.
struct ModelActivityBar: View {
    let activity: ModelActivity
    /// Shown when no model phase is known (a tool running, reading attachments...).
    var fallback: String?
    /// the colour of the moment (the chat's composer glow)
    var glow: Theme.Glow = Theme.Glows.thinking

    var body: some View {
        if activity.phase != nil || fallback != nil {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                VStack(alignment: .leading, spacing: Theme.Space.s + 2) {
                    StatusPill(label: label, value: readout(ctx.date), glow: glow)
                    if let p = activity.progress, activity.phase != nil {
                        GlowBar(value: p, color: glow.a).animation(.linear(duration: 0.3), value: p)
                    } else if activity.phase == .loading || activity.phase == nil {
                        MovingBar(color: glow.a)
                    }
                    if activity.phase != nil {
                        Text(note(ctx.date)).font(Theme.Typography.tiny).monospacedDigit()
                            .foregroundStyle(Theme.Palette.textTertiary)
                    }
                }
                .padding(.horizontal, Theme.Space.page)
                .padding(.top, Theme.Space.s)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .transition(.opacity)
            .accessibilityElement(children: .combine)
        }
    }

    private var label: String {
        switch activity.phase {
        case .loading: return "Loading model"
        case .reading: return "Reading"
        case .thinking: return "Thinking"
        case .writing: return "Writing"
        case nil: return fallback ?? ""
        }
    }

    /// The pill's number: elapsed time while loading, tokens read, speed while writing.
    private func readout(_ now: Date) -> String? {
        switch activity.phase {
        case .loading: return clock(now)
        case .reading, .thinking, .writing: return activity.readout
        case nil: return nil
        }
    }

    private func note(_ now: Date) -> String {
        var bits = ["\(clock(now)) so far"]
        if let d = activity.detail, activity.phase != .writing && activity.phase != .reading { bits.append(d) }
        if activity.phase == .loading { bits.append(activity.title) }
        return bits.joined(separator: " · ")
    }

    private func clock(_ now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(activity.since)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// An indeterminate progress line (loading, where the engine can't give a number).
/// Still with Reduce Motion.
struct MovingBar: View {
    var color: Color = Theme.Palette.accent
    @State private var x: CGFloat = -0.4
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.Palette.surfaceStrong)
                Capsule().fill(color)
                    .frame(width: g.size.width * 0.3)
                    .offset(x: g.size.width * (reduceMotion ? 0 : x))
            }
            .clipShape(Capsule())
        }
        .frame(height: 3)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.3).repeatForever(autoreverses: true)) { x = 0.7 }
        }
        .accessibilityHidden(true)
    }
}
