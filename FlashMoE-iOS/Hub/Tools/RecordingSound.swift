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
        SongPlayer.makeWay()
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
    /// It plays, or it will as soon as there's more of a talk that's still being made.
    private(set) var playing = false
    var time: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    /// 1, 1.5 or 2
    private(set) var speed: Float = 1
    private var player: AVAudioPlayer?
    private var timer: Timer?
    /// More is coming (TalkMaker): at the end it waits.
    private var isGrowing = false
    /// The file, when there's more in it than what's loaded.
    private var longer: URL?

    func load(_ url: URL) {
        guard player == nil else { return }
        player = try? AVAudioPlayer(contentsOf: url)
        player?.enableRate = true
        duration = player?.duration ?? 0
    }

    func toggle() { playing ? pause() : play() }

    func play(from t: TimeInterval? = nil) {
        if longer != nil { takeLonger(at: t ?? time) }
        SongPlayer.makeWay()
        guard let p = player else { playing = isGrowing; return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        time = max(0, min(t ?? time, p.duration))
        playing = true
        sound(p, at: time)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
    }

    /// Unless that's the end: a player that's set to it may stand at its start again, and play it all.
    private func sound(_ p: AVAudioPlayer, at t: TimeInterval) {
        p.currentTime = min(t, p.duration)
        guard t < p.duration - 0.05 else { p.pause(); return }
        p.play(); p.rate = speed
    }

    private func tick() {
        guard let p = player else { return }
        if p.isPlaying {
            time = p.currentTime
            // each turn ends with a pause: that's where it goes over to the longer file
            if longer != nil, p.duration - p.currentTime < 0.3 { takeLonger(at: p.currentTime) }
            return
        }
        let isOver = p.currentTime == 0 || p.currentTime > p.duration - 0.3   // or a call came in
        if isOver, longer != nil {
            takeLonger(at: p.duration)
        } else if isOver, isGrowing {
            time = p.duration
        } else {
            time = isOver ? 0 : p.currentTime
            playing = false
            timer?.invalidate()
        }
    }

    func pause() {
        if let p = player, p.isPlaying { time = p.currentTime }
        player?.pause(); playing = false; timer?.invalidate()
    }

    func seek(_ t: TimeInterval) {
        if longer != nil, t > (player?.duration ?? 0) { takeLonger(at: t) } else { player?.currentTime = t }
        time = t
        if playing, let p = player, !p.isPlaying { sound(p, at: t) }
    }

    func nextSpeed() { speed = speed == 1 ? 1.5 : speed == 1.5 ? 2 : 1; player?.rate = speed }
    func stop() { pause(); player = nil }

    // MARK: a talk that's still being made

    /// Starts as soon as there's something to hear.
    func expect(plays: Bool) {
        isGrowing = true
        if plays { play() }
    }

    /// There are `seconds` of it now. `more`: it isn't all of it yet.
    func grew(_ url: URL, to seconds: TimeInterval, more: Bool) {
        longer = url
        isGrowing = more
        duration = seconds
        if player?.isPlaying == true { return }
        if player == nil, playing { play() } else { takeLonger(at: player == nil || !playing ? time : player?.duration ?? time) }
    }

    /// Goes on with the longer file, at `t`.
    private func takeLonger(at t: TimeInterval) {
        guard let url = longer, let p = try? AVAudioPlayer(contentsOf: url) else { return }
        longer = nil
        p.enableRate = true
        player?.stop()
        player = p
        if playing { sound(p, at: max(0, t)) } else { p.currentTime = max(0, min(t, p.duration)) }
    }
}
