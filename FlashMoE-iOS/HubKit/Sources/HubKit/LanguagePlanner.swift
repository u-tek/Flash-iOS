/*
 * LanguagePlanner.swift — what to do next, and why. It looks at what has come back, what went wrong, what's
 * new, what hasn't been done for a while, how much time there is and what they asked for, and picks one thing.
 * Few new words while many wait; never the same kind for long. It gives one plain reason for its choice, and
 * the same answer to the same question. No model has a say in it: the teacher only puts it into words.
 */

import Foundation

// MARK: - what's wished for

/// What the learner asked for, in their own words or by a tap. Empty: it's up to the planner.
public struct LanguageWish: Codable, Hashable, Sendable {
    /// Minutes there are; nil: not said.
    public var minutes: Int?
    /// Only these activities or kinds of them; empty: any.
    public var only: Set<String> = []
    public var without: Set<String> = []
    /// Below 0 easier, above 0 harder.
    public var ease = 0
    /// Nil: as it comes. False: nothing new today.
    public var new: Bool?
    /// What a text or a talk should be about.
    public var about: String?
    /// What they can't do now: talk (`.microphone`), listen (`.voice`), write by hand (`.finger`).
    public var cannot: Set<LanguageNeed> = []
    /// What they said they can do again.
    public var can: Set<LanguageNeed> = []

    public init(minutes: Int? = nil, only: Set<String> = [], without: Set<String> = [], ease: Int = 0, new: Bool? = nil, about: String? = nil, cannot: Set<LanguageNeed> = [], can: Set<LanguageNeed> = []) {
        self.minutes = minutes; self.only = only; self.without = without; self.ease = ease; self.new = new; self.about = about; self.cannot = cannot; self.can = can
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(minutes: try? c.decodeIfPresent(Int.self, forKey: .minutes), only: c.or(.only, []), without: c.or(.without, []), ease: c.or(.ease, 0),
                  new: try? c.decodeIfPresent(Bool.self, forKey: .new), about: try? c.decodeIfPresent(String.self, forKey: .about), cannot: c.or(.cannot, []), can: c.or(.can, []))
    }
    public var isEmpty: Bool { self == LanguageWish() }

    /// This one, then the newer one over it: "only reading" stays when "five minutes" follows.
    public func and(_ newer: LanguageWish) -> LanguageWish {
        var w = self
        if let m = newer.minutes { w.minutes = m }
        if !newer.only.isEmpty { w.only = newer.only; w.without.subtract(newer.only) }
        if !newer.without.isEmpty { w.without.formUnion(newer.without); w.only.subtract(newer.without) }
        w.ease = max(-2, min(2, w.ease + newer.ease))
        if let n = newer.new { w.new = n }
        if let a = newer.about { w.about = a }
        w.cannot = w.cannot.subtracting(newer.can).union(newer.cannot); w.can = []
        return w
    }

    /// Reads "I have five minutes", "only reading today", "something easier", "no new words". Nil: it isn't a wish.
    /// English only: in another language a model reads it and calls `next`.
    public static func read(_ said: String, _ activities: [LanguageActivity] = LanguageActivity.all) -> LanguageWish? {
        let s = " " + said.lowercased().replacingOccurrences(of: "’", with: "'").map { $0.isLetter || $0.isNumber || $0 == "'" ? String($0) : " " }.joined() + " "
        var t = s.split(separator: " ").joined(separator: " "), words = t.split(separator: " ").map(String.init)
        guard !t.isEmpty, words.count <= 30 else { return nil }
        let quiet = quiet(t)
        if let q = quiet {
            if q.rest.isEmpty { return LanguageWish(cannot: q.cannot, can: q.can) }
            t = q.rest; words = t.split(separator: " ").map(String.init)
        }
        func has(_ p: String...) -> Bool { p.contains { " \(t) ".contains(" \($0) ") } }
        var w = LanguageWish(cannot: quiet?.cannot ?? [], can: quiet?.can ?? [])
        for (i, x) in words.enumerated() where ["min", "mins", "minute", "minutes", "hour", "hours"].contains(x) && i > 0 {
            if i > 1, words[i - 1] == "an" || words[i - 1] == "a", words[i - 2] == "half" { w.minutes = 30; break }
            var n = number(words[i - 1])
            if n == nil, i > 1, words[i - 1] == "more" { n = number(words[i - 2]) }   // "five more minutes"
            if n == nil, i > 1, ["few", "couple"].contains(words[i - 1]) || words[i - 1] == "of" { n = 5 }
            if words[i - 1] == "an" || words[i - 1] == "one", x.hasPrefix("hour") { n = 1 }
            if let n { w.minutes = min(180, max(1, x.hasPrefix("hour") ? min(n, 3) * 60 : n)); break }
        }
        if w.minutes == nil, has("no time", "not much time", "in a hurry", "quick one", "something quick", "something short") { w.minutes = 5 }
        if has("easier", "too hard", "too difficult", "something easy", "simpler", "i'm tired", "im tired") { w.ease = -1 }
        if has("harder", "too easy", "more difficult", "challenge me", "something hard") { w.ease = 1 }
        if has("no new", "nothing new", "not new words", "without new") { w.new = false }
        else if has("new words", "something new", "more words", "teach me") { w.new = true }
        // "new words" isn't the kind called words
        let u = t.replacingOccurrences(of: "\\b(new|more) words?\\b", with: "", options: .regularExpression)
        func named(_ p: String...) -> Bool { p.contains { " \(u) ".contains(" \($0) ") } }
        // an activity by one of its names, with what's said about it
        func names(_ a: LanguageActivity) -> [String] { [a.id, a.name.lowercased(), a.family] + a.called }
        let offs = ["no", "not", "without", "don't want to", "dont want to", "don't like", "except", "hate", "skip the", "skip", "no more", "enough", "stop"]
        let ons = ["only", "just", "let's", "lets", "i want to", "i'd like to", "id like to", "can we", "could we", "more", "do some", "want", "practise", "practice", "let me", "give me a", "give me some"]
        let isBare = words.count <= 3
        for a in activities {
            for n in names(a) where !a.isMeeting && named(n, n + "ing", n + "s") {
                let forms = [n, n + "ing", n + "s"]
                if offs.contains(where: { o in forms.contains { has("\(o) \($0)", "\(o) any \($0)", "\(o) more \($0)", "\(o) the \($0)") } }) { w.without.insert(a.id) }
                else if isBare || ons.contains(where: { o in forms.contains { has("\(o) \($0)", "\(o) some \($0)", "\(o) a \($0)", "\(o) do \($0)", "\(o) a little \($0)", "\(o) a short \($0)", "\(o) the \($0)", "\(o) go \($0)") } }) { w.only.insert(a.id) }
            }
        }
        w.only.subtract(w.without)
        if let r = t.range(of: "\\b(read|talk|story|text|something|conversation|chat)\\b.*?\\babout (?!it\\b|that\\b|this\\b)(.{3,60})$", options: .regularExpression), let a = t[r].range(of: " about ", options: .backwards) {
            w.about = String(t[a.upperBound...]).replacingOccurrences(of: "( today| please| now)+$", with: "", options: .regularExpression)
        }
        return w.isEmpty ? nil : w
    }

    static func number(_ s: String) -> Int? {
        Int(s) ?? ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "twelve": 12, "fifteen": 15, "twenty": 20, "thirty": 30, "forty": 40, "sixty": 60, "a": nil][s] ?? nil
    }
}

// MARK: - what comes next

/// Why something comes next. One plain sentence, to be shown as it is.
public struct LanguageWhy: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case due, weak, met, new, notLately, change, asked, first, enough, nothing, needs }
    public var kind: Kind
    /// "They're due today."
    public var words: String
    public init(_ kind: Kind, _ words: String) { self.kind = kind; self.words = words }
}

/// One thing to do: an activity, with its items. For a text or a talk the items are words to use in it.
public struct LanguageStep: Codable, Hashable, Sendable {
    public var activity: String
    public var items: [LanguageItem]
    public var minutes: Int
    public var why: LanguageWhy
    public var about: String?
    /// Below 0 easier than usual, above 0 harder.
    public var ease: Int

    public init(_ activity: String, _ items: [LanguageItem] = [], minutes: Int = 3, why: LanguageWhy = .init(.asked, "You asked for it."), about: String? = nil, ease: Int = 0) {
        self.activity = activity; self.items = items; self.minutes = minutes; self.why = why; self.about = about; self.ease = ease
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(try c.decode(String.self, forKey: .activity), c.each(.items), minutes: c.or(.minutes, 3), why: c.or(.why, .init(.asked, "")), about: try? c.decodeIfPresent(String.self, forKey: .about), ease: c.or(.ease, 0))
    }
}

/// The planner's answer: something to do, or why there's nothing.
public struct LanguagePlan: Hashable, Sendable {
    public let step: LanguageStep?
    public let why: LanguageWhy
}

public enum LanguagePlanner {
    /// How long one kind of thing goes on before something else has to come: rounds, and seconds.
    static let rounds = 3, stretch = 420.0
    /// New words on one day, unless more are asked for.
    static let newADay = 10

    /// The next thing to do.
    public static func next(_ s: LanguageStudy, wish: LanguageWish = LanguageWish(), at now: Date = Date(), calendar: Calendar = .current) -> LanguagePlan {
        let l = s.learner
        func rest(_ k: LanguageWhy.Kind, _ w: String) -> LanguagePlan { LanguagePlan(step: nil, why: .init(k, w)) }
        func isMeant(_ a: LanguageActivity, _ names: Set<String>) -> Bool { names.contains(a.id) || names.contains(a.family) }

        var wish = wish
        let able = wish.cannot.isEmpty ? s.possible : s.possible.filter { $0.missing(s.there.subtracting(wish.cannot)).isEmpty }
        let there = able.filter { !isMeant($0, wish.without) }
        // what they asked for before takes what they can't do now: then anything else will do
        if !wish.only.isEmpty, !there.contains(where: { isMeant($0, wish.only) }), s.possible.contains(where: { isMeant($0, wish.only) && !isMeant($0, wish.without) }) { wish.only = [] }
        let asked = there.filter { isMeant($0, wish.only) }
        if !wish.only.isEmpty, asked.isEmpty {
            // asked for something that can't be done here: say what's missing
            if let a = s.activities.first(where: { isMeant($0, wish.only) }) {
                let missing = a.missing(s.there).compactMap { $0.map(\.words).sorted().first }
                return rest(.needs, missing.isEmpty ? "“\(a.name)” is switched off." : "“\(a.name)” needs \(missing.joined(separator: " and ")).")
            }
            return rest(.nothing, "There's nothing like that here.")
        }
        // what's asked for may need new words shown first
        var acts = wish.only.isEmpty ? there : asked
        guard !s.possible.isEmpty else { return rest(.needs, "Nothing works here yet: it takes a word list or a language model.") }

        // what's down for later than now is from a clock that was wrong
        let done = l.done.filter { $0.at <= now.addingTimeInterval(3_600) }
        // the visit so far: rounds with less than half an hour between them
        var visit: [LanguageDone] = [], last = now
        for d in done.reversed() where !d.wasSkipped { guard last.timeIntervalSince(d.at) < 1_800 + d.seconds else { break }; visit.insert(d, at: 0); last = d.at }
        let family = visit.last?.family, run = Array(visit.reversed().prefix { $0.family == family })
        let isTired = run.count >= rounds || run.reduce(0) { $0 + $1.seconds } >= stretch
        if isTired, wish.only.isEmpty {
            let others = acts.filter { $0.family != family }
            acts = others
        }
        // falling words take a handful of words that are fading; with fewer they aren't offered, only answered
        let rain = acts.contains { $0.id == "rain" } ? DrillRain.waiting(s, at: now) : [], isRain = wish.only.contains("rain")
        if rain.count < DrillRain.least, !isRain { acts.removeAll { $0.id == "rain" } }
        // no time for the long ones
        if let m = wish.minutes, wish.only.isEmpty { let short = acts.filter { $0.least <= Double(m) * 60 }; if !short.isEmpty { acts = short } }

        let day = calendar.startOfDay(for: now), budget = Double(min(wish.minutes ?? 5, 5)) * 60
        let due = s.due(at: now), drills = acts.filter { $0.side != nil }
        /// Shown for the first time today, and not asked for since.
        func isFreshlyMet(_ m: LanguageMark) -> Bool { m.asked == 0 && m.recall.step == 0 && (day...now.addingTimeInterval(3_600)).contains(m.recall.asked ?? .distantPast) }
        // those they knew already weren't new
        let metToday = done.filter { d in d.at >= day && s.activities.contains { $0.id == d.activity && $0.isMeeting } }.reduce(0) { $0 + $1.count - $1.right }

        /// When each was last done: of two that ask for the same, the other one gets its turn.
        let turns = Dictionary(done.filter { !$0.wasSkipped }.map { ($0.activity, $0.at) }, uniquingKeysWith: max)
        /// Which of the activities asks for this side of this item best.
        func best(_ item: LanguageItem, _ side: LanguageSide) -> LanguageActivity? {
            let mine = drills.filter { $0.side == side && $0.takes.contains(item.kind) && $0.suits(item) }
            guard mine.count > 1 else { return mine.first }
            let m = l.mark(item, side), isFar = (m?.recall.step ?? 0) >= 2 || s.known(item, side, at: now).chance > 0.85
            let want = max(0, min(1, (isFar ? 1 : 0) + wish.ease))
            func order(_ a: LanguageActivity) -> (Int, Int, Date) { (abs(a.depth - want), a.isExtra && turns[a.id] == nil ? 1 : 0, turns[a.id] ?? .distantPast) }
            return mine.min { order($0) < order($1) }
        }

        struct Pick { var act: LanguageActivity; var items: [LanguageItem]; var score: Double; var why: LanguageWhy; var minutes: Double }
        var picks: [Pick] = []
        func fits(_ a: LanguageActivity) -> Int { max(3, min(12, Int(budget / a.seconds))) }
        func minutes(_ a: LanguageActivity, _ n: Int) -> Double { max(1, (Double(n) * a.seconds / 60).rounded()) }
        func add(_ a: LanguageActivity, _ items: [LanguageItem], _ score: Double, _ why: LanguageWhy) { picks.append(Pick(act: a, items: items, score: score, why: why, minutes: minutes(a, items.count))) }
        func by(_ all: [(LanguageItem, LanguageSide)]) -> [(LanguageActivity, [LanguageItem])] {
            var out: [String: [LanguageItem]] = [:], had: [String: Set<LanguageItem>] = [:]
            for (i, side) in all { if let a = best(i, side), had[a.id, default: []].insert(i).inserted { out[a.id, default: []].append(i) } }
            return drills.compactMap { a in out[a.id].map { (a, $0) } }
        }

        // what was just met is asked for right away
        var fresh: [(LanguageItem, LanguageSide)] = []
        for (i, sides) in l.marks { for (side, m) in sides where isFreshlyMet(m) { fresh.append((i, side)) } }
        let justMet = fresh.sorted { ($0.0.id, $0.1.rawValue) < ($1.0.id, $1.1.rawValue) }
        for (a, items) in by(justMet) {
            add(a, Array(items.prefix(fits(a))), 84, .init(.met, items.count == 1 ? "To see if the new one stayed." : "To see if the new ones stayed."))
        }
        // what has come back
        for (a, items) in by(due.map { ($0.item, $0.side) }) {
            let n = items.count, text = n == 1 ? "\(items[0].text) has come back." : "\(n) \(items.allSatisfy { $0.kind == .word } ? "words" : "things") have come back."
            add(a, Array(items.prefix(fits(a))), 50 + min(30, Double(n) * 3), .init(.due, text))
        }
        // what went wrong lately and isn't back yet, or has faded
        let waits = Set(due.map(\.item))
        var weak: [(item: LanguageItem, side: LanguageSide, times: Int)] = []
        let slips = Dictionary(grouping: l.slips.filter { now.timeIntervalSince($0.at) < 4 * 86_400 }, by: \.item)
        for (item, sides) in l.marks where !waits.contains(item) {
            for (side, m) in sides where m.asked > 0 && !(m.recall.asked.map { now.timeIntervalSince($0) < 3_600 * 3 } ?? false) {
                let times = slips[item]?.filter { $0.side == side }.count ?? 0
                if times > 1 || m.recall.step == nil && m.weight > 0 && s.known(item, side, at: now).chance < 0.6 { weak.append((item, side, times)) }
            }
        }
        weak.sort { ($1.times, $0.item.id, $0.side.rawValue) < ($0.times, $1.item.id, $1.side.rawValue) }
        for (a, items) in by(weak.map { ($0.item, $0.side) }) {
            let first = weak.first { $0.item == items[0] }!, n = items.count
            add(a, Array(items.prefix(fits(a))), 42 + min(16, Double(n) * 4),
                .init(.weak, first.times > 1 ? "\(first.item.text) went wrong \(first.times == 2 ? "twice" : "\(first.times) times")\(n > 1 ? ", and others are shaky" : "")." : n == 1 ? "\(items[0].text) may have faded." : "\(n) of them may have faded."))
        }
        if let a = acts.first(where: { $0.id == "rain" }), !rain.isEmpty, !picks.contains(where: { $0.act.id == a.id }) {
            // now and then instead of asking for them one by one
            let days = turns[a.id].map { max(0, now.timeIntervalSince($0) / 86_400) }
            add(a, Array(rain.prefix(12)), 50 + min(30, Double(rain.count) * 3) + (isRain || (days ?? 9) > 1.5 ? 3 : -30), .init(.weak, "\(rain.count) words are fading."))
        }
        // something new, less of it the more is waiting
        let isAskedNew = wish.new == true, room = isAskedNew ? 5 : min(5, newADay - metToday - due.count / 3)
        if wish.new != false, wish.ease >= 0 || due.isEmpty, room > 0 {
            for a in (isAskedNew ? there : acts).filter(\.isMeeting) {
                let items = s.fresh(a.takes, min(room, max(2, Int(budget / a.seconds / 2))), at: now)
                guard !items.isEmpty else { continue }
                let isFirst = l.marks.isEmpty || done.isEmpty && s.size < 12
                let tapped = items.filter { (l.mark($0)?.looked ?? 0) > 0 }
                add(a, items, isAskedNew ? 120 : isFirst ? 90 : due.isEmpty ? 56 : 44,
                    isAskedNew ? .init(.asked, "You asked for new words.") : isFirst ? .init(.first, "A first few words to begin with.")
                        : .init(.new, !tapped.isEmpty ? "You looked up \(tapped[0].text)\(tapped.count > 1 ? " and others" : "") while reading." : due.isEmpty ? "Nothing is waiting, so there's room for new ones." : "Only a few are waiting, so there's room for new ones."))
            }
        }
        // looked for once: it goes through the whole list
        lazy var newWords = s.fresh([.word], 5, at: now)
        // drills that have no words of their own waiting: characters and tones not begun yet, sides not tried yet
        for a in drills where !picks.contains(where: { $0.act.id == a.id }) {
            guard let side = a.side else { continue }
            // what can't be asked this way isn't offered this way
            func some(_ all: [LanguageItem], _ n: Int) -> [LanguageItem] { var out: [LanguageItem] = []; for i in all.filter(a.suits).prefix(n * 3) where out.count < n && a.task(i, s) != nil { out.append(i) }; return out }
            var items = some(s.fresh(a.takes.subtracting([.word]), 12, at: now), 4)
            if items.isEmpty, a.takes.contains(.word), side != .meaning {
                items = l.marks.filter { i, m in i.kind == .word && m[side] == nil && (m[.meaning]?.left(now) ?? 0) > 0.8 && (m[.meaning]?.asked ?? 0) > 0 }.map { ($0.value[.meaning]!.at, $0.key) }
                    .sorted { ($1.0, $0.1.id) < ($0.0, $1.1.id) }.map(\.1)
                items = some(items, 6)
            }
            guard !items.isEmpty, wish.new != false || a.takes.contains(.word) else { continue }
            let days = since(a.family, done, now)
            add(a, items, 34 + min(12, (days ?? 2.5) * 4), .init(.notLately, lately(days)))
        }
        // texts and talks
        for a in acts where a.isWhole && (!s.hasList || s.size >= a.from || !wish.only.isEmpty) {
            let days = since(a.family, done, now)
            var words = due.filter { $0.side == .meaning && $0.item.kind == .word }.prefix(3).map(\.item)
            if words.count < 3, wish.new != false, s.hasList { words += newWords.prefix(3 - words.count).filter { !words.contains($0) } }
            add(a, Array(words), 38 + min(26, (days ?? 2.5) * 6), .init(.notLately, lately(days)))
            picks[picks.count - 1].minutes = max(a.least / 60, min(8, Double(wish.minutes ?? 5)))
        }

        // asked for by name, and nothing is waiting there: any words they know will do
        if picks.isEmpty, !wish.only.isEmpty {
            for a in drills where a.takes.contains(.word) {
                let items = l.marks.filter { $0.key.kind == .word && a.suits($0.key) }.map { ($0.value[a.side!]?.at ?? .distantPast, $0.key) }.sorted { ($0.0, $0.1.id) < ($1.0, $1.1.id) }.prefix(fits(a)).map(\.1)
                add(a, items.isEmpty ? newWords.filter(a.suits) : items, 10, .init(.asked, "You asked for it."))
            }
            picks.removeAll { $0.items.isEmpty }
        }

        // how often it was done and put away lately
        for i in picks.indices {
            let f = picks[i].act.family
            picks[i].score -= 8 * Double(visit.filter { $0.family == f }.count)
            picks[i].score -= 25 * Double(done.filter { $0.wasSkipped && $0.activity == picks[i].act.id && now.timeIntervalSince($0.at) < 3 * 86_400 }.count)
            if wish.ease < 0, picks[i].act.depth > 0 { picks[i].score -= 10 }
            if picks[i].act.isExtra, picks[i].why.kind == .notLately, !done.contains(where: { $0.family == f && !$0.wasSkipped }) { picks[i].score -= 14 }
            if wish.about != nil, picks[i].act.isWhole { picks[i].score += 60 }
        }
        guard let p = picks.enumerated().max(by: { ($0.element.score, -$0.offset) < ($1.element.score, -$1.offset) })?.element else {
            if !due.isEmpty {
                let waits = "\(due.count) \(due.allSatisfy { $0.item.kind == .word } ? "word" : "thing")\(due.count == 1 ? " is" : "s are") still waiting."
                return isTired && wish.only.isEmpty ? rest(.enough, "That's enough of one kind for now. \(waits)") : rest(.nothing, "There's nothing else now. \(waits)")
            }
            if isTired, wish.only.isEmpty, acts.isEmpty { return rest(.enough, "That's enough of one kind for now.") }
            let n = l.back(in: 1, from: now, calendar: calendar)
            return rest(.nothing, n > 0 ? "All done for today. \(n) \(n == 1 ? "comes" : "come") back tomorrow." : "All done for today.")
        }
        // say what decided it
        var why = p.why
        if !wish.only.isEmpty, ![.due, .weak, .met].contains(why.kind) { why = .init(.asked, "You asked for it.") }
        else if isTired, let f = family, [.notLately, .new].contains(why.kind) { why = .init(.change, "Something else after \(rounded(run.reduce(0) { $0 + $1.seconds })) of \(f).") }
        let step = LanguageStep(p.act.id, p.items, minutes: Int(min(p.minutes, Double(max(1, wish.minutes ?? 60)))), why: why, about: p.act.isWhole ? wish.about : nil, ease: wish.ease)
        return LanguagePlan(step: step, why: why)
    }

    /// A whole visit: one step after the other, as if each went well, until the time is up.
    public static func visit(_ s: LanguageStudy, minutes: Int, wish: LanguageWish = LanguageWish(), at now: Date = Date(), calendar: Calendar = .current) -> [LanguageStep] {
        var s = s, out: [LanguageStep] = [], at = now, left = minutes
        while left > 0, out.count < 24 {
            var w = wish
            w.minutes = left
            guard let step = next(s, wish: w, at: at, calendar: calendar).step else { break }
            out.append(step)
            left -= max(1, step.minutes)
            at = at.addingTimeInterval(Double(max(1, step.minutes)) * 60)
            let a = s.activity(step.activity)
            let results = a?.isWhole == true ? [] : step.items.map { LanguageResult(step.activity, $0, a?.side ?? .meaning, a?.isMeeting == true ? .met : .right, at: at) }
            s.finish(step, results, seconds: Double(max(1, step.minutes)) * 60, at: at, calendar: calendar)
        }
        return out
    }

    /// Days since that kind of thing was last done; nil: never.
    private static func since(_ family: String, _ done: [LanguageDone], _ now: Date) -> Double? {
        done.last { $0.family == family && !$0.wasSkipped }.map { max(0, now.timeIntervalSince($0.at) / 86_400) }
    }
    private static func lately(_ days: Double?) -> String {
        guard let days else { return "You haven't tried this yet." }
        return days < 0.7 ? "For a change." : days < 1.5 ? "It's been a day." : "It's been \(Int(days.rounded())) days."
    }
    private static func rounded(_ seconds: Double) -> String { let m = max(1, Int((seconds / 60).rounded())); return m == 1 ? "a minute" : "\(m) minutes" }
}
