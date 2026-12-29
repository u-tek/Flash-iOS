/*
 * LearnTalking.swift — a short talk in a scene on the Learn page: a model is the waiter, the learner answers, typed or
 * spoken. What was wrong with a sentence is underlined on it, "Why?" puts the two words side by side with a gap to try, and
 * the talk ends with the sentence that was put right, said once more.
 */

import HubKit
import Observation
import SwiftUI

@MainActor @Observable
final class LearnTalking: LearnExercise {
    enum Step {
        /// The other one is about to speak; it was stopped; it's the learner's turn; they've said goodbye.
        case waiting, stopped, answering, over
    }
    @ObservationIgnored private unowned let desk: LearnDesk
    private(set) var round: LearnRound
    private(set) var step = Step.waiting
    private(set) var talk: LearnTalked
    let scene: LanguageScene
    /// What was said last, word by word.
    private(set) var theirs: [LearnToken] = []
    private(set) var mine: [LearnToken] = []
    private(set) var picked: Int?
    /// Which of their own words was wrong.
    private(set) var off: Int?
    /// The exercise that comes out of the last mistake.
    private(set) var gap: LearnGap?
    /// It's one of an earlier day: only to read.
    let isOld: Bool
    @ObservationIgnored private var at = Date()
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var isMended = false
    /// What they said into the microphone, for the talk with their voice.
    @ObservationIgnored private var spoken: LearnSpoken?
    /// Of an earlier day, with the recordings that were kept.
    @ObservationIgnored private var old: LearnEvent?

    init?(_ desk: LearnDesk, _ round: LearnRound) {
        let kept = round.kept.isEmpty ? nil : round.kept.data(using: .utf8).flatMap { try? JSONDecoder().decode(LearnTalked.self, from: $0) }
        // what was said already is there without a model too
        guard let s = desk.study, kept != nil || LearnMind.hasModel else { return nil }
        self.desk = desk; self.round = round; isOld = false
        if kept != nil { at = round.at }
        let about = round.step.items.first { $0.kind == .scene }?.text ?? round.step.about
        let had = LearnStore.shared.days.events.filter { $0.what == .talk }.map(\.title)
        scene = kept.map { s.pack.scene($0.scene) } ?? LearnTalked.scene(about, s, had: had)
        talk = kept ?? LearnTalked(scene.id)
    }
    init?(_ desk: LearnDesk, _ e: LearnEvent) {
        guard let s = desk.study, !e.turns.isEmpty else { return nil }
        self.desk = desk; round = LearnRound(LanguageStep("talk")); isOld = true
        scene = s.pack.scenes.first { $0.title == e.title } ?? s.pack.scene(nil)
        talk = LearnTalked(scene.id, turns: e.turns, was: e.was, now: e.now)
        talk.id = e.id; at = e.at; old = e
    }

    var screen: LanguageScreen { LanguageScreen(step: round.step, text: talk.theirs, focus: picked.flatMap { theirs.indices.contains($0) ? theirs[$0].text : nil } ?? "", said: talk.mine) }
    var asks: Bool { step == .answering && !isOld }
    var hears: Bool { asks }
    var goesOn: Bool { !isOld && (step == .over || step == .stopped) }
    var isStuck: Bool { step == .stopped }
    /// There's a lamp over the table.
    var hasLamp: Bool { ["cafe", "restaurant"].contains(scene.id) }

    func begin() {
        if isOld {
            desk.say([LearnPart(talk.now.isEmpty ? scene.title + "." : "You said \(talk.was). Now: \(talk.now)")] + (old?.tape == nil ? [] : [LearnPart(" "), LearnPart("Hear it", .act("hear"))]))
            step = .over; return
        }
        set()
        if let last = talk.turns.last, !last.isLearner { step = talk.isDone ? .over : .answering; line("") } else { reply() }
    }

    private func set() {
        guard let s = desk.study else { return }
        theirs = LearnToken.all(s.seen(talk.theirs)); mine = LearnToken.all(s.seen(talk.mine)); picked = nil
    }
    private func write() {
        guard !isOld, let d = try? JSONEncoder().encode(talk) else { return }
        round.kept = String(decoding: d, as: UTF8.self); round.at = Date()
        desk.took(self)
    }

    // MARK: their turn

    private func reply() {
        guard let s = desk.study else { return }
        step = .waiting
        desk.thinks(true)
        let r = LanguageAsking.reply(s, scene: scene, turns: talk.turns, new: round.step.items.filter { $0.kind == .word }, about: round.step.about, isLast: talk.isLast)
        let sentence = talk.turns.last?.isLearner == true ? talk.turns.last?.text : nil
        work = Task {
            var a = await LearnMind.run(r, s)
            // far too hard for them: once more, easier
            if let first = a, let e = LanguageAsking.easier(r, first, s), let b = await LearnMind.run(e, s) { a = b }
            guard !Task.isCancelled else { return }
            guard let a, !a.text.isEmpty else {
                desk.thinks(false); step = .stopped
                desk.say([LearnPart("That didn’t work just now. "), LearnPart("Try again", .act("retry"))])
                return
            }
            talk.turns.append(LanguageTurn(isLearner: false, a.text))
            withAnimation(Theme.Motion.page) { set() }
            write()
            desk.speak(a.text)
            // one after the other: it's the same model
            var fixed: LanguageRepair?
            if let sentence { fixed = await LearnMind.run(LanguageAsking.repair(sentence, s), s)?.repair }
            guard !Task.isCancelled else { return }
            desk.thinks(false)
            correct(fixed, s)
            step = talk.isDone ? .over : .answering
        }
    }

    /// What she says to their last sentence, under the word that was off.
    private func correct(_ r: LanguageRepair?, _ s: LanguageStudy) {
        guard let r else { line(""); return }
        talk.mended(r.better)
        guard !r.isSame else { write(); line("Right. "); return }
        talk.take(r, s); desk.mended(r)
        gap = LearnGap.from(r, s)
        write()
        let gone = r.parts.first { $0.how == .gone }?.text ?? ""
        off = mine.firstIndex { !gone.isEmpty && $0.seen.piece.isWord && (gone.contains($0.text) || $0.text.contains(gone)) }
        if let g = gap { line("One word was off: \(g.wrong). ", why: true) } else { line("Better: \(r.better) ") }
        if off != nil { desk.goes(to: .under("off")) }
    }

    private func line(_ before: String, why: Bool = false) {
        var out = before.isEmpty ? [] : [LearnPart(before)]
        if why { out += [LearnPart("Why?", .act("why")), LearnPart(" ")] }
        if talk.isDone {
            // the talk ends with the sentence that was put right
            let isToMend = !talk.now.isEmpty && !isMended
            if isToMend { out += [LearnPart("You said \(talk.was). "), LearnPart(desk.cantTalk ? "Write it again" : "Say it again", .act("mend"))] }
            else if out.isEmpty { out = [LearnPart("That was all of it.")] }
            // all of it from the start, with their own voice
            if let s = desk.study, talk.tape.script(s).isWorthIt { out += [LearnPart(isToMend ? " or " : before.isEmpty ? " " : ""), LearnPart(isToMend ? "hear the talk" : "Hear the talk", .act("hear"))].filter { !$0.text.isEmpty } }
        } else {
            if talk.turns.count == 1 { out.append(LearnPart("\(scene.title). You’re \(scene.learner). ")) }
            out.append(LearnPart("How do I say it?", .act("how")))
        }
        desk.say(out)
    }

    // MARK: theirs

    func take(_ text: String, spoken: Bool) -> Bool {
        guard asks, let s = desk.study, s.isInLanguage(text) else { return false }
        let had = self.spoken
        self.spoken = nil
        talk.say(text, isSpoken: spoken, take: spoken ? had.flatMap { h in desk.pack.flatMap { LearnTakes.keep(h, talk.id, $0.id) } } : nil)
        gap = nil; off = nil
        withAnimation(Theme.Motion.page) { mine = LearnToken.all(s.seen(text)) }
        write()
        reply()
        return true
    }

    func tap(_ t: LearnToken) {
        guard let w = t.seen.word else { return }
        picked = t.id
        if !isOld, !talk.looked.contains(t.text) { talk.looked.append(t.text); write() }
        desk.points(at: w)
    }

    func tap(_ act: String) {
        switch act {
        case "how": how()
        case "why": if let g = gap { desk.wonder("Why \(g.right) and not \(g.wrong)?") }
        case "try": if let g = gap { desk.aside(LearnGapping(desk, g)) }
        case "mend": mend()
        case "hear":
            if let e = old { if let t = e.tape { desk.aside(LearnReplay(desk, e, t, hasLamp: hasLamp)) } } else if step == .over { desk.aside(LearnReplay(desk, self)) }
        case "keep":
            guard let p = picked, theirs.indices.contains(p), let w = theirs[p].seen.word else { return }
            desk.keeps(w, WordsMet(.talk, of: talk.id.uuidString, sentence: WordsMet.sentence(w.text, in: talk.theirs), isPrivate: false))
        case "retry": if step == .stopped { reply() }
        default: break
        }
    }

    /// The scene's own words, with what they mean.
    private func how() {
        guard let s = desk.study else { return }
        var out: [LearnPart] = []
        for p in scene.phrases.prefix(5) {
            let w = s.words.entries(p).first
            if !out.isEmpty { out.append(LearnPart("\n")) }
            out.append(LearnPart(p, w == nil ? nil : .word(p)))
            if let w { out.append(LearnPart(" " + [w.reading, w.meaning].filter { !$0.isEmpty }.joined(separator: ", "))) }
        }
        desk.say(out.isEmpty ? [LearnPart(desk.cantTalk ? "Write it in your own words, I’ll put it right." : "Say it in your own words, I’ll put it right.")] : out)
    }

    private func mend() {
        guard let s = desk.study, !talk.now.isEmpty else { return }
        isMended = true
        let again = LearnAgain(desk, LanguageAsking.compare(talk.was, talk.now, s))
        // said right into the microphone, it's the line of the talk they hear
        if let turn = talk.mendedTurn, let p = desk.pack {
            again.keeps = { [weak self] had in if let self, let t = LearnTakes.keep(had, self.talk.id, p.id) { self.said(t, at: turn) } }
        }
        desk.aside(again)
    }

    // MARK: their voice

    var onSound: ((String, [Float], Bool) -> Void)? {
        guard asks else { return nil }
        return { [weak self] words, sound, goesOn in
            guard let self else { return }
            var s = self.spoken ?? LearnSpoken()
            s.add(words, sound, goesOn: goesOn)
            self.spoken = s
        }
    }
    /// A line was said again.
    func said(_ take: DrillTalk.Take, at turn: Int) { talk.add(take, to: turn); write() }
    /// The recordings stay with the talk, in the column by day.
    func keep() { talk.isKept = true; write(); desk.note(self) }

    func goOn() {
        switch step {
        case .stopped: reply()
        case .over: if !talk.now.isEmpty, !isMended { mend() } else { desk.finished(self) }
        case .waiting, .answering: break
        }
    }

    // MARK: what's left of it

    func taken(_ s: inout LanguageStudy) {
        if !isOld { talk.read(&s) }
    }
    var event: LearnEvent? {
        guard talk.said > 0 else { return nil }
        return LearnEvent(id: talk.id, .talk, scene.title, turns: talk.turns, was: talk.was, now: talk.now, tape: isOld ? old?.tape : talk.isKept ? talk.tape : nil, at: at)
    }

    func hush() { LearnVoice.stop() }
    func rest() {
        hush()
        work?.cancel()
        guard step == .waiting else { return }
        desk.thinks(false)
        // the answer may stand there already, and only what's wrong with theirs was being looked at
        step = talk.turns.last?.isLearner == false ? (talk.isDone ? .over : .answering) : .stopped
    }
    func wake() {
        if step == .stopped { reply() } else if step == .over, !isOld, isMended || talk.isKept { line("") }   // what's left to do with it
    }

    func left() -> AnyView? {
        guard !isOld, !mine.isEmpty else { return nil }
        return AnyView(LearnMine(it: self, size: desk.pack?.hasSpaces == false ? 40 : 34).padding(.leading, Theme.Space.page).frame(maxWidth: .infinity, alignment: .leading))
    }
    func board(_ place: LearnPlace) -> AnyView { AnyView(LearnTalkBoard(it: self, place: place)) }
}

/// Their own sentence.
private struct LearnMine: View {
    let it: LearnTalking
    let size: CGFloat
    var side = HorizontalAlignment.leading
    var body: some View {
        LearnText(tokens: it.mine, size: size, picked: it.off, spot: "off", side: side) { t in if let w = t.seen.word { LearnDesk.shared.speak(w.text) } }
            .transition(.opacity)
    }
}

private struct LearnTalkBoard: View {
    let it: LearnTalking
    let place: LearnPlace
    private var desk: LearnDesk { .shared }

    var body: some View {
        if it.isOld { all } else {
            let size: CGFloat = desk.pack?.hasSpaces == false ? 36 : 31, long = it.theirs.reduce(0) { $0 + $1.text.count } > (desk.pack?.hasSpaces == false ? 26 : 70)
            VStack(spacing: Theme.Space.l) {
                ScrollView {
                    LearnText(tokens: it.theirs, size: long ? size * 0.78 : size, picked: it.picked, reading: { !$0.seen.reading.isEmpty && !LearnLook.isTilde(desk.pack) }) { it.tap($0) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id(it.talk.turns.count)
                        .transition(.opacity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .padding(.top, it.hasLamp ? 96 : Theme.Space.xl)
                if !place.isWide, !it.mine.isEmpty {
                    LearnMine(it: it, size: 27, side: .trailing).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.horizontal, Theme.Space.page)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(alignment: .top) { if it.hasLamp { LearnLamp() } }
        }
    }

    /// Everything that was said, on an earlier day.
    private var all: some View {
        ScrollView {
            VStack(spacing: Theme.Space.l) {
                ForEach(Array(it.talk.turns.enumerated()), id: \.offset) { _, t in
                    Text(t.text).font(LearnLook.letters(t.isLearner ? 23 : 26, desk.pack))
                        .foregroundStyle(t.isLearner ? Theme.Palette.textSecondary : Theme.Palette.text)
                        .multilineTextAlignment(t.isLearner ? .trailing : .leading)
                        .frame(maxWidth: .infinity, alignment: t.isLearner ? .trailing : .leading)
                        .onTapGesture { desk.speak(t.text) }
                }
            }
            .padding(.horizontal, Theme.Space.page).padding(.top, 56).padding(.bottom, Theme.Space.l)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// The lamp over a table: a cord, a shade, and warm light under it.
struct LearnLamp: View {
    var body: some View {
        Canvas { c, size in
            let x = size.width / 2, warm = Color(hex: 0xFFD9A0)
            var light = Path()
            light.move(to: CGPoint(x: x - 44, y: 66)); light.addLine(to: CGPoint(x: x + 44, y: 66))
            light.addLine(to: CGPoint(x: x + 210, y: size.height)); light.addLine(to: CGPoint(x: x - 210, y: size.height)); light.closeSubpath()
            c.fill(light, with: .linearGradient(Gradient(colors: [warm.opacity(0.2), warm.opacity(0)]), startPoint: CGPoint(x: x, y: 66), endPoint: CGPoint(x: x, y: size.height)))
            c.fill(Path(CGRect(x: x - 0.75, y: 0, width: 1.5, height: 34)), with: .color(Theme.Palette.textTertiary))
            var shade = Path()
            shade.move(to: CGPoint(x: x - 12, y: 34)); shade.addLine(to: CGPoint(x: x + 12, y: 34))
            shade.addLine(to: CGPoint(x: x + 48, y: 62)); shade.addLine(to: CGPoint(x: x - 48, y: 62)); shade.closeSubpath()
            c.fill(shade, with: .color(LearnLook.button))
            c.fill(Path(roundedRect: CGRect(x: x - 44, y: 62, width: 88, height: 4), cornerRadius: 2), with: .color(warm))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - the gap

/// The word that was mixed up is missing from another sentence, and there are two to choose from.
@MainActor @Observable
final class LearnGapping: LearnExercise {
    @ObservationIgnored private unowned let desk: LearnDesk
    private(set) var round = LearnRound(LanguageStep("recall"))
    let gap: LearnGap
    private(set) var picked: String?
    var isDone: Bool { picked == gap.right }
    @ObservationIgnored private var since = Date()

    init(_ desk: LearnDesk, _ gap: LearnGap) { self.desk = desk; self.gap = gap }

    var screen: LanguageScreen { LanguageScreen(text: isDone ? gap.sentence : gap.before + "__" + gap.after, said: picked ?? "") }
    var goesOn: Bool { isDone }
    func begin() { desk.say([LearnPart((gap.meaning.isEmpty ? "" : gap.meaning + " ") + "Which one goes in?")]) }

    func pick(_ c: String) {
        guard !isDone else { return }
        let item = desk.study?.words.entries(gap.right).first?.item ?? .word(gap.right)
        // the first answer counts
        round.take(LanguageResult("recall", item, .meaning, c == gap.right ? .right : .wrong, said: c, want: gap.right, seconds: Date().timeIntervalSince(since)))
        withAnimation(Theme.Motion.quick) { picked = c }
        if c == gap.right {
            Feel.done()
            desk.say([LearnPart("Right. "), LearnPart("Back", .act("done"))]); desk.speak(gap.sentence)
            desk.goes(to: .ring("gap"))
        } else {
            Feel.stop()
            desk.say([LearnPart("Not here. Which one goes in?")])
            desk.goes(to: .strike("choice-\(c)"))
        }
    }
    func goOn() { if isDone { desk.ended(self) } }
    func tap(_ act: String) { if act == "done" { goOn() } }
    func board(_ place: LearnPlace) -> AnyView { AnyView(LearnGapBoard(it: self)) }
}

private struct LearnGapBoard: View {
    let it: LearnGapping
    private var desk: LearnDesk { .shared }

    var body: some View {
        let isOne = desk.pack?.hasSpaces == false, size: CGFloat = isOne ? 44 : 30, g = it.gap
        VStack(spacing: Theme.Space.xxl) {
            Spacer(minLength: 0)
            Wrap(gap: isOne ? 0 : size * 0.27) {
                ForEach(Array(pieces(g.before, isOne).enumerated()), id: \.offset) { _, t in Text(t) }
                Text(it.isDone ? g.right : " ")
                    .frame(minWidth: isOne ? size : size * 1.9)
                    .overlay(alignment: .bottom) { if !it.isDone { Capsule().fill(LearnLook.hers(desk.pack)).frame(height: 4) } }
                    .learnSpot("gap")
                ForEach(Array(pieces(g.after, isOne).enumerated()), id: \.offset) { _, t in Text(t) }
            }
            .font(LearnLook.letters(size, desk.pack)).foregroundStyle(Theme.Palette.text)
            .padding(.horizontal, Theme.Space.page)
            Spacer(minLength: 0)
            HStack(spacing: Theme.Space.xl) {
                ForEach(g.choices, id: \.self) { choice($0, size: isOne ? 72 : 38) }
            }
            .padding(.horizontal, Theme.Space.l)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { it.goOn() }
    }
    private func choice(_ c: String, size: CGFloat) -> some View {
        let isOut = c != it.gap.right && (it.isDone || it.picked == c)
        return Button { it.pick(c) } label: {
            Text(c).font(LearnLook.letters(size, desk.pack)).foregroundStyle(Theme.Palette.text).lineLimit(1).minimumScaleFactor(0.5)
                .learnSpot("choice-\(c)")
                .frame(maxWidth: .infinity, minHeight: 124)
                .opacity(isOut ? 0.35 : 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .disabled(it.isDone)
    }
    private func pieces(_ t: String, _ isOne: Bool) -> [String] { isOne ? t.map { String($0) } : t.split(separator: " ").map { String($0) } }
}

// MARK: - once more, and right

/// Their own sentence with what was wrong in it, to say again.
@MainActor @Observable
final class LearnAgain: LearnExercise {
    @ObservationIgnored private unowned let desk: LearnDesk
    private(set) var round = LearnRound(LanguageStep("say"))
    let repair: LanguageRepair
    private(set) var isDone = false
    /// Who wants to have it in their voice.
    @ObservationIgnored var keeps: ((LearnSpoken) -> Void)?
    @ObservationIgnored private var spoken: LearnSpoken?
    @ObservationIgnored private var tries = 0
    @ObservationIgnored private var since = Date()

    init(_ desk: LearnDesk, _ r: LanguageRepair) { self.desk = desk; repair = r }

    var screen: LanguageScreen { LanguageScreen(text: repair.better, said: repair.said) }
    var asks: Bool { !isDone }
    var hears: Bool { !isDone }
    var onSound: ((String, [Float], Bool) -> Void)? {
        guard keeps != nil, !isDone else { return nil }
        return { [weak self] words, sound, goesOn in
            guard let self else { return }
            var s = self.spoken ?? LearnSpoken()
            s.add(words, sound, goesOn: goesOn)
            self.spoken = s
        }
    }
    func begin() {
        desk.say([LearnPart(desk.cantTalk ? "Write it again. " : "Say it again. "), LearnPart("Let me hear it", .act("again"))])
        desk.goes(to: .strike(LearnFix.spot))
    }

    func take(_ text: String, spoken: Bool) -> Bool {
        guard !isDone, let s = desk.study, s.isInLanguage(text) else { return false }
        let c = WordsCheck.check(text, [repair.better], s, isSpoken: spoken)
        tries += 1
        let had = self.spoken
        self.spoken = nil
        if c.how == .right, spoken, let had { keeps?(had) }
        if c.how == .right { end(tries == 1 ? .right : .almost, s); return true }
        Feel.stop()
        let place = c.places.first
        let what = c.how == .wrongOrder ? "The other way round: \(repair.better)" : place.map { $0.want.isEmpty ? "Without \($0.said)." : $0.said.isEmpty ? "\($0.want) is missing." : "\($0.want), not \($0.said)." } ?? repair.better
        desk.say([LearnPart(what + " "), LearnPart("Let me hear it", .act("again"))])
        return true
    }

    private func end(_ how: LanguageResult.How, _ s: LanguageStudy) {
        let new = repair.parts.first { $0.how == .new }?.text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)) ?? ""
        if let w = s.words.entries(new).first { round.take(LanguageResult("say", w.item, .sound, how, want: repair.better, seconds: Date().timeIntervalSince(since))) }
        withAnimation(Theme.Motion.quick) { isDone = true }
        Feel.done()
        desk.say([LearnPart("Right. "), LearnPart("Back", .act("done"))])
        desk.speak(repair.better)
        desk.goes(to: .ring("better"))
    }

    func goOn() { desk.ended(self) }
    func tap(_ act: String) {
        if act == "again" { desk.speak(repair.better) } else if act == "done" { goOn() }
    }
    func board(_ place: LearnPlace) -> AnyView { AnyView(LearnFix(repair: repair)) }
}
