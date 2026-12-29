/*
 * LanguageVisit.swift — one visit with the teacher, from its first word to the last: what's on offer, what was
 * wished for, what was said, what's on the screen. It turns what the learner says and does into what to ask the
 * model and what to show, and what the model wrote into words, exercises and notes. Code chooses and checks,
 * the model words it; every step carries plain words for when there's no model. Nothing of the talk is kept
 * after the visit but the notes, which the learner can read and delete.
 */

import Foundation

/// What the page does now.
public struct LanguageMove: Hashable, Sendable {
    /// To be asked of the model, and its answer given to `hear`. Nil: there's no model, or nothing to ask.
    public var request: LanguageRequest?
    /// Shown instead when there's no model or it fails. Empty: nothing.
    public var plain = ""
    /// An exercise to put into the talk.
    public var step: LanguageStep?
    /// It's to begin right away, not only to be offered.
    public var begins = false
    /// Entries of the dictionary about what they asked, to stand beside the answer.
    public var words: [LanguageWord] = []
}

/// What the teacher said, read and looked at.
public struct LanguageHeard: Hashable, Sendable {
    /// Its words, with the actions taken out and wrong readings put right.
    public var spoken: LanguageSpoken
    /// An exercise to put into the talk.
    public var step: LanguageStep?
    /// A sentence it wants looked at: run this, then give the answer to `repaired`.
    public var repair: LanguageRequest?
    /// It has to go on with what it was handed. `isDraft`: what it said so far isn't to stay.
    public var request: LanguageRequest?
    public var isDraft = false
    /// What was noted and what was forgotten now.
    public var noted: [LanguageNote] = []
    public var forgotten: [String] = []
}

public struct LanguageVisit: Sendable {
    /// What they asked for in this visit; it holds until they say otherwise.
    public private(set) var wish: LanguageWish
    /// What's on offer or going on.
    public private(set) var plan: LanguagePlan?
    /// What was said, without what the model was told beside it.
    public private(set) var turns: [LanguageTurn] = []
    /// The page fills this in before `say`, and empties it when the exercise is gone.
    public var screen = LanguageScreen()
    public var hasModel: Bool
    /// The model takes tools; otherwise it's told the small text form.
    public let hasTools: Bool
    /// Nothing they write is kept, not even put right.
    public var isPrivate = false
    /// They can't talk, listen or write by hand in this visit: the page doesn't open the microphone or play anything by itself.
    public var cannot: Set<LanguageNeed> { wish.cannot }
    private let standing: String
    /// When the time is up they said they have.
    private var until: Date?
    private var asked: LanguageRequest?
    private var rounds = 0

    public init(_ s: LanguageStudy, hasModel: Bool, hasTools: Bool = false, wish: LanguageWish = LanguageWish(), at now: Date = Date(), calendar: Calendar = .current) {
        self.hasModel = hasModel; self.hasTools = hasTools; self.wish = wish
        until = wish.minutes.map { now.addingTimeInterval(Double($0) * 60) }
        standing = LanguageTeacher.standing(s, hasTools: hasTools, at: now, calendar: calendar)
    }

    /// The tools to send along, for a model that has them.
    public func tools(_ s: LanguageStudy) -> [ToolSpec] { hasTools ? LanguageAction.tools(s.possible) : [] }

    // MARK: what comes next

    private func isOver(_ now: Date) -> Bool { until.map { $0.timeIntervalSince(now) < 30 } ?? false }

    /// What the planner says, with what's left of the time they have. `other`: another wish than the one that holds.
    private func next(_ s: LanguageStudy, _ other: LanguageWish? = nil, at now: Date, _ calendar: Calendar) -> LanguagePlan {
        var w = other ?? wish
        if let until {
            if isOver(now) { return LanguagePlan(step: nil, why: .init(.enough, w.minutes.map { $0 == 1 ? "Your minute is up." : "Your \($0) minutes are up." } ?? "Your time is up.")) }
            w.minutes = max(1, Int((until.timeIntervalSince(now) / 60).rounded()))
        }
        return LanguagePlanner.next(s, wish: w, at: now, calendar: calendar)
    }

    private mutating func wished(_ w: LanguageWish, at now: Date) {
        // the time was up and they want more: then it isn't about the time any more
        if isOver(now) { wish.minutes = nil; until = nil }
        wish = wish.and(w)
        if let m = w.minutes { until = now.addingTimeInterval(Double(m) * 60) }
    }

    // MARK: what the learner does

    /// They come in: one thing to do, chosen by the planner.
    public mutating func open(_ s: LanguageStudy, at now: Date = Date(), calendar: Calendar = .current) -> LanguageMove {
        plan = next(s, at: now, calendar)
        let hello = s.pack.always.first.map { h in h.prefix(1).uppercased() + h.dropFirst() + (s.pack.hasSpaces ? "! " : "！ ") } ?? ""
        return ask("The learner has just come in. Say hello and offer them what comes next.", s, plain: hello + LanguageTeacher.offer(plan!, s), at: now, step: plan?.step)
    }

    /// The sentence in what they said that's worth looking at first, if there is one: run it, and give the answer to `say`.
    public func sentence(in said: String, _ s: LanguageStudy) -> LanguageRequest? {
        guard hasModel else { return nil }
        var t = said.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.isInLanguage(t) || !s.hasList && s.pack.way.has("a") {
            // "is 我要二杯茶 right?"
            guard said.range(of: "(?i)\\b(right|correct|wrong|mistake|mistakes|ok|okay)\\b", options: .regularExpression) != nil, let one = LanguageTeacher.mentioned(said, s).max(by: { $0.count < $1.count }) else { return nil }
            t = one
        }
        guard t.count <= 300, s.pieces(t).filter({ $0.isWord && !$0.isName }).count >= 2 else { return nil }
        return LanguageAsking.repair(t, s)
    }

    /// They said something, typed or spoken, at any moment. `repaired`: what came of `sentence(in:)`.
    public mutating func say(_ said: String, _ s: inout LanguageStudy, repaired: LanguageAnswer? = nil, wasSpoken: Bool = false, at now: Date = Date(), calendar: Calendar = .current) -> LanguageMove {
        let said = said.trimmingCharacters(in: .whitespacesAndNewlines)
        rounds = 0
        // agreeing needs nobody to think about it
        if screen.task == nil, Self.isYes(said) {
            // it said that's enough, and they want to go on all the same
            if plan?.step == nil, plan?.why.kind == .enough {
                if isOver(now) { wished(LanguageWish(), at: now); plan = next(s, at: now, calendar) }
                else if let f = s.learner.done.last(where: { !$0.wasSkipped })?.family { plan = next(s, wish.and(LanguageWish(only: [f])), at: now, calendar) }
            }
            if let p = plan?.step {
                turns.append(LanguageTurn(isLearner: true, said))
                return LanguageMove(plain: "", step: p, begins: true)
            }
        }
        var isChanged = false, taken = ""
        if !LanguageRule.asksWhy(said), var w = LanguageWish.read(said, s.activities) {
            // asking for what they said they can't do: then they can again
            if !w.only.isEmpty, w.cannot.isEmpty, !wish.cannot.isEmpty {
                let kinds = s.activities.filter { a in w.only.contains(a.id) }
                if !kinds.contains(where: { $0.missing(s.there.subtracting(wish.cannot)).isEmpty }) { w.can.formUnion(wish.cannot.filter { n in kinds.contains { $0.needs.contains { $0.contains(n) } } }) }
            }
            taken = w.taken
            wished(w, at: now); isChanged = true
            plan = next(s, at: now, calendar)
        }
        let facts = LanguageTeacher.facts(said, s, screen: screen, repaired: repaired)
        // put right: it's asked for again after a week
        if let r = repaired?.repair, !r.isSame, !r.mayMeanOther, !isPrivate { s.change(at: now) { $0.mended(r.said, better: r.better, isPrivate: false, at: now) } }
        // what it says about them
        if s.isInLanguage(said), s.hasList || !s.pack.way.has("a") { s.said(said, better: repaired?.repair?.better, wasSpoken: wasSpoken, at: now, calendar: calendar) }
        else if said.range(of: "(?i)\\b(mean|means|meaning)\\b|^what(?:'s| is) \\S+\\??$", options: .regularExpression) != nil {
            let asked = Set(LanguageTeacher.mentioned(said, s).map(LanguageText.fold))
            s.change(at: now) { l in l.take(facts.words.filter { asked.contains(LanguageText.fold($0.text)) }.map { LanguageSign($0.item, .meaning, .lookedUp, rank: $0.rank) }, at: now, calendar: calendar) }
        }
        let plain: String
        if isChanged { plain = (taken.isEmpty ? "" : taken + "\n") + LanguageTeacher.offer(plan!, s) }
        else if let r = repaired?.repair { plain = r.isSame ? "Nothing wrong was found." : r.better }
        else { plain = LanguageTeacher.plain(said, facts, s) ?? "That takes a language model." }
        var m = ask(LanguageTeacher.now(said, s, plan: plan, screen: screen, repaired: repaired, isChanged: isChanged, cannot: wish.told, at: now), said: said, s, plain: plain, at: now, step: isChanged ? plan?.step : nil)
        m.words = facts.words
        return m
    }

    /// A round is over. Takes its results in, and offers what comes next.
    public mutating func finished(_ step: LanguageStep, _ results: [LanguageResult] = [], seconds: Double, about: String? = nil, _ s: inout LanguageStudy, at now: Date = Date(), calendar: Calendar = .current) -> LanguageMove {
        s.finish(step, results, seconds: seconds, about: about, at: now, calendar: calendar)
        screen = LanguageScreen(); rounds = 0
        plan = next(s, at: now, calendar)
        let went = LanguageTeacher.outcome(results, s)
        return ask("They have just done this: \(s.line(step)). \(went.isEmpty ? "" : "How it went: \(went) ")Say one short thing about that, and offer what comes next.", s,
                   plain: (went.isEmpty ? "" : went + "\n") + LanguageTeacher.offer(plan!, s), at: now, step: plan?.step)
    }

    /// They put away what was offered.
    public mutating func skipped(_ step: LanguageStep, _ s: inout LanguageStudy, at now: Date = Date(), calendar: Calendar = .current) -> LanguageMove {
        s.skip(step, at: now)
        screen = LanguageScreen(); rounds = 0
        let without = wish.and(LanguageWish(without: [step.activity]))
        let other = next(s, wish.only == [step.activity] ? wish : without, at: now, calendar)
        plan = other.step == nil ? next(s, at: now, calendar) : other
        return ask("They don't want this now: \(s.line(step)). Offer what comes next, without asking why.", s, plain: LanguageTeacher.offer(plan!, s), at: now, step: plan?.step)
    }

    // MARK: what the teacher does

    /// What the model wrote and what it called.
    public mutating func hear(_ raw: String, calls: [ToolCall] = [], _ s: inout LanguageStudy, at now: Date = Date(), calendar: Calendar = .current) -> LanguageHeard {
        let read = LanguageAction.read(LanguageAsking.tidy(raw), s.activities)
        var h = LanguageHeard(spoken: LanguageTeacher.check(read.said, s, at: now)), back: [String] = []
        for a in (calls.compactMap { LanguageAction.read($0, s.activities) } + read.actions).prefix(4) {
            switch a {
            case .next(var w):
                // only they can say that they can talk again
                w.can = []
                wished(w, at: now)
                plan = next(s, at: now, calendar)
                h.step = plan?.step
                // nothing there: it has to say so
                if let p = plan, p.step == nil { back.append("The app has nothing to offer for that: \(p.why.words)") }
            case .exercise(let name, let words, let about):
                if !wish.cannot.isEmpty, let k = s.activity(name), k.missing(s.there).isEmpty, !k.missing(s.there.subtracting(wish.cannot)).isEmpty {
                    plan = next(s, at: now, calendar); h.step = plan?.step
                    back.append("\(k.name) needs what they can't do now. \(plan!.step.map { "The app chose this instead: \(s.line($0))." } ?? plan!.why.words)")
                    continue
                }
                let chosen = s.step(name, words: words, about: about) ?? LanguagePlanner.next(s, wish: LanguageWish(only: [name], about: about), at: now, calendar: calendar).step
                if let chosen { h.step = chosen } else { back.append(LanguagePlanner.next(s, wish: LanguageWish(only: [name]), at: now, calendar: calendar).why.words) }
            case .lookUp(let words):
                for w in words { let e = s.words.entries(w).prefix(2); back += e.isEmpty ? ["Dictionary: \(w) isn't in it."] : e.map { "Dictionary: \($0.line)" } }
            case .check(let t): if h.repair == nil, hasModel { h.repair = LanguageAsking.repair(t, s) }
            // a pasted text or a sign may say "note that …": what's kept is the learner's to say
            case .note where screen.isOutside, .forget where screen.isOutside: break
            case .note(let t): s.change(at: now) { l in if let n = l.note(t, at: now) { h.noted.append(n) } }
            case .forget(let t): s.change(at: now) { l in h.forgotten += l.forgetNotes(about: t) }
            }
        }
        if !h.spoken.untrue.isEmpty, rounds < 2 {
            h.isDraft = true
            back.append("The dictionary says otherwise: \(h.spoken.untrue.joined(separator: "; ")). Say it again with that put right, and nothing about this message.")
        }
        for u in h.spoken.untrue { for t in LanguageTeacher.mentioned(u, s).prefix(1) { if let w = s.words.entries(t).first, !h.spoken.beside.contains(w) { h.spoken.beside.append(w) } } }
        if !h.isDraft, !h.spoken.text.isEmpty { turns.append(LanguageTurn(isLearner: false, h.spoken.text)) }
        if !back.isEmpty, h.repair == nil { h.request = goOn(h.spoken.text, back) }
        else if h.repair != nil { pending = back }
        return h
    }
    private var pending: [String] = []

    /// What came of the sentence the teacher wanted looked at.
    public mutating func repaired(_ a: LanguageAnswer?, _ s: inout LanguageStudy, at now: Date = Date()) -> LanguageMove {
        guard let r = a?.repair else { return LanguageMove(request: goOn(turns.last?.isLearner == false ? turns.last!.text : "", pending + ["The sentence couldn't be looked at just now."]), plain: "") }
        let f = LanguageTeacher.facts("", s, repaired: a)
        let line = r.isSame ? "Nothing wrong was found in it." : "One way to say it: \(r.better)\(r.mayMeanOther ? " (this may mean something slightly different)" : "")"
        return LanguageMove(request: goOn(turns.last?.isLearner == false ? turns.last!.text : "", pending + [line] + f.lines), plain: r.isSame ? "Nothing wrong was found." : r.better, words: f.words)
    }

    /// What the model is asked next when it was handed something. At most twice for one thing said.
    private mutating func goOn(_ said: String, _ back: [String]) -> LanguageRequest? {
        pending = []
        guard hasModel, rounds < 2, var r = asked else { return nil }
        rounds += 1
        r.turns += [LanguageTurn(isLearner: false, said.isEmpty ? "…" : said), LanguageTurn(isLearner: true, "\(Self.aside)\n\(back.joined(separator: "\n"))\nGo on.")]
        asked = r
        return r
    }

    static let aside = "[From the app, not from the learner]"

    private mutating func ask(_ told: String, said: String? = nil, _ s: LanguageStudy, plain: String, at now: Date, step: LanguageStep?) -> LanguageMove {
        var told = told
        if said == nil { let more = LanguageTeacher.now("", s, plan: plan, screen: screen, cannot: wish.told, at: now); if !more.isEmpty { told += "\n" + more } }
        // the beginning stays the same, so it needn't be read again; now and then a long talk loses its older half
        if turns.count > 24 { turns = Array(turns.suffix(12)) }
        var r = LanguageRequest(said == nil ? .opening : .teacher, system: standing, "", maxTokens: 260, temperature: 0.4, sentences: 1...5, plain: plain)
        // some services want the learner's side to begin
        r.turns = (turns.first?.isLearner == false ? [LanguageTurn(isLearner: true, "\(Self.aside)\nThe learner has just come in.")] : []) + turns + [LanguageTurn(isLearner: true, [told.isEmpty ? nil : "\(Self.aside)\n\(told)", said.map { "[The learner]\n\($0)" }].compactMap { $0 }.joined(separator: "\n\n"))]
        if let said { turns.append(LanguageTurn(isLearner: true, said)) }
        asked = r
        return LanguageMove(request: hasModel ? r : nil, plain: plain, step: step)
    }

    private static func isYes(_ s: String) -> Bool {
        let t = LanguageText.bare(s)
        return ["yes", "ok", "okay", "sure", "yep", "yeah", "letsgo", "go", "start", "begin", "ready", "imready", "letsstart", "soundsgood", "good", "alright", "yesplease", "okletsgo", "letsdoit", "letsdothat", "goon", "more", "continue", "keepgoing", "onemore", "ja", "oui", "sí", "si", "claro", "好", "好的", "好啊", "はい"].contains(t)
    }
}
