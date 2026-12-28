/*
 * InterpreterSession.swift — runs the interpreter: opens the microphone for whoever's turn it
 * is, has what they said translated and reads it aloud to the other. All of it happens on the
 * phone, with iOS's recognizer, translator and voices; no chat model and no server hears a
 * word, and the log gets none. Whose turn it is and what comes next is decided in
 * HubKit/Interpreter.swift. What was said is gone when it's closed, unless it's kept as a chat.
 */

import AVFoundation
import Foundation
import HubKit
import Observation
import SwiftUI
import Translation

@MainActor
@Observable
final class InterpreterSession {
    static let shared = InterpreterSession()

    private(set) var turns = InterpreterTurns()
    /// who has which language, and which half reads aloud
    private(set) var setup: InterpreterSetup
    private(set) var languages: [InterpreterLanguage] = []
    /// the halves where a language is being chosen
    private(set) var choosing: Set<InterpreterSide> = []
    /// what went wrong, for the owner's half
    private(set) var problem: String?
    /// how loud it is while someone talks, 0...1
    private(set) var level: Float = 0
    /// the chat it's kept in
    private(set) var chat: UUID?

    @ObservationIgnored private let player = VoicePlayer()
    @ObservationIgnored private let ear = Ear()
    @ObservationIgnored private var hearing: LanguageHearing?
    @ObservationIgnored private var isOpen = false
    /// which opening this is: what comes in later from the one before is dropped
    @ObservationIgnored private var talk = 0
    /// which turn's hearing is the current one
    @ObservationIgnored private var listens = 0
    @ObservationIgnored private var microphone: Task<Void, Error>?
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var rest: Task<Void, Never>?
    @ObservationIgnored private var pairing: Task<Void, Never>?
    @ObservationIgnored private var hadSound = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private static let key = "hub.interpreter"
    /// who a kept talk is from
    private static let label = "Interpreter"
    private var packs: LanguagePacks { .shared }
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    private init() {
        setup = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(InterpreterSetup.self, from: $0) } ?? InterpreterSetup()
        // the voice from Settings speaks English, when it's one on the phone; never one that sends
        // the words away. The iPhone's own has the rest.
        player.choose = { [weak self] in
            guard let self, Self.isEnglish(self.player.language ?? "") else { return nil }
            let v = await NaturalVoice.current()
            return v?.onDevice == true ? v : nil
        }
        player.onIdle = { [weak self] in self?.saidAll() }
        player.onError = { [weak self] message in self?.problem = message }
        player.onLost = { [weak self] message in self?.lost(message) }
        ear.onLevel = { [weak self] l in Task { @MainActor in self?.moved(l) } }
    }

    // MARK: opening and closing

    func begin() {
        guard !isOpen else { return }
        isOpen = true
        talk += 1
        Speech.shared.stop()
        RecordingDesk.hush()
        VoiceStage.shared.end()
        AskStage.shared.takeCursorOut()
        Task { await Dictation.shared.finish() }   // its words stay in the ask box
        UIApplication.shared.isIdleTimerDisabled = true
        observers = [
            NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
                guard (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue else { return }
                Task { @MainActor in self?.makeWay() }
            },
            NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.makeWay() }
            },
        ]
        Task { await load() }
    }

    private func load() async {
        let mine = talk, all = await packs.offered()
        guard isOpen, mine == talk else { return }
        guard all.count > 1 else { problem = "The phone’s translator isn’t available."; return }
        languages = all
        setup.fit(all, phone: Locale.preferredLanguages)
        save()
        choosing = Set(InterpreterSide.allCases.filter { setup[$0] == nil })
        prepare()
    }

    /// Everything's gone, and the microphone at once. In a talk that's kept, what was just being
    /// said still goes with it.
    func close() {
        guard isOpen else { return }
        if let chat { stopTurn(); complete(chat, turns) }
        isOpen = false
        talk += 1
        pairing?.cancel()
        clock?.cancel()
        clock = nil
        stopHearing()
        letGo()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        turns = InterpreterTurns()
        choosing = []
        problem = nil
        chat = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: languages

    func language(_ side: InterpreterSide) -> InterpreterLanguage? { languages.first { $0.id == setup[side] } }
    func choices(_ side: InterpreterSide) -> [InterpreterLanguage] { setup.ordered(languages, for: side) }

    /// How far the recognizer for a side's language is.
    func pack(_ side: InterpreterSide) -> LanguagePacks.State { language(side).map { packs.state($0) } ?? .unknown }

    /// The language button.
    func choose(_ side: InterpreterSide) {
        guard !languages.isEmpty else { return }
        if turns.mic.side == side { stopTurn() }
        openChoices(side)
    }

    /// The microphone makes room for them, also under a finger that's still on it.
    private func openChoices(_ side: InterpreterSide) {
        turns.left(side)
        choosing.insert(side)
    }

    func choose(_ l: InterpreterLanguage, _ side: InterpreterSide) {
        Feel.tick()
        let same = setup[side] == l.id
        choosing.remove(side)
        guard !same else { return }
        if turns.mic != .off { stopTurn() }
        setup.choose(l.id, side)
        save()
        problem = nil
        if setup[side.other] == nil { openChoices(side.other) }
        prepare()
    }

    func setAloud(_ on: Bool, _ side: InterpreterSide) {
        Feel.tick()
        setup.setAloud(on, side)
        save()
        // what's being read is for this half
        if !on, let id = turns.saying, turns.lines.first(where: { $0.id == id })?.by == side.other { run(turns.hush()) }
    }

    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(setup), forKey: Self.key) }

    /// Has iOS get what's missing: the recognizers by itself on Wi-Fi, the translator's languages
    /// with its own sheet.
    private func prepare() {
        let a = language(.near), b = language(.far)
        if let a { packs.get(a, beside: b, asked: false) }
        if let b { packs.get(b, beside: a, asked: false) }
        if [a?.id, b?.id].compactMap({ $0 }).contains(where: { Self.isEnglish($0) }) { VoicePack.shared.warmUp() }
        pairing?.cancel()
        guard let a, let b else { return }
        pairing = Task {
            let from = Locale.Language(identifier: a.id), to = Locale.Language(identifier: b.id)
            switch await LanguageAvailability().status(from: from, to: to) {
            case .supported:
                guard !Task.isCancelled, isOpen else { return }
                // put away, it comes back with the first words
                _ = try? await TranslationHost.run(from: from, to: to, text: "")
            case .unsupported:
                guard !Task.isCancelled, isOpen else { return }
                problem = cannot(a.id, b.id)
            default: break
            }
        }
    }

    private func name(_ code: String) -> String { InterpreterLanguages.plainName(code) }
    private func cannot(_ from: String, _ to: String) -> String { "The phone’s translator can’t go from \(name(from)) to \(name(to))." }
    private static func isEnglish(_ code: String) -> Bool { LanguageNames.same(code, "en") }

    // MARK: the microphones

    /// A finger on a side's microphone.
    func press(_ side: InterpreterSide) {
        guard isOpen else { return }
        guard let mine = language(side) else { choose(side); return }
        guard language(side.other) != nil else { choose(side.other); return }
        problem = nil
        switch packs.state(mine) {
        case .ready: run(turns.press(side, at: now))
        case .needed, .failed: packs.get(mine, beside: language(side.other), asked: true); Feel.tick()
        case .unknown, .loading: break
        }
    }

    func release(_ side: InterpreterSide) { run(turns.release(side, at: now)) }

    /// VoiceOver's tap.
    func tap(_ side: InterpreterSide) { press(side); release(side) }

    /// A line was tapped: again.
    func tap(line id: Int) {
        problem = nil
        run(turns.tapped(id))
    }

    private func run(_ orders: [InterpreterTurns.Order]) {
        for o in orders {
            switch o {
            case .listen(let side): listen(side)
            case .finish: finish()
            case .drop: stopHearing()
            case .translate(let id): keepUp(); translate(id)
            case .say(let id): say(id)
            case .hush: player.stop()
            }
        }
        if !orders.isEmpty { settle() }
    }

    /// Silence is watched for while someone may talk; when nobody has for a while, the
    /// microphone is let go of.
    private func settle() {
        rest?.cancel()
        if turns.mic != .off {
            guard clock == nil else { return }
            clock = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(150))
                    guard let self, !Task.isCancelled else { return }
                    // on a copy: nothing is drawn again when nothing changed
                    var t = self.turns
                    let next = t.tick(at: self.now)
                    if !next.isEmpty { self.turns = t; self.run(next) }
                }
            }
            return
        }
        clock?.cancel()
        clock = nil
        level = 0
        guard hadSound, turns.saying == nil else { return }
        rest = Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled, let self, self.turns.mic == .off, self.turns.saying == nil else { return }
            self.letGo()
        }
    }

    /// Opens it once and keeps it between turns: the next one starts at once.
    private func openMicrophone() async throws {
        if player.isRunning { return }
        if let microphone { return try await microphone.value }
        let mine = talk, ear = self.ear
        let t = Task<Void, Error> {
            guard await AVAudioApplication.requestRecordPermission() else { throw ProviderError("Allow the microphone for this app in Settings.") }
            guard isOpen, mine == talk else { throw CancellationError() }
            hadSound = true
            try await player.start(microphone: { ear.hear($0) })
        }
        microphone = t
        defer { microphone = nil }
        try await t.value
    }

    /// Another app gets the sound back.
    private func letGo() {
        rest?.cancel()
        player.shutDown()
        guard hadSound else { return }
        hadSound = false
        if !UIDemo.isOn { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    private func listen(_ side: InterpreterSide) {
        guard let l = language(side) else { turns.failed(); return }
        listens += 1
        let mine = listens
        UIApplication.shared.isIdleTimerDisabled = true   // whatever else kept the screen on may have let go of it
        Feel.send()
        Task {
            do {
                try await openMicrophone()
                guard mine == listens, turns.mic == .opening(side) else { return }
                guard let h = packs.hearing(l) else { throw ProviderError("Speech recognition isn’t available right now.") }
                h.onWords = { [weak self] text, over, failed in self?.heard(text, over, failed, side, mine) }
                hearing = h
                ear.hearing = h
                h.start()
                turns.opened(at: now)
                settle()
            } catch is CancellationError {
                if mine == listens { turns.failed(); settle() }
            } catch {
                if mine == listens { lost(error.localizedDescription) }
            }
        }
    }

    private func stopHearing() {
        listens += 1
        ear.hearing = nil
        hearing?.cancel()
        hearing = nil
        level = 0
    }

    private func heard(_ text: String?, _ over: Bool, _ failed: Bool, _ side: InterpreterSide, _ which: Int) {
        guard which == listens else { return }
        if let text, text != turns.live { turns.heard(text, at: now) }
        guard over else { return }
        // it stopped by itself: what there is counts
        let all = turns.live
        stopHearing()
        if failed, all.isEmpty { lost("Speech recognition isn’t available right now."); return }
        read(all, side)
    }

    /// The last word may still be on its way, from the mouth and through the recognizer.
    private func finish() {
        guard let h = hearing, let side = turns.mic.side else { turns.failed(); return }
        Feel.stop()
        let mine = listens
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard mine == listens else { return }
            ear.hearing = nil
            level = 0
            let t = await h.finish()
            guard mine == listens else { return }
            hearing = nil
            read(t, side)
        }
    }

    private func read(_ text: String, _ side: InterpreterSide) {
        guard let from = setup[side], let to = setup[side.other] else { turns.failed(); settle(); return }
        run(turns.read(text, from: from, to: to, at: now))
        settle()
    }

    /// The turn that's on ends here; its words count.
    private func stopTurn() {
        let near = setup[.near] ?? "", far = setup[.far] ?? ""
        run(turns.stop(from: { $0 == .near ? near : far }, to: { $0 == .near ? far : near }))
    }

    /// A call, or another app in front.
    private func makeWay() {
        guard isOpen else { return }
        stopTurn()
        stopHearing()
        letGo()
    }

    private func lost(_ message: String) {
        guard isOpen else { return }
        DiagnosticsCenter.shared.recordError("interpreter", message)
        stopTurn()   // the words heard so far count
        stopHearing()
        player.stop()
        turns.failed()
        turns.said()
        problem = message
        settle()
    }

    private func moved(_ l: Float) {
        if case .on = turns.mic { level = l }
    }

    // MARK: translating and reading aloud

    private func translate(_ id: Int) {
        guard let line = turns.lines.first(where: { $0.id == id }) else { return }
        let mine = talk
        Task {
            guard mine == talk else { return }   // closed with this turn: `complete` has it, without iOS asking over another page
            do {
                let done = try await Translator.translate(line.said, from: line.from, to: line.to)
                guard mine == talk else { return }
                let side = line.by.other, l = language(side)
                let aloud = setup.aloud(side) && l?.voice != nil && l?.id == line.to
                run(turns.translated(id, done.text, aloud: aloud))
                keepUp()
                if !aloud, UIAccessibility.isVoiceOverRunning { AccessibilityNotification.Announcement(done.text).post() }
            } catch {
                guard mine == talk else { return }
                let there = await LanguageAvailability().status(from: Locale.Language(identifier: line.from), to: Locale.Language(identifier: line.to))
                guard mine == talk else { return }
                turns.untranslated(id)
                switch there {
                case .installed: problem = "That couldn’t be translated."
                case .unsupported: problem = cannot(line.from, line.to)
                default: problem = "\(name(line.from)) to \(name(line.to)) isn’t downloaded yet."
                }
                DiagnosticsCenter.shared.log("[interpreter] translating \(line.from) to \(line.to): \(there == .installed ? error.localizedDescription : "\(there)")")
            }
        }
    }

    private func say(_ id: Int) {
        guard let line = turns.lines.first(where: { $0.id == id }), let text = line.translated,
              let voice = languages.first(where: { $0.id == line.to })?.voice else { turns.said(); return }
        let mine = talk
        Task {
            do { try await openMicrophone() } catch {   // it does the talking too
                if mine == talk, turns.saying == id { turns.said(); settle() }
                return
            }
            guard mine == talk, turns.saying == id else { return }
            player.stop()   // the voice is chosen anew
            player.language = voice
            for p in InterpreterVoice.pieces(text, in: voice) { player.say(p) }
        }
    }

    private func saidAll() {
        guard turns.saying != nil else { return }
        turns.said()
        settle()
    }

    // MARK: keeping it

    /// The talk becomes a chat, and what's said from now on goes there too.
    func keep() {
        guard chat == nil, !turns.isEmpty else { return }
        let both = [setup[.near], setup[.far]].compactMap { $0 }.map { name($0) }.joined(separator: " and ")
        // whoever is asked about it later is a model on the phone or the PC, when there is one
        var c = Conversation(title: both, model: JournalMind.shared.model, toolsEnabled: false)
        c.messages = [.user("What we said, in \(both)"), Message(role: .assistant, parts: [.text(words(turns))], modelLabel: Self.label)]
        let store = HubServices.shared.store, id = store.add(c)
        chat = id
        // right after the app was opened, the ones on this phone aren't known yet
        if c.model == nil {
            Task {
                guard let m = await JournalMind.shared.modelNow() else { return }
                store.update(id, touch: false) { if $0.model == nil { $0.model = m } }
            }
        }
        Feel.done()
        AccessibilityNotification.Announcement("Kept in your chats").post()
    }

    private func words(_ t: InterpreterTurns) -> String { InterpreterLog.markdown(t.lines) { InterpreterLanguages.plainName($0) } }

    private func keepUp() { if let chat { write(turns, to: chat) } }

    private func write(_ t: InterpreterTurns, to chat: UUID) {
        let store = HubServices.shared.store
        guard store.conversation(chat) != nil else { return }
        let all = words(t)
        store.update(chat) { c in
            if let i = c.messages.firstIndex(where: { $0.modelLabel == Self.label }) { c.messages[i].parts = [.text(all)] }
        }
    }

    /// It was closed before the last words were translated: the chat gets those too.
    private func complete(_ chat: UUID, _ t: InterpreterTurns) {
        let open = t.lines.filter { $0.translated == nil }
        guard !open.isEmpty else { return }
        Task {
            var all = t
            for l in open {
                // nothing's downloaded for it now: iOS would ask over another page
                guard await LanguageAvailability().status(from: Locale.Language(identifier: l.from), to: Locale.Language(identifier: l.to)) == .installed,
                      let done = try? await Translator.translate(l.said, from: l.from, to: l.to) else { continue }
                _ = all.translated(l.id, done.text, aloud: false)
            }
            write(all, to: chat)
        }
    }
}
