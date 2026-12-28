// ModelActivity — what an on-phone model is doing right now: loading, reading the
// conversation (with progress), thinking, writing (with speed). It drives the light behind
// the ask box, the status line in the chat, the Dynamic Island and the Duo's rail.
// Engines report from any thread; the views read on the main one.

import SwiftUI
import Observation
import os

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
    /// Tokens a second while writing.
    private(set) var speed: Double?
    private(set) var since = Date()
    /// The status line in the chat can be seen: the cover's corner needn't say it too.
    var isInView = false

    func set(_ phase: Phase?, _ title: String = "", progress: Double? = nil, detail: String? = nil, readout: String? = nil,
             speed: Double? = nil) {
        if phase != self.phase {
            since = Date()
            let last = self.detail
            if self.phase == .writing || self.phase == .thinking, let last { DiagnosticsCenter.shared.log("model: \(last)") }
            ScreenWatch.shared.look(at: phase == .thinking ? "thinking" : phase == .writing ? "writing" : nil)
            DiagnosticsCenter.shared.doing("model", phase.map { "\($0)\($0 == .loading ? " " + title.replacingOccurrences(of: "Loading ", with: "") : "")" })
        }
        self.phase = phase
        self.title = title
        self.progress = progress.map { max(0, min(1, $0)) }
        self.detail = detail
        self.readout = readout
        self.speed = speed
    }

    /// From any thread, in order.
    nonisolated static func post(_ phase: Phase?, _ title: String = "", progress: Double? = nil, detail: String? = nil,
                                 readout: String? = nil, speed: Double? = nil) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { shared.set(phase, title, progress: progress, detail: detail, readout: readout, speed: speed) }
        }
    }

    /// How much of the model has been loaded, in steps of a few hundredths.
    nonisolated static func loaded(_ share: Double) {
        let step = Int(share * 40)
        guard lastStep.withLock({ last in defer { last = step }; return last != step }) else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated { if shared.phase == .loading { shared.set(.loading, shared.title, progress: share) } }
        }
    }
    private nonisolated static let lastStep = OSAllocatedUnfairLock(initialState: -1)

    /// "Reading the conversation" from the engine's "[prefill 12/340]" note.
    nonisolated static func prefill(_ note: String) {
        let nums = note.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard nums.count >= 2, nums[1] > 0 else { return }
        post(.reading, "Reading the conversation", progress: Double(nums[0]) / Double(nums[1]),
             detail: "\(nums[0]) of \(nums[1]) tokens", readout: "\(nums[0])/\(nums[1])")
    }

    nonisolated private static let shown = OSAllocatedUnfairLock(initialState: (thinking: false, at: 0.0))

    /// Thinking or writing, after each piece of the reply. Shown five times a second.
    nonisolated static func generating(thinking: Bool, tokens: Int, tokensPerSecond: Double) {
        let now = ProcessInfo.processInfo.systemUptime
        let due = shown.withLock { s in
            if s.thinking == thinking, now - s.at < 0.2 { return false }
            s = (thinking, now)
            return true
        }
        guard due else { return }
        var d = "\(tokens) tokens"
        if tokensPerSecond > 0 { d += String(format: " · %.1f tok/s", tokensPerSecond) }
        let r = !thinking && tokensPerSecond > 0 ? String(format: "%.1f tok/s", tokensPerSecond) : "\(tokens)"
        post(thinking ? .thinking : .writing, thinking ? "Thinking" : "Writing", detail: d, readout: r,
             speed: !thinking && tokensPerSecond > 0 ? tokensPerSecond : nil)
    }
}

extension ModelActivity {
    /// The light behind the ask box for what's happening now; nil when no phase is known.
    var light: LightState? {
        switch phase {
        case .loading: return .loading(progress)
        case .reading:
            // the prompt in fifths, so the light hops along it like pages
            guard let p = progress else { return .reading(1, of: 5) }
            return .reading(1 + Int((p * 4).rounded()), of: 5)
        case .thinking: return .thinking
        case .writing: return .writing(Self.liveliness(speed))
        case nil: return nil
        }
    }

    /// 0...1 from tokens a second, in steps, so the light doesn't move with every token.
    /// A speed between two steps stays on the one it was on.
    static func liveliness(_ speed: Double?) -> Double {
        guard let s = speed else { return 0.6 }
        let exact = min(1, max(0.2, s / 24))
        if abs(exact - step) > 0.14 { step = (exact * 5).rounded() / 5 }
        return step
    }
    private static var step = 0.6

    /// "Loading Qwen4 35B, 42%", "Reading, 60%", "Thinking", "Writing": the status line in
    /// a chat, with how long it has taken once that's worth knowing.
    func words(at now: Date) -> String? {
        var s: String
        switch phase {
        case .loading: s = title.isEmpty ? "Loading the model" : "Loading " + ModelTitle.short(title.replacingOccurrences(of: "Loading ", with: ""))
        case .reading: s = "Reading"
        case .thinking: s = "Thinking"
        case .writing: s = "Writing"
        case nil: return nil
        }
        if let p = progress, phase == .loading || phase == .reading { s += ", \(Int((p * 100).rounded()))%" }
        let secs = Int(now.timeIntervalSince(since))
        if secs >= 5, phase != .writing { s += secs < 60 ? " · \(secs) s" : String(format: " · %d:%02d", secs / 60, secs % 60) }
        return s
    }
}

/// What the model is doing, under the question it's answering: a dot in the state's colour,
/// a few words, and a thin line while there's progress to show. Updates once a second.
struct LiveStatusLine: View {
    /// shown when no model phase is known (a tool running, a cloud model starting)
    var fallback = "Starting"
    var fallbackColor = Theme.Glows.thinking.a
    /// false while the model isn't part of it (searching, reading pages)
    var usesModel = true
    /// there's something to read along with: a tap opens its window
    var opens = false
    @State private var activity = ModelActivity.shared
    @State private var work = LiveWork.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                Button { work.toggle() } label: {
                    HStack(spacing: Theme.Space.s) {
                        StatusLine(text: usesModel ? activity.words(at: ctx.date) ?? fallback : fallback,
                                   color: !usesModel || activity.phase == nil ? fallbackColor : activity.color)
                        if opens { OpensMark(isOpen: work.isOpen).transition(.opacity) }
                    }
                    .contentShape(Rectangle().inset(by: -10))
                }
                .buttonStyle(.press)
                .allowsHitTesting(opens)
                .accessibilityRemoveTraits(opens ? [] : .isButton)
                if usesModel, let p = activity.progress, activity.phase == .loading || activity.phase == .reading {
                    ProgressLine(value: p, color: activity.color).frame(maxWidth: 220)
                }
            }
        }
        .transition(.opacity)
        .onScrollVisibilityChange(threshold: 0.5) { activity.isInView = $0 }
        .onDisappear { activity.isInView = false }
        .accessibilityElement(children: .combine)
    }
}
