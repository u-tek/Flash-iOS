/*
 * LearnTones.swift — saying a word's tones on the Learn page: the word stands at the top, syllable by syllable, and under it
 * five lines like a stave. The teacher's curve is how the tones go, the thin one is the learner's voice, while they speak and
 * after. What to change is said in words; where the recording doesn't allow more, she isn't sure.
 */

import HubKit
import Observation
import SwiftUI

@MainActor @Observable
final class LearnTones: LearnExercise {
    enum Step { case asking, listening, thinking, heard }
    @ObservationIgnored private unowned let desk: LearnDesk
    private(set) var round: LearnRound
    let tasks: [LanguageTask]
    private(set) var at = 0
    private(set) var step = Step.asking
    let mic = LearnMic()
    private(set) var word: ToneWord?
    /// Each syllable as it's said in this word.
    private(set) var sounds: [String] = []
    /// How the tones go, syllable by syllable, before anybody has spoken.
    private(set) var shapes: [[ToneDot]] = []
    private(set) var heard: ToneHeard?
    @ObservationIgnored private var tries: [LanguageResult] = []
    @ObservationIgnored private var since = Date()
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let ear: ToneListener

    init?(_ desk: LearnDesk, _ round: LearnRound) {
        guard let s = desk.study, let ear = ToneListener(s.pack) else { return nil }
        let all = s.tasks(round.step).filter { Self.word($0, s) != nil }
        guard !all.isEmpty else { return nil }
        self.desk = desk; self.round = round; self.ear = ear; tasks = all
    }

    private static func word(_ t: LanguageTask, _ s: LanguageStudy) -> ToneWord? {
        t.item.kind == .tone ? ToneWord(t.item.text, of: "", s.pack) : s.word(t.item).flatMap { ToneWord($0.reading, of: $0.text, s.pack) }
    }

    var task: LanguageTask? { tasks.indices.contains(at) ? tasks[at] : nil }
    var entry: LanguageWord? { task.flatMap { desk.study?.word($0.item) } }
    var isListening: Bool { mic.isOn }
    var screen: LanguageScreen {
        let what = heard.map { h in h.syllables.filter { $0.verdict == .wrong }.map { "\($0.want.letters): \($0.advice.map(\.words).joined(separator: " "))" } } ?? []
        return LanguageScreen(step: round.step, task: task, focus: task?.item.text ?? "", how: tries.last?.how, detail: what)
    }

    func begin() {
        guard let i = round.next(tasks) else { desk.finished(self); return }
        at = i; step = .asking; heard = nil; tries = []; since = Date()
        guard let s = desk.study, let t = task, let w = Self.word(t, s) else { return }
        word = w; shapes = ear.shape(w)
        MandarinEar.warmUp()
        var first = ""
        sounds = w.sounds(s.pack)
        if let k = w.syllables.indices.first(where: { w.syllables[$0].isChanged }), !w.syllables[k].character.isEmpty { first = "\(name(k)) is said \(sounds[k]) here. " }
        desk.say([LearnPart(first + "Say it with me. "), LearnPart("Again", .act("again"))])
        desk.speak(t.say)
        her(shapes)
    }

    /// The character, or the syllable where there is none.
    private func name(_ k: Int) -> String {
        guard let w = word, w.syllables.indices.contains(k) else { return "" }
        let c = w.syllables[k].character
        return c.isEmpty ? sounds[k] : c
    }

    /// She is the curve of one syllable: the first that went wrong, else the last.
    private(set) var hers = 0
    private func her(_ all: [[ToneDot]]) {
        hers = heard?.syllables.firstIndex { $0.verdict == .wrong } ?? max(0, all.count - 1)
        guard all.indices.contains(hers), all[hers].count > 1 else { return }
        desk.goes(to: .along("curves", all[hers].map { StrokePoint($0.x, 1 - $0.y) }, LearnCurves.hers))
    }

    // MARK: listening

    func listen() -> Bool {
        if mic.isOn { mic.stop(); return true }
        guard step != .thinking, word != nil else { return true }
        step = .listening; heard = nil
        her(shapes)
        mic.start(ear, voice: LearnStore.shared.choices.tone ?? ToneVoice()) { [weak self] said in
            guard let self else { return }
            guard let said else { self.step = .asking; return }
            self.judge(said)
        }
        if !mic.isOn { step = .asking }
        return true
    }

    private func judge(_ said: LearnMic.Said) {
        guard let w = word, let t = task else { return }
        step = .thinking
        let ear = ear, voice = LearnStore.shared.choices.tone ?? ToneVoice(), before = at
        work = Task {
            // the recogniser says where one syllable ends and the next begins, if it heard as many as there are
            let cut = w.syllables.count > 1 ? await MandarinEar.shared.words(said.sound) : []
            let times = cut.count == w.syllables.count ? cut.map { ToneSpan($0.startTime, $0.endTime) } : []
            let h = await Task.detached(priority: .userInitiated) { ear.hear(said.track, w, voice: voice, times: times) }.value
            guard !Task.isCancelled, at == before else { return }
            took(h, t)
        }
    }

    private func took(_ h: ToneHeard, _ t: LanguageTask) {
        step = .heard; heard = h
        LearnStore.shared.heard(h.voice)
        if let r = h.result("saytones", t.item, seconds: Date().timeIntervalSince(since)) { tries.append(r) }
        let again = LearnPart("Once more", .act("listen"))
        switch h.trouble {
        case .nothing: Feel.stop(); desk.say([LearnPart("I didn’t hear anything. "), again]); her(shapes); return
        case .noisy: Feel.stop(); desk.say([LearnPart("It’s too loud here to tell. "), again]); her(shapes); return
        case .short: Feel.stop(); desk.say([LearnPart("That was too short. "), again]); her(shapes); return
        case nil: break
        }
        if let k = h.syllables.firstIndex(where: { $0.verdict == .wrong }) {
            Feel.stop()
            desk.say([LearnPart("\(name(k)): " + h.syllables[k].advice.prefix(2).map(\.words).joined(separator: " ") + " "), again])
            her(shapes)
        } else if h.syllables.contains(where: { $0.verdict == .unsure }) {
            Feel.tick()
            let which = h.syllables.indices.filter { h.syllables[$0].verdict == .unsure }.map(name)
            var line = [LearnPart(which.count == h.syllables.count ? "I’m not sure. " : "I’m not sure about \(which.joined(separator: " and ")). "), again]
            // a longer word is told apart better with the recogniser, which is a download of its own
            if h.syllables.count > 1, desk.pack?.short == "zh", !MandarinEar.pack.isOnPhone { line += [LearnPart(" "), LearnPart("Download a better ear, \(MandarinEar.size)", .act("ear"))] }
            desk.say(line); her(shapes)
        } else {
            Feel.done()
            desk.say([LearnPart("Right. " + (entry.map { $0.line + "." } ?? ""))]); desk.goes(to: .ring("word"))
        }
    }

    // MARK: on

    func goOn() {
        guard !mic.isOn else { mic.stop(); return }
        guard step != .thinking, let t = task else { return }
        // the first try counts in full, a later one that went well a little less
        var r = tries.last(where: \.isRight) ?? tries.last ?? LanguageResult("saytones", t.item, .tone, .skipped, seconds: Date().timeIntervalSince(since))
        if r.isRight, tries.first?.isRight != true { r.how = .almost }
        round.take(r)
        desk.took(self)
        begin()
    }

    func tap(_ act: String) {
        switch act {
        case "again": if !mic.isOn { desk.speak(task?.say ?? entry?.text) }
        case "listen": _ = listen()
        case "ear": MandarinEar.pack.get(); desk.say([LearnPart("It’s on its way. "), LearnPart("Once more", .act("listen"))]); her(shapes)
        default: break
        }
    }

    func hush() { mic.cancel(); if step == .listening { step = .asking } }
    func rest() { hush(); work?.cancel(); if step == .thinking { step = .asking } }

    func board(_ place: LearnPlace) -> AnyView { AnyView(LearnToneBoard(it: self, place: place)) }
}

private struct LearnToneBoard: View {
    let it: LearnTones
    let place: LearnPlace
    private var desk: LearnDesk { .shared }
    private func isUnsure(_ k: Int) -> Bool {
        guard let h = it.heard, h.syllables.indices.contains(k) else { return false }
        return h.syllables[k].verdict == .unsure
    }

    var body: some View {
        if let w = it.word {
            VStack(spacing: Theme.Space.xl) {
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(Array(w.syllables.enumerated()), id: \.offset) { k, s in
                        VStack(spacing: Theme.Space.xs) {
                            Text(it.sounds.indices.contains(k) ? it.sounds[k] : s.letters).font(LearnLook.words(25)).foregroundStyle(LearnLook.reading)
                            if !s.character.isEmpty { Text(s.character).font(LearnLook.letters(w.syllables.count > 3 ? 58 : 88, desk.pack)).foregroundStyle(Theme.Palette.text) }
                        }
                        .opacity(isUnsure(k) ? 0.5 : 1)
                        .frame(maxWidth: .infinity)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
                .learnSpot("word")
                .contentShape(Rectangle())
                .onTapGesture { it.tap("again") }
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
                LearnCurves(it: it).frame(maxHeight: place.isWide ? 260 : 170)
            }
            .padding(.horizontal, Theme.Space.page)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(it.at)
            .transition(.opacity)
        }
    }
}

/// Her curves and theirs on one scale: along the word, and from low to high.
private struct LearnCurves: View {
    let it: LearnTones
    /// Half as wide as she is on it, measured by how high it is.
    static let hers = 0.034
    private var desk: LearnDesk { .shared }

    var body: some View {
        let red = LearnLook.hers(desk.pack), text = Theme.Palette.text, rule = Theme.Palette.textTertiary
        // read here: what's drawn follows it
        var isHer = false
        if case .along = desk.aim { isHer = true }
        let shapes = it.shapes.enumerated().filter { !isHer || $0.offset != it.hers }.map(\.element)
        let mine = it.heard.map { $0.syllables.map(\.curve) } ?? (it.mic.live.isEmpty ? [] : [it.mic.live])
        return Canvas { c, size in
            for i in 0..<5 {
                let y = size.height * CGFloat(i) / 4
                c.fill(Path(CGRect(x: 0, y: min(size.height - 1, y), width: size.width, height: 1)), with: .color(rule.opacity(0.5)))
            }
            let wide = CGFloat(Self.hers) * 2 * min(size.width, size.height)
            for s in shapes { c.stroke(Self.line(s, size), with: .color(red), style: StrokeStyle(lineWidth: wide, lineCap: .round, lineJoin: .round)) }
            for s in mine { c.stroke(Self.line(s, size), with: .color(text), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round)) }
        }
        .learnSpot("curves")
        .accessibilityHidden(true)
    }

    private static func line(_ dots: [ToneDot], _ size: CGSize) -> Path {
        var p = Path()
        for (i, d) in dots.enumerated() {
            let at = CGPoint(x: size.width * CGFloat(d.x), y: size.height * CGFloat(1 - d.y))
            if i == 0 { p.move(to: at) } else { p.addLine(to: at) }
        }
        return p
    }
}
