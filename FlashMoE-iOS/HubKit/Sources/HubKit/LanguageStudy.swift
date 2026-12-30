/*
 * LanguageStudy.swift — a language, its words, what the learner knows of it and what this phone can do, all in
 * one value. Pages, the planner and the teacher ask this one. Nothing in it knows about pages.
 */

import Foundation

public struct LanguageStudy: Sendable {
    public let pack: LanguagePack
    /// The dictionary, with what the learner found where it has nothing.
    public private(set) var words: any LanguageLexicon
    public private(set) var learner: LanguageLearner
    /// What's there: of the language, of its data, of the phone.
    public private(set) var there: Set<LanguageNeed>
    public let activities: [LanguageActivity]
    /// The learner's own language: "en"
    public let own: String
    /// Things to learn besides words, in the order they should come: characters, pairs of tones.
    public var ahead: [LanguageItem]
    /// Cuts text of a language without spaces nobody has a dictionary for.
    public var tokens: (@Sendable (String) -> [String])?
    /// Which language a text is in ("en"), as the phone can tell. Only asked where no list of words can say.
    public var tells: (@Sendable (String) -> String?)?
    public private(set) var level: LanguageLevel
    private let lexicon: any LanguageLexicon
    private let sizes: LanguageGauge.Sizes
    private var shares: [LanguageSide: Double] = [:]
    /// How likely a word no list has a place for is known.
    private var unlisted = 0.06
    private var counted = 0

    /// `phone`: what this phone can do now (`.voice`, `.microphone`, `.listener`, `.model`, `.finger`) and which
    /// parts of the data are on it (`.strokes`, `.texts`). That there are words is seen from `words` itself.
    public init(_ pack: LanguagePack, words: any LanguageLexicon = LanguageWordList(), learner: LanguageLearner? = nil, phone: Set<LanguageNeed> = [], own: String = "en",
                activities: [LanguageActivity] = LanguageActivity.all, ahead: [LanguageItem] = [], now: Date = Date()) {
        self.pack = pack; self.own = own; self.activities = activities; self.ahead = ahead
        let l = learner ?? LanguageLearner(pack.id)
        self.learner = l; lexicon = words; sizes = .init(words)
        self.words = LanguageBoth(first: words, second: LanguageWordList(l.found))
        var has = pack.has.union(phone)
        if words.longest > 0 || !l.found.isEmpty { has.insert(.words) }
        there = has
        level = LanguageLevel(LanguageGauge(sizes), sizes, seen: 0)
        recount(now)
    }

    private mutating func recount(_ now: Date) {
        let m = learner.measured(.meaning, sizes, at: now)
        level = m.level; learner.taps = m.taps
        shares = [.meaning: 1]
        for s in Set(activities.compactMap(\.side)) { shares[s] = learner.share(s, at: now) }
        unlisted = hasList ? 0.06 : learner.passed
        counted = hasList ? 0 : learner.marks.keys.filter { $0.kind == .word && known($0, at: now).isKnown }.count
    }

    /// There's a list that says how common words are, so there's a level and a text can be measured.
    public var hasList: Bool { lexicon.ranked >= 20 }
    /// How many words they know: by the list, or counted one by one where there's none.
    public var size: Int { hasList ? level.words : counted }

    /// Changes what's known of the learner, and works out again how far they are.
    public mutating func change(at now: Date = Date(), _ f: (inout LanguageLearner) -> Void) {
        let found = learner.found
        f(&learner)
        if learner.found != found { words = LanguageBoth(first: lexicon, second: LanguageWordList(learner.found)); if !learner.found.isEmpty { there.insert(.words) } }
        recount(now)
    }

    // MARK: words

    public func word(_ item: LanguageItem) -> LanguageWord? { words.entry(item) }

    /// How a word sounds, as it's written: its reading, or the word itself where the spelling says it all. Empty: nobody knows.
    func sounds(_ w: LanguageWord) -> String { w.reading.isEmpty && pack.aid == nil ? w.text : w.reading }

    /// Whether they know it, now.
    public func known(_ item: LanguageItem, _ side: LanguageSide = .meaning, at now: Date = Date()) -> LanguageKnown {
        let rank = item.kind == .word ? words.entry(item)?.rank : nil
        // somebody new isn't taken to know the commonest words just because most learners do
        let usual = rank.map { level.isNew ? min(0.3, level.known($0)) : level.known($0) } ?? unlisted
        let before = min(0.99, max(0.01, usual * (shares[side] ?? 0.4)))
        let own = learner.mark(item, side)?.left(now) ?? 0
        return LanguageKnown(chance: 1 / (1 + (1 - before) / before * exp(-own)), sure: min(1, abs(own) / 3))
    }

    /// A text cut into words. `with`: words that count as known whatever the learner knows (a scene's phrases, new ones).
    public func pieces(_ text: String, with: [String] = []) -> [LanguagePiece] {
        // where words have spaces, a phrase is its words: "por favor"
        let more = pack.hasSpaces ? with + with.flatMap { $0.split { !$0.isLetter && $0 != "'" && $0 != "-" }.map(String.init) } : with
        return LanguageText.pieces(text, pack, words, names: pack.names + more, tokens: tokens)
    }

    /// Whether a text is in the language, more or less.
    public func isInLanguage(_ text: String) -> Bool {
        let letters = text.filter(\.isLetter)
        guard !letters.isEmpty else { return false }
        guard letters.filter(pack.way.has).count * 10 >= letters.count * 6 else { return false }
        // two languages with the same letters: by the words, where there's a list of them
        guard hasList else { return letters.count < 20 || !isOwn(text) }
        guard pack.way.has("a") else { return true }
        let all = pieces(text, with: pack.always).filter { $0.isWord && !$0.isName }
        return all.isEmpty || all.filter { $0.base != nil }.count * 10 >= all.count * 4
    }

    /// A small model asked for Spanish may well answer in English. That it's some other language than the pack's isn't held against a
    /// text: a rare one is taken for its neighbour.
    private func isOwn(_ text: String) -> Bool {
        func short(_ c: String) -> Substring { c.lowercased().prefix { $0 != "-" && $0 != "_" } }
        return short(own) != short(pack.id) && tells?(text).map { short($0) == short(own) } ?? false
    }

    /// How a text fits: which of its words aren't known yet.
    public func fit(_ text: String, with: [String] = [], at now: Date = Date()) -> LanguageFit {
        let p = pieces(text, with: pack.always + with), all = p.filter(\.isWord)
        var known: [String: Bool] = [:], unknown: [String] = []
        for w in all where !w.isName {
            let t = w.base ?? LanguageText.fold(w.text)
            if known[t] == nil { known[t] = isKnown(t, now); if known[t] == false { unknown.append(w.text) } }
        }
        let out = all.filter { !$0.isName && known[$0.base ?? LanguageText.fold($0.text)] == false }.count
        return LanguageFit(pieces: p, words: all.count, outside: out, unknown: unknown, isMeasured: hasList)
    }

    private func isKnown(_ t: String, _ now: Date) -> Bool {
        if known(.word(t), at: now).isKnown { return true }
        // without spaces, a word made of words that are known reads itself: 车 and 站
        guard !pack.hasSpaces, (2...4).contains(t.count) else { return false }
        let c = Array(t)
        return (1..<c.count).contains { i in [String(c[..<i]), String(c[i...])].allSatisfy { words.has($0) && known(.word($0), at: now).chance >= 0.6 } }
    }

    /// The words they know, the most common first: what a model is told it may use.
    public func knownWords(most: Int, at now: Date = Date()) -> [String] {
        var out: [String] = [], from = 1
        while out.count < most, from <= words.ranked, from < 12_000 {
            let some = words.common(from: from, count: 300)
            guard !some.isEmpty else { break }
            let hits = some.filter { known($0.item, at: now).isKnown }
            out += hits.map(\.text); from += some.count
            if hits.isEmpty { break }
        }
        // and the ones no list has a place for
        out += learner.found.filter { $0.rank == nil && known($0.item, at: now).isKnown }.map(\.text)
        var had = Set<String>()
        return Array(out.filter { had.insert($0).inserted }.prefix(most))
    }

    /// What to learn next: first the words they looked up themselves, then the most common they don't know,
    /// or what stands `ahead` for other kinds.
    public func fresh(_ kinds: Set<LanguageItem.Kind>, _ count: Int, at now: Date = Date()) -> [LanguageItem] {
        guard count > 0 else { return [] }
        func isNew(_ i: LanguageItem) -> Bool { let m = learner.marks[i]; return m?.values.contains { $0.recall.asked != nil } != true && m?[.meaning]?.isClaimed != true && (m?[.meaning]?.weight ?? 0) < 2 }
        var out = (ahead + (kinds.contains(.sentence) ? sentencesToAsk(at: now) : [])).filter { kinds.contains($0.kind) && $0.kind != .word && isNew($0) }.prefix(count).map { $0 }
        guard kinds.contains(.word) else { return out }
        // rare words that were looked up once are left alone: they may never be seen again
        let far = max(1500, level.words * 5)
        let looked = learner.marks.compactMap { item, sides -> (LanguageItem, LanguageMark)? in
            guard item.kind == .word, let m = sides[.meaning], m.looked > 0, isNew(item), let w = word(item), !w.meanings.isEmpty, m.looked > 1 || (w.rank ?? 0) <= far else { return nil }
            return (item, m)
        }.sorted { ($1.1.looked, $1.1.at, $0.0.id) < ($0.1.looked, $0.1.at, $1.0.id) }
        out += looked.prefix(count - out.count).map(\.0)
        // what a model or a translator gave to begin with, where no list has anything
        for w in learner.found where out.count < count && w.rank == nil && !w.meanings.isEmpty && learner.marks[w.item] == nil && !out.contains(w.item) { out.append(w.item) }
        var from = 1
        while out.count < count, from <= words.ranked, from < 12_000 {
            let some = words.common(from: from, count: 200)
            guard !some.isEmpty else { break }
            for w in some where out.count < count && !w.meanings.isEmpty && !out.contains(w.item) && isNew(w.item) && known(w.item, at: now).chance < 0.5 { out.append(w.item) }
            from += some.count
        }
        return out
    }

    // MARK: activities

    /// What has come back and can be asked here: characters to write don't wait where nothing can be written.
    public func due(at now: Date = Date()) -> [LanguageLearner.Due] {
        let can = possible
        return learner.due(now).filter { d in can.contains { $0.side == d.side && $0.takes.contains(d.item.kind) } }
    }

    /// What can be done here, on this phone, now, in the order of the list.
    public var possible: [LanguageActivity] { activities.filter { $0.missing(there).isEmpty } }

    /// Whether that one can be, also without some of what's there. Nil: this language has none like it.
    public func can(_ id: String, without: Set<LanguageNeed> = []) -> Bool? {
        guard let missing = activities.first(where: { $0.id == id })?.missing(there.subtracting(without)) else { return nil }
        return missing.contains { !$0.isDisjoint(with: [.characters, .tones, .accents]) } ? nil : missing.isEmpty
    }

    /// By its id or what else it's called.
    public func activity(_ name: String) -> LanguageActivity? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return activities.first { $0.id == n } ?? activities.first { $0.name.lowercased() == n || $0.called.contains(n) || $0.family == n }
    }

    /// "8 words from memory"
    public func line(_ step: LanguageStep) -> String { activity(step.activity)?.line(step) ?? step.activity }

    /// An activity with words somebody chose. Of those only what can be asked this way; nil: it can't be done here, or with none of them.
    public func step(_ name: String, words chosen: [String], about: String? = nil) -> LanguageStep? {
        guard let a = activity(name), a.missing(there).isEmpty else { return nil }
        var items: [LanguageItem] = []
        for t in chosen {
            var mine: [LanguageItem] = []
            if a.takes.contains(.word) { if let w = words.entries(t).first { mine = [w.item] } else if a.isWhole { mine = [.word(t)] } }
            if mine.isEmpty, a.takes.contains(.character) { mine = t.filter(pack.way.has).map { LanguageItem(.character, String($0)) } }
            if mine.isEmpty, a.takes.contains(.tone), LanguageReading.looksLikeOne(t, pack) { mine = [LanguageItem(.tone, t)] }
            // sentences, and kinds that came later: as they stand
            if mine.isEmpty { mine = a.takes.subtracting([.word, .character, .tone]).map(\.rawValue).sorted().map { LanguageItem(.init(rawValue: $0), t) }.filter { a.task($0, self) != nil }.prefix(1).map { $0 } }
            for i in mine where !items.contains(i) && (a.isWhole || a.task(i, self) != nil) { items.append(i) }
        }
        guard !items.isEmpty || a.isWhole else { return nil }
        return LanguageStep(a.id, items, minutes: max(1, Int((max(a.isWhole ? a.least : 0, Double(items.count) * a.seconds) / 60).rounded())), about: about)
    }

    /// The items of a step as tasks, without those that can't be asked this way.
    public func tasks(_ step: LanguageStep) -> [LanguageTask] { activity(step.activity).map { a in step.items.compactMap { a.task($0, self) } } ?? [] }

    /// Takes an answer back in.
    public mutating func take(_ results: [LanguageResult], calendar: Calendar = .current) {
        guard let now = results.map(\.at).max() else { return }
        let all = results.map { r in (r, activity(r.activity)?.guess ?? 0.1, r.item.kind == .word ? word(r.item)?.rank : nil) }
        change(at: now) { l in for (r, guess, rank) in all { l.take(r, guess: guess, rank: rank, calendar: calendar) } }
    }

    /// A round is over: its answers, and that it was done. Of a text or a talk, `about` is what it was about.
    public mutating func finish(_ step: LanguageStep, _ results: [LanguageResult] = [], seconds: Double, about: String? = nil, at now: Date = Date(), calendar: Calendar = .current) {
        let a = activity(step.activity), family = a?.family ?? step.activity
        take(results, calendar: calendar)
        change(at: now) { l in
            l.finished(LanguageDone(step.activity, family: family, at: now, seconds: seconds, count: results.count, right: results.filter(\.isRight).count))
            if a?.isWhole == true, let t = about ?? step.about { l.talkedAbout(LanguageTopic(String(t.prefix(80)), wasTalk: family == "talking", at: now)) }
        }
    }

    /// It was offered and put away. After a few of those it's offered less.
    public mutating func skip(_ step: LanguageStep, at now: Date = Date()) {
        let family = activity(step.activity)?.family ?? step.activity
        change(at: now) { $0.finished(LanguageDone(step.activity, family: family, at: now, seconds: 0, wasSkipped: true)) }
    }

    // MARK: texts and talks as signs

    /// A text was read up to the character `end` (nil: all of it); `looked`: the words that were tapped.
    public mutating func read(_ text: String, looked: [String] = [], upTo end: Int? = nil, at now: Date = Date(), calendar: Calendar = .current) {
        let taps = Set(looked.map(LanguageText.fold))
        var had = Set<String>(), signs: [LanguageSign] = []
        for p in pieces(text) where p.isWord && !p.isName && p.range.upperBound <= (end ?? .max) {
            let wasTapped = taps.contains(LanguageText.fold(p.text)) || taps.contains(p.base ?? "")
            // what the dictionary doesn't have says nothing when it's read past; without one, every word does
            guard let t = p.base ?? (wasTapped || !hasList && pack.hasSpaces ? LanguageText.fold(p.text) : nil), had.insert(t).inserted, case let item = word(.word(t))?.item ?? .word(t) else { continue }
            signs.append(LanguageSign(item, .meaning, wasTapped ? .lookedUp : .readPast, rank: word(item)?.rank))
        }
        change(at: now) { $0.take(signs, at: now, calendar: calendar) }
    }

    /// Something they said or wrote in the language. `better`: the repaired sentence, when it was repaired.
    public mutating func said(_ text: String, better: String? = nil, wasSpoken: Bool = false, at now: Date = Date(), calendar: Calendar = .current) {
        func bases(_ s: String) -> [String] { pieces(s).filter { $0.isWord && !$0.isName }.compactMap { $0.base ?? (!hasList && pack.hasSpaces ? LanguageText.fold($0.text) : nil) } }
        let mine = bases(text), right = better.map(bases) ?? mine, kept = Set(right)
        var had = Set<String>(), signs: [LanguageSign] = []
        for w in mine where kept.contains(w) && had.insert(w).inserted {
            let item = word(.word(w))?.item ?? .word(w), rank = word(item)?.rank
            signs.append(LanguageSign(item, .meaning, .used, rank: rank))
            if wasSpoken { signs.append(LanguageSign(item, .sound, .used, rank: rank)) }
        }
        for w in right where !Set(mine).contains(w) && had.insert(w).inserted {
            let item = word(.word(w))?.item ?? .word(w)
            signs.append(LanguageSign(item, .meaning, .misused, rank: word(item)?.rank))
        }
        change(at: now) { $0.take(signs, at: now, calendar: calendar) }
    }
}

/// How a text fits a learner.
public struct LanguageFit: Hashable, Sendable {
    public let pieces: [LanguagePiece]
    public let words: Int
    /// How many of them are outside what they know, each time they stand there.
    public let outside: Int
    /// Those, each once, as they stand in the text: to mark, so they can be tapped.
    public let unknown: [String]
    /// False: there's no list to measure it by, so what's unknown is only what nobody has seen them know.
    public let isMeasured: Bool
    /// 0.95 is one in twenty not known: about right for reading.
    public var share: Double { words == 0 ? 1 : 1 - Double(outside) / Double(words) }
}
