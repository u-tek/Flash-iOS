/*
 * SpeechModel.swift — Parakeet Ultra (NVIDIA's Parakeet TDT 0.6B v3, trained further by
 * Moondream; CC BY 4.0) on the phone through FluidAudio: speech to text with punctuation in
 * 25 European languages. It runs on the Neural Engine, away from the GPU the chat model
 * needs. `LiveTranscript` reads a microphone's sound over and over while someone talks, so
 * the words show at once and get corrected as the sentence goes on. No UI here: CI runs this
 * file on a Mac (tools/voice-test).
 */

import AVFoundation
import FluidAudio
import Foundation
import HubKit

actor SpeechModel {
    static let shared = SpeechModel()
    static let size = "632 MB"
    static let page = URL(string: "https://huggingface.co/moondream/parakeet-ultra")!
    /// What it takes while loaded. It runs on the Neural Engine, outside the app's own memory:
    /// 43 MB on a Mac; the log says how much on this phone.
    static let memoryMB = 250
    static let rate = 16_000.0

    static var isOnPhone: Bool {
        AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: .ultra), version: .ultra)
    }

    /// The phone's languages, the first one first.
    private static var languages: [Language?] {
        Locale.preferredLanguages.map { Language(rawValue: Locale(identifier: $0).language.languageCode?.identifier ?? "") }
    }

    /// The phone's language is one it was made for.
    static var knowsLanguage: Bool { languages.first.map { $0 != nil } ?? true }
    static var isEnglish: Bool { languages.first.flatMap { $0 } == .english }

    /// Keeps it to the alphabet of the phone's languages when they share one.
    private static let alphabet: Language? = {
        let all = languages.compactMap { $0 }
        guard let first = all.first, all.count == languages.count, all.allSatisfy({ $0.script == first.script }) else { return nil }
        return first == .french && all.count > 1 ? .english : first   // French also drops English words
    }()

    private var models: AsrModels?
    private var manager: AsrManager?
    private var loading: Task<AsrModels, Error>?
    private var names: [String] = []
    private var lastUse = Date()

    /// Downloads what's missing and loads it. The first time, Core ML also prepares it for this phone.
    func load(_ progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        _ = try await withTaskCancellationHandler { try await ready(progress) } onCancel: { Task { await self.stopLoading() } }
    }

    private func stopLoading() { loading?.cancel() }

    private func ready(_ progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> AsrManager {
        if let manager { return manager }
        let t = loading ?? Task {
            try await AsrModels.downloadAndLoad(version: .ultra, progressHandler: { p in
                if case .downloading = p.phase { progress(p.fractionCompleted) }
            })
        }
        loading = t
        defer { loading = nil }
        let m = try await t.value
        if let manager { return manager }   // someone else was waiting for it too
        Self.noBackup("FluidAudio")
        let new = AsrManager(models: m)
        models = m
        manager = new
        names = []
        return new
    }

    func unload() { manager = nil; models = nil }

    /// Nothing was read for this long.
    var idle: TimeInterval { Date().timeIntervalSince(lastUse) }

    /// The words in 16 kHz sound. `names` are spelled the way they're given.
    func words(_ samples: [Float], names: [String] = []) async throws -> [HeardWord] {
        guard Double(samples.count) >= Self.rate * 0.4 else { return [] }
        let m = try await ready()
        if names != self.names {
            self.names = names
            await m.setCustomVocabulary(names.map { CustomVocabularyTerm(text: $0) })
        }
        lastUse = Date()
        return try await Self.read(m) { try await m.transcribe(samples, decoderState: &$0, language: Self.alphabet) }
            .map { HeardWord(Dictated.spelled($0.text, like: names), $0.start, $0.end) }
    }

    /// A recording of any length. `progress` gets the text so far.
    func words(in file: URL, progress: (@Sendable (String) -> Void)? = nil) async throws -> [HeardWord] {
        _ = try await ready()
        guard let models else { return [] }
        let m = AsrManager(models: models)   // its own, so dictation's names stay out of it
        if let progress {
            let parts = Parts()
            await m.setWindowHandler { w in progress(parts.add(w.index, w.text)) }
        }
        lastUse = Date()
        defer { lastUse = Date() }
        return try await Self.read(m) { try await m.transcribe(file, decoderState: &$0, language: Self.alphabet) }
    }

    private static func read(_ m: AsrManager, _ go: (inout TdtDecoderState) async throws -> ASRResult) async throws -> [HeardWord] {
        var state = TdtDecoderState.make(decoderLayers: await m.decoderLayerCount)
        let r = try await go(&state)
        return buildWordTimings(from: r.tokenTimings ?? []).map { HeardWord($0.word, $0.startTime, $0.endTime) }
    }

    /// Parts of a long recording, which can come out of order.
    private final class Parts: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [Int: String] = [:]
        func add(_ i: Int, _ t: String) -> String {
            lock.withLock { all[i] = t; return all.sorted { $0.key < $1.key }.map(\.value).joined(separator: " ") }
        }
    }

    /// Models can be downloaded again: they don't go in the phone's backup.
    static func noBackup(_ folder: String) {
        guard var u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent(folder) else { return }
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
    }
}

/// Microphone sound the way the model takes it, kept until it's been read. Filled on the audio thread.
final class SoundKeeper: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var converter: AVAudioConverter?
    private var loudest: Float = 0
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: SpeechModel.rate, channels: 1, interleaved: false)!

    /// One channel, any rate.
    func add(_ b: AVAudioPCMBuffer) {
        lock.withLock {
            if converter?.inputFormat != b.format { converter = AVAudioConverter(from: b.format, to: format) }
            guard let converter, b.frameLength > 0,
                  let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(b.frameLength) * SpeechModel.rate / b.format.sampleRate) + 64)
            else { return }
            var given = false
            converter.convert(to: out, error: nil) { _, status in
                status.pointee = given ? .noDataNow : .haveData
                defer { given = true }
                return given ? nil : b
            }
            guard let from = out.floatChannelData?[0] else { return }
            let new = UnsafeBufferPointer(start: from, count: Int(out.frameLength))
            for s in new { loudest = max(loudest, abs(s)) }
            samples.append(contentsOf: new)
        }
    }

    var seconds: Double { lock.withLock { Double(samples.count) / SpeechModel.rate } }
    var all: [Float] { lock.withLock { samples } }
    /// More than the hiss of a quiet room.
    var hasSound: Bool { lock.withLock { loudest > 0.004 } }

    func drop(_ seconds: Double) {
        lock.withLock { samples.removeFirst(min(samples.count, max(0, Int(seconds * SpeechModel.rate)))) }
    }

    // MARK: helpers for the audio thread

    /// With echo cancelling some phones hand over several channels; the first is the voice.
    static func mono(_ b: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard b.format.channelCount > 1, let from = b.floatChannelData?[0] else { return b }
        guard let f = AVAudioFormat(standardFormatWithSampleRate: b.format.sampleRate, channels: 1),
              let out = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: b.frameLength), let to = out.floatChannelData?[0] else { return nil }
        let step = b.format.isInterleaved ? Int(b.format.channelCount) : 1
        for i in 0..<Int(b.frameLength) { to[i] = from[i * step] }
        out.frameLength = b.frameLength
        return out
    }

    /// How loud it is, 0...1 for roughly -50 to 0 dB.
    static func level(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let ch = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += ch[i] * ch[i] }
        let db = 20 * log10(max(sqrt(sum / Float(buffer.frameLength)), 1e-6))
        return max(0, min(1, (db + 50) / 50))
    }
}

/// Words from a microphone while someone is talking.
@MainActor
final class LiveTranscript {
    nonisolated let sound = SoundKeeper()
    private(set) var spoken = SpokenText()
    private let names: [String]
    private var loop: Task<Void, Never>?
    /// The words changed.
    var onChange: (() -> Void)?
    var onError: ((Error) -> Void)?
    /// How long the last reading took.
    private(set) var took: TimeInterval = 0
    private(set) var readings = 0
    /// Seconds of sound done with.
    private var dropped = 0.0
    var heard: Double { dropped + sound.seconds }
    /// bumped by `forget`: a reading that was already going on is out of date
    private var cuts = 0

    /// Time between readings, when the phone is quicker than that.
    static let every = Duration.milliseconds(350)

    init(names: [String] = []) { self.names = names }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            var read = 0.0
            while !Task.isCancelled {
                let began = ContinuousClock.now
                guard let self else { return }
                let now = self.sound.seconds
                if self.sound.hasSound, abs(now - read) >= 0.1 {
                    do { try await self.read() } catch {
                        if !Task.isCancelled { self.onError?(error) }
                        return
                    }
                    read = self.sound.seconds
                }
                try? await Task.sleep(until: began + Self.every, clock: .continuous)
            }
        }
    }

    private func read() async throws {
        let samples = sound.all, length = Double(samples.count) / SpeechModel.rate, cut = cuts
        let t = Date()
        let words = try await SpeechModel.shared.words(samples, names: names)
        took = Date().timeIntervalSince(t)
        readings += 1
        guard cut == cuts else { return }
        let old = spoken.text
        let done = spoken.read(words, length: length)
        if done > 0 { sound.drop(done); dropped += done }
        // a long silence before anything is said: keep only its end
        if spoken.isEmpty, length > 8 { sound.drop(length - 2); dropped += length - 2 }
        if spoken.text != old || !words.isEmpty { onChange?() }
    }

    /// Stops listening; the words, with the last of the sound read too.
    func finish() async -> String {
        loop?.cancel()
        await loop?.value
        loop = nil
        if sound.hasSound { do { try await read() } catch { onError?(error) } }
        return spoken.text
    }

    func cancel() {
        loop?.cancel()
        loop = nil
        cuts += 1
        onChange = nil
        onError = nil
    }

    /// The first `n` words weren't for us (the phone's own voice).
    func forget(_ n: Int) {
        guard n > 0 else { return }
        cuts += 1
        sound.drop(spoken.forget(first: n))
    }
}
