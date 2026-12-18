/*
 * NaturalVoice.swift — natural-sounding speech for voice mode and Read aloud:
 * Kokoro-82M on the phone (FluidAudio, Core ML on the Neural Engine; free and
 * offline after a one-time download) or OpenAI's text-to-speech (gpt-4o-mini-tts)
 * with the user's own key. The iPhone's built-in voices stay the default.
 * Sentences are fetched as soon as they're queued and played in order, so the
 * next one is usually ready when the current one ends.
 */

import AVFoundation
import FluidAudio
import Foundation
import HubKit

enum NaturalVoice {
    static let sourceKey = "hub.voice.source"     // "system", "kokoro" or an OpenAI provider's UUID
    static let voiceKey = "hub.voice.name"
    static let kokoroVoiceKey = "hub.voice.kokoro"
    static let kokoroSource = "kokoro"
    static let voices = ["coral", "nova", "shimmer", "sage", "alloy", "ash", "ballad", "echo", "fable", "onyx", "verse"]
    static let model = "gpt-4o-mini-tts"

    struct Config: Sendable {
        /// nil: Kokoro on the phone.
        var url: URL?
        var key: String
        var voice: String
        var onDevice: Bool { url == nil }
    }

    /// OpenAI accounts with a key (the only ones that offer this voice API).
    @MainActor
    static func candidates(_ providers: ProviderStore) -> [ProviderConfig] {
        providers.cloudProviders.filter { p in
            p.kind == .openAICompatible && (URL(string: p.baseURL)?.host?.hasSuffix("openai.com") ?? false)
                && !(providers.apiKey(p.id) ?? "").isEmpty
        }
    }

    /// The natural voice to use, or nil for the iPhone's own voices.
    @MainActor
    static func current() -> Config? {
        if UserDefaults.standard.string(forKey: sourceKey) == kokoroSource {
            return Config(url: nil, key: "", voice: UserDefaults.standard.string(forKey: kokoroVoiceKey) ?? KokoroVoice.voices[0].id)
        }
        let providers = HubServices.shared.providers
        guard let raw = UserDefaults.standard.string(forKey: sourceKey), let id = UUID(uuidString: raw),
              let p = providers.provider(id), let key = providers.apiKey(id), !key.isEmpty,
              let base = URL(string: p.baseURL) else { return nil }
        let voice = UserDefaults.standard.string(forKey: voiceKey) ?? voices[0]
        return Config(url: base.appendingPathComponent("audio/speech"), key: key, voice: voice)
    }

    /// MP3 audio (WAV from Kokoro) for `text`.
    static func synthesize(_ text: String, _ c: Config) async throws -> Data {
        guard let url = c.url else { return try await KokoroVoice.shared.synthesize(text, voice: c.voice) }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.timeoutInterval = 60
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("Bearer \(c.key)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = ["model": model, "voice": c.voice, "input": String(text.prefix(4000)),
                                   "response_format": "mp3",
                                   "instructions": "Speak naturally and warmly, like a helpful friend, at a relaxed conversational pace."]
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, resp) = try await URLSession.shared.data(for: r)
        guard let h = resp as? HTTPURLResponse, h.statusCode == 200 else {
            let msg = JSONValue.parse(d)?["error"]?["message"]?.stringValue ?? "HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)"
            throw ProviderError("The natural voice didn't work: \(msg)")
        }
        return d
    }
}

/// Kokoro-82M on the phone through FluidAudio (Core ML: the Neural Engine does most of it).
/// The model (a few hundred MB) downloads from Hugging Face the first time.
actor KokoroVoice {
    static let shared = KokoroVoice()

    struct Voice: Identifiable, Sendable { let id: String; let name: String }
    static let voices: [Voice] = [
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

    /// 24 kHz WAV.
    func synthesize(_ text: String, voice: String) async throws -> Data {
        let m = try await prepare()
        return try await m.synthesize(text: text, voice: voice)
    }

    /// Frees the model (memory warning, or before a big model loads).
    func unload() async {
        if let manager { await manager.cleanup() }
        manager = nil
    }
}

/// Plays queued text with the natural voice, in order, fetching ahead.
@MainActor
final class CloudSpeaker: NSObject, AVAudioPlayerDelegate {
    /// Called once per queued chunk when it has been played (or failed).
    var onFinished: (@MainActor () -> Void)?
    var onError: (@MainActor (String) -> Void)?
    private var pending: [Task<Data?, Never>] = []
    private var player: AVAudioPlayer?
    private var busy = false
    private var generation = 0

    var isSpeaking: Bool { busy }

    func enqueue(_ text: String, _ config: NaturalVoice.Config) {
        let onError = self.onError
        pending.append(Task {
            do { return try await NaturalVoice.synthesize(text, config) }
            catch {
                if !(error is CancellationError) { await MainActor.run { onError?(error.localizedDescription) } }
                return nil
            }
        })
        if !busy { playNext() }
    }

    private func playNext() {
        guard !pending.isEmpty else { busy = false; return }
        busy = true
        let next = pending.removeFirst()
        let gen = generation
        Task {
            let data = await next.value
            guard gen == generation else { return }
            if let data, let p = try? AVAudioPlayer(data: data) {
                p.delegate = self
                player = p
                p.play()
            } else {
                onFinished?()
                playNext()
            }
        }
    }

    func stop() {
        generation += 1
        pending.forEach { $0.cancel() }
        pending = []
        player?.stop()
        player = nil
        busy = false
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard self.player === player else { return }
            self.player = nil
            self.onFinished?()
            self.playNext()
        }
    }
}
