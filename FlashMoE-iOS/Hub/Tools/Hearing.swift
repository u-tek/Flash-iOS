/*
 * Hearing.swift — turns the microphone's sound into words while it comes in, for voice mode
 * and dictation: with Parakeet once it's on the phone (SpeechModel), with the iPhone's own
 * recognizer until then and for languages Parakeet doesn't know.
 */

import AVFoundation
import Foundation
import HubKit
import os
import Speech

@MainActor
protocol Hearing: AnyObject {
    /// One channel of sound, on the audio thread.
    nonisolated func hear(_ sound: AVAudioPCMBuffer)
    /// What was heard so far. `over`: it has stopped by itself; `failed`: with an error.
    var onWords: ((_ text: String?, _ over: Bool, _ failed: Bool) -> Void)? { get set }
    /// The start of the text that isn't expected to change.
    var settled: String { get }
    func start()
    /// Stops, and reads the last of the sound.
    func finish() async -> String
    func cancel()
    /// The first `n` words weren't for us. False: they stay in what's heard.
    func forget(_ n: Int) -> Bool
}

/// Dictation's model.
@MainActor
enum DictationPack {
    static let shared = ModelPack("Dictation", size: SpeechModel.size,
                                  wanted: { SpeechModel.knowsLanguage },
                                  busy: { ModelHearing.listening > 0 },
                                  onPhone: { SpeechModel.isOnPhone },
                                  load: {
                                      let began = Date(), before = leftMB
                                      try await SpeechModel.shared.load($0)
                                      let note = String(format: "[dictation] speech model ready in %.1f s, memory left %d, then %d MB", Date().timeIntervalSince(began), before, leftMB)
                                      await MainActor.run { DiagnosticsCenter.shared.log(note) }
                                  },
                                  unload: { Task { await SpeechModel.shared.unload() } })

    static var isUsable: Bool { SpeechModel.knowsLanguage && shared.isOnPhone }

    private nonisolated static var leftMB: Int { Int(os_proc_available_memory() / 1_048_576) }

    /// It's in memory, or there's room for it beside the chat's model.
    private static var fits: Bool {
        if shared.state == .ready { return true }
        let left = leftMB
        #if targetEnvironment(simulator)
        return true
        #else
        if left < SpeechModel.memoryMB + 400 {
            DiagnosticsCenter.shared.log("[dictation] no room for the speech model: \(left) MB left")
            return false
        }
        return true
        #endif
    }

    /// `language`: one that's being learned, which only the iPhone's own recognizer knows.
    static func hearing(names: [String], language: String? = nil) -> (any Hearing)? {
        if let language { return AppleHearing(language) }
        if isUsable, fits {
            shared.warmUp()
            return ModelHearing(names: names)
        }
        return AppleHearing()
    }

    /// A recording's words, or nil when another recognizer has to read it.
    static func transcribe(_ url: URL, progress: (@MainActor (String) -> Void)?) async -> [Transcriber.Segment]? {
        guard isUsable, fits else { return nil }
        ModelHearing.listening += 1
        DiagnosticsCenter.shared.doing("voice", "reading a recording")
        shared.warmUp()
        defer {
            ModelHearing.listening -= 1
            DiagnosticsCenter.shared.doing("voice", nil)
            restLater()
        }
        do {
            let words = try await SpeechModel.shared.words(in: url) { t in
                if let progress { Task { @MainActor in progress(t) } }
            }
            return Dictated.sentences(words).map { Transcriber.Segment(start: $0.start, text: $0.text) }
        } catch {
            DiagnosticsCenter.shared.log("[dictation] recording: \(error.localizedDescription)")
            return nil
        }
    }

    /// What the iPhone's own recognizer needs permission for.
    static func allowed(_ language: String? = nil) async -> Bool {
        if isUsable, language == nil { return true }
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
    }

    /// Lets go of the model when nobody has used it for a while.
    static func restLater() {
        rest?.cancel()
        rest = Task {
            try? await Task.sleep(for: .seconds(180))
            guard !Task.isCancelled, ModelHearing.listening == 0, await SpeechModel.shared.idle > 170 else { return }
            shared.letGo()
        }
    }
    private static var rest: Task<Void, Never>?
}

@MainActor
final class ModelHearing: Hearing {
    /// How many are listening now: the model stays in memory for them.
    fileprivate(set) static var listening = 0

    var onWords: ((String?, Bool, Bool) -> Void)?
    private let live: LiveTranscript
    private nonisolated let sound: SoundKeeper
    private var on = false

    init(names: [String]) {
        live = LiveTranscript(names: names)
        sound = live.sound
    }

    nonisolated func hear(_ b: AVAudioPCMBuffer) { sound.add(b) }

    var settled: String { live.spoken.settled }

    func start() {
        guard !on else { return }
        on = true
        Self.listening += 1
        DiagnosticsCenter.shared.doing("voice", "listening")
        live.onChange = { [weak self] in
            guard let self else { return }
            self.onWords?(self.live.spoken.text, false, false)
        }
        live.onError = { [weak self] e in
            DiagnosticsCenter.shared.log("[dictation] \(e.localizedDescription)")
            self?.onWords?(self?.live.spoken.text, true, true)
        }
        live.start()
    }

    func finish() async -> String {
        live.onChange = nil
        let t = await live.finish()
        off()
        return t
    }

    func cancel() {
        live.cancel()
        onWords = nil
        off()
    }

    func forget(_ n: Int) -> Bool { live.forget(n); return true }

    private func off() {
        guard on else { return }
        on = false
        Self.listening -= 1
        DiagnosticsCenter.shared.doing("voice", nil)
        DiagnosticsCenter.shared.log(String(format: "[dictation] heard %.0f s in %d readings, the last took %.2f s", live.heard, live.readings, live.took))
        DictationPack.restLater()
    }
}

/// The iPhone's recognizer. It stops by itself after a while.
@MainActor
final class AppleHearing: Hearing {
    var onWords: ((String?, Bool, Bool) -> Void)?
    private let recognizer: SFSpeechRecognizer
    private nonisolated(unsafe) let request = SFSpeechAudioBufferRecognitionRequest()
    private var task: SFSpeechRecognitionTask?
    private var heard = ""
    private var ended: (() -> Void)?
    private var isOver = false

    init?(_ language: String? = nil) {
        let made: SFSpeechRecognizer? = if let language { SFSpeechRecognizer(locale: Locale(identifier: language)) } else { SFSpeechRecognizer() }
        guard let r = made, r.isAvailable, r.supportsOnDeviceRecognition || Seal.mayHear else { return nil }
        recognizer = r
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if r.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
    }

    nonisolated func hear(_ b: AVAudioPCMBuffer) { request.append(b) }

    var settled: String { "" }

    func start() {
        guard task == nil else { return }
        if !request.requiresOnDeviceRecognition { Seal.heard() }
        task = recognizer.recognitionTask(with: request) { [weak self] result, err in
            let text = result?.bestTranscription.formattedString
            let over = err != nil || result?.isFinal == true, failed = err != nil
            Task { @MainActor in self?.got(text, over, failed) }
        }
    }

    private func got(_ text: String?, _ over: Bool, _ failed: Bool) {
        if let text, !text.isEmpty { heard = text }
        if over { isOver = true }
        onWords?(text, over, failed)
        if over { ended?(); ended = nil }
    }

    func finish() async -> String {
        request.endAudio()
        if !isOver, task != nil {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                var done = false
                let end = { if !done { done = true; c.resume() } }
                ended = end
                Task { try? await Task.sleep(for: .seconds(2)); end() }
            }
        }
        let t = heard
        cancel()
        return t
    }

    func cancel() {
        onWords = nil
        request.endAudio()
        task?.cancel()
        task = nil
    }

    func forget(_ n: Int) -> Bool { false }
}

/// The microphone's end: gives its sound to whoever is listening, on the audio thread.
final class Ear: @unchecked Sendable {
    private let lock = NSLock()
    private var current: (any Hearing)?
    private var kept: SoundKeeper?
    private var lastLevel = 0.0
    /// The page wants the sound too, not only its words: the same microphone, once more.
    var keeper: SoundKeeper? {
        get { lock.withLock { kept } }
        set { lock.withLock { kept = newValue } }
    }
    /// 0...1, ten times a second at most.
    var onLevel: (@Sendable (Float) -> Void)?

    var hearing: (any Hearing)? {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    func hear(_ buffer: AVAudioPCMBuffer) {
        guard let h = hearing, let one = SoundKeeper.mono(buffer) else { return }
        h.hear(one)
        keeper?.add(one)
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastLevel >= 0.09 else { return }
        lastLevel = now
        onLevel?(SoundKeeper.level(one))
    }
}
