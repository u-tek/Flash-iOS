/*
 * LearnExercise.swift — the board of the Learn page: what it can show, and what an exercise has to be to stand on it.
 *
 * A NEW EXERCISE is one class that is a LearnExercise, and one line in `LearnExercises.makes` under the id of its
 * LanguageActivity (its own activities go into `LearnExercises.own`). From then on the planner may offer it, the teacher can
 * begin it, its answers are kept one by one and it goes on where it stopped. It draws itself (`board`), hands every answer to
 * the desk (`desk.took`), says what she says next (`desk.say`), sends her somewhere (`desk.goes(to:)`, after
 * `.learnSpot("name")` on what she should go to) and is over with `desk.finished(self)`.
 */

import HubKit
import SwiftUI

/// What the board shows.
enum LearnBoard {
    /// Nothing: she sits there herself.
    case rest
    /// The first opening: which language, and what has to be downloaded for it.
    case languages
    case download
    /// A word somebody asked about or tapped.
    case card(LanguageWord)
    case pair(LearnPair)
    /// A sentence that was put right.
    case fix(LanguageRepair)
    case exercise(any LearnExercise)
}

/// Where the board is.
struct LearnPlace: Equatable {
    /// It's the right half of the open phone; else the upper part of the folded one.
    var isWide = false
}

/// The open phone's page above the ask box, counted from the upper left corner of the screen.
struct LearnSpan: Equatable {
    let size: CGSize
    /// Where it begins under the page's title, and where the halves end and begin beside the fold.
    let edge: CGFloat, left: CGFloat, right: CGFloat
    /// How high her words stand at the lower left.
    let talk: CGFloat
}

@MainActor
protocol LearnExercise: AnyObject {
    var round: LearnRound { get }
    /// What she's told is on the board.
    var screen: LanguageScreen { get }
    /// The word that stands on it large. On the open phone one of two characters stands on each side of the fold.
    var big: String? { get }
    /// How strong it's written, 0 to 1.
    var faint: Double { get }
    /// It waits for an answer that's typed or spoken.
    var asks: Bool { get }
    /// That answer is in the language, so the microphone listens for it.
    var hears: Bool { get }
    /// It has begun, or goes on with what's in `round`.
    func begin()
    /// The round arrow, or a tap on the board; `goesOn`: the arrow is there.
    func goOn()
    var goesOn: Bool { get }
    /// What was typed or said. False: it isn't an answer, so it's for her.
    func take(_ text: String, spoken: Bool) -> Bool
    /// Something in her line that this exercise put there.
    func tap(_ act: String)
    func board(_ place: LearnPlace) -> AnyView
    /// What stands in the upper left of the open phone, across the fold from the board.
    func left() -> AnyView?
    /// It has both halves of the open phone: what stands there, instead of a board. Nothing of it may lie on the fold or on her words.
    var spans: Bool { get }
    func both(_ span: LearnSpan) -> AnyView
    /// It listens with a microphone of its own. `listen`: the button in the ask box, to begin and to end; false: that's for dictation.
    var isListening: Bool { get }
    func listen() -> Bool
    /// It wants the learner's voice, not only the words: what was dictated, its sound, whether it goes on from words in the box.
    var onSound: ((String, [Float], Bool) -> Void)? { get }
    /// Something else is looked at for a moment: no sound in or out.
    func hush()
    /// The page is shut, or something else hangs here now: the model is let go of too. `wake`: it's back.
    func rest()
    func wake()
    /// What was asked of a model was stopped: "retry" goes on.
    var isStuck: Bool { get }
    /// What the learner takes in beside the answers, once it's over, and what's left of it in the column of days.
    func taken(_ s: inout LanguageStudy)
    var event: LearnEvent? { get }
}

extension LearnExercise {
    var big: String? { nil }
    var faint: Double { 1 }
    var asks: Bool { false }
    var hears: Bool { false }
    var goesOn: Bool { true }
    func take(_ text: String, spoken: Bool) -> Bool { false }
    func tap(_ act: String) {}
    func left() -> AnyView? { nil }
    var spans: Bool { false }
    func both(_ span: LearnSpan) -> AnyView { AnyView(EmptyView()) }
    var isListening: Bool { false }
    func listen() -> Bool { false }
    var onSound: ((String, [Float], Bool) -> Void)? { nil }
    func hush() {}
    func rest() { hush() }
    func wake() {}
    var isStuck: Bool { false }
    func taken(_ s: inout LanguageStudy) {}
    var event: LearnEvent? { nil }
}

@MainActor
enum LearnExercises {
    typealias Make = @MainActor (LearnDesk, LearnRound) -> (any LearnExercise)?
    /// One for each activity that has a board. Nil: it has nothing to ask just now.
    static var makes: [String: Make] = [
        "meet": { LearnCards($0, $1) }, "recognise": { LearnCards($0, $1) }, "recall": { LearnCards($0, $1) }, "hear": { LearnCards($0, $1) }, "say": { LearnCards($0, $1) },
        "saytones": { LearnTones($0, $1) },
        "trace": { LearnWriting($0, $1) }, "write": { LearnWriting($0, $1) }, "accent": { LearnAccents($0, $1) },
        "read": { LearnReading($0, $1) }, "talk": { LearnTalking($0, $1) },
        "ear": { LearnByEar($0, $1) },
        "apart": { LearnApart($0, $1) }, "missingpiece": { LearnApart($0, $1) }, "aboutwhat": { LearnApart($0, $1) }, "soundandmeaning": { LearnApart($0, $1) },
        "putin": { LearnByHand($0, $1) }, "onetoomany": { LearnByHand($0, $1) }, "build": { LearnByHand($0, $1) }, "mine": { LearnByHand($0, $1) },
        "rain": { LearnWordRain($0, $1) },
    ]
    /// Activities that aren't among the framework's own.
    static var own: [LanguageActivity] = [.sayTones, .trace, .accent]
    /// What the planner may choose from.
    static func activities(_ drills: Drills?) -> [LanguageActivity] { (LanguageActivity.all + own + (drills?.activities ?? [])).filter { makes[$0.id] != nil } }
    /// Where nobody has opened the language's data yet.
    static func name(_ id: String) -> String? {
        (LanguageActivity.all + own + [.rain, .mine]).first { $0.id == id }?.name
            ?? ["ear": "Hear the tones", "lesson": "Audio lesson", "apart": "Character parts", "missingpiece": "Missing part", "aboutwhat": "Meaning of a part", "soundandmeaning": "Sound and meaning",
                "putin": "Fill the gap", "onetoomany": "Extra word", "build": "Build a sentence"][id]
    }
    /// All of them, in the groups and the order they're listed in.
    static let groups = [["meet", "recognise", "recall", "rain"], ["hear", "ear", "say", "saytones", "talk", "lesson"],
                         ["read", "apart", "write", "missingpiece", "trace", "aboutwhat", "accent", "soundandmeaning"], ["putin", "build", "onetoomany", "mine"]]
    static func symbol(_ id: String) -> String {
        switch id {
        case "meet", "recognise", "recall", "rain": "rectangle.on.rectangle"
        case "hear", "ear": "ear"
        case "say", "saytones": "speaker.wave.2"
        case "talk": "bubble.left"
        case "lesson": "waveform"
        case "read": "book"
        case "write", "trace", "accent": "pencil"
        case "putin", "build", "onetoomany", "mine": "text.alignleft"
        default: "drop"
        }
    }
}

// MARK: - words, one after another

/// Meeting words, picking what they mean, remembering them, hearing and saying them: one word at a time.
@MainActor @Observable
final class LearnCards: LearnExercise {
    enum Step: Equatable {
        case asking, right, almost, wrong
        /// The answer is there, and the learner says how it went.
        case yours
    }
    @ObservationIgnored private unowned let desk: LearnDesk
    private(set) var round: LearnRound
    let tasks: [LanguageTask]
    private(set) var at = 0
    private(set) var step = Step.asking
    private(set) var picked: String?
    @ObservationIgnored private var since = Date()

    init?(_ desk: LearnDesk, _ round: LearnRound) {
        guard let s = desk.study else { return nil }
        let all = s.tasks(round.step)
        guard !all.isEmpty else { return nil }
        self.desk = desk; self.round = round; tasks = all
    }

    var task: LanguageTask? { tasks.indices.contains(at) ? tasks[at] : nil }
    var word: LanguageWord? { task.flatMap { desk.study?.word($0.item) } }
    private var isMeeting: Bool { round.step.activity == "meet" }
    /// The word itself is to be seen: always, except where it's what's asked for.
    var isShown: Bool { step != .asking || !["recall", "hear"].contains(round.step.activity) }

    var screen: LanguageScreen { LanguageScreen(step: round.step, task: task, text: "", focus: isShown ? task?.item.text ?? "" : "", said: picked ?? "", how: how) }
    private var how: LanguageResult.How? { step == .right ? .right : step == .almost ? .almost : step == .wrong ? .wrong : nil }
    var big: String? { isShown ? task?.item.text : nil }
    var asks: Bool { step == .asking && !isMeeting }
    var goesOn: Bool { step != .yours }
    var hears: Bool { asks && ["recall", "say"].contains(round.step.activity) }

    func begin() {
        guard let i = round.next(tasks) else { desk.finished(self); return }
        at = i; step = .asking; picked = nil; since = Date()
        present()
    }

    private func present() {
        guard let t = task else { return }
        switch round.step.activity {
        case "meet":
            desk.say([LearnPart("\(t.answer). "), LearnPart("I know it", .act("known"))]); desk.goes(to: .under("word")); desk.speak(t.say)
        case "recognise": desk.say([LearnPart("What is it? "), LearnPart("Tell me", .act("tell"))])
        case "recall": desk.say([LearnPart("How do you say it? "), LearnPart("Tell me", .act("tell"))])
        case "hear": desk.say([LearnPart("What did you hear? "), LearnPart("Again", .act("again"))]); desk.speak(t.say)
        default: desk.say([LearnPart("Say it. "), LearnPart("Let me hear it", .act("again"))])
        }
    }

    func goOn() {
        switch step {
        case .asking: isMeeting ? answer(.met) : tell()
        case .right, .almost, .wrong: begin()
        case .yours: break
        }
    }

    func tap(_ act: String) {
        switch act {
        case "known": answer(.known)
        case "tell": tell()
        case "again": desk.speak(task?.say ?? task?.item.text)
        case "right": if step == .yours { answer(.right) }
        case "wrong": if step == .yours { answer(.wrong) }
        default: break
        }
    }

    func pick(_ choice: String) {
        guard step == .asking, let t = task, let p = desk.pack else { return }
        picked = choice
        answer(LanguageTasks.judge(choice, t, p) ?? .wrong)
    }

    func take(_ text: String, spoken: Bool) -> Bool {
        guard asks, let t = task, let p = desk.pack else { return false }
        let how = LanguageTasks.judge(text, t, p)
        if how != .right, how != .almost, LearnLine.isForTeacher(text) { return false }
        picked = text
        if let how { answer(how) } else {
            // the word was right or it wasn't, but code can't tell: they do
            step = .yours
            desk.say([LearnPart(line + " "), LearnPart("Right", .act("right")), LearnPart(" or "), LearnPart("Not quite", .act("wrong"))])
        }
        return true
    }

    /// They'd like to be told: it counts as not known.
    private func tell() { if step == .asking { answer(.wrong) } }

    private var line: String { (word?.line ?? task.map { "\($0.item.text): \($0.answer)" } ?? "") + "." }

    private func answer(_ how: LanguageResult.How) {
        guard let t = task else { return }
        let was = step
        round.take(LanguageResult(round.step.activity, t.item, t.side, how, said: picked, want: t.answer, seconds: Date().timeIntervalSince(since)))
        desk.took(self)
        if how == .met || how == .known { begin(); return }
        let isChoice = !t.choices.isEmpty && picked != nil
        withAnimation(Theme.Motion.quick) { step = how == .right ? .right : how == .almost ? .almost : .wrong }
        if was == .yours { begin(); return }
        desk.speak(t.item.text)
        switch how {
        case .right: Feel.done(); desk.say([LearnPart("Right. " + line)]); desk.goes(to: .ring(isChoice ? "choice-\(t.answer)" : "word"))
        case .almost: Feel.done(); desk.say([LearnPart("Almost. " + line)]); desk.goes(to: .under("word"))
        default:
            Feel.stop(); desk.say([LearnPart(line)])
            guard isChoice, let picked else { desk.goes(to: .under("word")); return }
            desk.goes(to: .strike("choice-\(picked)"), then: .ring("choice-\(t.answer)"))
        }
    }

    func board(_ place: LearnPlace) -> AnyView { AnyView(LearnCardBoard(round: self, place: place)) }
}

private struct LearnCardBoard: View {
    let round: LearnCards
    let place: LearnPlace
    private var desk: LearnDesk { .shared }

    var body: some View {
        if let t = round.task {
            VStack(spacing: Theme.Space.l) {
                Spacer(minLength: 0)
                if round.isShown {
                    LearnGlyphs(text: t.item.text, place: place).learnSpot("word")
                        .onTapGesture { desk.speak(t.item.text) }
                    if round.step != .asking || round.round.step.activity == "meet" {
                        LearnMeaning(reading: round.word?.reading ?? "", meaning: (round.word?.meanings ?? [t.answer]).prefix(3).joined(separator: ", "))
                    }
                } else if round.round.step.activity == "hear" {
                    Button { round.tap("again") } label: {
                        Image(systemName: "speaker.wave.2").font(.system(size: 54, weight: .light)).foregroundStyle(Theme.Palette.text)
                            .frame(width: 140, height: 140).background(LearnLook.button, in: Circle()).contentShape(Circle())
                    }
                    .buttonStyle(.press).accessibilityLabel("Again")
                } else {
                    Text(t.ask).font(LearnLook.words(place.isWide ? 40 : 32)).foregroundStyle(Theme.Palette.text)
                        .multilineTextAlignment(.center).minimumScaleFactor(0.6).padding(.horizontal, Theme.Space.xl)
                }
                Spacer(minLength: 0)
                if !t.choices.isEmpty { LearnChoices(all: t.choices, right: round.step == .asking ? nil : t.answer, picked: round.picked) { round.pick($0) } }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id("\(round.at)")
            .transition(.opacity)
        }
    }
}

// MARK: - the start: do you know it

/// The first visit: words to say yes or no to, from common to rare. What it's for isn't said, and made-up ones aren't given away.
@MainActor @Observable
final class LearnFirst: LearnExercise {
    @ObservationIgnored private unowned let desk: LearnDesk
    private(set) var start: LanguageStart
    private(set) var round: LearnRound
    static let id = "start"

    init(_ desk: LearnDesk, _ round: LearnRound, _ s: LanguageStudy) {
        self.desk = desk
        // the same words again when it was left half way: "number:1011"
        let kept = round.kept.split(separator: ":", omittingEmptySubsequences: false), seed = kept.first.flatMap { UInt64($0) } ?? UInt64.random(in: 1 ... .max)
        var again = LanguageStart(s.words, madeUp: s.pack.madeUp, seed: seed)
        var all = ""
        for a in kept.count > 1 ? kept[1] : "" where again.ask != nil { again.answer(a == "1"); all.append(a) }
        start = again
        self.round = round
        self.round.kept = "\(seed):\(all)"
    }

    var screen: LanguageScreen { LanguageScreen() }
    var big: String? { start.ask?.word.text }

    func begin() {
        guard start.ask != nil else { desk.began(start); return }
        desk.say([LearnPart("Do you know it?")])
    }
    func goOn() {}
    var goesOn: Bool { false }

    func answer(_ knows: Bool) {
        guard start.ask != nil else { return }
        Feel.tick()
        withAnimation(Theme.Motion.quick) { start.answer(knows) }
        round.kept += knows ? "1" : "0"; round.at = Date()
        desk.took(self)
        // she asks it once; the words change by themselves
        if start.ask == nil { desk.began(start) }
    }

    func board(_ place: LearnPlace) -> AnyView {
        AnyView(LearnKnow(text: start.ask?.word.text ?? "", place: place, yes: "I know it", no: "No", answer: { [weak self] in self?.answer($0) }))
    }
}

// MARK: - a word that's fading

/// A faint word was tapped on the page of words: do they still know it?
@MainActor @Observable
final class LearnFading: LearnExercise {
    @ObservationIgnored private unowned let desk: LearnDesk
    let word: LanguageWord
    let how: Double
    private(set) var round: LearnRound
    private(set) var isShown = false
    /// They said so before it was shown.
    private var saidYes = false

    init(_ desk: LearnDesk, _ word: LanguageWord, how: Double) {
        self.desk = desk; self.word = word; self.how = how
        round = LearnRound(LanguageStep("recall", [word.item]))
    }

    var screen: LanguageScreen { LanguageScreen(focus: word.text) }
    var big: String? { word.text }
    var faint: Double { isShown ? 1 : max(0.3, how) }

    var goesOn: Bool { false }
    func begin() { desk.say([LearnPart("Do you still know it?")]) }
    func goOn() { if isShown { end(saidYes) } else { answer(false) } }

    func answer(_ yes: Bool) {
        if isShown { end(yes); return }
        saidYes = yes
        withAnimation(Theme.Motion.pane) { isShown = true }
        desk.speak(word.text)
        desk.say([LearnPart(word.line + ".")])
        desk.goes(to: .under("word"))
    }
    private func end(_ right: Bool) {
        round.take(LanguageResult("recall", word.item, .meaning, right ? .right : .wrong, want: word.meaning))
        desk.remembered(self)
    }

    func board(_ place: LearnPlace) -> AnyView { AnyView(LearnFadingBoard(it: self, place: place)) }
}

private struct LearnFadingBoard: View {
    let it: LearnFading
    let place: LearnPlace
    var body: some View {
        LearnKnow(text: it.word.text, place: place, faint: it.faint, reading: it.isShown ? it.word.reading : "", meaning: it.isShown ? it.word.meaning : "",
                  yes: it.isShown ? "Right" : "I know it", no: it.isShown ? "Not quite" : "Didn’t know", answer: { it.answer($0) })
    }
}

// MARK: - pieces of a board

/// A word as large as there's room for.
struct LearnGlyphs: View {
    let text: String
    var place = LearnPlace()
    var most: CGFloat = 190
    /// The most for one of two characters beside the fold.
    static let half: CGFloat = 290
    private var desk: LearnDesk { .shared }

    /// On the open phone the first of two characters stands on the left half (LearnPage draws it there).
    static func isApart(_ text: String, _ p: LanguagePack?, _ place: LearnPlace) -> Bool { place.isWide && p?.has.contains(.characters) == true && text.count == 2 }

    var body: some View {
        let isApart = Self.isApart(text, desk.pack, place), shown = isApart ? String(text.suffix(1)) : text
        GeometryReader { g in
            let n = CGFloat(max(1, shown.count)), wide = desk.pack?.hasSpaces == false ? n : n * 0.56
            let size = min(isApart ? Self.half : most, (g.size.width - 8) / wide, g.size.height * 0.86)
            Text(shown).font(LearnLook.letters(max(20, size), desk.pack)).foregroundStyle(Theme.Palette.text)
                .lineLimit(1).fixedSize()
                .frame(width: g.size.width, height: g.size.height)
        }
        .frame(maxHeight: (isApart ? Self.half : most) * 1.16)
        .contentShape(Rectangle())
        .accessibilityElement()
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isButton)
    }
}

/// How it's read, and what it means.
struct LearnMeaning: View {
    let reading: String
    let meaning: String
    var body: some View {
        VStack(spacing: Theme.Space.xs) {
            if !reading.isEmpty { Text(reading).font(LearnLook.words(25)).foregroundStyle(LearnLook.reading) }
            Text(meaning).font(LearnLook.words(17)).foregroundStyle(Theme.Palette.textSecondary).multilineTextAlignment(.center).lineLimit(3)
        }
        .padding(.horizontal, Theme.Space.xl)
        .transition(.opacity)
        .accessibilityElement(children: .combine)
    }
}

/// Meanings to choose from. What was wrong stays, with her line through it.
struct LearnChoices: View {
    let all: [String]
    /// Once it's answered.
    var right: String?
    var picked: String?
    let pick: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: Theme.Space.m), GridItem(.flexible(), spacing: Theme.Space.m)], spacing: Theme.Space.m) {
            ForEach(all, id: \.self) { c in
                Button { pick(c) } label: {
                    Text(c).font(LearnLook.words(18)).foregroundStyle(Theme.Palette.text).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.75)
                        .learnSpot("choice-\(c)")
                        .padding(.horizontal, Theme.Space.m)
                        .frame(maxWidth: .infinity, minHeight: 58)
                        .background(LearnLook.button, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                        .opacity(right == nil || c == right || c == picked ? 1 : 0.35)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .disabled(right != nil)
                .accessibilityValue(right == nil ? "" : c == right ? "Right" : c == picked ? "Wrong" : "")
            }
        }
        .padding(.horizontal, Theme.Space.l)
    }
}

/// One word and two answers under it.
struct LearnKnow: View {
    let text: String
    let place: LearnPlace
    var faint = 1.0
    var reading = ""
    var meaning = ""
    let yes: String
    let no: String
    let answer: (Bool) -> Void

    var body: some View {
        VStack(spacing: Theme.Space.l) {
            Spacer(minLength: 0)
            LearnGlyphs(text: text, place: place).learnSpot("word").opacity(faint)
            if !meaning.isEmpty { LearnMeaning(reading: reading, meaning: meaning) }
            Spacer(minLength: 0)
            HStack(spacing: Theme.Space.m) {
                Button(no) { answer(false) }.buttonStyle(.wideQuiet)
                Button(yes) { answer(true) }.buttonStyle(.wideMain)
            }
            .padding(.horizontal, Theme.Space.l)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(text)
        .transition(.opacity)
        .animation(Theme.Motion.quick, value: text)
    }
}

/// A word with what the dictionary has about it.
struct LearnCard: View {
    let word: LanguageWord
    let place: LearnPlace
    /// Somebody's sentence with it, one they can read if there is one.
    @State private var example: ReadingSentence?
    private var desk: LearnDesk { .shared }
    var body: some View {
        VStack(spacing: Theme.Space.l) {
            Spacer(minLength: 0)
            LearnGlyphs(text: word.text, place: place).learnSpot("word").onTapGesture { desk.speak(word.text) }
            LearnMeaning(reading: word.reading, meaning: word.meanings.prefix(4).joined(separator: ", "))
            if let e = example {
                VStack(spacing: Theme.Space.xs) {
                    Text(e.text).font(LearnLook.letters(24, desk.pack)).foregroundStyle(Theme.Palette.text)
                    Text(e.meaning).font(LearnLook.words(15)).foregroundStyle(Theme.Palette.textSecondary)
                    // whoever wrote them has to be named
                    Text("Tatoeba: " + Array(Set([e.by, e.meaningBy])).filter { !$0.isEmpty }.sorted().joined(separator: ", ")).font(LearnLook.words(12)).foregroundStyle(Theme.Palette.textTertiary)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, Theme.Space.xl)
                .onTapGesture { desk.speak(e.text) }
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
                .transition(.opacity)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: word.item) {
            example = nil
            guard let all = desk.shelf.sentences, let s = desk.study else { return }
            let w = word, one = await Task.detached(priority: .userInitiated) { all.find(w.text, reading: w.reading, s, most: 1).first }.value
            if !Task.isCancelled { withAnimation(Theme.Motion.page) { example = one } }
        }
    }
}

/// Two words side by side, each with a sentence of its own.
struct LearnTwo: View {
    let pair: LearnPair
    private var desk: LearnDesk { .shared }
    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.l) {
            side(pair.left, "left"); side(pair.right, "right")
        }
        .padding(.horizontal, Theme.Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func side(_ s: LearnPair.Side, _ id: String) -> some View {
        Button { desk.speak(s.example?.text ?? s.word.text) } label: {
            VStack(spacing: Theme.Space.s) {
                if !s.word.reading.isEmpty { Text(s.word.reading).font(LearnLook.words(25)).foregroundStyle(LearnLook.reading) }
                LearnGlyphs(text: s.word.text, most: 156).learnSpot(id)
                Text(s.word.meanings.prefix(2).joined(separator: ", ")).font(LearnLook.words(17)).foregroundStyle(Theme.Palette.textSecondary).lineLimit(3)
                if let e = s.example {
                    Text(e.text).font(LearnLook.letters(24, desk.pack)).foregroundStyle(Theme.Palette.text).padding(.top, Theme.Space.l)
                    Text(e.meaning).font(LearnLook.words(15)).foregroundStyle(Theme.Palette.textSecondary)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
    }
}

/// A sentence as it was said, with her line through what's wrong and the right words over it.
struct LearnFix: View {
    let repair: LanguageRepair
    private var desk: LearnDesk { .shared }

    private struct Piece: Identifiable { let id: Int; var was: String; var now: String; var isSame: Bool }
    /// What's gone and what came for it stand in one place.
    private var pieces: [Piece] {
        var out: [Piece] = []
        for p in repair.parts {
            switch p.how {
            case .same: out.append(Piece(id: out.count, was: p.text, now: "", isSame: true))
            case .gone: if let l = out.last, !l.isSame, l.was.isEmpty { out[out.count - 1].was = p.text } else { out.append(Piece(id: out.count, was: p.text, now: "", isSame: false)) }
            case .new: if let l = out.last, !l.isSame, l.now.isEmpty { out[out.count - 1].now = p.text } else { out.append(Piece(id: out.count, was: "", now: p.text, isSame: false)) }
            }
        }
        return out
    }
    /// The first thing she goes through.
    static let spot = "gone"

    var body: some View {
        let all = pieces, first = all.first { !$0.isSame && !$0.was.isEmpty }?.id, size: CGFloat = repair.said.count > 12 ? 30 : 44, red = LearnLook.hers(desk.pack)
        VStack(spacing: Theme.Space.xl) {
            Wrap(gap: desk.pack?.hasSpaces == true ? 8 : 0) {
                ForEach(all) { p in
                    VStack(spacing: 2) {
                        Text(p.now.isEmpty ? " " : p.now).font(LearnLook.letters(size * 0.72, desk.pack)).foregroundStyle(red)
                        Text(p.was.isEmpty ? " " : p.was).font(LearnLook.letters(size, desk.pack)).foregroundStyle(Theme.Palette.text)
                            .overlay { if p.id != first, !p.isSame, !p.was.isEmpty { Capsule().fill(red).frame(height: 3).rotationEffect(.degrees(-8)) } }
                            .modifier(MaybeSpot(id: p.id == first ? Self.spot : nil))
                    }
                }
            }
            Text(repair.better).font(LearnLook.letters(24, desk.pack)).foregroundStyle(Theme.Palette.text).multilineTextAlignment(.center).learnSpot("better")
                .onTapGesture { desk.speak(repair.better) }
        }
        .padding(.horizontal, Theme.Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(repair.better)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { desk.speak(repair.better) }
    }

}

/// She can go here, if it's the one.
struct MaybeSpot: ViewModifier {
    let id: String?
    func body(content: Content) -> some View { if let id { content.learnSpot(id) } else { content } }
}
