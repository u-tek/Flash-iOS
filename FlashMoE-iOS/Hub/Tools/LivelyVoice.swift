/*
 * LivelyVoice.swift: ZONOS3-Mini (Zyphra; model Apache 2.0, code MIT) on the phone: a voice that talks
 * rather than reads. What it sounds like is set for every sentence from what both sides say
 * (HubKit/SpeakingManner.swift). VoiceEngine makes the sound, on the GPU. iOS allows no GPU work in the
 * background, so there, and when there's no room beside the chat's model, Phonon speaks (NaturalVoice).
 */

import ComfyEngine
import HubKit
import UIKit
import VoiceEngine

enum LivelyModel {
    static let id = "voice-zonos3-mini"
    static let name = "ZONOS3-Mini"
    static var size: String { Bytes.text(LivelyVoices.bytes) }
    /// What has to be free before it's loaded: its weights and what it works with.
    static let memory = 1_650_000_000.0

    static var folder: URL { DiffusionCatalog.folder(id) }
    static var isHere: Bool { LocalModelMarker.read(folder.path) != nil }

    static var entry: CatalogEntry {
        CatalogEntry(id: id, displayName: name, repoId: LivelyVoices.repo, description: "", totalSizeBytes: LivelyVoices.bytes, quantization: "GGUF", expertLayers: 0,
                     files: LivelyVoices.files.map { RepoFile(filename: $0.name, sizeBytes: $0.bytes, url: $0.url) }, runtime: "voice")
    }

    @MainActor static func startDownload() throws {
        DownloadManager.shared.startDownload(entry: entry)
        if let e = DownloadManager.shared.error, DownloadManager.shared.activeDownload?.catalogId != id { throw ProviderError(e) }
    }

    @MainActor static func delete() async {
        await LivelyVoice.shared.giveWay()
        DownloadManager.shared.deleteModel(catalogId: id)
        LivelyDesk.shared.look()
    }
}

/// What the page in Settings shows.
@MainActor
@Observable
final class LivelyDesk {
    static let shared = LivelyDesk()
    private(set) var isHere = LivelyModel.isHere
    private(set) var isLoading = false

    func look() { isHere = LivelyModel.isHere }

    /// It's about to be used.
    func warmUp() {
        look()
        guard !isLoading, LivelyVoice.shared.canTalk else { return }
        isLoading = true
        Task {
            await LivelyVoice.shared.load()
            isLoading = false
        }
    }
}

/// Everything that touches the model runs on `line`, one thing after another.
final class LivelyVoice: @unchecked Sendable {
    static let shared = LivelyVoice()

    private let line = DispatchQueue(label: "hub.voice.lively", qos: .userInitiated)
    // only on `line`
    private var talk: VoiceTalk?
    private var numbers: [String: [Float]] = [:]
    /// Seconds of sound it makes in a second, as last seen.
    private var pace = 2.0

    // shared between threads, behind `gate`
    private let gate = NSCondition()
    private var isLoaded = false
    private var isWorking = false
    /// The app is in the background.
    private var isAway = false
    /// Goes up when everything that's being said has to stop.
    private var round = 0
    /// It was too slow beside the chat's model: not tried again until then.
    private var slowUntil = Date.distantPast
    private var rest: Task<Void, Never>?

    private init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, !self.gate.withLock({ self.isWorking }) else { return }
            Task { await self.giveWay() }
        }
    }

    /// It's on the phone, and there's room for it now.
    var canTalk: Bool {
        guard LivelyModel.isHere else { return false }
        let (away, loaded, slow) = gate.withLock { (isAway, isLoaded, slowUntil) }
        return !away && slow < Date() && (loaded || MemoryRoom.free > LivelyModel.memory)
    }

    func load() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            line.async {
                do { try self.open() } catch { Self.note(error.localizedDescription) }
                self.restLater()
                c.resume()
            }
        }
    }

    /// `text` as sound, 24,000 numbers a second, while it's being made.
    func samples(_ text: String, _ voice: String, _ manner: SpeakingManner) -> AsyncThrowingStream<[Float], Error> {
        let mine = gate.withLock { round }
        return AsyncThrowingStream { c in
            let gone = Gone()
            c.onTermination = { _ in gone.set() }
            line.async {
                do {
                    try self.open()
                    try self.say(text, LivelyVoices.voice(voice), manner, mayRun: { !gone.isSet && self.gate.withLock { !self.isAway && self.round == mine } }) { c.yield($0) }
                    c.finish()
                } catch { c.finish(throwing: error) }
                self.restLater()
            }
        }
    }

    // MARK: on `line`

    private func open() throws {
        if talk != nil { return }
        guard begin() else { throw ProviderError("The voice rests while the app is in the background") }
        defer { end() }
        let free = MemoryRoom.free
        guard free > LivelyModel.memory else { throw ProviderError("No room for the voice: \(Int(free / 1e6)) MB free") }
        let began = Date()
        EngineHooks.inUse = true
        talk = try VoiceTalk(LivelyModel.folder)
        gate.withLock { isLoaded = true }
        Self.note(String(format: "loaded in %.1f s, memory free %d, then %d MB", Date().timeIntervalSince(began), Int(free / 1e6), Int(MemoryRoom.free / 1e6)))
    }

    private func say(_ text: String, _ voice: LivelyVoices.Voice, _ manner: SpeakingManner, mayRun: () -> Bool, heard: ([Float]) -> Void) throws {
        guard let talk else { return }
        let who: [Float]
        if let n = numbers[voice.id] { who = n } else {
            who = try VoiceTalk.voice(Data(contentsOf: LivelyModel.folder.appendingPathComponent(voice.file)))
            numbers[voice.id] = who
        }
        guard begin() else { throw VoicePaused() }
        defer { end() }
        let began = Date(), waits = pace < 1.15   // slower than it's heard: a sentence is made whole first
        var rate = VoiceRate(), saved: [Float] = [], count = 0, first: TimeInterval?
        func give(_ s: [Float]) {
            guard !s.isEmpty else { return }
            if first == nil { first = Date().timeIntervalSince(began) }
            count += s.count
            if waits { saved += s } else { heard(s) }
        }
        try talk.say(text, voice: who, manner: VoiceManner(manner.controls), mayRun: mayRun) { give(rate.add($0)); return true }
        give(rate.finish())
        if !saved.isEmpty { heard(saved) }
        let took = Date().timeIntervalSince(began), long = Double(count) / NaturalVoice.sampleRate
        guard long > 1 else { return }   // too short to tell
        pace = long / max(took, 0.01)
        Self.note(String(format: "%.1f s of sound in %.1f s, the first after %.2f s", long, took, first ?? took))
        if pace < 0.6 {
            gate.withLock { slowUntil = Date().addingTimeInterval(600) }
            pace = 2
            Self.note("too slow beside the chat's model, Phonon speaks for ten minutes")
        }
    }

    // MARK: giving way

    private func begin() -> Bool {
        gate.withLock {
            guard !isAway else { return false }
            isWorking = true
            return true
        }
    }

    private func end() { gate.withLock { isWorking = false; gate.broadcast() } }

    /// Another model is about to be loaded: stops, and frees what it holds.
    func giveWay() async {
        gate.withLock { round += 1 }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            line.async {
                if self.talk != nil {
                    self.talk = nil
                    VoiceTalk.clean()
                    self.gate.withLock { self.isLoaded = false }
                    Self.note("unloaded")
                }
                c.resume()
            }
        }
    }

    /// The app goes to the background. Holds that back until the GPU is free, as iOS ends apps that use it there.
    func leave() {
        let until = Date().addingTimeInterval(2)
        gate.lock()
        isAway = true
        while isWorking, gate.wait(until: until) {}
        gate.unlock()
    }

    func comeBack() { gate.withLock { isAway = false } }

    /// Nobody has asked for it in three minutes: its memory goes.
    private func restLater() {
        rest?.cancel()
        rest = Task { [weak self] in
            try? await Task.sleep(for: .seconds(180))
            if !Task.isCancelled { await self?.giveWay() }
        }
    }

    private static func note(_ what: String) { Task { @MainActor in DiagnosticsCenter.shared.log("[voice] \(LivelyModel.name): \(what)") } }

    private final class Gone: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }
}
