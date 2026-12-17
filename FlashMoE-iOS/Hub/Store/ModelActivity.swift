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
    private(set) var since = Date()

    func set(_ phase: Phase?, _ title: String = "", progress: Double? = nil, detail: String? = nil) {
        if phase != self.phase { since = Date() }
        self.phase = phase
        self.title = title
        self.progress = progress.map { max(0, min(1, $0)) }
        self.detail = detail
    }

    /// From any thread, in order.
    nonisolated static func post(_ phase: Phase?, _ title: String = "", progress: Double? = nil, detail: String? = nil) {
        DispatchQueue.main.async { MainActor.assumeIsolated { shared.set(phase, title, progress: progress, detail: detail) } }
    }

    /// "Reading the conversation" from the engine's "[prefill 12/340]" note.
    nonisolated static func prefill(_ note: String) {
        let nums = note.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard nums.count >= 2, nums[1] > 0 else { return }
        post(.reading, "Reading the conversation", progress: Double(nums[0]) / Double(nums[1]),
             detail: "\(nums[0]) of \(nums[1]) tokens")
    }

    /// Thinking or writing, after each piece of the reply.
    nonisolated static func generating(thinking: Bool, tokens: Int, tokensPerSecond: Double) {
        var d = "\(tokens) tokens"
        if tokensPerSecond > 0 { d += String(format: " · %.1f tok/s", tokensPerSecond) }
        post(thinking ? .thinking : .writing, thinking ? "Thinking" : "Writing", detail: d)
    }
}

/// The bar: what's happening, a progress bar (moving when there's no number) and how
/// long it's taken.
struct ModelActivityBar: View {
    let activity: ModelActivity
    /// Shown when no model phase is known (a tool running, reading attachments...).
    var fallback: String?

    var body: some View {
        if activity.phase != nil || fallback != nil {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: icon).foregroundStyle(Theme.Palette.accent)
                        Text(activity.phase != nil ? activity.title : (fallback ?? "")).font(.footnote.weight(.medium))
                        if let d = activity.detail, activity.phase != nil {
                            Text(d).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Spacer(minLength: 0)
                        if activity.phase != nil {
                            Text(elapsed(ctx.date)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    if activity.phase == .loading || activity.phase == .reading || activity.phase == nil {
                        if let p = activity.progress, activity.phase != nil {
                            ProgressView(value: p).tint(Theme.Palette.accent)
                        } else {
                            MovingBar()
                        }
                    }
                }
                .padding(.horizontal, Theme.Space.l)
                .padding(.vertical, 6)
            }
            .transition(.opacity)
        }
    }

    private var icon: String {
        switch activity.phase {
        case .loading: return "shippingbox"
        case .reading: return "text.magnifyingglass"
        case .thinking: return "brain"
        case .writing: return "pencil.line"
        case nil: return "gearshape.2"
        }
    }

    private func elapsed(_ now: Date) -> String {
        let s = Int(now.timeIntervalSince(activity.since))
        return s < 60 ? "\(s) s" : "\(s / 60) min \(s % 60) s"
    }
}

/// An indeterminate progress bar that keeps moving.
struct MovingBar: View {
    @State private var x: CGFloat = -0.4
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.2))
                Capsule().fill(Theme.Palette.accent)
                    .frame(width: g.size.width * 0.35)
                    .offset(x: g.size.width * x)
            }
            .clipShape(Capsule())
        }
        .frame(height: 4)
        .onAppear { withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { x = 0.65 } }
    }
}
