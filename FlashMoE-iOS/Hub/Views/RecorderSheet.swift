/*
 * RecorderSheet.swift — record audio (a meeting, a voice note) and attach it to
 * the message. Models get its transcript, made on the phone.
 */

import SwiftUI
import AVFoundation
import HubKit

struct RecorderSheet: View {
    let onDone: (Attachment?) -> Void
    @State private var recorder: AVAudioRecorder?
    @State private var started: Date?
    @State private var error: String?
    private let url = FileManager.default.temporaryDirectory.appendingPathComponent("recording-\(UUID().uuidString).m4a")

    var body: some View {
        NavigationStack {
            VStack(spacing: 28) {
                Spacer()
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    Text(elapsed).font(.system(size: 54, weight: .light, design: .rounded).monospacedDigit())
                }
                Button {
                    recorder == nil ? start() : finish()
                } label: {
                    ZStack {
                        Circle().stroke(.secondary.opacity(0.4), lineWidth: 4).frame(width: 84, height: 84)
                        if recorder == nil {
                            Circle().fill(.red).frame(width: 66, height: 66)
                        } else {
                            RoundedRectangle(cornerRadius: 8).fill(.red).frame(width: 34, height: 34)
                        }
                    }
                }
                .accessibilityLabel(recorder == nil ? "Record" : "Stop and attach")
                Text(recorder == nil ? "Tap to record" : "Tap to stop and attach").foregroundStyle(.secondary)
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                Spacer()
            }
            .frame(maxWidth: .infinity)
            .navigationTitle("Record audio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { recorder?.stop(); recorder = nil; onDone(nil) }
                }
            }
        }
        .interactiveDismissDisabled(recorder != nil)
    }

    private var elapsed: String {
        guard let started else { return "0:00" }
        let s = Int(Date().timeIntervalSince(started))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private func start() {
        Task { @MainActor in
            guard await AVAudioApplication.requestRecordPermission() else {
                error = "Allow the microphone for this app in Settings."; return
            }
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.record, mode: .default)
                try session.setActive(true)
                let r = try AVAudioRecorder(url: url, settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 22_050,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
                ])
                guard r.record() else { error = "Couldn't start recording."; return }
                recorder = r
                started = Date()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func finish() {
        recorder?.stop()
        recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        guard let data = try? Data(contentsOf: url) else { onDone(nil); return }
        try? FileManager.default.removeItem(at: url)
        let name = "Recording \(Date().formatted(date: .omitted, time: .shortened)).m4a"
        onDone(AttachmentStore.save(data, mimeType: "audio/mp4", displayName: name))
    }
}
