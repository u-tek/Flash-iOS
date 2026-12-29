/*
 * LearnMind.swift — what the Learn page needs besides the learner, each behind a small type of its own, so the page works
 * without any of them: the model that teaches (only one on this phone or the owner's PC, unless a cloud one was picked for
 * it), a voice for the language, and the recognizer that listens for it. What's asked is about the language being learned:
 * nothing from the journal, a companion or a sealed chat ever goes along.
 */

import AVFoundation
import Foundation
import HubKit
import Speech

@MainActor
enum LearnMind {
    private static var hub: HubServices { .shared }

    private static func key(_ r: ModelRef) -> String { "\(r.providerId)|\(r.model)" }

    /// Who may teach, for the choice: this phone, the PC, then the cloud.
    static var choices: [ModelRef] {
        let own = JournalMind.shared.choices
        return own + WhereItGoes.models(nil, hub.providers).filter { !own.contains($0) && !JournalMind.isPrivate($0) }
    }

    /// The one that does what's asked, and whether it can begin right away.
    static func model(for kind: LanguageRequest.Kind) -> (ref: ModelRef, isReady: Bool)? {
        let all = AutoPick.shared.candidates(), chosen = LearnStore.shared.choices.model
        if let chosen, !JournalMind.isPrivate(chosen), hub.providers.provider(chosen.providerId) != nil { return (chosen, true) }
        guard let id = LanguageTeacher.model(for: kind, from: all.map(\.what), chosen: chosen.map(key)), let c = all.first(where: { $0.what.id == id }) else { return nil }
        // nothing but the choice above leads into the cloud
        guard JournalMind.isPrivate(c.ref) else { return nil }
        return (c.ref, c.what.isReady)
    }
    static var hasModel: Bool { model(for: .teacher) != nil }
    /// It may word what she says by herself, and at once: one that's in memory or on the PC. Never one that could cost
    /// something, which is only asked when the learner says something.
    static var isQuick: Bool {
        guard !isBusy, let m = model(for: .opening) else { return false }
        return m.isReady && JournalMind.isPrivate(m.ref)
    }
    /// The phone's model is in use by a chat, or it's making something.
    static var isBusy: Bool { hub.runner.isRunning || PhoneWork.isMaking }

    static func look() async { if hub.providers.localModels.isEmpty { await hub.providers.refreshLocalModels() } }

    static var takesTools: Bool {
        guard let m = model(for: .teacher), let r = try? ProviderFactory.make(m.ref, providers: hub.providers, engine: hub.engine) else { return false }
        return r.supportsTools
    }

    /// Sends one request and gives back all of it. `told`: what there is so far, while it's written.
    static func send(_ r: LanguageRequest, tools: [ToolSpec] = [], told: (@MainActor (String) -> Void)? = nil) async throws -> (text: String, calls: [ToolCall]) {
        await look()
        guard let m = model(for: r.kind) else { throw ProviderError("There’s no model for this.") }
        let made = try ProviderFactory.make(m.ref, providers: hub.providers, engine: hub.engine)
        let provider = AskedFrom(SentFrom(page: "Learn"), made.provider)
        var text = "", calls: [ToolCall] = []
        for try await e in provider.stream(r.chat(model: m.ref.model, tools: made.supportsTools ? tools : [])) {
            try Task.checkCancellation()
            text.collect(e)
            if case .toolCall(let c) = e { calls.append(c) }
            if case .text = e { told?(text) }
        }
        return (text, calls)
    }

    /// A request that's checked against the dictionary, and asked again once where that helps. Nil: nothing usable came.
    static func run(_ r: LanguageRequest, _ s: LanguageStudy) async -> LanguageAnswer? {
        do {
            let a = try await LanguageAsking.run(r, s) { q in try await LearnMind.send(q).text }
            return a.isUsable ? a : nil
        } catch {
            if !Task.isCancelled { DiagnosticsCenter.shared.log("learn: the model didn't answer (\((error as NSError).code))") }
            return nil
        }
    }
}

// MARK: - the voice

@MainActor
enum LearnVoice {
    /// The iPhone's voices for a language, the best first.
    static func all(_ p: LanguagePack) -> [AVSpeechSynthesisVoice] {
        let want = p.voice.isEmpty ? p.short : p.voice, short = String(want.prefix(2))
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(short) && !($0.language == "zh-HK" && want != "zh-HK") && !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.identifier.contains("eloquence") }
            .sorted { a, b in (a.quality.rawValue, a.language == want ? 1 : 0, b.name) > (b.quality.rawValue, b.language == want ? 1 : 0, a.name) }
    }
    static func has(_ p: LanguagePack) -> Bool { AVSpeechSynthesisVoice(language: p.voice.isEmpty ? p.short : p.voice) != nil || !all(p).isEmpty }

    static func chosen(_ p: LanguagePack) -> AVSpeechSynthesisVoice? {
        LearnStore.shared.choices.voices[p.id].flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? all(p).first
    }

    static func say(_ text: String, _ p: LanguagePack, slow: Bool = false, by one: AVSpeechSynthesisVoice? = nil) {
        guard !text.isEmpty, !UIDemo.isOn, Dictation.shared.phase == .off, !LearnMic.isUsed else { return }
        Speech.shared.stop()
        SongPlayer.makeWay()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            hasSound = true
        } catch { DiagnosticsCenter.shared.log("learn: no sound (\((error as NSError).code))") }
        let voice = one ?? chosen(p)
        Task { await SystemVoice.shared.speak(text, language: p.voice.isEmpty ? p.short : p.voice, voice: voice, slow: slow) }
    }
    static func stop() { SystemVoice.shared.stop() }

    /// Another one for what the learner only typed; with a single voice on the phone it's that one, lower.
    static func second(_ p: LanguagePack) -> (voice: AVSpeechSynthesisVoice?, pitch: Float) {
        guard let first = chosen(p) else { return (nil, 0.75) }
        let others = all(p).filter { $0.identifier != first.identifier && $0.name != first.name }
        guard let other = others.first(where: { $0.gender != first.gender }) ?? others.first else { return (first, 0.75) }
        return (other, 1)
    }

    /// For whatever this page plays.
    static func takeSound() throws {
        try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try AVAudioSession.sharedInstance().setActive(true)
        hasSound = true
    }

    /// The sound was taken for her, and hasn't been given back.
    private static var hasSound = false
    /// The page is left: a song of another app goes on.
    static func rest() {
        stop()
        // a lesson that goes on has it now
        guard hasSound, LearnHosts.now?.isPlaying != true else { return }
        hasSound = false
        let s = AVAudioSession.sharedInstance()
        // unless somebody else has set it up for themselves by now
        guard s.category == .playback, s.mode == .spokenAudio, Dictation.shared.phase == .off else { return }
        try? s.setActive(false, options: .notifyOthersOnDeactivation)
    }
}

// MARK: - the ear

@MainActor
enum LearnEar {
    static var mayListen: Bool { AVAudioApplication.shared.recordPermission != .denied && SFSpeechRecognizer.authorizationStatus() != .denied && SFSpeechRecognizer.authorizationStatus() != .restricted }
    /// The iPhone can hear this language.
    static func knows(_ p: LanguagePack) -> Bool {
        guard !p.hears.isEmpty else { return false }
        return SFSpeechRecognizer.supportedLocales().contains { $0.identifier.replacingOccurrences(of: "_", with: "-") == p.hears }
    }

    /// What there is to learn with, for the planner.
    static func needs(_ p: LanguagePack, _ shelf: LearnShelf) -> Set<LanguageNeed> {
        var out: Set<LanguageNeed> = [.finger]
        if shelf.strokes != nil { out.insert(.strokes) }
        if LearnAccent.fits(p) { out.insert(.accents) }
        if LearnVoice.has(p) { out.insert(.voice) }
        if mayListen { out.insert(.microphone); if knows(p) { out.insert(.listener) } }
        if LearnMind.hasModel { out.insert(.model) }
        return out
    }
}
