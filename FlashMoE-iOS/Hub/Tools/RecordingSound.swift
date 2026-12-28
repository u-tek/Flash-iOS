/*
 * RecordingSound.swift — records a meeting, a lecture or a note (it keeps going with the
 * screen locked), and plays recordings back. The pages are RecorderPage and RecordingPage.
 */

import AVFoundation
import Foundation
import HubKit
import Observation

// MARK: - Recording

/// A recording runs, or is paused: nothing from outside the app takes its page and microphone away.
enum RecordingNow { static var isOn = false }

@Observable
final class MeetingRecorder: NSObject, AVAudioRecorderDelegate {
    enum Phase { case idle, recording, paused }
    private(set) var phase: Phase = .idle
    /// how loud the last four seconds were, 0...1 for each tenth
    private(set) var line = [Float](repeating: 0, count: 40)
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
            RecordingNow.isOn = true
            meter = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                guard let self, let r = self.recorder, r.isRecording else { return }
                r.updateMeters()
                self.line = Array(self.line.dropFirst()) + [max(0, min(1, (r.averagePower(forChannel: 0) + 50) / 50))]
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
        RecordingNow.isOn = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

// MARK: - Playback

@Observable
final class RecordingPlayer {
    private(set) var playing = false
    var time: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    /// 1, 1.5 or 2
    private(set) var speed: Float = 1
    private var player: AVAudioPlayer?
    private var timer: Timer?

    func load(_ url: URL) {
        guard player == nil else { return }
        player = try? AVAudioPlayer(contentsOf: url)
        player?.enableRate = true
        duration = player?.duration ?? 0
    }

    func toggle() { playing ? pause() : play() }

    func play(from t: TimeInterval? = nil) {
        guard let p = player else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        if let t { p.currentTime = max(0, min(t, p.duration)) }
        p.play(); p.rate = speed; playing = true
        time = p.currentTime
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, let p = self.player else { return }
            self.time = p.currentTime
            if !p.isPlaying { self.playing = false; self.timer?.invalidate() }
        }
    }

    func pause() { player?.pause(); playing = false; timer?.invalidate() }
    func seek(_ t: TimeInterval) { player?.currentTime = t; time = t }
    func nextSpeed() { speed = speed == 1 ? 1.5 : speed == 1.5 ? 2 : 1; player?.rate = speed }
    func stop() { pause(); player = nil }
}
