/*
 * LearnLesson.swift — the audio lesson: today's words and story talked through by two voices, one in the learner's own
 * language and one in the language they learn. HubKit's DrillLesson writes it from the dictionary and from sentences people
 * wrote; a model on the phone or the PC adds a talk about the story while it already plays, and every line of that is checked.
 *
 * LearnHosts speaks it. It goes on with the phone shut or locked and with the page left, has play and pause on the lock
 * screen, and makes way for whatever makes a song make way (SongPlayer.makeWay). Only the script is kept, in the column by day.
 */

import AVFoundation
import Foundation
import HubKit
import MediaPlayer
import Observation
import SwiftUI

// MARK: - the two voices

@MainActor @Observable
final class LearnHosts {
    static let shared = LearnHosts()
    /// `shared`, once there was a lesson.
    private(set) static var now: LearnHosts?

    /// The lesson that's in, and where it is.
    private(set) var id: UUID?
    private(set) var lesson: DrillLesson?
    private(set) var line = 0
    private(set) var piece = 0
    /// Where the voice is in that piece, counted as UTF-16. Nil: it hasn't said.
    private(set) var place: Int?
    private(set) var isPlaying = false
    private(set) var isOver = false
    /// The voices that don't tell where they are: their lines are lit as a whole.
    private(set) var silent: Set<String> = []
    @ObservationIgnored var onEnd: (() -> Void)?

    @ObservationIgnored private var title = ""
    @ObservationIgnored private var pack: LanguagePack?
    /// The natural voice for the learner's language; its engine also keeps the app awake through the silences.
    @ObservationIgnored private let player = VoicePlayer()
    @ObservationIgnored private let system = SystemVoice()
    private var natural: NaturalVoice.Config?
    @ObservationIgnored private var waits: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// A call or an alarm stopped it.
    @ObservationIgnored private var interrupted = false
    @ObservationIgnored private var targets: [(MPRemoteCommand, Any)] = []

    private init() {
        Self.now = self
        player.onIdle = { [weak self] in self?.heard() }
        player.choose = { [weak self] in self?.natural }
        system.onWord = { [weak self] r in if self?.isPlaying == true { self?.place = r.location } }
    }

    // MARK: what the page uses

    /// Puts a lesson in, from its start. The one that's in stays where it is.
    func put(_ l: DrillLesson, _ id: UUID, title: String, _ p: LanguagePack) {
        guard self.id != id else { onEnd = nil; return }
        halt()
        self.id = id; lesson = l; self.title = title; pack = p
        line = 0; piece = 0; place = nil; isOver = false; interrupted = false; onEnd = nil
    }
    /// A longer one took its place while it plays: only if everything up to here is the same.
    func grow(_ l: DrillLesson, _ id: UUID) -> Bool {
        guard self.id == id, let old = lesson, !isOver, l.lines.count > line, Array(l.lines.prefix(line + 1)) == Array(old.lines.prefix(line + 1)) else { return false }
        lesson = l
        if isPlaying { tellPhone() }
        return true
    }

    func toggle() { if isPlaying { pause() } else { play() } }

    /// From a line, or on from the one it stopped in.
    func play(from n: Int? = nil) {
        guard !UIDemo.isOn, let l = lesson, !l.lines.isEmpty, !RecordingNow.isOn, !LearnMic.isUsed else { return }
        if Dictation.shared.phase == .listening {   // what was said stays in the box
            Task { await Dictation.shared.finish(); play(from: n) }
            return
        }
        halt()
        if let n { line = min(l.lines.count - 1, max(0, n)) } else if isOver { line = 0 }
        piece = 0; place = nil; isOver = false; interrupted = false
        Speech.shared.stop()
        LearnVoice.stop()
        SongPlayer.makeWay()
        if VoiceStage.shared.isOn { VoiceStage.shared.end() }
        RecordingDesk.hush()
        do {
            try LearnVoice.takeSound()
            try player.start()
        } catch {
            DiagnosticsCenter.shared.recordError("learn lesson", error.localizedDescription)
            AskStage.shared.say("The sound isn't available right now")
            return
        }
        isPlaying = true
        turn += 1
        watch()
        tellPhone()
        let mine = turn
        loop = Task { [weak self] in await self?.run(mine) }
    }

    func pause() {
        interrupted = false
        guard isPlaying else { return }
        halt()
        tellPhone()
    }

    /// Something else wants the sound: silence, and nothing on the lock screen.
    func makeWay() {
        interrupted = false
        if isPlaying { halt() }
        clearPhone()
    }

    // MARK: speaking

    private func run(_ mine: Int) async {
        natural = await Self.english()
        while mine == turn, let l = lesson, l.lines.indices.contains(line) {
            let now = l.lines[line]
            for (k, p) in now.pieces.enumerated() {
                piece = k; place = nil
                await say(p)
                guard mine == turn else { return }
            }
            try? await Task.sleep(for: .seconds(now.gap))
            guard mine == turn else { return }
            // it may have grown meanwhile
            guard let l = lesson, line + 1 < l.lines.count else { break }
            line += 1; piece = 0; place = nil
            tellPhone()
        }
        guard mine == turn else { return }
        halt()
        isOver = true
        LearnVoice.rest()
        tellPhone()
        onEnd?()
    }

    private func say(_ p: DrillLesson.Piece) async {
        guard let pack else { return }
        let isOwn = p.language != pack.id, mine = turn
        if isOwn, natural != nil {
            await withCheckedContinuation { c in
                waits = c
                player.say(p.text)
            }
            return
        }
        let voice = isOwn ? SystemVoice.voice(p.language) : LearnVoice.chosen(pack), name = voice?.identifier ?? p.language
        // one that hasn't told where it is by then won't
        let look = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, let self, mine == self.turn, self.place == nil else { return }
            self.silent.insert(name)
        }
        await system.speak(p.text, language: isOwn ? p.language : pack.voice.isEmpty ? pack.short : pack.voice, voice: voice, slow: !isOwn)
        look.cancel()
        if mine == turn, place == nil { silent.insert(name) }
    }
    var hasNatural: Bool { natural != nil }
    private func heard() { waits?.resume(); waits = nil }

    /// Whether a line is lit word by word.
    func tells(_ p: DrillLesson.Piece) -> Bool {
        guard let pack else { return false }
        if p.language != pack.id { return natural == nil && !silent.contains(SystemVoice.voice(p.language)?.identifier ?? p.language) }
        return !silent.contains(LearnVoice.chosen(pack)?.identifier ?? p.language)
    }

    /// The voice from Settings. Never one that costs money, and not the lively one, which can't go on with the phone locked. Nil: the iPhone's own.
    private static func english() async -> NaturalVoice.Config? {
        guard let c = await NaturalVoice.current() else { return nil }
        if c.onDevice, !c.isLively { return c }
        guard await VoicePack.shared.readySoon() else { return nil }
        return .phonon(UserDefaults.standard.string(forKey: NaturalVoice.phononVoiceKey) ?? PhononVoice.voices[0].id)
    }

    /// Stops the sound where it is.
    private func halt() {
        turn += 1
        loop?.cancel(); loop = nil
        isPlaying = false; place = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        system.stop()
        player.shutDown()
        heard()
    }

    // MARK: calls, headphones

    private func watch() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
                guard (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
                Task { @MainActor in self?.pause() }
            },
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
                guard (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue else { return }
                Task { @MainActor in self?.hush() }
            },
        ]
    }

    /// A call or an alarm: quiet until it's over.
    private func hush() {
        guard isPlaying else { return }
        halt()
        tellPhone()
        interrupted = true
        observers = [NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let over = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.ended.rawValue
            let goOn = AVAudioSession.InterruptionOptions(rawValue: n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0).contains(.shouldResume)
            if over { Task { @MainActor in self?.unhush(goOn) } }
        }]
    }
    private func unhush(_ goOn: Bool) {
        let mine = interrupted
        interrupted = false
        if mine, goOn { play() }
    }

    // MARK: the lock screen

    private func tellPhone() {
        guard let l = lesson, !UIDemo.isOn else { return }
        if targets.isEmpty {
            let c = MPRemoteCommandCenter.shared()
            targets = [(c.playCommand, c.playCommand.addTarget(handler: Self.does { $0.play() })), (c.pauseCommand, c.pauseCommand.addTarget(handler: Self.does { $0.pause() })),
                       (c.togglePlayPauseCommand, c.togglePlayPauseCommand.addTarget(handler: Self.does { $0.toggle() }))]
            for t in targets { t.0.isEnabled = true }
        }
        // how long a voice takes is only known roughly: put right with every line
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: LearnLook.name(pack),
            MPMediaItemPropertyPlaybackDuration: l.seconds,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: isOver ? l.seconds : l.seconds(before: line),
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
    }

    private func clearPhone() {
        guard !targets.isEmpty else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        for t in targets { t.0.isEnabled = false; t.0.removeTarget(t.1) }
        targets = []
    }

    /// Built outside the main actor: the phone may call it on a thread of its own.
    private nonisolated static func does(_ what: @escaping @MainActor (LearnHosts) -> Void) -> (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { what(shared) } }
            return .success
        }
    }
}

// MARK: - the lesson on the board

@MainActor @Observable
final class LearnLesson: LearnExercise {
    @ObservationIgnored private unowned let desk: LearnDesk
    private(set) var round = LearnRound(LanguageStep("lesson"))
    private(set) var lesson: DrillLesson?
    private(set) var rows: [DrillLesson.Row] = []
    /// The first line of each.
    @ObservationIgnored private var starts: [Int] = []
    /// The lines, word by word.
    private(set) var words: [Int: [DrillLesson.Word]] = [:]
    /// What isn't to be seen before it's said.
    private(set) var answers: Set<Int> = []
    /// How high each row is: on the open phone the same on both pages.
    private(set) var tall: [Int: CGFloat] = [:]
    /// Where the line that's being said stands on the open phone, in the page's space.
    private(set) var middle: CGFloat = 250
    /// How far a finger has moved it.
    var pulled: CGFloat = 0
    private(set) var isDone = false

    @ObservationIgnored private let id: UUID
    @ObservationIgnored private let at: Date
    @ObservationIgnored private let what: LearnToHear?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var isWide: Bool?
    private var hosts: LearnHosts { .shared }

    /// There's enough of today for one, and none with it yet.
    static func isWorthIt(_ s: LanguageStudy) -> Bool {
        s.own.hasPrefix("en") && LearnVoice.has(s.pack) && LearnStore.shared.days.toHear(hasSpaces: s.pack.hasSpaces).isNew
    }

    init?(_ desk: LearnDesk) {
        guard let s = desk.study, s.own.hasPrefix("en"), LearnVoice.has(s.pack) else { return nil }
        var h = LearnStore.shared.days.toHear(hasSpaces: s.pack.hasSpaces)
        // nothing was met lately: the ones that are fading
        if h.isEmpty { h.words = desk.kept.filter(\.isFading).prefix(6).map(\.item) }
        guard !h.isEmpty else { return nil }
        self.desk = desk; what = h; id = UUID(); at = Date()
    }
    /// One of an earlier day.
    init?(_ desk: LearnDesk, _ e: LearnEvent) {
        guard desk.study != nil, let l = try? JSONDecoder().decode(DrillLesson.self, from: Data(e.text.utf8)), !l.lines.isEmpty else { return nil }
        self.desk = desk; what = nil; id = e.id; at = e.at; lesson = l
    }

    /// The line that's said, or was last.
    var line: Int { hosts.id == id ? hosts.line : 0 }
    var row: Int { let n = line; return starts.lastIndex { $0 <= n } ?? 0 }
    var isPlaying: Bool { hosts.id == id && hosts.isPlaying }
    var isToday: Bool { Calendar.current.isDateInToday(at) }
    var screen: LanguageScreen {
        let l = lesson.flatMap { $0.lines.indices.contains(line) ? $0.lines[line].text : nil } ?? ""
        return LanguageScreen(text: l)
    }
    var goesOn: Bool { lesson != nil }

    func begin() {
        if lesson != nil { put(); return }
        guard let s = desk.study, let h = what else { return }
        let book = desk.shelf.sentences
        desk.say([]); desk.thinks(true)
        work = Task {
            let l = await Task.detached(priority: .userInitiated) { DrillLesson(h.words, story: h.story, s, sentences: book) }.value
            guard !Task.isCancelled else { return }
            desk.thinks(false)
            guard let l else { desk.say([LearnPart("There’s nothing to listen to in these. "), LearnPart("Back", .act("back"))]); return }
            lesson = l
            put()
            desk.note(self)
            await talk(l, s)
        }
    }

    /// The two talk about the story too, once a model here has written it. It's playing meanwhile.
    private func talk(_ l: DrillLesson, _ s: LanguageStudy) async {
        guard let r = l.request(s), !LearnMind.isBusy, let m = LearnMind.model(for: r.kind), JournalMind.isPrivate(m.ref) else { return }
        guard let got = try? await LearnMind.send(r).text, !Task.isCancelled else { return }
        let more = await Task.detached(priority: .userInitiated) { () -> DrillLesson? in
            var longer = l
            return longer.talk(got, s) ? longer : nil
        }.value
        guard !Task.isCancelled, let more, hosts.grow(more, id) else { return }
        lesson = more
        set()
        desk.note(self)
    }

    private func put() {
        guard let l = lesson else { return }
        set()
        isDone = false
        takeHosts()
        // it was opened again from the column with fewer lines than it has by now
        if let now = hosts.lesson, now != l { lesson = now; set() }
        desk.say([])
        if !hosts.isPlaying { hosts.play() }
    }
    /// They speak this one now, not the one that was opened after it.
    private func takeHosts() {
        guard let l = lesson, let p = desk.pack else { return }
        hosts.put(l, id, title: name, p)
        hosts.onEnd = { [weak self] in self?.ended() }
    }
    private func set() {
        guard let l = lesson, let s = desk.study else { return }
        rows = l.rows; starts = rows.map { $0.lines.first ?? 0 }
        answers = l.answers
        words = Dictionary(uniqueKeysWithValues: l.lines.indices.map { ($0, DrillLesson.words(l.lines[$0], s)) })
    }
    private func ended() {
        withAnimation(Theme.Motion.page) { isDone = true }
        guard desk.exercise === self else { return }
        desk.say([LearnPart("Once more", .act("again"))])
    }

    func play(from n: Int) {
        Feel.tick()
        isDone = false; pulled = 0
        desk.say([])
        takeHosts()
        hosts.play(from: n)
    }
    func toggle() {
        if isDone, !isPlaying { play(from: 0) } else { takeHosts(); hosts.toggle(); if !hosts.isPlaying { desk.goes(to: .line) } }
    }
    func tap(_ act: String) { if act == "again" { play(from: 0) } }
    func goOn() { desk.ended(self) }
    func hush() { if hosts.id == id { hosts.pause() } }
    func rest() {
        if hosts.id == id { hosts.makeWay() }
        work?.cancel()   // the model isn't asked behind something else
        if lesson == nil { desk.thinks(false) }
    }
    /// The page is left while it plays: that goes on, and the model is somebody else's.
    func letGo() { if lesson != nil { work?.cancel() } }
    func wake() { if lesson == nil { begin() } }

    /// Its words, for the column.
    private var name: String {
        let w = (lesson?.words ?? []).map(\.text).prefix(4).joined(separator: desk.pack?.hasSpaces == false ? "　" : ", ")
        return w.isEmpty ? "Today’s story" : w
    }
    var event: LearnEvent? {
        guard let l = lesson, let d = try? JSONEncoder().encode(l) else { return nil }
        return LearnEvent(id: id, .lesson, name, own: "\(max(1, Int((l.seconds / 60).rounded()))) min", text: String(decoding: d, as: UTF8.self), at: at)
    }

    // MARK: where things stand

    func grew(_ row: Int, _ h: CGFloat, isWide w: Bool) {
        if isWide != w { isWide = w; tall = [:] }
        if h > (tall[row] ?? 0) + 0.5 { tall[row] = h }
    }
    func stands(_ y: CGFloat) { if abs(y - middle) > 0.5 { middle = y } }

    /// She's under the word that's being said, or under the line of a voice that doesn't tell.
    func follow() {
        guard isPlaying, let l = lesson, l.lines.indices.contains(line), l.lines[line].pieces.indices.contains(hosts.piece), let all = words[line], !all.isEmpty else { return }
        if hosts.tells(l.lines[line].pieces[hosts.piece]) {
            if let at = hosts.place, let w = DrillLesson.word(at: at, hosts.piece, all) { desk.follows(.under(Self.spot(line, w))) }
        } else { desk.follows(.under(Self.spot(line))) }
    }
    static func spot(_ line: Int, _ word: Int? = nil) -> String { "said-\(line)" + (word.map { "-\($0)" } ?? "") }

    func left() -> AnyView? { AnyView(LearnLessonRun(it: self, shows: .own).padding(.leading, Theme.Space.page).padding(.trailing, Theme.Space.l)) }
    func board(_ place: LearnPlace) -> AnyView { AnyView(LearnLessonBoard(it: self, place: place)) }
}

private struct LearnLessonBoard: View {
    let it: LearnLesson
    let place: LearnPlace
    private var hosts: LearnHosts { .shared }

    var body: some View {
        ZStack {
            if it.lesson != nil {
                if place.isWide {
                    VStack(spacing: Theme.Space.l) {
                        LearnLessonRun(it: it, shows: .other)
                        play(76)
                    }
                    .padding(.horizontal, Theme.Space.page)
                } else {
                    HStack(alignment: .bottom, spacing: Theme.Space.m) {
                        LearnLessonRun(it: it, shows: .both)
                        play(60)
                    }
                    .padding(.leading, Theme.Space.page).padding(.trailing, Theme.Space.l)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: "\(it.line) \(hosts.piece) \(hosts.place ?? -1) \(hosts.isPlaying) \(hosts.silent.count) \(hosts.hasNatural)", initial: true) { it.follow() }
    }
    private func play(_ side: CGFloat) -> some View { LearnPlay(isOn: it.isPlaying, side: side) { it.toggle() } }
}

/// The lines, running past the one that's being said: both languages, or one of them on its own page.
private struct LearnLessonRun: View {
    enum Side { case own, other, both }
    let it: LearnLesson
    let shows: Side
    @Environment(\.accessibilityReduceMotion) private var still
    /// Where the finger began.
    @State private var from: CGFloat?

    var body: some View {
        GeometryReader { g in
            let now = it.row, mine = g.frame(in: .named(LearnSpots.space)), here = shows == .both ? g.size.height * 0.42 : it.middle - mine.minY
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(it.rows.enumerated()), id: \.element.id) { i, r in row(r, i, isNow: i == now) }
                sources
            }
            .frame(width: g.size.width, alignment: .topLeading)
            .offset(y: here - center + it.pulled)
            .animation(still ? nil : .timingCurve(0.3, 0.9, 0.3, 1, duration: 0.75), value: now)
            .onChange(of: now) { if it.pulled != 0 { withAnimation(still ? nil : .easeOut(duration: 0.4)) { it.pulled = 0 } } }
            .onChange(of: mine, initial: true) { _, f in if shows == .other { it.stands(f.minY + f.height * 0.42) } }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 10)
            .onChanged { v in
                let a = from ?? it.pulled
                from = a
                it.pulled = a + v.translation.height
            }
            .onEnded { v in
                let a = from ?? 0, up = high(it.rows.count) - center, down = -center
                from = nil
                withAnimation(.easeOut(duration: 0.4)) { it.pulled = min(-down, max(-up, a + v.predictedEndTranslation.height)) }
            })
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 54)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 54)
            }
        }
    }

    private var base: CGFloat { shows == .both ? 60 : 150 }
    private func tall(_ i: Int) -> CGFloat { max(base, it.rows.indices.contains(i) ? it.tall[it.rows[i].id] ?? 0 : 0) }
    /// Where a row begins.
    private func high(_ n: Int) -> CGFloat { (0..<min(n, it.rows.count)).reduce(0) { $0 + tall($1) } }
    private var center: CGFloat { high(it.row) + tall(it.row) / 2 }

    private func row(_ r: DrillLesson.Row, _ i: Int, isNow: Bool) -> some View {
        let lines = shows == .both ? r.lines : [shows == .own ? r.own : r.other].compactMap { $0 }
        return VStack(alignment: .leading, spacing: Theme.Space.s) {
            ForEach(lines, id: \.self) { n in LearnLessonLine(it: it, n: n, isOpen: shows != .both) }
        }
        .padding(.vertical, shows == .both ? 15 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { it.grew(r.id, $0, isWide: shows != .both) }
        .frame(height: tall(i))
        .opacity(isNow || it.isDone && !it.isPlaying ? 1 : 0.34)
        .animation(still ? nil : .easeOut(duration: 0.4), value: isNow)
    }

    /// Whoever wrote the examples has to be named.
    @ViewBuilder private var sources: some View {
        let by = Set((it.lesson?.sources ?? []).map(\.by)).filter { !$0.isEmpty }.sorted()
        if !by.isEmpty, shows != .other {
            Text("Tatoeba: " + by.joined(separator: ", ")).font(LearnLook.words(12)).foregroundStyle(Theme.Palette.textTertiary).padding(.top, Theme.Space.l)
        }
    }
}

/// One line, word by word: what's been said of it is bright.
private struct LearnLessonLine: View {
    let it: LearnLesson
    let n: Int
    let isOpen: Bool
    private var hosts: LearnHosts { .shared }

    var body: some View {
        if let l = it.lesson, l.lines.indices.contains(n), let all = it.words[n] {
            let isHidden = it.answers.contains(n) && n > it.line && !it.isDone
            words(all, l.lines[n].who == 1)
                .opacity(isHidden ? 0 : 1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { it.play(from: n) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(isHidden ? "Your turn" : l.lines[n].text)
                .accessibilityAddTraits(n == it.line ? [.isButton, .isSelected] : .isButton)
        }
    }

    /// The last word that's bright.
    private func lit(_ all: [DrillLesson.Word]) -> Int {
        guard it.isPlaying, let l = it.lesson, l.lines.indices.contains(n), n >= it.line else { return all.count }
        guard n == it.line, l.lines[n].pieces.indices.contains(hosts.piece) else { return -1 }
        let here = all.filter { $0.piece == hosts.piece }
        guard hosts.tells(l.lines[n].pieces[hosts.piece]) else { return here.last?.id ?? all.count }
        return hosts.place.flatMap { DrillLesson.word(at: $0, hosts.piece, all) } ?? (here.first?.id ?? 0) - 1
    }

    private func words(_ all: [DrillLesson.Word], _ isTheirs: Bool) -> some View {
        let hasSpaces = LearnDesk.shared.pack?.hasSpaces == true, letters = all.reduce(0) { $0 + $1.text.count }, isLong = isTheirs && letters > (hasSpaces ? 60 : 16)
        var size: CGFloat = isOpen ? 30 : 25
        if isTheirs { size = isOpen ? 52 : 44; if hasSpaces { size *= 0.7 }; if isLong { size *= 0.66 } }
        let letter = size, gap: CGFloat = isTheirs && !hasSpaces ? 0 : letter * 0.26, bright = lit(all), isHere = n == it.line
        return Wrap(gap: gap) {
            ForEach(all) { w in
                Text(w.text)
                    .font(.system(size: letter, weight: w.isOther ? .semibold : .light))
                    .foregroundStyle(w.isOther ? Theme.Palette.text : LearnLook.reading)
                    .opacity(w.id <= bright ? 1 : 0.42)
                    .modifier(MaybeSpot(id: isHere ? LearnLesson.spot(n, w.id) : nil))
            }
        }
        .modifier(MaybeSpot(id: isHere ? LearnLesson.spot(n) : nil))
    }
}
