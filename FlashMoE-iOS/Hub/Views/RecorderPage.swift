/*
 * RecorderPage.swift — recording a meeting, a lecture or a note: the time, a line that moves
 * with what it hears, and the words as they are said (once dictation's model is on the
 * phone). It keeps going with the screen locked.
 */

import AVFoundation
import SwiftUI
import HubKit

struct RecorderPage: View {
    /// The sound file, how long it is, and when it began.
    let onDone: (URL, TimeInterval, Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var rec = MeetingRecorder()
    @State private var heard = HeardWords()
    @State private var leaving = false

    var body: some View {
        VStack(spacing: Theme.Space.xxl) {
            HStack {
                Button { if rec.phase == .idle || rec.elapsed < 3 { drop() } else { leaving = true } } label: { RoundIcon(symbol: "xmark") }
                    .buttonStyle(.press).accessibilityLabel("Don't keep it")
                Spacer()
            }
            Spacer(minLength: 0)
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                Text(RecordingReading.clock(rec.elapsed)).font(Theme.Typography.statement(64)).monospacedDigit()
                    .foregroundStyle(rec.phase == .paused ? Theme.Palette.textSecondary : Theme.Palette.text)
            }
            MovingLine(levels: rec.line).frame(height: 96).opacity(rec.phase == .paused ? 0.35 : 1)
            if let e = rec.error { TroubleLine(text: e, trouble: nil, fix: nil) }
            ScrollView {
                Text(heard.text).font(Theme.Typography.entry).foregroundStyle(Theme.Palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.hidden)
            .frame(maxHeight: 180)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.25)], startPoint: .top, endPoint: .bottom))
            Spacer(minLength: 0)
            HStack(spacing: Theme.Space.m) {
                Button(rec.phase == .paused ? "Go on" : "Pause") {
                    Feel.tick()
                    if rec.phase == .paused { rec.resume(); heard.start() } else { rec.pause(); heard.stop() }
                }
                .buttonStyle(.wideQuiet)
                Button("Done", action: keep).buttonStyle(.wideMain)
            }
            .disabled(rec.phase == .idle)
        }
        .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.l)
        .frame(maxWidth: 560)
        .clearOfFold(at: .center, margin: Theme.Space.page)
        .screenBackground()
        .animation(Theme.Motion.quick, value: rec.phase)
        .confirmationDialog("Delete this recording?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { drop() }
        }
        .onAppear { RecordingDesk.hush(); rec.start(); UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { heard.stop(); RecordingNow.isOn = false; UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: rec.phase) { old, new in if old == .idle, new == .recording { heard.start() } }
        .onChange(of: phase) { _, p in
            // the words are only for looking at; the whole recording is read once it's done
            if p == .background { heard.stop() } else if p == .active, rec.phase == .recording { heard.start() }
        }
        .interactiveDismissDisabled()
    }

    private func keep() {
        let date = rec.startedAt
        heard.stop()
        if let done = rec.finish() { Feel.done(); onDone(done.0, done.1, date) }
        dismiss()
    }

    private func drop() { heard.stop(); rec.discard(); dismiss() }
}

/// The last four seconds of sound, one bar for each tenth.
private struct MovingLine: View {
    let levels: [Float]

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(levels.indices, id: \.self) { i in
                Pill().fill(Theme.Palette.text).frame(maxWidth: .infinity)
                    .frame(height: 4 + 88 * CGFloat(levels[i]))
            }
        }
        .animation(.linear(duration: 0.1), value: levels)
        .accessibilityHidden(true)
    }
}

/// The words of what's being recorded, as they come. The recording doesn't depend on it.
@MainActor @Observable
final class HeardWords {
    private(set) var text = ""
    @ObservationIgnored private var before = ""
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var hearing: (any Hearing)?
    @ObservationIgnored private let ear = Ear()

    func start() {
        guard engine == nil, DictationPack.isUsable, let h = DictationPack.hearing(names: []), h is ModelHearing else { return }
        let e = AVAudioEngine(), f = e.inputNode.outputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else { return }
        let ear = ear
        e.inputNode.installTap(onBus: 0, bufferSize: 2048, format: f) { b, _ in ear.hear(b) }
        e.prepare()
        do { try e.start() } catch {
            DiagnosticsCenter.shared.log("[recorder] no live words: \(error.localizedDescription)")
            e.inputNode.removeTap(onBus: 0)
            return
        }
        engine = e
        hearing = h
        before = text
        h.onWords = { [weak self] said, _, _ in
            guard let self, let said else { return }
            // only the end is on screen
            self.text = String((self.before + (self.before.isEmpty || said.isEmpty ? "" : " ") + said).suffix(600))
        }
        ear.hearing = h
        h.start()
    }

    func stop() {
        guard let e = engine else { return }
        e.inputNode.removeTap(onBus: 0)
        e.stop()
        engine = nil
        ear.hearing = nil
        hearing?.cancel()
        hearing = nil
        DictationPack.restLater()
    }
}
