/*
 * LearnDesk.swift — a visit to the teacher, from the moment she falls in to "nothing more today".
 *
 * The first time: which language, its word list, then words to say yes or no to. After that she opens with the one thing
 * the planner found. What the learner types or says is an answer while an exercise waits for one, else it's for her. With a
 * model she words it; without one the planner's own plain words stand there at once. Every answer is written down as it's
 * given, so an exercise goes on where it stopped (HubKit's LearnRound), and the learner takes them all in at its end.
 */

import Foundation
import HubKit
import NaturalLanguage
import Observation
import SwiftUI

@MainActor @Observable
final class LearnDesk {
    static let shared = LearnDesk()

    private(set) var pack: LanguagePack?
    private(set) var study: LanguageStudy?
    @ObservationIgnored private var visit: LanguageVisit?

    /// What she says now, what was said before it, and what the learner said.
    private(set) var line: [LearnPart] = []
    /// Goes up with every new line; one that's still being written stays the same.
    private(set) var lineId = 0
    private(set) var earlier: [String] = []
    private(set) var you = ""
    private(set) var board = LearnBoard.rest
    private(set) var aim = LearnAim.line
    private(set) var isThinking = false
    /// What she offers: the arrow begins it.
    private(set) var offered: LanguageStep?

    /// The page of words is open.
    var isDown = false
    private(set) var kept: [LearnKept] = []

    /// What the board goes back to, the last put away at the end: a word lies on a text, and the text on today's exercise.
    private struct Under { let board: LearnBoard, line: [LearnPart], offered: LanguageStep? }
    private var under: [Under] = []
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var moves: Task<Void, Never>?
    @ObservationIgnored private var reads: Task<Void, Never>?
    /// What a model is wording that nobody asked for: her hello, and what she offers next.
    @ObservationIgnored private var byHerself: LanguageMove?
    /// The language's own words, and what there was to learn with when `study` was made.
    @ObservationIgnored private var words: any LanguageLexicon = LanguageWordList()
    @ObservationIgnored private(set) var shelf = LearnShelf()
    /// Whose it is, once it was opened: it stays open.
    @ObservationIgnored private var shelfOf: String?
    @ObservationIgnored private var had: Set<LanguageNeed> = []
    /// The word list was put off, for as long as the app runs.
    @ObservationIgnored private var without: Set<String> = []

    private var store: LearnStore { .shared }
    private init() {}

    var exercise: (any LearnExercise)? { if case .exercise(let e) = board { return e }; return nil }
    /// What the board goes back to, if that's an exercise.
    private var beneath: (any LearnExercise)? { if let u = under.last, case .exercise(let e) = u.board { return e }; return nil }
    /// Every exercise that hangs there, the one on top first.
    private var hanging: [any LearnExercise] {
        ([board] + under.reversed().map(\.board)).compactMap { b in if case .exercise(let e) = b { return e }; return nil }
    }
    /// All of them are let go of: the microphone, her voice, the model.
    private func restAll() { for e in hanging { e.rest() } }
    /// There's somebody to talk to.
    var hasAsk: Bool { visit != nil || isDown }
    var canGoBack: Bool { !under.isEmpty }
    var canGoOn: Bool {
        if let e = exercise { return e.goesOn && !isThinking }
        return offered != nil && !isThinking
    }
    /// The word that stands on the board, large.
    var big: String? {
        switch board {
        case .card(let w): return w.text
        case .exercise(let e): return e.big
        default: return nil
        }
    }
    var name: String { LearnLook.name(pack) }
    /// What the ask box says.
    var prompt: String { isDown ? "Find" : exercise?.asks == true ? "Answer or ask" : "Ask your teacher" }

    // MARK: coming in

    /// The page is there. Straight to where it was, or to the one thing she offers.
    func open() {
        if case .languages = board { return }
        store.lookAgain()
        guard let p = store.pack else { return choose() }
        // half an hour away: whatever hung on the board goes on, else she looks again what's next
        if pack?.id == p.id, study != nil { if exercise == nil, under.isEmpty, let s = left, Date().timeIntervalSince(s) > 1800 { enter() }; left = nil; exercise?.wake(); return }
        begin(p)
    }
    @ObservationIgnored private var left: Date?
    func leave() {
        left = Date()
        if let l = exercise as? LearnLesson, l.isPlaying { l.letGo() } else { restAll() }
        LearnVoice.rest()
        MandarinEar.pack.letGo()
        // the model is somebody else's now; what she was asked is still answered
        if let m = byHerself, isThinking { plainly(m) }
        if !isThinking { moves?.cancel() }
    }

    private func choose() {
        restAll()
        isDown = false; byHerself = nil
        pack = nil; study = nil; visit = nil; offered = nil; under = []
        board = .languages
        say([LearnPart("Which language?")])
    }

    func pick(_ p: LanguagePack) {
        Feel.tick()
        work?.cancel(); isThinking = false
        store.choose(language: p.id)
        begin(p)
    }
    /// Another language: all of it is chosen again.
    func change() { work?.cancel(); isThinking = false; withAnimation(Theme.Motion.page) { choose() } }

    private func begin(_ p: LanguagePack) {
        work?.cancel()
        restAll()
        isDown = false; byHerself = nil   // there are no words until they're read
        pack = p; study = nil; visit = nil; offered = nil; under = []; kept = []; earlier = []; you = ""
        store.readDays()
        store.tidyTakes()
        guard LearnData.missing(p).isEmpty || without.contains(p.id) else {
            board = .download
            say([LearnPart("First the words. "), LearnPart("Not now", .act("later"))])
            return
        }
        board = .rest
        read(p)
    }

    func download() {
        guard let p = pack else { return }
        LearnData.shared.get(p) { [weak self] in guard let self else { return }; self.shelfOf = nil; guard self.pack?.id == p.id, self.study == nil else { return }; withAnimation(Theme.Motion.page) { self.begin(p) } }
    }

    private func read(_ p: LanguagePack) {
        isThinking = true
        let open = shelfOf == p.id ? shelf : nil
        work = Task {
            await store.settled()
            let files = store.files
            let opening = Task.detached(priority: .userInitiated) { (Result { try files.read(p.id) }, open ?? LearnData.shelf(p)) }
            await LearnMind.look()
            let (got, there) = await opening.value
            guard !Task.isCancelled, pack?.id == p.id else { return }
            isThinking = false
            // it's there and can't be opened: nobody is asked from the beginning, and nothing is written over it
            guard case .success(let learner) = got else {
                say([LearnPart("What you know can’t be opened now. "), LearnPart("Try again", .act("open"))])
                return
            }
            shelf = there; shelfOf = p.id
            if let w = there.words { words = w } else { words = LanguageWordList() }
            let s = made(p, learner)
            study = s
            if s.learner.started == nil, s.hasList {
                if let r = store.round, r.step.activity == LearnFirst.id { hang(LearnFirst(self, r, s)) }
                else if let hello = LearnWriting.hello(self) { hang(hello) }
                else if let hello = LearnAccents.hello(self, s) { hang(hello) }
                else { greeted() }
            } else { enter() }
        }
    }

    /// She has said who she is: now the short start.
    func greeted() {
        guard let s = study else { return }
        hang(LearnFirst(self, LearnRound(LanguageStep(LearnFirst.id)), s))
    }

    private func made(_ p: LanguagePack, _ learner: LanguageLearner?, ahead: [LanguageItem] = []) -> LanguageStudy {
        had = LearnEar.needs(p, shelf)
        var s = LanguageStudy(p, words: words, learner: learner, phone: had, activities: LearnExercises.activities(shelf.drills), ahead: ahead)
        let code = p.short
        s.tokens = { t in LearnDesk.cut(t, code) }
        s.tells = { t in NLLanguageRecognizer.dominantLanguage(for: t)?.rawValue }
        return s
    }
    /// The characters that come next: to write and to take apart in turn, or the ones to take apart would wait behind all the others.
    nonisolated private static func ahead(_ s: LanguageStudy, _ shelf: LearnShelf) -> [LanguageItem] {
        let write = shelf.strokes.map { s.charactersToWrite($0) } ?? [], apart = shelf.drills?.pieces?.toTakeApart(s) ?? []
        // their own sentences come first: there are few, and each only after a week
        var out = s.sentencesToAsk(), had = Set(out)
        for i in 0..<max(write.count, apart.count) {
            if apart.indices.contains(i), had.insert(apart[i]).inserted { out.append(apart[i]) }
            if write.indices.contains(i), had.insert(write[i]).inserted { out.append(write[i]) }
        }
        return out
    }

    /// The PC is found a moment after the app was opened, a model comes onto the phone or is chosen: what can be done and who's
    /// asked follow that.
    private func refresh() {
        guard let p = pack, let s = study else { return }
        let isNew = LearnEar.needs(p, shelf) != had
        if isNew { study = made(p, s.learner, ahead: s.ahead) }
        guard let now = study, let v = visit else { return }
        guard isNew || v.hasTools != LearnMind.takesTools else { visit?.hasModel = LearnMind.hasModel; return }
        var next = LanguageVisit(now, hasModel: LearnMind.hasModel, hasTools: LearnMind.takesTools, wish: v.wish)
        _ = next.open(now)
        visit = next
    }

    /// Apple's own cut, for a language there's no dictionary of.
    nonisolated private static func cut(_ t: String, _ code: String) -> [String] {
        let k = NLTokenizer(unit: .word)
        k.string = t
        k.setLanguage(NLLanguage(rawValue: code == "zh" ? "zh-Hans" : code))
        return k.tokens(for: t.startIndex..<t.endIndex).map { String(t[$0]) }
    }

    /// The short start is over.
    func began(_ start: LanguageStart) {
        guard var s = study else { return }
        s.change { $0.take(start) }
        study = s; store.keep(s.learner)
        store.half(nil)
        enter()
    }

    private func enter() {
        refresh()
        guard let was = study else { return }
        board = .rest; under = []; line = []; earlier = []; you = ""
        var again: LearnRound?
        if let r = store.round, r.step.activity != LearnFirst.id {
            if r.isFresh(), was.possible.contains(where: { $0.id == r.step.activity }) { again = r } else { settle() }
        }
        guard let s = study else { return }
        // the first plan goes through everything there is to learn
        let hasModel = LearnMind.hasModel, hasTools = LearnMind.takesTools, there = shelf
        work?.cancel()
        isThinking = true; offered = nil
        work = Task {
            let (v, m, ahead) = await Task.detached(priority: .userInitiated) { () -> (LanguageVisit, LanguageMove, [LanguageItem]) in
                var s = s
                s.ahead = LearnDesk.ahead(s, there)
                var v = LanguageVisit(s, hasModel: hasModel, hasTools: hasTools)
                let m = v.open(s)
                return (v, m, s.ahead)
            }.value
            guard !Task.isCancelled, study != nil else { return }
            isThinking = false
            study?.ahead = ahead; visit = v
            look()
            if let again, let e = LearnExercises.makes[again.step.activity]?(self, again) { hang(e); return }
            follow(m, asked: false)
        }
    }

    // MARK: her line

    func say(_ parts: [LearnPart]) {
        let was = line.map(\.text).joined()
        if !was.isEmpty, lineId > 0 { earlier = (earlier + [was.split(separator: "\n").joined(separator: " ")]).suffix(2) }
        moves?.cancel()
        withAnimation(Theme.Motion.quick) { line = parts; lineId += 1; aim = seat }
    }
    private func say(_ text: String, step: LanguageStep?) {
        guard let s = study else { return }
        offered = step
        var parts = LearnLine.parts(text, step: step, s)
        // the word list was put off, and there's nothing without it
        if step == nil, let p = pack, without.contains(p.id) { parts.append(LearnPart(" ")); parts.append(LearnPart("Download the words", .act("words"))) }
        // nothing to begin with, but a model that knows words
        if step == nil, !s.hasList, s.learner.found.isEmpty, visit?.hasModel == true { parts.append(LearnPart(" ")); parts.append(LearnPart("The first words", .act("first"))) }
        say(parts + toHear(step))
    }
    /// After an exercise she also offers to go through today's words and story by ear, once.
    @ObservationIgnored private var mayListen = false
    private func toHear(_ step: LanguageStep?) -> [LearnPart] {
        guard mayListen, case .rest = board else { return [] }
        mayListen = false
        guard let s = study, !cannot.contains(.voice), LearnLesson.isWorthIt(s) else { return [] }
        return [LearnPart(step == nil ? " " : " Or "), LearnPart(step == nil ? "Listen to today’s lesson" : "listen to today’s lesson", .act("lesson"))]
    }
    /// On an empty board she is the board; else she's beside her words.
    private var seat: LearnAim { if case .rest = board, study != nil { return .rest }; return .line }

    /// She goes there, and a moment later on to the next.
    func goes(to a: LearnAim, then b: LearnAim? = nil) {
        moves?.cancel()
        moves = Task {
            try? await Task.sleep(for: .milliseconds(60))   // what she goes to has to be there first
            guard !Task.isCancelled else { return }
            aim = a
            guard let b else { return }
            try? await Task.sleep(for: .milliseconds(900))
            if !Task.isCancelled { aim = b }
        }
    }

    /// An exercise waits for a model: she breathes, and the button in the ask box stops it.
    func thinks(_ on: Bool) { isThinking = on }

    /// Under a finger she's there at once.
    func follows(_ a: LearnAim) { moves?.cancel(); aim = a }

    func speak(_ text: String?) { if let pack, let text, !cannot.contains(.voice) { LearnVoice.say(text, pack) } }

    // MARK: exercises

    private func hang(_ e: any LearnExercise) {
        restAll()
        offered = nil; under = []
        withAnimation(Theme.Motion.page) { board = .exercise(e) }
        e.begin()
    }

    private func begin(_ step: LanguageStep) {
        you = ""
        // what's going on already is gone on with
        if let u = under.first, case .exercise(let e) = u.board, e.round.step == step { putAway(); say(u.line); e.wake(); return }
        if under.isEmpty, let e = exercise, e.round.step == step { e.begin(); return }
        settle()
        guard let e = LearnExercises.makes[step.activity]?(self, LearnRound(step)) else {
            // nothing to ask in it after all
            if let m = turn({ v, s in v.skipped(step, &s) }) { follow(m, asked: false) }
            return
        }
        hang(e)
    }

    /// Whether an exercise can be done now. Nil: this language has none like it.
    func can(_ id: String) -> Bool? {
        guard let s = study else { return nil }
        switch id {
        case "lesson": return s.own.hasPrefix("en") ? s.there.subtracting(cannot).contains(.voice) : nil
        case LearnApart.id: return shelf.drills?.pieces.map { !$0.toTakeApart(s, most: 1).isEmpty }
        default: return s.can(id, without: cannot)
        }
    }

    /// Chosen from the list of all of them.
    func start(_ id: String) {
        guard let s = study, visit != nil else { return }
        work?.cancel(); isThinking = false; byHerself = nil
        defer { withAnimation(Theme.Motion.page) { isDown = false } }
        if id == "lesson" { lesson(); return }
        if id == LearnApart.id { practise(LanguageStep(id, Array((shelf.drills?.pieces?.toTakeApart(s) ?? []).shuffled().prefix(5)))); return }
        let was = under.first?.line
        putAway()
        // it hangs there already
        if let e = exercise, e.round.step.activity == id { if let was { say(was); e.wake() }; return }
        let plan = LanguagePlanner.next(s, wish: LanguageWish(only: [id], new: id == "meet" ? true : nil))
        if let step = plan.step { Feel.send(); begin(step) } else { say([LearnPart(plan.why.words)]) }
    }

    /// What was answered in a round that's put away counts; the rest is left.
    private func settle() {
        guard let r = store.round, r.step.activity != LearnFirst.id else { return }
        // a story or a talk of a day before hangs nowhere, and what was read and said in it is in the round
        if let e = hanging.last.flatMap({ $0.round.step == r.step ? $0 : nil }) ?? (r.kept.isEmpty ? nil : LearnExercises.makes[r.step.activity]?(self, r)) {
            note(e)
            if var s = study {
                let was = s.learner
                e.taken(&s)
                if s.learner != was { study = s; store.keep(s.learner); look() }
            }
        }
        guard !r.results.isEmpty, var s = study else { store.half(nil); store.tidyTakes(); return }
        s.finish(r.step, r.results, seconds: r.seconds, about: r.step.about, at: r.at)
        study = s; store.keep(s.learner); store.add(r.results, s)
        store.half(nil)   // only once they're written down
        store.tidyTakes()
        look()
    }

    /// An answer: written down at once. What lies over today's exercise doesn't take its place.
    func took(_ e: any LearnExercise) { if !isAside(e) { store.half(e.round) } }

    /// `e` is over: the learner takes it in, and she says what's next.
    func finished(_ e: any LearnExercise) {
        guard !isAside(e) else { ended(e); return }
        let r = e.round
        refresh()
        e.rest()
        guard let m = turn({ v, s in e.taken(&s); return v.finished(r.step, r.results, seconds: r.seconds, about: r.step.about, &s) }), let s = study else { return }
        store.add(r.results, s)
        note(e)
        store.half(nil)
        store.tidyTakes()
        mayListen = true
        withAnimation(Theme.Motion.page) { board = .rest; under = [] }
        look()
        follow(m, asked: false)
    }

    /// A faint word was asked about: it counts, and the page is back where it was.
    func remembered(_ e: LearnFading) {
        guard var s = study else { return }
        s.take(e.round.results)
        study = s; store.keep(s.learner)
        look()
        back()
        withAnimation(Theme.Motion.pane) { isDown = true }
    }

    /// A small exercise beside what hangs on the board: back to that when it's done.
    func aside(_ e: any LearnExercise) {
        over(.exercise(e)); offered = nil
        e.begin()
    }
    /// It's done: what was answered counts.
    func ended(_ e: any LearnExercise) {
        e.rest()
        if var s = study {
            let was = s.learner
            e.taken(&s)
            s.take(e.round.results)
            study = s; store.add(e.round.results, s)
            if s.learner != was { store.keep(s.learner); look() }
        }
        back()
    }
    /// It isn't in the way of anything: the board goes back to something when it's done.
    func isAside(_ e: any LearnExercise) -> Bool {
        guard let u = under.first else { return false }
        if case .exercise(let first) = u.board { return first !== e }
        return true
    }
    /// What it made goes into the column of days, there to stay when the app is closed.
    func note(_ e: any LearnExercise) { if let day = e.event, !gone.contains(day.id) { store.add(day) } }
    /// Taken out of the column while it lay on the board.
    @ObservationIgnored private var gone: Set<UUID> = []
    /// Out of the column, and out of where its words were met.
    func remove(_ e: LearnEvent) {
        gone.insert(e.id)
        store.remove(e)
        guard var s = study else { return }
        let was = s.learner
        s.change { $0.forgetMet(of: e.id.uuidString) }
        if s.learner != was { study = s; store.keep(s.learner) }
    }

    /// A word of a text is one to learn from now on: it's in today's part of the column, and it comes back.
    func keep(_ w: LanguageWord, _ met: WordsMet) {
        guard var s = study else { return }
        let isNew = s.words.entry(w.item) == nil, r = LanguageResult("meet", w.item, .meaning, .met)
        s.change { l in if isNew { l.found(w) }; l.met(w.item, met) }
        s.take([r])
        study = s; store.keep(s.learner); store.add([r], s)
        Feel.done()
        look()
    }
    /// A sentence of theirs that was put right: a week later they're asked whether it's right.
    func mended(_ r: LanguageRepair) {
        guard !r.isSame, !r.mayMeanOther, var s = study, let v = visit else { return }
        s.change { $0.mended(r.said, better: r.better, isPrivate: v.isPrivate) }
        study = s; store.keep(s.learner)
    }
    /// They're learning it already.
    func isLearning(_ w: LanguageWord) -> Bool { study.map { LearnKept.isLearned(w.item, $0) } ?? false }
    /// Or know it, as far as anybody can tell.
    func has(_ w: LanguageWord) -> Bool { study.map { LearnKept.has(w.item, $0) } ?? false }

    /// Asked for by an exercise, as if it had been typed: "why 两 and not 二?"
    func wonder(_ text: String) { ask(text, spoken: false) }
    /// What's to do next to what she explains.
    private func more() -> [LearnPart] {
        if case .fix(let r) = board, !r.isSame { return [LearnPart(" "), LearnPart(cantTalk ? "Write it again" : "Say it again", .act("repeat"))] }
        if case .pair = board, let t = beneath as? LearnTalking, t.gap != nil { return [LearnPart(" "), LearnPart("Try one", .act("try"))] }
        return []
    }

    func goOn() {
        if let e = exercise { e.goOn() } else if let s = offered { Feel.send(); begin(s) }
    }

    /// Back to what was on the board before a word was looked at.
    func back() {
        guard let u = under.last else { return }
        if let e = exercise { e.rest(); note(e) }
        moves?.cancel()
        under.removeLast()
        offered = u.offered
        withAnimation(Theme.Motion.page) { board = u.board }
        say(u.line)
        exercise?.wake()
    }

    /// Everything that was only looked at is put away: today's exercise is on the board again, or nothing.
    private func putAway() {
        guard let u = under.first else { return }
        for e in hanging where isAside(e) { e.rest(); note(e) }
        under = []; offered = u.offered
        withAnimation(Theme.Motion.page) { board = u.board }
    }

    /// `b` goes on the board, over what's there. What's under it neither speaks nor asks a model till it's seen again.
    private func over(_ b: LearnBoard) {
        if isDown { let l = under.first?.line; putAway(); if let l { line = l } }
        exercise?.rest()
        switch board {
        case .rest, .exercise: under.append(Under(board: board, line: line, offered: offered))
        default: break   // a word on a word: the first one isn't gone back to
        }
        withAnimation(Theme.Motion.page) { board = b }
    }

    func tap(_ l: LearnPart.Link) {
        switch l {
        case .begin: if let s = offered { Feel.send(); begin(s) }
        case .word(let w): show(w)
        case .act("later"): if let p = pack { LearnData.shared.cancel(); without.insert(p.id); begin(p) }
        case .act("words"): if let p = pack { without.remove(p.id); begin(p) }
        case .act("first"): firstWords()
        case .act("open"): if let p = pack { begin(p) }
        case .act("repeat"): if case .fix(let r) = board { aside(LearnAgain(self, r)) }
        case .act("say"): if case .card(let w) = board, let s = saying(w) { practise(s) }
        case .act("write"): if case .card(let w) = board, let s = writing(w) { practise(s) }
        case .act("apart"): if case .card(let w) = board, let s = study, let p = LearnApart.step(w, s, shelf) { practise(p) }
        case .act("back"): back()
        case .act("lesson"): lesson()
        case .act(let a): (exercise ?? beneath)?.tap(a)
        }
    }

    /// Today's words and story, to listen to.
    private func lesson() {
        guard let p = pack, LearnVoice.has(p) else { say([LearnPart("There’s no voice for it on this phone.")]); return }
        if let l = exercise as? LearnLesson, l.isToday { if !l.isPlaying { Feel.send(); l.toggle() }; return }
        // the one that was made today, unless something was learned since
        let had = store.days.events.last { $0.what == .lesson && Calendar.current.isDateInToday($0.at) }
        let again = store.days.toHear(hasSpaces: p.hasSpaces).isNew ? nil : had.flatMap { LearnLesson(self, $0) }
        guard let l = again ?? LearnLesson(self) else { say([LearnPart("There’s nothing to listen to yet.")]); return }
        Feel.send()
        aside(l)
    }

    /// A word of hers, of the page or of the days, large.
    func show(_ text: String, sense: String = "") {
        guard let s = study, let w = s.words.entry(.word(text, of: sense)) ?? s.words.entries(text).first else { return }
        Feel.tick()
        over(.card(w))
        speak(w.text)
        if isDown { withAnimation(Theme.Motion.pane) { isDown = false } }
        offered = nil
        let can = [("say", "say it", saying(w)), ("write", "write it", writing(w)), ("apart", "character parts", LearnApart.step(w, s, shelf))].filter { $0.2 != nil }
        var more: [LearnPart] = []
        for (i, c) in can.enumerated() {
            if i > 0 { more.append(LearnPart(i == can.count - 1 ? " or " : ", ")) }
            let first = c.1.prefix(1).uppercased() + String(c.1.dropFirst())
            more.append(LearnPart(i == 0 ? first : c.1, .act(c.0)))
        }
        say([LearnPart(w.line + ". ")] + more)
        goes(to: .under("word"))
    }
    /// What a word can be said with, and written: its tones where it has some, and the characters there are strokes for.
    private func saying(_ w: LanguageWord) -> LanguageStep? {
        guard let s = study, !cantTalk else { return nil }
        for id in ["saytones", "say"] where s.possible.contains(where: { $0.id == id }) {
            let step = LanguageStep(id, [w.item])
            if !s.tasks(step).isEmpty { return step }
        }
        return nil
    }
    private func writing(_ w: LanguageWord) -> LanguageStep? {
        guard let s = study, let book = shelf.strokes, s.possible.contains(where: { $0.id == "write" }) else { return nil }
        let all = w.text.filter { book.has($0) }.map { LanguageItem(.character, String($0)) }
        return all.isEmpty ? nil : LanguageStep("write", all)
    }
    private func practise(_ step: LanguageStep) {
        guard let e = LearnExercises.makes[step.activity]?(self, LearnRound(step)) else { return }
        Feel.send()
        aside(e)
    }

    /// A word of the page: a faint one asks first.
    func open(_ k: LearnKept) {
        guard let s = study else { return }
        guard k.isFading, let w = s.word(k.item) else { show(k.item.text, sense: k.item.of); return }
        Feel.tick()
        let e = LearnFading(self, w, how: k.how)
        over(.exercise(e))
        offered = nil
        withAnimation(Theme.Motion.pane) { isDown = false }
        e.begin()
    }

    private func firstWords() {
        guard let s = study, !isThinking else { return }
        isThinking = true; byHerself = nil
        work = Task {
            let a = await LearnMind.run(LanguageAsking.firstWords(8, s), s)
            guard !Task.isCancelled else { return }
            isThinking = false
            guard let a, !a.words.isEmpty, var now = study else { say("That didn’t work just now.", step: nil); return }
            now.change { l in for w in a.words { l.found(w) } }
            study = now; store.keep(now.learner)
            enter()
        }
    }

    // MARK: talking

    /// What was typed or said. While an exercise waits, it may be the answer.
    func send(_ text: String, spoken: Bool) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, visit != nil else { return }
        LearnVoice.stop()
        if let w = quiet(t) { if stays(t, w, spoken: spoken) { return } } else {
            if exercise?.hears != true, let r = LearnReading.pasted(self, t) { aside(r); return }
            if t.caseInsensitiveCompare(LearnExercises.name(LearnApart.id) ?? "") == .orderedSame, can(LearnApart.id) == true { you = t; start(LearnApart.id); return }
            if DrillLesson.isWanted(t), study?.own.hasPrefix("en") == true, !isAnswer(t) { you = t; lesson(); return }
            if let e = exercise, e.asks, e.take(t, spoken: spoken) { you = t; return }
        }
        ask(t, spoken: spoken)
    }

    /// What can't be asked of them for this visit.
    var cannot: Set<LanguageNeed> { visit?.cannot ?? [] }
    var cantTalk: Bool { cannot.contains(.microphone) }
    /// "I can't talk right now", or that they can again. Not where it's the answer: "be quiet".
    private func quiet(_ t: String) -> LanguageWish? {
        guard let s = study, !LanguageRule.asksWhy(t), let w = LanguageWish.read(t, s.activities), !w.taken.isEmpty else { return nil }
        return isAnswer(t) ? nil : w
    }
    /// It's what the exercise wants to hear: "let me listen" for 让我听.
    private func isAnswer(_ t: String) -> Bool {
        guard let s = study, let k = exercise?.screen.task, let how = LanguageTasks.judge(t, k, s.pack) else { return false }
        return how == .right || how == .almost
    }
    /// What hangs there stays if it can be done like that. Else it's put away, with what was answered in it, and she offers something else.
    private func stays(_ t: String, _ w: LanguageWish, spoken: Bool) -> Bool {
        guard let s = study, let v = visit else { return false }
        let there = s.there.subtracting(v.wish.and(w).cannot)
        // a sentence that's said again can be written again
        guard hanging.allSatisfy({ e in e is LearnAgain || s.activity(e.round.step.activity)?.missing(there).isEmpty ?? true }) else {
            restAll(); settle()
            offered = nil; under = []
            withAnimation(Theme.Motion.page) { board = .rest }
            return false
        }
        guard exercise != nil, w.isOnlyQuiet else { return false }
        let was = line
        _ = turn { v, s in v.say(t, &s, wasSpoken: spoken) }
        you = t
        if cannot.contains(.voice) { exercise?.hush() }   // a talk or a lesson that's playing
        if let r = exercise as? LearnReplay, r.asks, cantTalk { r.quieter(w.taken); return true }
        let (no, yes) = cantTalk ? ("Say it again", "Write it again") : ("Write it again", "Say it again")
        say([LearnPart(w.taken + " ")] + was.map { LearnPart($0.text.replacingOccurrences(of: no, with: yes), $0.link) })
        return true
    }

    func stop() { work?.cancel(); isThinking = false; exercise?.rest(); if exercise?.isStuck == true { say([LearnPart("Try again", .act("retry"))]); return }; if line.isEmpty, let l = visit?.plan { say(l.why.words, step: l.step) } }

    private func ask(_ text: String, spoken: Bool) {
        refresh()
        guard let s = study, let v = visit else { return }
        work?.cancel()
        (exercise as? LearnLesson)?.letGo()   // she has the model now
        byHerself = nil
        you = text
        isThinking = true
        moves?.cancel(); aim = seat
        var screen = LanguageScreen()
        if let e = exercise { screen = e.screen } else if case .card(let w) = board { screen.focus = w.text }
        work = Task {
            var fixed: LanguageAnswer?
            if let r = v.sentence(in: text, s) { fixed = await LearnMind.run(r, s) }
            guard !Task.isCancelled else { return }
            guard let m = turn({ v, s in v.screen = screen; return v.say(text, &s, repaired: fixed, wasSpoken: spoken) }) else { return }
            // yes to what stands there
            if m.begins, let p = offered ?? m.step { isThinking = false; begin(p); return }
            if let r = fixed?.repair, !r.isSame {
                over(.fix(r)); goes(to: .strike(LearnFix.spot))
            } else if let p = LearnPair.about(text, s, screen: screen) {
                over(.pair(p))
            } else if exercise == nil, let w = m.words.first, m.step == nil { over(.card(w)) }
            // nobody to word it: what the planner or the dictionary says stands there at once
            await hear(m, asked: true)
        }
    }

    /// What she says to a move. `asked`: the learner waits for an answer, however long the model takes to load. What she says by
    /// herself is only worded by a model that answers at once.
    private func follow(_ m: LanguageMove, asked: Bool) {
        work?.cancel()
        guard m.request != nil, asked || LearnMind.isQuick else { isThinking = false; say(m.plain, step: m.step); return }
        isThinking = true
        offered = m.step
        byHerself = asked ? nil : m
        let before = lineId, mine = Task { await hear(m, asked: asked) }
        work = mine
        guard !asked else { return }
        // she doesn't let anybody wait for a hello
        Task {
            try? await Task.sleep(for: .seconds(7))
            // what was asked meanwhile is waited for
            if work == mine, isThinking, lineId == before { plainly(m) }
        }
    }
    /// The planner's own words, instead of a model's.
    private func plainly(_ m: LanguageMove) {
        work?.cancel(); isThinking = false; byHerself = nil
        say(m.plain, step: m.step)
    }

    /// Some of what she's saying stands there already.
    @ObservationIgnored private var isShown = false

    private func hear(_ m: LanguageMove, asked: Bool) async {
        var next = m.request, step = m.step, plain = m.plain
        isShown = false
        defer { if !Task.isCancelled { isThinking = false } }
        while let r = next, let v = visit, let s = study {
            next = nil
            var got: (text: String, calls: [ToolCall])
            do {
                got = try await LearnMind.send(r, tools: v.tools(s)) { [weak self] soFar in
                    guard let self, !Task.isCancelled else { return }
                    let t = LanguageAction.shown(soFar)
                    guard !t.isEmpty else { return }
                    if self.isShown { self.line = [LearnPart(t)] } else { self.isShown = true; self.say([LearnPart(t)]) }
                }
            } catch {
                guard !Task.isCancelled else { return }
                DiagnosticsCenter.shared.log("learn: no answer (\((error as NSError).code))")
                break
            }
            guard !Task.isCancelled, let h = turn({ v, s in v.hear(got.text, calls: got.calls, &s) }) else { return }
            if let p = h.step { step = p }
            if let q = h.repair, let s = study {
                let a = await LearnMind.run(q, s)
                guard !Task.isCancelled, let n = turn({ v, s in v.repaired(a, &s) }) else { return }
                if let r = a?.repair, !r.isSame { mended(r); over(.fix(r)); goes(to: .strike(LearnFix.spot)) }
                next = n.request
                if !n.plain.isEmpty { plain = n.plain }
                continue
            }
            if let q = h.request { next = q; if h.isDraft || h.spoken.text.isEmpty { continue } }
            if !h.spoken.text.isEmpty {
                // the checked text takes the place of what was streamed, without coming in again
                guard let s = study else { return }
                offered = step
                let parts = LearnLine.parts(h.spoken.text, step: step, s) + more() + toHear(step)
                if isShown { withAnimation(Theme.Motion.quick) { line = parts } } else { say(parts) }
                isShown = true; plain = ""
                if let w = h.spoken.beside.first, exercise == nil, under.isEmpty { over(.card(w)) }
            }
        }
        guard !Task.isCancelled else { return }
        if !plain.isEmpty { say(plain, step: step); line += more() }
    }

    /// One turn of the visit; what it changed about the learner is written down.
    private func turn<T>(_ f: (inout LanguageVisit, inout LanguageStudy) -> T) -> T? {
        guard var v = visit, var s = study else { return nil }
        let was = s.learner
        let out = f(&v, &s)
        visit = v; study = s
        if s.learner != was { store.keep(s.learner) }
        return out
    }

    // MARK: the page of words

    /// Sets the page of words again, away from the screen.
    private func look() {
        guard let s = study else { return }
        reads?.cancel()
        reads = Task {
            let all = await Task.detached(priority: .utility) { LearnKept.all(s) }.value
            if !Task.isCancelled { withAnimation(Theme.Motion.pane) { kept = all } }
        }
    }

    /// Something of an earlier day: a word stands on the board, and what an exercise made is opened by it.
    func open(_ e: LearnEvent) {
        if e.what == .word { show(e.title, sense: e.sense); return }
        guard let make = Self.opens[e.what.rawValue], let x = make(self, e) else { return }
        Feel.tick()
        over(.exercise(x)); offered = nil
        withAnimation(Theme.Motion.pane) { isDown = false }
        x.begin()
    }
    /// Stories, talks and photos are opened again by whatever made them.
    static var opens: [String: @MainActor (LearnDesk, LearnEvent) -> (any LearnExercise)?] = [
        LearnEvent.What.story.rawValue: { LearnReading($0, $1) }, LearnEvent.What.talk.rawValue: { LearnTalking($0, $1) }, LearnEvent.What.photo.rawValue: { LearnSign($0, $1) },
        LearnEvent.What.lesson.rawValue: { LearnLesson($0, $1) },
    ]

    // MARK: notes, and starting over

    func forget(_ n: LanguageNote) {
        guard var s = study else { return }
        s.change { $0.forget(note: n.id) }
        withAnimation(Theme.Motion.quick) { study = s }
        store.keep(s.learner)
    }

    /// Everything the learner did in this language goes.
    func startOver() {
        work?.cancel(); isThinking = false
        store.forget()
        without = []
        if let p = pack { begin(p) }
    }

    /// The model or the voice was changed: she's asked in the next turn already.
    func newModel() { refresh() }

    /// For Home: an exercise with some of its answers.
    static func halfDone(_ now: Date) -> Resume.Line? {
        guard let r = LearnStore.shared.round, r.isFresh(now), r.step.activity != LearnFirst.id, !r.results.isEmpty || !r.kept.isEmpty, let p = LearnStore.shared.pack else { return nil }
        let name = LearnExercises.name(r.step.activity) ?? NavItem.learn.title
        return Resume.Line(text: "\(p.name): \(name)", note: r.results.isEmpty || r.step.items.isEmpty ? nil : "\(r.results.count) of \(r.step.items.count)", opens: .learn, symbol: NavItem.learn.symbol)
    }
}
