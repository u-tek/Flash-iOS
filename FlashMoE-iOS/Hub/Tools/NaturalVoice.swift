/*
 * NaturalVoice.swift — the voices of voice mode and Read aloud. The usual one is Phonon
 * (Gradium's 31M text-to-speech model, Apache 2.0) on the phone through FluidAudio: it runs
 * on the Neural Engine, away from the GPU the chat model needs, and streams, so sound starts
 * with the first words. It downloads once (173 MB). Others to pick in Settings → Voice:
 * Kokoro on the phone, OpenAI's voices with the user's own key, and the iPhone's own, which
 * also stands in until Phonon is there, for other languages, and when a voice fails.
 * VoicePlayer plays them all.
 */

import AVFoundation
import FluidAudio
import Foundation
import HubKit
import NaturalLanguage
import Network
import Observation
import UIKit

enum NaturalVoice {
    static let sourceKey = "hub.voice.source"     // "phonon", "kokoro", "system" or an OpenAI provider's UUID
    static let voiceKey = "hub.voice.name"
    static let kokoroVoiceKey = "hub.voice.kokoro"
    static let phononVoiceKey = "hub.voice.phonon"
    static let phononSource = "phonon"
    static let kokoroSource = "kokoro"
    static let systemSource = "system"
    /// Until the user picks one.
    static let defaultSource = phononSource
    static let voices = ["coral", "nova", "shimmer", "sage", "alloy", "ash", "ballad", "echo", "fable", "onyx", "verse"]
    static let model = "gpt-4o-mini-tts"
    /// All voices play as 24 kHz mono.
    static let sampleRate = 24_000.0

    struct Voice: Identifiable, Sendable { let id: String; let name: String }

    enum Config: Sendable, Hashable {
        case phonon(String)
        case kokoro(String)
        case openAI(URL, key: String, voice: String)

        var onDevice: Bool { if case .openAI = self { return false }; return true }
    }

    @MainActor
    static var source: String { UserDefaults.standard.string(forKey: sourceKey) ?? defaultSource }

    /// OpenAI accounts with a key (the only ones that offer this voice API).
    @MainActor
    static func candidates(_ providers: ProviderStore) -> [ProviderConfig] {
        providers.cloudProviders.filter { p in
            p.kind == .openAICompatible && (URL(string: p.baseURL)?.host?.hasSuffix("openai.com") ?? false)
                && !(providers.apiKey(p.id) ?? "").isEmpty
        }
    }

    /// The voice to use now, or nil for the iPhone's own.
    @MainActor
    static func current() async -> Config? {
        let defaults = UserDefaults.standard
        switch source {
        case phononSource:
            guard await VoicePack.shared.readySoon() else { return nil }
            return .phonon(defaults.string(forKey: phononVoiceKey) ?? PhononVoice.voices[0].id)
        case kokoroSource:
            return .kokoro(defaults.string(forKey: kokoroVoiceKey) ?? KokoroVoice.voices[0].id)
        case systemSource:
            return nil
        default:
            let providers = HubServices.shared.providers
            guard let id = UUID(uuidString: source), let p = providers.provider(id), let key = providers.apiKey(id), !key.isEmpty,
                  let base = URL(string: p.baseURL) else { return nil }
            return .openAI(base.appendingPathComponent("audio/speech"), key: key, voice: defaults.string(forKey: voiceKey) ?? voices[0])
        }
    }

    /// The language of `text` when it's clearly not English, which is all the voices on the phone speak.
    static func otherLanguage(_ text: String) -> String? {
        guard text.count >= 16 else { return nil }
        let r = NLLanguageRecognizer()
        r.processString(text)
        guard let top = r.languageHypotheses(withMaximum: 1).first, top.key != .english, top.value > 0.85 else { return nil }
        return top.key.rawValue
    }

    /// `text` as sound, piece by piece as it's made.
    static func samples(_ text: String, _ config: Config) -> AsyncThrowingStream<[Float], Error> {
        AsyncThrowingStream { c in
            let task = Task {
                do {
                    switch config {
                    case .phonon(let voice):
                        for try await frame in try await PhononVoice.shared.stream(text, voice: voice) { c.yield(frame.samples) }
                    case .kokoro(let voice):
                        c.yield(try await KokoroVoice.shared.samples(text, voice: voice))
                    case .openAI(let url, let key, let voice):
                        c.yield(try await openAI(text, url, key, voice))
                    }
                    c.finish()
                } catch { c.finish(throwing: error) }
            }
            c.onTermination = { _ in task.cancel() }
        }
    }

    private static func openAI(_ text: String, _ url: URL, _ key: String, _ voice: String) async throws -> [Float] {
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.timeoutInterval = 60
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = ["model": model, "voice": voice, "input": String(text.prefix(4000)),
                                   "response_format": "pcm",   // 24 kHz, 16 bits, mono
                                   "instructions": "Speak naturally and warmly, like a helpful friend, at a relaxed conversational pace."]
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, resp) = try await URLSession.shared.data(for: r)
        guard let h = resp as? HTTPURLResponse, h.statusCode == 200 else {
            let msg = JSONValue.parse(d)?["error"]?["message"]?.stringValue ?? "HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)"
            throw ProviderError("The natural voice didn't work: \(msg)")
        }
        return d.withUnsafeBytes { raw in
            (0..<raw.count / 2).map { Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32768 }
        }
    }
}

/// Phonon 31M. Core ML compiles it for the phone the first time it loads (some seconds);
/// after that it loads in under one.
actor PhononVoice {
    static let shared = PhononVoice()

    static let voices: [NaturalVoice.Voice] = {
        let american = ["Zoey", "Juniper", "Everly", "Harper", "Hadley", "Delia", "Easton", "Micah", "Trevor", "Russell", "Preston", "Miles"]
        let british = ["Maeve", "Freya", "Pippa", "Elodie-Rose", "Imogen", "Lottie", "Bryony", "Alfie", "Hugh", "Edwin", "Spencer", "Toby", "Teddy"]
        var all: [NaturalVoice.Voice] = []
        for n in american { all.append(NaturalVoice.Voice(id: "en_us_" + n, name: n + " (American)")) }
        for n in british { all.append(NaturalVoice.Voice(id: "en_gb_" + n, name: n + " (British)")) }
        return all
    }()

    private static let onPhoneKey = "hub.voice.phonon.onPhone"
    private static var folder: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("fluidaudio/Models/pocket-tts-coreml/phonon/phonon-31m-en")
    }

    /// All of it has been downloaded.
    static var isOnPhone: Bool {
        guard UserDefaults.standard.bool(forKey: onPhoneKey), let f = folder else { return false }
        return FileManager.default.fileExists(atPath: f.appendingPathComponent("arch.json").path)
    }

    private var manager: PocketTtsSmallManager?

    /// Downloads what's missing and loads it.
    func load(_ progress: @escaping @Sendable (Double) -> Void) async throws {
        if manager != nil { return }
        if !Self.isOnPhone, let f = Self.folder {
            // FluidAudio takes a pack for complete before its last voices are in: without this
            // file it looks again, and fetches only what isn't there
            try? FileManager.default.removeItem(at: f.appendingPathComponent("arch.json"))
        }
        let m = PocketTtsSmallManager(model: .phonon31m)
        try await m.initialize { p in
            if case .downloading = p.phase { progress(p.fractionCompleted) }
        }
        UserDefaults.standard.set(true, forKey: Self.onPhoneKey)
        if let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            var u = root.appendingPathComponent("fluidaudio")   // no need to back it up
            var v = URLResourceValues()
            v.isExcludedFromBackup = true
            try? u.setResourceValues(v)
        }
        manager = m
    }

    func stream(_ text: String, voice: String) async throws -> AsyncThrowingStream<PocketTtsSynthesizer.AudioFrame, Error> {
        guard let manager else { throw ProviderError("The voice isn't loaded") }
        do { return try await manager.synthesizeStreaming(text: text, voice: voice) }
        catch { return try await manager.synthesizeStreaming(text: text) }   // that voice's file is missing
    }

    func unload() { manager = nil }
}

/// Where Phonon is: to download, on its way, loading or ready.
@MainActor
@Observable
final class VoicePack {
    static let shared = VoicePack()
    static let size = "173 MB"

    enum State: Equatable {
        case missing, downloading(Double), stored, loading, ready
        case failed(String)
    }

    private(set) var state: State = PhononVoice.isOnPhone ? .stored : .missing
    private var work: Task<Void, Never>?

    private init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in VoicePack.shared.makeRoom() }
        }
    }

    /// Voice mode or Read aloud is about to be used: loads the voice, and downloads it first
    /// on Wi-Fi. On mobile data that waits for `get()`.
    func warmUp() {
        guard !UIDemo.isOn, NaturalVoice.source == NaturalVoice.phononSource, work == nil, state != .ready else { return }
        if PhononVoice.isOnPhone { start(); return }
        work = Task {
            let free = await Self.onFreeNetwork()
            work = nil
            if free { start(watching: true) }
        }
    }

    /// The user asked for it, on whatever network.
    func get() {
        guard work == nil, state != .ready else { return }
        start()
    }

    /// True once it can speak. Waits a moment for one that's on the phone, not for a download.
    func readySoon() async -> Bool {
        if state == .ready { return true }
        warmUp()
        guard PhononVoice.isOnPhone else { return false }
        for _ in 0..<30 where state == .stored || state == .loading { try? await Task.sleep(for: .milliseconds(100)) }
        return state == .ready
    }

    /// `watching`: the download stops if the phone leaves Wi-Fi.
    private func start(watching: Bool = false) {
        state = PhononVoice.isOnPhone ? .loading : .downloading(0)
        work = Task {
            var guardian: Task<Void, Never>?
            if watching {
                guardian = Task {
                    for await p in NWPathMonitor() where p.status == .satisfied && (p.isExpensive || p.isConstrained) {
                        if case .downloading = state { work?.cancel() }
                    }
                }
            }
            do {
                try await PhononVoice.shared.load { f in
                    Task { @MainActor in VoicePack.shared.progress(f) }
                }
                state = .ready
            } catch {
                // left Wi-Fi: what's there stays, and the rest waits for a tap
                state = Task.isCancelled ? .missing : .failed(error.localizedDescription)
                DiagnosticsCenter.shared.log("[voice] Phonon: \(error.localizedDescription)")
            }
            guardian?.cancel()
            work = nil
        }
    }

    private func progress(_ f: Double) {
        guard case .downloading(let old) = state else { return }
        if f >= 1 { state = .loading } else if f - old >= 0.01 { state = .downloading(f) }
    }

    /// The phone is short of memory: let go of the voices nobody is listening to.
    private func makeRoom() {
        guard !VoicePlayer.anySpeaking else { return }
        if state == .ready {
            state = .stored
            Task { await PhononVoice.shared.unload() }
        }
        Task { await KokoroVoice.shared.unload() }
    }

    /// Wi-Fi or a cable, without Low Data Mode.
    private static func onFreeNetwork() async -> Bool {
        for await p in NWPathMonitor() { return p.status == .satisfied && !p.isExpensive && !p.isConstrained }
        return false
    }

    /// Screenshot mode.
    func demo(_ s: State) { state = s }
}

/// Kokoro-82M on the phone through FluidAudio. It makes each sentence whole before it's heard.
actor KokoroVoice {
    static let shared = KokoroVoice()

    static let voices: [NaturalVoice.Voice] = [
        .init(id: "af_heart", name: "Heart (American)"), .init(id: "af_bella", name: "Bella (American)"),
        .init(id: "af_nicole", name: "Nicole (American, soft)"), .init(id: "af_sarah", name: "Sarah (American)"),
        .init(id: "am_michael", name: "Michael (American)"), .init(id: "am_fenrir", name: "Fenrir (American)"),
        .init(id: "am_puck", name: "Puck (American)"), .init(id: "bf_emma", name: "Emma (British)"),
        .init(id: "bf_isabella", name: "Isabella (British)"), .init(id: "bm_george", name: "George (British)"),
        .init(id: "bm_fable", name: "Fable (British)"),
    ]

    private var manager: KokoroAneManager?
    private var loading: Task<KokoroAneManager, Error>?

    var isReady: Bool { manager != nil }

    /// Downloads (first time) and loads the model.
    @discardableResult
    func prepare() async throws -> KokoroAneManager {
        if let manager { return manager }
        if let loading { return try await loading.value }
        let t = Task { () throws -> KokoroAneManager in
            let m = KokoroAneManager(version: .v3)
            try await m.initialize()
            return m
        }
        loading = t
        do {
            let m = try await t.value
            manager = m
            loading = nil
            return m
        } catch {
            loading = nil
            throw ProviderError("The on-device voice couldn't load: \(error.localizedDescription)")
        }
    }

    /// 24 kHz mono.
    func samples(_ text: String, voice: String) async throws -> [Float] {
        try await prepare().synthesizeDetailed(text: text, voice: voice).samples
    }

    /// Frees the model.
    func unload() async {
        if let manager { await manager.cleanup() }
        manager = nil
    }
}
