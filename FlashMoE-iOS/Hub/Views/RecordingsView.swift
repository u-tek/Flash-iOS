/*
 * RecordingsView.swift — Library → Recordings: record a meeting or lecture
 * (keeps going with the screen locked), read its transcript, jump to any
 * moment, have a model write notes, or ask about it in a chat.
 */

import SwiftUI
import AVFoundation
import HubKit

struct RecordingsView: View {
    var onOpenChat: (UUID) -> Void
    @State private var recordings = RecordingStore.shared
    @State private var recording = false

    var body: some View {
        List {
            Section {
                Button { recording = true } label: {
                    Label("New recording", systemImage: "record.circle").font(.headline)
                }
            } footer: {
                Text("Keeps recording with the screen locked. The transcript is made on this iPhone; notes use the model you pick.")
            }
            if recordings.items.isEmpty {
                ContentUnavailableView("No recordings yet", systemImage: "waveform",
                                       description: Text("Record a meeting, lecture or voice note to get a transcript and notes."))
            }
            ForEach(recordings.items) { r in
                NavigationLink { RecordingDetailView(id: r.id, onOpenChat: onOpenChat) } label: { RecordingRow(recording: r) }
                    .swipeActions { Button("Delete", role: .destructive) { recordings.delete(r.id) } }
            }
        }
        .fullScreenCover(isPresented: $recording) { MeetingRecorderView() }
    }
}

private struct RecordingRow: View {
    let recording: Recording
    @State private var store = RecordingStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            Text(recording.title).font(.headline).lineLimit(2)
            HStack(spacing: Theme.Space.s) {
                Text(recording.date.formatted(date: .abbreviated, time: .shortened))
                Text(Transcriber.clock(recording.duration))
                if store.transcribing[recording.id] != nil { Text("Transcribing…") }
                else if store.writing[recording.id] != nil { Text("Writing notes…") }
                else if recording.notes != nil { Image(systemName: "list.bullet.clipboard").accessibilityLabel("Has notes") }
                if recording.error != nil { Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.Palette.danger) }
            }
            .font(Theme.Typography.meta).foregroundStyle(.secondary)
        }
        .padding(.vertical, Theme.Space.xxs)
    }
}

// MARK: - Recording

@Observable
final class MeetingRecorder: NSObject, AVAudioRecorderDelegate {
    enum Phase { case idle, recording, paused }
    private(set) var phase: Phase = .idle
    private(set) var level: Float = 0
    private(set) var error: String?
    private var recorder: AVAudioRecorder?
    private(set) var startedAt = Date()
    private var meter: Timer?
    private var interrupted: NSObjectProtocol?
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("meeting-\(UUID().uuidString).m4a")

    var elapsed: TimeInterval { recorder?.currentTime ?? 0 }

    func start() {
        AVAudioApplication.requestRecordPermission { ok in
            DispatchQueue.main.async {
                if ok { self.begin() } else { self.error = "Microphone access is off. Turn it on in Settings → Privacy → Microphone." }
            }
        }
    }

    private func begin() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 22_050,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 48_000,
            ]
            let r = try AVAudioRecorder(url: file, settings: settings)
            r.delegate = self
            r.isMeteringEnabled = true
            guard r.record() else { throw NSError(domain: "rec", code: 1, userInfo: [NSLocalizedDescriptionKey: "Recording couldn't start."]) }
            recorder = r; startedAt = Date(); phase = .recording
            meter = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                guard let self, let r = self.recorder, r.isRecording else { self?.level = 0; return }
                r.updateMeters()
                self.level = max(0, min(1, (r.averagePower(forChannel: 0) + 50) / 50))
            }
            // A phone call pauses recording; carry on when it ends.
            interrupted = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
                guard let self, let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      AVAudioSession.InterruptionType(rawValue: raw) == .ended, self.phase == .recording else { return }
                try? AVAudioSession.sharedInstance().setActive(true)
                self.recorder?.record()
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func pause() { recorder?.pause(); phase = .paused }
    func resume() { recorder?.record(); phase = .recording }

    /// Stops and returns the file and its length, or nil if nothing was recorded.
    func finish() -> (URL, TimeInterval)? {
        let length = elapsed
        stopAll()
        return length >= 1 ? (file, length) : nil
    }

    func discard() {
        stopAll()
        try? FileManager.default.removeItem(at: file)
    }

    private func stopAll() {
        recorder?.stop(); recorder = nil
        meter?.invalidate(); meter = nil
        if let interrupted { NotificationCenter.default.removeObserver(interrupted) }
        interrupted = nil
        phase = .idle
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

struct MeetingRecorderView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var rec = MeetingRecorder()
    @State private var confirmDiscard = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 32) {
                Spacer()
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    Text(Transcriber.clock(rec.elapsed))
                        .font(.system(size: 64, weight: .light, design: .rounded).monospacedDigit())
                }
                Capsule().fill(Theme.Palette.accent.opacity(0.25))
                    .frame(width: 220, height: 8)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Theme.Palette.accent).frame(width: 220 * CGFloat(rec.level), height: 8)
                            .animation(.linear(duration: 0.1), value: rec.level)
                    }
                    .accessibilityHidden(true)
                Text(rec.phase == .paused ? "Paused" : rec.phase == .recording ? "Recording" : "Starting…")
                    .font(Theme.Typography.secondary).foregroundStyle(.secondary)
                if let e = rec.error { ErrorNotice(text: e).padding(.horizontal) }
                Spacer()
                HStack(spacing: 48) {
                    Button {
                        rec.phase == .paused ? rec.resume() : rec.pause()
                    } label: {
                        Image(systemName: rec.phase == .paused ? "play.fill" : "pause.fill")
                            .font(.title).frame(width: 64, height: 64)
                            .background(Theme.Palette.surface, in: Circle())
                    }
                    .disabled(rec.phase == .idle)
                    .accessibilityLabel(rec.phase == .paused ? "Resume" : "Pause")
                    Button { save() } label: {
                        Image(systemName: "stop.fill").font(.title).foregroundStyle(.white)
                            .frame(width: 80, height: 80).background(Theme.Palette.danger, in: Circle())
                    }
                    .disabled(rec.phase == .idle)
                    .accessibilityLabel("Stop and save")
                }
                .buttonStyle(.plain)
                .padding(.bottom, 40)
            }
            .frame(maxWidth: .infinity)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Discard") {
                        if rec.phase == .idle { close() } else { confirmDiscard = true }
                    }
                }
            }
            .confirmationDialog("Throw away this recording?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard recording", role: .destructive) { close() }
            }
        }
        .onAppear { rec.start(); UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .interactiveDismissDisabled()
    }

    private func save() {
        let date = rec.startedAt
        if let done = rec.finish() {
            RecordingStore.shared.add(file: done.0, duration: done.1, date: date)
        }
        dismiss()
    }

    private func close() { rec.discard(); dismiss() }
}

// MARK: - Playback

@Observable
final class RecordingPlayer {
    private(set) var playing = false
    var time: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private var player: AVAudioPlayer?
    private var timer: Timer?

    func load(_ url: URL) {
        guard player == nil else { return }
        player = try? AVAudioPlayer(contentsOf: url)
        duration = player?.duration ?? 0
    }

    func toggle() { playing ? pause() : play() }

    func play(from t: TimeInterval? = nil) {
        guard let p = player else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        if let t { p.currentTime = max(0, min(t, p.duration)) }
        p.play(); playing = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, let p = self.player else { return }
            self.time = p.currentTime
            if !p.isPlaying { self.playing = false; self.timer?.invalidate() }
        }
    }

    func pause() { player?.pause(); playing = false; timer?.invalidate() }
    func seek(_ t: TimeInterval) { player?.currentTime = t; time = t }
    func stop() { pause(); player = nil }
}

struct RecordingDetailView: View {
    let id: UUID
    var onOpenChat: (UUID) -> Void
    @Environment(ConversationStore.self) private var conversations
    @Environment(ProviderStore.self) private var providers
    @State private var store = RecordingStore.shared
    @State private var player = RecordingPlayer()
    @State private var tab = 0
    @State private var pickModel = false
    @State private var notesModel: ModelRef?
    @State private var renaming = false
    @State private var newTitle = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let r = store.recording(id) {
            content(r)
        } else {
            ContentUnavailableView("Recording deleted", systemImage: "waveform")
        }
    }

    private func content(_ r: Recording) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                Text(r.title).font(Theme.Typography.answerTitle)
                Text("\(r.date.formatted(date: .complete, time: .shortened)) · \(Transcriber.clock(r.duration))")
                    .font(Theme.Typography.meta).foregroundStyle(.secondary)
                playerBar
                Picker("Show", selection: $tab) { Text("Notes").tag(0); Text("Transcript").tag(1) }
                    .pickerStyle(.segmented)
                if let e = r.error { ErrorNotice(text: e) }
                if tab == 0 { notes(r) } else { transcript(r) }
            }
            .padding()
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Ask about it in a chat", systemImage: "bubble.left.and.text.bubble.right") { ask(r) }
                        .disabled((r.segments ?? []).isEmpty)
                    ShareLink(item: shareText(r)) { Label("Share notes and transcript", systemImage: "square.and.arrow.up") }
                    ShareLink(item: store.url(r)) { Label("Share audio", systemImage: "waveform") }
                    Button("Rename", systemImage: "pencil") { newTitle = r.title; renaming = true }
                    Button("Transcribe again", systemImage: "arrow.clockwise") { store.transcribe(r.id) }
                        .disabled(store.transcribing[r.id] != nil)
                    Button("Delete", systemImage: "trash", role: .destructive) { player.stop(); store.delete(r.id); dismiss() }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .alert("Rename", isPresented: $renaming) {
            TextField("Title", text: $newTitle)
            Button("Save") { let t = newTitle.trimmingCharacters(in: .whitespaces); if !t.isEmpty { store.update(r.id) { $0.title = t } } }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $pickModel) { ModelPickerView(selection: $notesModel) }
        .onChange(of: notesModel) { _, ref in
            guard let ref else { return }
            store.writeNotes(r.id, model: ref)
            notesModel = nil
        }
        .onAppear { player.load(store.url(r)) }
        .onDisappear { player.pause() }
    }

    private var playerBar: some View {
        VStack(spacing: Theme.Space.xs) {
            HStack(spacing: Theme.Space.l) {
                Button { player.toggle() } label: {
                    Image(systemName: player.playing ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 40))
                }
                .buttonStyle(.plain).foregroundStyle(Theme.Palette.accent)
                .accessibilityLabel(player.playing ? "Pause" : "Play")
                Slider(value: Binding(get: { player.time }, set: { player.seek($0) }), in: 0...max(player.duration, 1))
            }
            HStack {
                Text(Transcriber.clock(player.time))
                Spacer()
                Text(Transcriber.clock(player.duration))
            }
            .font(Theme.Typography.meta.monospacedDigit()).foregroundStyle(.secondary)
        }
        .card()
    }

    @ViewBuilder
    private func notes(_ r: Recording) -> some View {
        if let partial = store.writing[r.id] {
            HStack { ProgressView(); Text("Writing notes…").foregroundStyle(.secondary) }
            if !partial.isEmpty { MarkdownView(text: RecordingStore.body(partial)) }
        } else if let n = r.notes {
            MarkdownView(text: n)
            if let m = r.notesModel { Text("Written by \(m)").font(Theme.Typography.meta).foregroundStyle(.tertiary) }
            Button("Write again with…") { pickModel = true }.font(Theme.Typography.secondary)
        } else if store.transcribing[r.id] != nil {
            Text("Notes can be written once the transcript is ready.").foregroundStyle(.secondary)
        } else if (r.segments ?? []).isEmpty {
            Text("No transcript yet.").foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                Text("Summary, decisions, action items and open questions from the transcript.")
                    .font(Theme.Typography.secondary).foregroundStyle(.secondary)
                if let def = providers.resolvedDefault() {
                    Button { store.writeNotes(r.id, model: def) } label: {
                        Label("Write notes with \(providers.label(def))", systemImage: "sparkles")
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button("Choose another model…") { pickModel = true }.font(Theme.Typography.secondary)
            }
        }
    }

    @ViewBuilder
    private func transcript(_ r: Recording) -> some View {
        if let partial = store.transcribing[r.id] {
            HStack { ProgressView(); Text("Transcribing on this iPhone…").foregroundStyle(.secondary) }
            if !partial.isEmpty { Text(partial).foregroundStyle(.secondary).textSelection(.enabled) }
        } else if let segs = r.segments, !segs.isEmpty {
            LazyVStack(alignment: .leading, spacing: Theme.Space.m) {
                ForEach(Array(segs.enumerated()), id: \.offset) { _, s in
                    let current = player.time >= s.start && player.playing
                    Button { player.play(from: s.start) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                            Text(Transcriber.clock(s.start)).font(Theme.Typography.code)
                                .foregroundStyle(Theme.Palette.accent)
                            Text(s.text.trimmingCharacters(in: .whitespaces)).foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Plays from here")
                    .opacity(current || !player.playing ? 1 : 0.85)
                }
            }
        } else {
            Button("Transcribe") { store.transcribe(r.id) }
        }
    }

    private func shareText(_ r: Recording) -> String {
        var s = "# \(r.title)\n\(r.date.formatted(date: .complete, time: .shortened))\n\n"
        if let n = r.notes { s += n + "\n\n" }
        if !(r.segments ?? []).isEmpty { s += "## Transcript\n\n" + r.transcript }
        return s
    }

    private func ask(_ r: Recording) {
        guard let chat = store.chat(about: r.id, store: conversations, model: providers.resolvedDefault()) else { return }
        player.pause()
        onOpenChat(chat)
    }
}
