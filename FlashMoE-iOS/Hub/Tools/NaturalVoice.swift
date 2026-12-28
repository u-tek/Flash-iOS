/*
 * NaturalVoice.swift — the voices of voice mode and Read aloud. The usual one is Phonon
 * (Gradium's 31M text-to-speech model, Apache 2.0) on the phone through FluidAudio: it runs
 * on the Neural Engine, away from the GPU the chat model needs, and streams, so sound starts
 * with the first words. It downloads once (173 MB). Others to pick in Settings → Voice:
 * ZONOS3-Mini, the lively one (LivelyVoice), and Kokoro on the phone, OpenAI's voices with the user's own key, and the iPhone's own, which
 * also stands in until Phonon is there, for other languages, and when a voice fails.
 * VoicePlayer plays them all.
 */

import AVFoundation
import FluidAudio
import Foundation
import HubKit
import NaturalLanguage

enum NaturalVoice {
    static let sourceKey = "hub.voice.source"     // "phonon", "lively", "kokoro", "system" or an OpenAI provider's UUID
    static let voiceKey = "hub.voice.name"
    static let kokoroVoiceKey = "hub.voice.kokoro"
    static let phononVoiceKey = "hub.voice.phonon"
    static let livelyVoiceKey = "hub.voice.lively"
    static let phononSource = "phonon"
    static let livelySource = "lively"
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
        case lively(String, SpeakingManner)
        case openAI(URL, key: String, voice: String)

        var onDevice: Bool { if case .openAI = self { return false }; return true }
        var isLively: Bool { if case .lively = self { return true }; return false }

        /// Nil: English, or too short to tell.
        func speaks(_ language: String?) -> Bool {
            switch self {
            case .phonon, .kokoro: language == nil
            case .lively(let id, _): LivelyVoices.speaker(id, for: language) != nil
            case .openAI: true
            }
        }
    }

    @MainActor
    static var source: String { UserDefaults.standard.string(forKey: sourceKey) ?? defaultSource }

    /// The lively voice is picked and on the phone: replies are written for it (Prompts.chat).
    static var isLively: Bool { UserDefaults.standard.string(forKey: sourceKey) == livelySource && LivelyModel.isHere }

    /// OpenAI accounts with a key (the only ones that offer this voice API).
    @MainActor
    static func candidates(_ providers: ProviderStore) -> [ProviderConfig] {
        providers.cloudProviders.filter { p in
            p.kind == .openAICompatible && !p.isPlan && (URL(string: p.baseURL)?.host?.hasSuffix("openai.com") ?? false)
                && !(providers.apiKey(p.id) ?? "").isEmpty
        }
    }

    /// Who speaks now, for the row in Settings.
    @MainActor
    static func speaker(_ providers: ProviderStore) -> String {
        let saved = UserDefaults.standard
        switch source {
        case phononSource:
            let id = saved.string(forKey: phononVoiceKey)
            return (PhononVoice.voices.first { $0.id == id } ?? PhononVoice.voices[0]).name
        case kokoroSource:
            let id = saved.string(forKey: kokoroVoiceKey)
            return (KokoroVoice.voices.first { $0.id == id } ?? KokoroVoice.voices[0]).name
        case livelySource:
            return LivelyVoices.voice(saved.string(forKey: livelyVoiceKey)).name
        case systemSource:
            return "iPhone"
        default:
            return (saved.string(forKey: voiceKey) ?? voices[0]).capitalized
        }
    }

    /// The voice to use now in a chat. A sealed one isn't read by a cloud's.
    @MainActor
    static func current(sealed: Bool) async -> Config? {
        let picked = await current()
        if picked?.onDevice ?? true || Sealing.may(sealed, .voice(.cloud)) { return picked }
        return await VoicePack.shared.readySoon() ? .phonon(UserDefaults.standard.string(forKey: phononVoiceKey) ?? PhononVoice.voices[0].id) : nil
    }

    /// The voice to use now, or nil for the iPhone's own.
    @MainActor
    static func current() async -> Config? {
        let defaults = UserDefaults.standard
        switch source {
        case phononSource:
            guard await VoicePack.shared.readySoon() else { return nil }
            return .phonon(defaults.string(forKey: phononVoiceKey) ?? PhononVoice.voices[0].id)
        case livelySource:
            if LivelyVoice.shared.canTalk { return .lively(defaults.string(forKey: livelyVoiceKey) ?? LivelyVoices.all[0].id, .reading) }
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

    /// A companion's own voice, in calls and voice notes.
    @MainActor
    static func voice(of c: Companion) async -> Config? {
        guard let v = c.voice else { return await current() }
        if let l = LivelyVoices.known(v) {
            if LivelyVoice.shared.canTalk { return .lively(v, .talking("", after: "")) }
            return await VoicePack.shared.readySoon() ? .phonon(l.isWoman ? "en_us_Zoey" : "en_us_Miles") : nil
        }
        guard v.hasPrefix("en_") else { return .kokoro(v) }
        return await VoicePack.shared.readySoon() ? .phonon(v) : await current()
    }

    /// The language of `text` when it's clearly not English, which is all Phonon and Kokoro speak.
    static func otherLanguage(_ text: String) -> String? {
        guard LivelyVoices.tellsLanguage(text) else { return nil }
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
                    case .lively(let voice, let manner):
                        let language = otherLanguage(text), who = LivelyVoices.speaker(voice, for: language)?.id ?? voice
                        do {
                            for try await s in LivelyVoice.shared.samples(text, who, manner) { c.yield(s) }
                        } catch {
                            try Task.checkCancellation()
                            // the app went to the background, or the chat's model needs the room: said again from the start
                            await MainActor.run { DiagnosticsCenter.shared.log("[voice] \(LivelyModel.name) stopped: \(error.localizedDescription)") }
                            guard language == nil, await VoicePack.shared.readySoon() else { throw error }
                            let other = await MainActor.run { UserDefaults.standard.string(forKey: phononVoiceKey) ?? PhononVoice.voices[0].id }
                            for try await frame in try await PhononVoice.shared.stream(text, voice: other) { c.yield(frame.samples) }
                        }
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
        let (d, resp) = try await URLSession.shared.data(for: r.leaving(.voice))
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
        SpeechModel.noBackup("fluidaudio")
        manager = m
    }

    func stream(_ text: String, voice: String) async throws -> AsyncThrowingStream<PocketTtsSynthesizer.AudioFrame, Error> {
        guard let manager else { throw ProviderError("The voice isn't loaded") }
        do { return try await manager.synthesizeStreaming(text: text, voice: voice) }
        catch { return try await manager.synthesizeStreaming(text: text) }   // that voice's file is missing
    }

    func unload() { manager = nil }
}

/// Phonon's download. The voices nobody is listening to go when the phone is short of memory.
@MainActor
enum VoicePack {
    static let size = "173 MB"
    static let shared = ModelPack("Phonon", size: size,
                                  wanted: { [NaturalVoice.phononSource, NaturalVoice.livelySource].contains(NaturalVoice.source) || !CompanionStore.shared.shown.isEmpty },
                                  busy: { VoicePlayer.anySpeaking || TalkMaker.shared.making != nil },
                                  onPhone: { PhononVoice.isOnPhone },
                                  load: { try await PhononVoice.shared.load($0) },
                                  unload: {
                                      Task { await PhononVoice.shared.unload() }
                                      Task { await KokoroVoice.shared.unload() }
                                  })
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
