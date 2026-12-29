/*
 * LearnVoices.swift — a talk heard again from start to end, the teacher's lines in her voice and the learner's in their own.
 * What they say into the ask box's microphone is kept as a file with its line (LearnTakes), on this phone only: it's in no
 * backup, no request and no outbox, and goes once the talk is put away unless they tapped "Keep it". LearnTape plays the
 * lines one after the other; every line has the wave of its own sound, and the teacher is the line that runs along it.
 */

import AVFoundation
import Foundation
import HubKit
import Observation
import SwiftUI

// MARK: - the recordings

/// Something of theirs that was just said into the ask box: the words the phone heard, and the sound.
struct LearnSpoken {
    private(set) var heard = ""
    private(set) var sound: [Float] = []
    mutating func add(_ words: String, _ new: [Float], goesOn: Bool) {
        if !goesOn { heard = ""; sound = [] }
        heard += heard.isEmpty ? words : " " + words
        sound += new
    }
}

@MainActor
enum LearnTakes {
    private static func folder(_ language: String) -> URL { LearnStore.shared.folder.appendingPathComponent("takes-\(language.filter { $0.isLetter || $0.isNumber || $0 == "-" })", isDirectory: true) }
    private static func file(_ id: String, _ talk: UUID, _ language: String) -> URL { folder(language).appendingPathComponent(talk.uuidString, isDirectory: true).appendingPathComponent("\(id).wav") }
    /// Said just now: it may not be on the disk yet.
    private static var fresh: [String: [Float]] = [:]

    /// Cut to where they speak, and written down. Nil: there was nobody to hear.
    static func keep(_ s: LearnSpoken, _ talk: UUID, _ language: String) -> DrillTalk.Take? {
        let sound = VoiceWave.trimmed(s.sound, rate: SpeechModel.rate)
        guard !sound.isEmpty else { return nil }
        let id = UUID().uuidString, to = file(id, talk, language)
        var all = folder(language), v = URLResourceValues()
        do {
            try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            v.isExcludedFromBackup = true
            try all.setResourceValues(v)
        } catch { DiagnosticsCenter.shared.recordError("learn voice", error.localizedDescription) }
        fresh[id] = sound
        Task.detached(priority: .utility) {
            do {
                try VoiceWave.file(sound, rate: Int(SpeechModel.rate)).write(to: to, options: [.atomic, .completeFileProtectionUnlessOpen])
                await MainActor.run { LearnTakes.fresh[id] = nil }
            } catch {
                DiagnosticsCenter.shared.recordError("learn voice", error.localizedDescription)
            }
        }
        return DrillTalk.Take(id, heard: s.heard, seconds: Double(sound.count) / SpeechModel.rate)
    }

    /// Empty: it isn't there.
    static func sound(_ id: String, _ talk: UUID, _ language: String) async -> [Float] {
        if let s = fresh[id] { return s }
        let f = file(id, talk, language)
        return await Task.detached(priority: .userInitiated) { (try? Data(contentsOf: f)).map { VoiceWave.read($0) } ?? [] }.value
    }

    static func delete(_ talk: UUID, _ language: String) { try? FileManager.default.removeItem(at: folder(language).appendingPathComponent(talk.uuidString, isDirectory: true)) }
    /// Everything but these recordings of these talks: one that wasn't right when a line was said again goes too.
    static func tidy(_ language: String, but kept: [UUID: Set<String>]) {
        let files = FileManager.default, base = folder(language)
        for name in (try? files.contentsOfDirectory(atPath: base.path)) ?? [] {
            let one = base.appendingPathComponent(name, isDirectory: true)
            guard let id = UUID(uuidString: name), let takes = kept[id] else { try? files.removeItem(at: one); continue }
            for f in (try? files.contentsOfDirectory(atPath: one.path)) ?? [] where f.hasSuffix(".wav") && !takes.contains(String(f.dropLast(4))) { try? files.removeItem(at: one.appendingPathComponent(f)) }
        }
    }
}

// MARK: - one line after the other

@MainActor @Observable
final class LearnTape {
    struct Clip: Sendable {
        let sound: [Float]
        let rate: Double
        var seconds: Double { Double(sound.count) / rate }
    }
    /// One for each line. Nil: it isn't there yet; no sound: there's nothing to hear.
    var clips: [Clip?] = []
    private(set) var isPlaying = false
    private(set) var line = 0
    /// Seconds into the line.
    private(set) var at = 0.0

    @ObservationIgnored var onEnd: (() -> Void)?
    @ObservationIgnored private var engine: AVAudioEngine?
    /// One for each kind of sound: her voice and a recording aren't equally fine.
    @ObservationIgnored private var nodes: [Double: AVAudioPlayerNode] = [:]
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var restarts = 0

    /// The one that plays, so something else can stop it.
    private(set) static weak var now: LearnTape?

    /// From a line, or on from where it stopped.
    func play(from n: Int? = nil) {
        restarts = 0
        go(n)
    }

    private func go(_ n: Int?) {
        guard !UIDemo.isOn, !RecordingNow.isOn, !LearnMic.isUsed, Dictation.shared.phase == .off, !clips.isEmpty else { return }
        halt()
        if let n { line = max(0, n); at = 0 }
        if line >= clips.count { line = 0; at = 0 }
        Speech.shared.stop()
        LearnVoice.stop()
        SongPlayer.makeWay()
        do {
            try LearnVoice.takeSound()
            try open()
        } catch {
            halt()
            DiagnosticsCenter.shared.recordError("learn voice", error.localizedDescription)
            AskStage.shared.say("The sound isn't available right now")
            return
        }
        isPlaying = true
        Self.now = self
        loop = Task { [weak self] in await self?.run() }
    }

    func pause() { if isPlaying { halt() } }

    private func open() throws {
        let e = AVAudioEngine()
        for rate in [NaturalVoice.sampleRate, SpeechModel.rate] {
            let n = AVAudioPlayerNode()
            e.attach(n)
            e.connect(n, to: e.mainMixerNode, format: AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
            nodes[rate] = n
        }
        e.prepare()
        try e.start()
        engine = e
        let center = NotificationCenter.default
        observers = [
            // a call, or another app
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
                guard (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue else { return }
                Task { @MainActor in self?.pause() }
            },
            // headphones that are taken out: nobody else is to hear it
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
                guard (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
                Task { @MainActor in self?.pause() }
            },
        ]
    }

    private func halt() {
        loop?.cancel(); loop = nil
        isPlaying = false
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        for n in nodes.values { n.stop() }
        nodes = [:]
        engine?.stop()
        engine = nil
    }

    private func run() async {
        while line < clips.count {
            guard let c = clips[line] else {
                try? await Task.sleep(for: .milliseconds(80))
                if Task.isCancelled { return }
                continue
            }
            if at == 0 {
                try? await Task.sleep(for: .milliseconds(380))
                if Task.isCancelled { return }
            }
            guard c.seconds > at + 0.02 else { line += 1; at = 0; continue }
            guard let e = engine, e.isRunning, let node = nodes[c.rate], let b = Self.buffer(c, from: at) else { await again(); return }
            let from = at, began = Date()
            node.stop()
            node.scheduleBuffer(b, completionHandler: nil)
            node.play()
            // by the clock too, should the engine stop counting
            while at < c.seconds, Date().timeIntervalSince(began) < c.seconds - from + 2 {
                try? await Task.sleep(for: .milliseconds(33))
                if Task.isCancelled { return }
                guard e.isRunning else { await again(); return }
                if let t = node.lastRenderTime, let p = node.playerTime(forNodeTime: t), p.sampleRate > 0 {
                    at = min(c.seconds, max(at, from + Double(p.sampleTime) / p.sampleRate))
                }
            }
            line += 1; at = 0
        }
        halt()
        LearnVoice.rest()
        onEnd?()
    }

    /// Headphones came or went, and the engine stopped with them.
    private func again() async {
        restarts += 1
        try? await Task.sleep(for: .milliseconds(200))   // the ones that were taken out pause it first
        if Task.isCancelled { return }
        if restarts < 5 { go(nil) } else { pause() }
    }

    private static func buffer(_ c: Clip, from at: Double) -> AVAudioPCMBuffer? {
        let first = min(c.sound.count, max(0, Int(at * c.rate))), n = c.sound.count - first
        guard n > 0, let f = AVAudioFormat(standardFormatWithSampleRate: c.rate, channels: 1),
              let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(n)), let to = b.floatChannelData?[0] else { return nil }
        for i in 0..<n { to[i] = c.sound[first + i] }
        b.frameLength = AVAudioFrameCount(n)
        return b
    }
}

// MARK: - the talk, heard

@MainActor @Observable
final class LearnReplay: LearnExercise {
    enum Step { case saying, there, over }
    struct Line: Identifiable {
        let id: Int
        let isLearner: Bool
        let text: String
        /// The wave of its sound, forty bars a second.
        var bars: [Double] = []
        var seconds = 0.0
    }
    @ObservationIgnored private unowned let desk: LearnDesk
    private(set) var round = LearnRound(LanguageStep("replay"))
    let title: String
    let hasLamp: Bool
    private(set) var step = Step.there
    private(set) var lines: [Line] = []
    let tape = LearnTape()
    /// The talk it's of, as long as it hangs under this one; nil: one that was kept on an earlier day.
    @ObservationIgnored private let talking: LearnTalking?
    @ObservationIgnored private let talk: DrillTalk
    @ObservationIgnored private let id: UUID
    @ObservationIgnored private var script: [DrillTalk.Line] = []
    /// Turns they'd rather leave as they were.
    @ObservationIgnored private var skipped: Set<Int> = []
    @ObservationIgnored private var spoken: LearnSpoken?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var lead: Task<Void, Never>?
    @ObservationIgnored private let voice = SystemVoice()

    init(_ desk: LearnDesk, _ t: LearnTalking) {
        self.desk = desk; talking = t; talk = t.talk.tape; id = t.talk.id
        title = t.scene.title; hasLamp = t.hasLamp
    }
    init(_ desk: LearnDesk, _ e: LearnEvent, _ tape: DrillTalk, hasLamp: Bool) {
        self.desk = desk; talking = nil; talk = tape; id = e.id
        title = e.title; self.hasLamp = hasLamp
    }

    var screen: LanguageScreen { LanguageScreen(text: lines.map(\.text).joined(separator: "\n"), focus: lines.indices.contains(tape.line) ? lines[tape.line].text : "") }
    var asks: Bool { step == .saying }
    var hears: Bool { step == .saying }
    var goesOn: Bool { true }
    var onSound: ((String, [Float], Bool) -> Void)? {
        guard step == .saying else { return nil }
        return { [weak self] words, sound, goesOn in
            guard let self else { return }
            var s = self.spoken ?? LearnSpoken()
            s.add(words, sound, goesOn: goesOn)
            self.spoken = s
        }
    }

    func begin() {
        tape.onEnd = { [weak self] in self?.ended() }
        load()
        next()
    }

    /// What there is now of their voice.
    private var now: DrillTalk { talking?.talk.tape ?? talk }

    /// The first line that was put right and that nobody has said right yet.
    private var toSay: DrillTalk.Line? {
        guard talking != nil, let p = desk.pack, LearnEar.mayListen, LearnEar.knows(p), !desk.cantTalk else { return nil }
        let turns = now.turns
        return script.first { l in l.isLearner && l.toSay != nil && turns.indices.contains(l.turn) && turns[l.turn].better != nil && !skipped.contains(l.turn) }
    }

    private func next(_ before: String = "") {
        if let l = toSay, let want = l.toSay {
            step = .saying
            desk.say([LearnPart("\(before)Say it once more: \(want) "), LearnPart("Let me hear it", .act("again")), LearnPart(" or "), LearnPart("leave it", .act("skip"))])
        } else {
            step = .there
            name()
            play(from: 0)
        }
    }
    /// They can't talk just now: nothing is to be said again, it only plays.
    func quieter(_ taken: String) {
        guard step == .saying, desk.cantTalk else { return }
        step = .there
        name(taken + " ")
        if !desk.cannot.contains(.voice) { play(from: 0) }
    }
    /// Its name, and whether it stays.
    private func name(_ before: String = "") {
        var out = [LearnPart("\(before)\(title), with your voice.")]
        if let t = talking, !t.talk.isKept { out += [LearnPart(" "), LearnPart("Keep it", .act("keep"))] }
        desk.say(out)
    }

    // MARK: its sound

    private func load() {
        guard let s = desk.study, let p = desk.pack else { return }
        work?.cancel()
        script = now.script(s).lines
        let had = lines, clips = tape.clips, all = script
        lines = all.indices.map { i in
            var l = Line(id: i, isLearner: all[i].isLearner, text: all[i].text)
            // only what was said again is new
            if had.indices.contains(i), had[i].text == l.text, takes.indices.contains(i), takes[i] == all[i].take { l.bars = had[i].bars; l.seconds = had[i].seconds }
            return l
        }
        tape.clips = all.indices.map { i in lines[i].bars.isEmpty || !clips.indices.contains(i) ? nil : clips[i] }
        takes = all.map(\.take)
        let hers = LearnVoice.chosen(p), second = LearnVoice.second(p), code = p.voice.isEmpty ? p.short : p.voice
        work = Task {
            for (i, l) in all.enumerated() where tape.clips.indices.contains(i) && tape.clips[i] == nil {
                var sound: [Float] = [], rate = SpeechModel.rate
                if let t = l.take { sound = await LearnTakes.sound(t, id, p.id) }
                if sound.isEmpty {
                    rate = NaturalVoice.sampleRate
                    for await part in voice.samples(l.text, language: code, voice: l.isLearner ? second.voice : hers, pitch: l.isLearner ? second.pitch : 1) { sound += part }
                }
                guard !Task.isCancelled else { return }
                let raw = sound, r = rate
                let (clip, bars) = await Task.detached(priority: .userInitiated) { () -> (LearnTape.Clip, [Double]) in
                    let c = LearnTape.Clip(sound: VoiceWave.leveled(VoiceWave.trimmed(raw, rate: r)), rate: r)
                    return (c, VoiceWave.bars(c.sound, Int(c.seconds * 40)))
                }.value
                guard !Task.isCancelled, lines.indices.contains(i), tape.clips.indices.contains(i) else { return }
                lines[i].seconds = clip.seconds
                withAnimation(Theme.Motion.quick) { lines[i].bars = bars }
                tape.clips[i] = clip
            }
        }
    }
    /// Which recording each line's wave is of.
    @ObservationIgnored private var takes: [String?] = []

    // MARK: playing

    func play(from n: Int? = nil) {
        guard step != .saying else { return }
        step = .there
        tape.play(from: n)
        follow()
    }
    func toggle() {
        if tape.isPlaying { tape.pause(); desk.goes(to: .line) } else { play() }
    }

    /// She's the line that runs along the wave, and jumps to the next one.
    private func follow() {
        lead?.cancel()
        lead = Task {
            while !Task.isCancelled, tape.isPlaying {
                let n = tape.line
                if lines.indices.contains(n), lines[n].seconds > 0 {
                    // a little ahead, as she takes a moment to get there
                    let x = min(1, (tape.at + 0.12) / lines[n].seconds)
                    desk.follows(.along("wave-\(n)", [StrokePoint(x, -0.1), StrokePoint(x, 1.1)], 0.045))
                }
                try? await Task.sleep(for: .milliseconds(80))
            }
            if !Task.isCancelled { desk.goes(to: .line) }
        }
    }
    private func ended() {
        step = .over
        Feel.done()
        name()
    }

    // MARK: saying a line again

    func take(_ text: String, spoken isSpoken: Bool) -> Bool {
        guard step == .saying, isSpoken, let l = toSay, let t = talking, let s = desk.study, let p = desk.pack, s.isInLanguage(text) else { return false }
        let had = spoken
        spoken = nil
        guard let had, let new = LearnTakes.keep(had, id, p.id) else { next("I didn’t hear anything. "); return true }
        // only one that's right takes the place of the first
        var after = t.talk
        after.add(new, to: l.turn)
        guard after.tape.script(s).lines.first(where: { $0.turn == l.turn })?.take == new.id else { Feel.stop(); next("Not quite. "); return true }
        Feel.done()
        t.said(new, at: l.turn)
        load()
        next()
        return true
    }

    func tap(_ act: String) {
        switch act {
        case "again": if step == .saying { desk.speak(toSay?.toSay) }
        case "skip": if step == .saying, let l = toSay { skipped.insert(l.turn); LearnVoice.stop(); next() }
        case "keep": if let t = talking { t.keep(); Feel.done(); name() }
        default: break
        }
    }

    func goOn() { desk.ended(self) }
    func hush() { lead?.cancel(); tape.pause(); LearnVoice.stop() }
    func rest() { hush(); work?.cancel() }
    func wake() { if tape.clips.contains(where: { $0 == nil }) { load() } }

    func left() -> AnyView? { AnyView(LearnReplayRun(it: self, shows: .hers).padding(.leading, Theme.Space.page).padding(.trailing, Theme.Space.l)) }
    func board(_ place: LearnPlace) -> AnyView { AnyView(LearnReplayBoard(it: self, place: place)) }
}

// MARK: - how it looks

private struct LearnReplayBoard: View {
    let it: LearnReplay
    let place: LearnPlace

    var body: some View {
        if place.isWide {
            VStack(spacing: Theme.Space.l) {
                LearnReplayRun(it: it, shows: .theirs).padding(.top, it.hasLamp ? 88 : Theme.Space.xl)
                play(76)
            }
            .padding(.horizontal, Theme.Space.page)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(alignment: .top) { if it.hasLamp { LearnLamp() } }
        } else {
            HStack(alignment: .bottom, spacing: Theme.Space.m) {
                LearnReplayRun(it: it, shows: .both)
                play(60)
            }
            .padding(.leading, Theme.Space.page).padding(.trailing, Theme.Space.l)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    private func play(_ side: CGFloat) -> some View {
        LearnPlay(isOn: it.tape.isPlaying, side: side) { it.toggle() }
            .opacity(it.step == .saying ? 0.35 : 1).disabled(it.step == .saying)
    }
}

/// Play and pause: light while it waits, dark while it runs.
struct LearnPlay: View {
    let isOn: Bool
    let side: CGFloat
    let press: () -> Void
    var body: some View {
        Button { Feel.tick(); press() } label: {
            Image(systemName: isOn ? "pause.fill" : "play.fill").font(.system(size: side * 0.36, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isOn ? Theme.Palette.text : Theme.Palette.onProminent)
                .frame(width: side, height: side)
                .background(isOn ? AnyShapeStyle(LearnLook.button) : AnyShapeStyle(Theme.Palette.prominent), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.press)
        .accessibilityLabel(isOn ? "Pause" : "Play")
    }
}

/// The lines with their waves: all of them, or one side's.
private struct LearnReplayRun: View {
    enum Side { case hers, theirs, both }
    let it: LearnReplay
    let shows: Side

    private var mine: [LearnReplay.Line] { it.lines.filter { shows == .both || $0.isLearner == (shows == .theirs) } }

    var body: some View {
        ScrollViewReader { to in
            ScrollView {
                VStack(spacing: shows == .both ? Theme.Space.l : Theme.Space.xl) {
                    ForEach(mine) { l in LearnReplayLine(it: it, line: l, shows: shows).id(l.id) }
                }
                .padding(.vertical, Theme.Space.m)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: it.tape.line) { _, n in
                guard let l = mine.first(where: { $0.id >= n }) else { return }
                withAnimation(Theme.Motion.page) { to.scrollTo(l.id, anchor: .center) }
            }
        }
    }
}

private struct LearnReplayLine: View {
    let it: LearnReplay
    let line: LearnReplay.Line
    let shows: LearnReplayRun.Side
    private var desk: LearnDesk { .shared }

    var body: some View {
        let isMine = line.isLearner, isOpen = shows != .both
        let side: HorizontalAlignment = !isMine ? .leading : isOpen ? .center : .trailing
        let size: CGFloat = !isOpen ? 22 : isMine ? 30 : 25, high: CGFloat = !isOpen ? 50 : isMine ? 86 : 62
        let pace: Double = !isOpen ? 133 : isMine ? 200 : 147   // points for a second
        let n = it.tape.line, isOver = it.step == .over
        Button { Feel.tick(); it.play(from: line.id) } label: {
            VStack(alignment: side, spacing: Theme.Space.xxs) {
                Text(line.text).font(.system(size: size, weight: .medium)).foregroundStyle(Theme.Palette.text)
                    .multilineTextAlignment(!isMine ? .leading : isOpen ? .center : .trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(line.id == n || isOver ? 1 : line.id < n ? 0.72 : 0.6)
                LearnWave(line: line, tape: it.tape, isOver: isOver, color: isMine ? Theme.Palette.text : LearnLook.hers(desk.pack))
                    .frame(maxWidth: max(60, CGFloat(line.seconds * pace)))
                    .frame(height: high)
                    .learnSpot("wave-\(line.id)")
            }
            .frame(maxWidth: .infinity, alignment: Alignment(horizontal: side, vertical: .center))
            .contentShape(Rectangle())
            .animation(Theme.Motion.quick, value: n)
        }
        .buttonStyle(.press)
        .disabled(it.step == .saying)
        .accessibilityLabel(line.text)
        .accessibilityValue(isMine ? "You" : LearnLook.name(desk.pack))
        .accessibilityHint("Plays from here")
    }
}

/// A line's sound; what was heard of it is solid.
private struct LearnWave: View {
    let line: LearnReplay.Line
    let tape: LearnTape
    let isOver: Bool
    let color: Color

    /// Only the line that plays looks at the clock.
    private var part: Double {
        if isOver || line.id < tape.line { return 1 }
        guard line.id == tape.line, line.seconds > 0 else { return 0 }
        return min(1, tape.at / line.seconds)
    }

    var body: some View {
        let p = part, bars = line.bars, ink = color
        Canvas { c, size in
            let step: CGFloat = 6.6, all = VoiceWave.fewer(bars, max(1, Int(size.width / step)))
            var path = Path()
            for (i, b) in all.enumerated() {
                let x = (CGFloat(i) + 0.5) * step, h = max(1.2, CGFloat(b) * (size.height / 2 - 3))
                path.move(to: CGPoint(x: x, y: size.height / 2 - h)); path.addLine(to: CGPoint(x: x, y: size.height / 2 + h))
            }
            let style = StrokeStyle(lineWidth: 3.6, lineCap: .round)
            c.stroke(path, with: .color(ink.opacity(0.34)), style: style)
            guard p > 0 else { return }
            var heard = c
            heard.clip(to: Path(CGRect(x: 0, y: 0, width: size.width * CGFloat(p), height: size.height)))
            heard.stroke(path, with: .color(ink), style: style)
        }
        .accessibilityHidden(true)
    }
}
