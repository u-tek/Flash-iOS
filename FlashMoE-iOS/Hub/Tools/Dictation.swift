/*
 * Dictation.swift — talk instead of typing, into the ask box. The words show as they're
 * said, between what was typed before and after the cursor, and become ordinary text when
 * it's done. What was said never leaves the phone. One at a time, for the page it was started on.
 */

import AVFoundation
import Foundation
import HubKit
import NaturalLanguage
import Observation
import UIKit

@MainActor
@Observable
final class Dictation {
    static let shared = Dictation()

    enum Phase { case off, listening, finishing }
    private(set) var phase = Phase.off
    /// What's been said, as it will be put in the box.
    private(set) var words = ""
    /// How many characters of `words` aren't expected to change.
    private(set) var settled = 0
    private(set) var level = 0.0

    /// The box it writes in.
    @ObservationIgnored private weak var box: AskModel?
    @ObservationIgnored private(set) var before = ""
    @ObservationIgnored private(set) var after = ""

    @ObservationIgnored private let ear = Ear()
    @ObservationIgnored private var hearing: (any Hearing)?
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var english = true
    /// What it listens for; nil: the phone's own language.
    @ObservationIgnored private var language: String?
    /// Text of recognitions that stopped by themselves (the iPhone's does after a minute).
    @ObservationIgnored private var earlier = ""
    @ObservationIgnored private var quick = 0
    @ObservationIgnored private var began = Date()
    @ObservationIgnored private var starting = false
    /// The box it's about to write in; nil once that's gone (`forget`).
    @ObservationIgnored private weak var asked: AskModel?

    private init() {
        ear.onLevel = { [weak self] l in Task { @MainActor in if self?.phase == .listening { self?.level = Double(l) } } }
    }

    func isOn(_ ask: AskModel) -> Bool { phase != .off && box === ask }

    /// Starts writing into `ask`, over `range` of its text (the selection, or the cursor).
    func start(_ ask: AskModel, at range: Range<String.Index>? = nil) {
        guard phase == .off, !starting else { return }
        starting = true
        asked = ask
        let text = ask.text
        let r = range.flatMap { $0.upperBound <= text.endIndex ? $0 : nil } ?? text.endIndex..<text.endIndex
        before = String(text[..<r.lowerBound])
        after = String(text[r.upperBound...])
        Task {
            defer { starting = false }
            guard await AVAudioApplication.requestRecordPermission() else {
                AskStage.shared.say("Allow the microphone in Settings")
                return
            }
            let pack = DictationPack.shared, language = ask.hears()
            if language == nil, SpeechModel.knowsLanguage, !pack.isOnPhone {
                if case .downloading = pack.state {} else {
                    let free = await ModelPack.onFreeNetwork()
                    if free { pack.warmUp() }
                    AskStage.shared.say(free ? "Downloading dictation, \(pack.size)" : "Dictation downloads on Wi-Fi, \(pack.size)")
                }
            }
            guard await DictationPack.allowed(language) else {
                AskStage.shared.say("Allow Speech Recognition in Settings")
                return
            }
            guard asked === ask else { return }
            await listen(ask)
        }
    }

    private func listen(_ ask: AskModel) async {
        Speech.shared.stop()
        SongPlayer.makeWay()
        language = ask.hears()
        guard let h = DictationPack.hearing(names: Dictated.names(in: ask.context()), language: language) else {
            AskStage.shared.say("Dictation isn't available right now")
            return
        }
        do {
            do { try openMicrophone() } catch {
                // the phone can take a moment to hand it over
                DiagnosticsCenter.shared.log("[dictation] microphone failed (\(error.localizedDescription)), once more")
                try await Task.sleep(for: .milliseconds(350))
                try openMicrophone()
            }
        } catch {
            DiagnosticsCenter.shared.recordError("dictation", error.localizedDescription)
            AskStage.shared.say("The microphone isn't available")
            closeMicrophone()
            return
        }
        guard asked === ask else { closeMicrophone(); return }   // left while the microphone was opening
        box = ask
        words = ""; settled = 0; earlier = ""; level = 0; quick = 0
        english = language == nil && SpeechModel.isEnglish
        ear.keeper = ask.onSound() == nil ? nil : SoundKeeper()
        attach(h)
        phase = .listening
        UIApplication.shared.isIdleTimerDisabled = true
        Feel.send()
        AccessibilityNotification.Announcement("Listening").post()
    }

    private func attach(_ h: any Hearing) {
        hearing = h
        began = Date()
        h.onWords = { [weak self, weak h] text, over, failed in
            guard let self, let h, self.hearing === h else { return }
            self.heard(text, over, failed)
        }
        ear.hearing = h
        h.start()
    }

    private func heard(_ text: String?, _ over: Bool, _ failed: Bool) {
        guard phase == .listening else { return }
        if let text, !text.isEmpty { show(text, settled: hearing?.settled ?? "") }
        guard over else { return }
        // it stopped by itself: go on where it was
        earlier = words
        quick = failed && Date().timeIntervalSince(began) < 1 ? quick + 1 : 0
        hearing?.cancel()
        guard quick < 4, let next = DictationPack.hearing(names: [], language: language) else { Task { await finish() }; return }
        attach(next)
    }

    private func show(_ text: String, settled steady: String) {
        if english, text.count > 24 {
            let r = NLLanguageRecognizer()
            r.processString(text)
            english = r.dominantLanguage == .english
        }
        let all = whole(text), sure = whole(steady)
        words = all
        settled = zip(all, sure).prefix { $0 == $1 }.count
    }

    /// Tidied, and joined to what a recognition before this one heard.
    private func whole(_ text: String) -> String {
        let t = Dictated.tidy(text, english: english)
        return earlier.isEmpty ? t : earlier + Dictated.fit(t, before: earlier, after: "")
    }

    /// Stops listening and leaves the words in the box.
    func finish() async {
        guard phase == .listening, let h = hearing else { return }
        phase = .finishing
        level = 0
        ear.hearing = nil
        closeMicrophone()
        let text = await h.finish()
        guard phase == .finishing, hearing === h else { return }   // cancelled meanwhile
        if !text.isEmpty { show(text, settled: text) }
        if let box, !words.isEmpty, let k = ear.keeper { box.onSound()?(words, k.all, !(before + after).allSatisfy(\.isWhitespace)) }
        if let box, !words.isEmpty { box.text = before + Dictated.fit(words, before: before, after: after) + after }
        off()
    }

    /// Stops listening and forgets the words.
    func cancel() {
        guard phase != .off else { return }
        ear.hearing = nil
        hearing?.cancel()
        closeMicrophone()
        off()
    }

    /// Nobody writes in this box any more: what it hears is forgotten, and it doesn't begin either.
    func forget(_ ask: AskModel) {
        if asked === ask { asked = nil }
        if isOn(ask) { cancel() }
    }

    private func off() {
        hearing = nil
        ear.keeper = nil
        phase = .off
        words = ""; settled = 0; level = 0; earlier = ""
        box = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: the microphone

    private func openMicrophone() throws {
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.record, mode: .default, options: [.allowBluetoothHFP])
        try s.setActive(true)
        try tap()
        let center = NotificationCenter.default
        observers = [
            // a call or Siri: keep what was said
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
                guard (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue else { return }
                Task { @MainActor in await self?.finish() }
            },
            // headphones in or out
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] n in
                let changed = n.object as? AVAudioEngine
                Task { @MainActor in
                    guard let self, self.phase == .listening, changed === self.engine else { return }
                    do { try self.tap() } catch { await self.finish() }
                }
            },
        ]
    }

    private func tap() throws {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        let e = AVAudioEngine()
        let f = e.inputNode.outputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else { throw ProviderError("The microphone isn't available.") }
        let ear = self.ear
        e.inputNode.installTap(onBus: 0, bufferSize: 2048, format: f) { b, _ in ear.hear(b) }
        e.prepare()
        try e.start()
        engine = e
    }

    private func closeMicrophone() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        if !UIDemo.isOn { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    /// Screenshot mode: in the middle of a sentence.
    func demo(_ ask: AskModel, _ text: String, settled n: Int) {
        box = ask
        before = ask.text; after = ""
        words = text; settled = n; level = 0.7
        phase = .listening
    }
}
