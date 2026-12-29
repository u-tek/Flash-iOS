/*
 * LanguageLearner.swift — what somebody knows of one language: each word and each side of it (meaning, sound,
 * writing, tone) with how sure that is, from every sign there is, and what was done, read and talked about.
 * Nobody types any of it in. Old signs fade, so what wasn't seen for long comes back as unsure. When a missed
 * word comes back is decided by the same `Recall` the quizzes use. It's one small file per language, readable
 * by any later version, to export and to delete.
 */

import Foundation

// MARK: - signs

/// Something that says whether a side of an item is known.
public struct LanguageSign: Hashable, Sendable {
    public enum What: Hashable, Sendable {
        /// An answer. `guess`: how likely it's right without knowing, 0.25 for one of four.
        case right(guess: Double), wrong
        /// Nearly: the right sounds with a wrong tone, a letter missing.
        case almost
        /// Only after a look at the answer or a hint.
        case helped
        /// It was shown for the first time, to be learned.
        case met
        /// They said they know it, or don't.
        case claimed(Bool)
        /// Tapped in a text to see what it means.
        case lookedUp
        /// Read, without looking it up.
        case readPast
        /// Used rightly in a talk, by themselves.
        case used
        /// Another word stood where this one belonged.
        case misused
    }
    public var item: LanguageItem
    public var side: LanguageSide
    public var what: What
    /// It took long.
    public var isSlow: Bool
    /// The word's place by how common it is, when there is one.
    public var rank: Int?

    public init(_ item: LanguageItem, _ side: LanguageSide = .meaning, _ what: What, isSlow: Bool = false, rank: Int? = nil) {
        self.item = item; self.side = side; self.what = what; self.isSlow = isSlow; self.rank = rank
    }
}

/// What the signs have come to for one side of one item.
public struct LanguageMark: Codable, Hashable, Sendable {
    /// For knowing it (above 0) or against, as log-odds, on the day of the last sign.
    public private(set) var weight = 0.0
    public private(set) var at: Date
    /// Days until half of that has faded.
    public private(set) var holds = 5.0
    public private(set) var asked = 0
    public private(set) var missed = 0
    public private(set) var looked = 0
    /// Read without being looked up.
    public private(set) var passed = 0
    /// The part of the weight that comes from answers and talks, not from texts.
    private var answers = 0.0
    public private(set) var recall = Recall()
    public private(set) var rank: Int?
    /// They were shown it before they knew it, so knowing it now says nothing about words that common.
    public private(set) var wasTaught = false

    init(at: Date) { self.at = at }

    private enum CodingKeys: String, CodingKey { case weight = "w", at = "t", holds = "h", asked = "n", missed = "x", looked = "l", passed = "p", answers = "a", recall = "r", rank = "k", wasTaught = "g" }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        at = Date(timeIntervalSince1970: c.or(.at, 0.0))
        weight = c.or(.weight, 0.0); holds = max(1, c.or(.holds, 5.0)); asked = c.or(.asked, 0); missed = c.or(.missed, 0); looked = c.or(.looked, 0)
        passed = c.or(.passed, 0); answers = c.or(.answers, asked > 0 ? weight : 0)
        recall = c.or(.recall, Recall()); rank = try? c.decodeIfPresent(Int.self, forKey: .rank)
        wasTaught = c.or(.wasTaught, false)
    }
    /// Short names and only what's there: a few thousand of these are in one file.
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode((weight * 100).rounded() / 100, forKey: .weight)
        try c.encode(Int(at.timeIntervalSince1970), forKey: .at)
        if holds != 5 { try c.encode((holds * 10).rounded() / 10, forKey: .holds) }
        if asked > 0 { try c.encode(asked, forKey: .asked) }
        if missed > 0 { try c.encode(missed, forKey: .missed) }
        if looked > 0 { try c.encode(looked, forKey: .looked) }
        if passed > 0 { try c.encode(passed, forKey: .passed) }
        if answers != 0 || asked > 0 { try c.encode((answers * 100).rounded() / 100, forKey: .answers) }
        if recall != Recall() { try c.encode(recall, forKey: .recall) }
        try c.encodeIfPresent(rank, forKey: .rank)
        if wasTaught { try c.encode(true, forKey: .wasTaught) }
    }

    /// They said they know it, and nothing has spoken against that: also from somebody who says so easily, it isn't shown as new again.
    var isClaimed: Bool { asked == 0 && holds >= 60 && weight > 0 }

    /// Whether it's to be asked again. What was last asked later than now was asked by a clock that was wrong: its day might never come.
    func isBack(_ now: Date) -> Bool { recall.isDue(now) || wasAskedLater(than: now) }
    private func wasAskedLater(than now: Date) -> Bool { recall.step != nil && recall.asked.map { $0 > now.addingTimeInterval(86_400) } ?? false }

    /// What's left of it by now.
    func left(_ now: Date) -> Double { weight * pow(2, -max(0, now.timeIntervalSince(at)) / 86_400 / holds) }
    /// What answers and talks still say about how far they are. That fades slowly: a word that's gone again was known once, and
    /// whoever comes back after a year isn't at the beginning.
    func says(_ now: Date) -> Double { answers * lasts(now) }
    func lasts(_ now: Date) -> Double { pow(2, -max(0, now.timeIntervalSince(at)) / 86_400 / max(Self.halfLevel, holds)) }
    static let halfLevel = 365.0
    /// What was done with it in texts: looked up, unless enough speaks for its being known by now.
    var text: LanguageTally.Text { looked > 0 && weight < 0 ? .tapped : passed > 0 ? .past : .none }

    /// `fooled`: how often this person says they know a word that doesn't exist. `taps`: how often they tap one they don't know.
    mutating func take(_ s: LanguageSign, at now: Date, fooled: Double, taps: Double, calendar: Calendar) {
        if wasAskedLater(than: now) { recall = Recall().answered(false, at: now.addingTimeInterval(-86_400), calendar: calendar) }
        let days = max(0, now.timeIntervalSince(at) / 86_400), before = left(now), said = says(now)
        var add = 0.0, most = 5.0
        func odds(_ known: Double, _ not: Double) -> Double { log(known / not) }
        switch s.what {
        case .right(let guess): add = odds(0.92, min(0.9, max(0.03, guess))) * (s.isSlow ? 0.5 : 1)
        case .almost: add = 0.5
        case .helped: add = -0.8
        case .wrong: add = odds(0.08, 0.9)
        case .met: break
        case .claimed(true): add = odds(0.96, min(0.9, max(0.04, fooled)))
        case .claimed(false): add = odds(0.04, 0.96)
        case .lookedUp: add = odds(0.1, 0.8)
        case .readPast: add = odds(0.94, 1 - min(0.9, taps)); most = max(1.5, add)
        case .used: add = odds(0.6, 0.06)
        case .misused: add = -0.9
        }
        // reading a page twice in a day isn't knowing it twice as well
        if s.what == .readPast { if days < 0.5, weight > 0 { add = 0 }; if before >= most { add = 0 } }
        weight = min(5, max(-5, min(before + add, max(most, before))))
        answers = [.readPast, .lookedUp].contains(s.what) ? said : min(5, max(-5, said + add))
        // what's still right after a while holds for longer
        switch s.what {
        case .right, .used: holds = min(400, max(holds * (s.isSlow ? 1.2 : 1.6), min(days, 200) * 2.5))
        case .readPast, .almost: holds = min(400, max(holds, min(days, 100) * 1.2))
        case .claimed(true): holds = max(holds, 60)
        case .wrong, .helped, .lookedUp, .misused: holds = max(4, holds * 0.5)
        case .met, .claimed(false): break
        }
        switch s.what {
        case .right, .almost, .used: if s.what != .used { asked += 1 }; recall = recall.answered(true, at: now, calendar: calendar)
        case .wrong, .helped: asked += 1; missed += 1; wasTaught = true; recall = recall.answered(false, at: now, calendar: calendar)
        case .met: wasTaught = true; recall = recall.answered(false, at: now, calendar: calendar)
        case .claimed(true): recall = Recall(); wasTaught = false
        case .lookedUp: looked += 1; if recall.asked != nil { recall = recall.answered(false, at: now, calendar: calendar) }
        case .misused: if recall.asked != nil { recall = recall.answered(false, at: now, calendar: calendar) }
        case .readPast: passed += 1
        case .claimed(false): break
        }
        if let r = s.rank { rank = r }
        at = now
    }
}

/// How well something is known, now.
public struct LanguageKnown: Hashable, Sendable {
    /// How likely it's known, 0 to 1.
    public let chance: Double
    /// How much of that stands on their own answers and reading, 0 to 1; the rest is guessed from how common it is.
    public let sure: Double
    public var isKnown: Bool { chance >= 0.5 }
}

// MARK: - what was done

/// One round of something, as it's remembered.
public struct LanguageDone: Codable, Hashable, Sendable {
    public var activity: String
    public var family: String
    public var at: Date
    public var seconds: Double
    public var count: Int
    public var right: Int
    /// It was offered and put away.
    public var wasSkipped: Bool
    public init(_ activity: String, family: String, at: Date, seconds: Double, count: Int = 0, right: Int = 0, wasSkipped: Bool = false) {
        self.activity = activity; self.family = family; self.at = at; self.seconds = seconds; self.count = count; self.right = right; self.wasSkipped = wasSkipped
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(try c.decode(String.self, forKey: .activity), family: c.or(.family, ""), at: c.or(.at, .distantPast), seconds: c.or(.seconds, 0), count: c.or(.count, 0),
                  right: c.or(.right, 0), wasSkipped: c.or(.wasSkipped, false))
    }
}

/// What went wrong, and how.
public struct LanguageSlip: Codable, Hashable, Sendable {
    public var item: LanguageItem
    public var side: LanguageSide
    public var said: String
    public var want: String
    public var at: Date
    public init(_ item: LanguageItem, _ side: LanguageSide, said: String = "", want: String = "", at: Date) {
        self.item = item; self.side = side; self.said = said; self.want = want; self.at = at
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(try c.decode(LanguageItem.self, forKey: .item), c.or(.side, .meaning), said: c.or(.said, ""), want: c.or(.want, ""), at: c.or(.at, .distantPast))
    }
}

/// A text that was read or a talk that was had: only its title.
public struct LanguageTopic: Codable, Hashable, Sendable {
    public var title: String
    public var wasTalk: Bool
    public var at: Date
    public init(_ title: String, wasTalk: Bool, at: Date) { self.title = title; self.wasTalk = wasTalk; self.at = at }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(c.or(.title, ""), wasTalk: c.or(.wasTalk, false), at: c.or(.at, .distantPast))
    }
}

/// Something the teacher noted about the learner, who can read and delete it.
public struct LanguageNote: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var text: String
    public var at: Date
    public init(id: UUID = UUID(), _ text: String, at: Date) { self.id = id; self.text = text; self.at = at }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(id: c.or(.id, UUID()), try c.decode(String.self, forKey: .text), at: c.or(.at, .distantPast))
    }
}

// MARK: - the learner

public struct LanguageLearner: Hashable, Sendable {
    /// The pack's id.
    public let language: String
    public private(set) var marks: [LanguageItem: [LanguageSide: LanguageMark]] = [:]
    /// The newest last.
    public private(set) var done: [LanguageDone] = []
    public private(set) var slips: [LanguageSlip] = []
    public private(set) var topics: [LanguageTopic] = []
    public private(set) var notes: [LanguageNote] = []
    /// Words they looked up that no dictionary here has, with what a translator or a model said.
    public private(set) var found: [LanguageWord] = []
    /// Where words were met, the newest last.
    public private(set) var met: [LanguageItem: [WordsMet]] = [:]
    /// Sentences of theirs that were put right, the newest last.
    public private(set) var mended: [DrillMended] = []
    /// How long they usually take for one item of an activity.
    public private(set) var pace: [String: Double] = [:]
    /// Activities they don't want: "write".
    public var without: Set<String> = []
    /// When the start was gone through or skipped; nil: not yet.
    public private(set) var started: Date?
    /// Made-up words they were shown, and how many of those they "knew".
    public private(set) var madeUp = 0
    public private(set) var fooled = 0
    /// How often they tap a word they don't know, worked out from what they read.
    var taps = LanguageTally.usualTaps

    public init(_ language: String) { self.language = language }

    /// How likely they say yes to a word they don't know.
    var guesses: Double { (Double(fooled) + 0.4) / (Double(madeUp) + 4) }

    // MARK: taking in what happened

    public mutating func take(_ signs: [LanguageSign], at now: Date = Date(), calendar: Calendar = .current) {
        for s in signs {
            var m = marks[s.item]?[s.side] ?? LanguageMark(at: now)
            m.take(s, at: now, fooled: guesses, taps: taps, calendar: calendar)
            marks[s.item, default: [:]][s.side] = m
        }
    }

    /// One answer in an exercise. `guess`: how likely it's right without knowing.
    public mutating func take(_ r: LanguageResult, guess: Double = 0.05, rank: Int? = nil, calendar: Calendar = .current) {
        guard r.how != .skipped else { return }
        let what: LanguageSign.What = switch r.how {
        case .met: .met
        case .right: .right(guess: guess)
        case .almost: .almost
        case .helped: .helped
        case .wrong: .wrong
        case .known: .claimed(true)
        case .skipped: .readPast
        }
        var isSlow = false
        if let s = r.seconds, s > 0, r.how != .met {
            if let usual = pace[r.activity] { isSlow = s > max(4, usual * 2.2) }
            pace[r.activity] = pace[r.activity].map { $0 * 0.85 + min(s, $0 * 3) * 0.15 } ?? s
        }
        take([LanguageSign(r.item, r.side, what, isSlow: isSlow, rank: rank)], at: r.at, calendar: calendar)
        if [.wrong, .almost].contains(r.how) {
            slips.append(LanguageSlip(r.item, r.side, said: String((r.said ?? "").prefix(80)), want: String((r.want ?? "").prefix(80)), at: r.at))
            slips = slips.suffix(40)
        }
    }

    /// The start, gone through or skipped.
    public mutating func take(_ s: LanguageStart, at now: Date = Date(), calendar: Calendar = .current) {
        started = now
        madeUp += s.answers.filter(\.ask.isMadeUp).count
        fooled += s.answers.filter { $0.ask.isMadeUp && $0.isKnown }.count
        take(s.answers.filter { !$0.ask.isMadeUp }.map { LanguageSign($0.ask.word.item, .meaning, .claimed($0.isKnown), rank: $0.ask.word.rank) }, at: now, calendar: calendar)
    }

    /// A round is over, or was put away.
    public mutating func finished(_ d: LanguageDone) { done = (done + [d]).suffix(300) }
    public mutating func talkedAbout(_ t: LanguageTopic) { if !t.title.isEmpty { topics = (topics.filter { $0.title != t.title } + [t]).suffix(20) } }

    /// Keeps what a translator or a model said a word means, so it can be learned like any other.
    public mutating func found(_ w: LanguageWord) {
        found.removeAll { $0.text == w.text && $0.sense == w.sense }
        found = (found + [w]).suffix(2_000)
    }

    // MARK: notes

    static let mostNotes = 30

    /// Keeps a short note. Nil: it isn't one to keep (too long, a number or a password, or it's there already).
    @discardableResult
    public mutating func note(_ text: String, at now: Date = Date()) -> LanguageNote? {
        let t = text.trimmingCharacters(in: CharacterSet(charactersIn: " \n\t\"“”*-•"))
        guard (3...140).contains(t.count), !Remembering.isSecret(t), !notes.contains(where: { $0.text == t }) else { return nil }
        let n = LanguageNote(t, at: now)
        // the same thing said again takes the old one's place
        notes.removeAll { Remembering.alike($0.text, t) }
        notes = (notes + [n]).suffix(Self.mostNotes)
        return n
    }

    public mutating func forget(note id: UUID) { notes.removeAll { $0.id == id } }

    /// Forgets the notes some words are about. Gives back what's gone.
    @discardableResult
    public mutating func forgetNotes(about words: String) -> [String] {
        let w = Remembering.words(words)
        let gone = notes.filter { n in n.text.lowercased().contains(words.lowercased()) || !w.isEmpty && w.isSubset(of: Remembering.words(n.text)) }
        notes.removeAll { n in gone.contains { $0.id == n.id } }
        return gone.map(\.text)
    }

    /// Where a word was met: the last three places are kept.
    public mutating func met(_ item: LanguageItem, _ m: WordsMet) {
        met[item] = ((met[item] ?? []).filter { !($0.place == m.place && $0.of == m.of && $0.sentence == m.sentence) } + [m]).suffix(3)
        // the words met longest ago go first
        if met.count > 3_000, let old = met.min(by: { ($0.value.last?.at ?? .distantPast, $0.key.id) < ($1.value.last?.at ?? .distantPast, $1.key.id) }) { met[old.key] = nil }
    }
    /// A chat or a story is gone: so is what was kept from it.
    public mutating func forgetMet(of id: String) {
        guard !id.isEmpty else { return }
        met = met.mapValues { $0.filter { $0.of != id } }.filter { !$0.value.isEmpty }
    }

    static let mostMended = 60

    /// Keeps a sentence of theirs and how it's right. `isPrivate`: from a sealed chat, the journal or a companion, where nothing is kept.
    public mutating func mended(_ said: String, better: String, isPrivate: Bool, at now: Date = Date()) {
        let a = said.trimmingCharacters(in: .whitespacesAndNewlines), b = better.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isPrivate, (3...80).contains(a.count), (3...80).contains(b.count), LanguageText.bare(a) != LanguageText.bare(b), !Remembering.isSecret(a), !Remembering.isSecret(b) else { return }
        mended = (mended.filter { $0.said != a && $0.better != b } + [DrillMended(said: a, better: b, at: now)]).suffix(Self.mostMended)
    }
    public mutating func forget(mended id: UUID) { if let m = mended.first(where: { $0.id == id }) { forget(m.item) }; mended.removeAll { $0.id == id } }

    /// Everything about one item: what they know of it, where it was met, what went wrong.
    public mutating func forget(_ item: LanguageItem) { marks[item] = nil; met[item] = nil; slips.removeAll { $0.item == item }; found.removeAll { $0.item == item } }

    // MARK: asking it

    public func mark(_ item: LanguageItem, _ side: LanguageSide = .meaning) -> LanguageMark? { marks[item]?[side] }

    /// How far they are, by the words of `side` seen so far. `most`: how many words the language's list has.
    public func level(_ side: LanguageSide = .meaning, most: Int, at now: Date = Date()) -> LanguageLevel { measured(side, .init(max(2, most)), at: now).level }

    func measured(_ side: LanguageSide, _ sizes: LanguageGauge.Sizes, at now: Date) -> (level: LanguageLevel, taps: Double) {
        var seen = LanguageTally(), learned: [Int] = []
        // in order, so the same learner gives the same number to the last digit
        for m in marks.values.compactMap({ $0[side] }).filter({ $0.rank != nil }).sorted(by: { ($0.rank!, $0.at, $0.weight) < ($1.rank!, $1.at, $1.weight) }) {
            // a word learned here was one they didn't know: a word more, not a sign of others like it
            if m.wasTaught { seen.add(m.rank!, odds: min(m.says(now), -2), .none, share: m.lasts(now)); if m.left(now) > 0.3 { learned.append(m.rank!) } }
            else if m.text != .none { seen.add(m.rank!, odds: m.says(now), m.text, share: pow(2, -max(0, now.timeIntervalSince(m.at)) / 86_400 / LanguageMark.halfLevel)) }
            else if abs(m.says(now)) > 0.1 { seen.add(m.rank!, odds: m.says(now), .none) }
        }
        return seen.level(sizes, learned: learned)
    }

    /// How much of what's known by its meaning is known by this side too.
    func share(_ side: LanguageSide, at now: Date) -> Double {
        guard side != .meaning else { return 1 }
        let usual: Double = side == .sound ? 0.7 : side == .writing ? 0.1 : 0.4
        var known = usual * 6, all = 6.0
        for (_, sides) in marks {
            guard let m = sides[side], sides[.meaning].map({ $0.left(now) > 0 }) ?? true, m.asked > 0 else { continue }
            all += 1; if m.left(now) > 0 { known += 1 }
        }
        return known / all
    }

    /// How likely a word of a text is known when nobody can say how common it is: by how many they read past and how many they tapped.
    var passed: Double {
        var past = 0.0, tapped = 0.0
        for (item, sides) in marks where item.kind == .word {
            guard let m = sides[.meaning], m.rank == nil else { continue }
            if m.looked > 0 { tapped += 1 } else if m.weight > 0 { past += 1 }
        }
        return min(0.9, max(0.06, (past * 0.95 + 0.5) / (past + tapped * 2 + 12)))
    }

    public struct Due: Hashable, Sendable { public let item: LanguageItem, side: LanguageSide, since: Date }

    /// What has come back, the longest waiting first.
    public func due(_ now: Date = Date()) -> [Due] {
        marks.flatMap { item, sides in sides.compactMap { side, m in m.isBack(now) ? m.recall.due.map { Due(item: item, side: side, since: $0) } : nil } }
            .sorted { ($0.since, $0.item.id, $0.side.rawValue) < ($1.since, $1.item.id, $1.side.rawValue) }
    }

    /// How many come back on a day: 0 is today, with everything that waits already.
    public func back(in days: Int, from now: Date = Date(), calendar: Calendar = .current) -> Int {
        guard let from = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: now)), let to = calendar.date(byAdding: .day, value: 1, to: from) else { return 0 }
        return marks.values.reduce(0) { $0 + $1.values.filter { m in m.recall.due.map { $0 < to && (days == 0 || $0 >= from) } ?? false }.count }
    }

    /// Lets go of what has faded to nothing, so the file stays small.
    public mutating func tidy(_ now: Date = Date()) {
        marks = marks.compactMapValues { sides in
            let kept = sides.filter { $0.value.recall.step != nil || abs($0.value.left(now)) > 0.15 || $0.value.looked > 1 && now.timeIntervalSince($0.value.at) < 90 * 86_400 }
            return kept.isEmpty ? nil : kept
        }
        // a sentence of theirs is asked for a few times, and then it has done its work
        mended.removeAll { m in now.timeIntervalSince(m.at) > 120 * 86_400 }
        let left = Set(mended.map(\.item))
        marks = marks.filter { $0.key.kind != .sentence || $0.value[.use] == nil || left.contains($0.key) }
        slips.removeAll { $0.item.kind == .sentence && $0.side == .use && !left.contains($0.item) }
    }
}

// MARK: - its file

extension LanguageLearner: Codable {
    private enum CodingKeys: String, CodingKey { case version, language, marks, done, slips, topics, notes, found, pace, without, started, madeUp, fooled, taps, met, mended }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(try c.decode(String.self, forKey: .language))
        for (id, sides) in c.or(.marks, [String: Kept<[String: Kept<LanguageMark>]>]()) {
            guard let item = LanguageItem(id: id), let sides = sides.value else { continue }
            let read = Dictionary(uniqueKeysWithValues: sides.compactMap { k, m in m.value.map { (LanguageSide(rawValue: k), $0) } })
            if !read.isEmpty { marks[item] = read }
        }
        for (id, all) in c.or(.met, [String: Kept<[Kept<WordsMet>]>]()) {
            guard let item = LanguageItem(id: id), let all = all.value?.compactMap(\.value), !all.isEmpty else { continue }
            met[item] = all
        }
        done = c.each(.done); slips = c.each(.slips); topics = c.each(.topics); notes = c.each(.notes); found = c.each(.found); mended = c.each(.mended)
        pace = c.or(.pace, [:]); without = c.or(.without, []); started = try? c.decodeIfPresent(Date.self, forKey: .started)
        madeUp = c.or(.madeUp, 0); fooled = c.or(.fooled, 0); taps = c.or(.taps, LanguageTally.usualTaps)
    }

    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(Self.version, forKey: .version)
        try c.encode(language, forKey: .language)
        try c.encode(Dictionary(uniqueKeysWithValues: marks.map { ($0.key.id, Dictionary(uniqueKeysWithValues: $0.value.map { ($0.key.rawValue, $0.value) })) }), forKey: .marks)
        if !mended.isEmpty { try c.encode(mended, forKey: .mended) }
        if !met.isEmpty { try c.encode(Dictionary(uniqueKeysWithValues: met.map { ($0.key.id, $0.value) }), forKey: .met) }
        try c.encode(done, forKey: .done); try c.encode(slips, forKey: .slips); try c.encode(topics, forKey: .topics); try c.encode(notes, forKey: .notes)
        try c.encode(found, forKey: .found); try c.encode(pace, forKey: .pace); try c.encode(without.sorted(), forKey: .without)
        try c.encodeIfPresent(started, forKey: .started); try c.encode(madeUp, forKey: .madeUp); try c.encode(fooled, forKey: .fooled); try c.encode(taps, forKey: .taps)
    }

    /// One more whenever a later version keeps something this one would lose.
    static let version = 1

    /// What goes in its file, and what an export is: the same bytes for the same learner.
    public func data() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try e.encode(self)
    }
    public static func read(_ d: Data) throws -> LanguageLearner { try JSONDecoder().decode(LanguageLearner.self, from: d) }
}

/// Where the learners' files are: a folder with one for each language.
public struct LanguageFiles: Sendable {
    public let folder: URL
    public init(_ folder: URL) { self.folder = folder }

    public func file(_ language: String) -> URL { folder.appendingPathComponent("language-" + language.filter { $0.isLetter || $0.isNumber || $0 == "-" } + ".json") }

    /// Nil: there's none yet. One that isn't whole is put aside under another name, never written over. Throws when it's there but
    /// can't be opened now, as on a locked phone: then nothing may be written either, or all of it would be gone.
    public func read(_ language: String) throws -> LanguageLearner? {
        let f = file(language)
        guard FileManager.default.fileExists(atPath: f.path) else { return nil }
        let d = try Data(contentsOf: f)
        guard let l = try? LanguageLearner.read(d) else { try keep(d, f, Self.asides[0]); try FileManager.default.removeItem(at: f); return nil }
        // from a later version: what this one doesn't know would be lost with the next writing
        struct Version: Decodable { var version: Int? }
        if let v = (try? JSONDecoder().decode(Version.self, from: d))?.version, v > LanguageLearner.version { try keep(d, f, Self.asides[1]) }
        return l
    }
    private static let asides = ["unreadable", "newer"]
    private func keep(_ d: Data, _ f: URL, _ name: String) throws { try d.write(to: f.appendingPathExtension(name), options: .atomic) }
    public func write(_ l: LanguageLearner) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try l.data().write(to: file(l.language), options: .atomic)
    }
    public func delete(_ language: String) {
        try? FileManager.default.removeItem(at: file(language))
        for a in Self.asides { try? FileManager.default.removeItem(at: file(language).appendingPathExtension(a)) }
    }
    /// The languages there's a file for.
    public var all: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix("language-") && $0.hasSuffix(".json") }
            .compactMap { n in (try? Data(contentsOf: folder.appendingPathComponent(n))).flatMap { try? LanguageLearner.read($0) }?.language }.sorted()
    }
}
