/*
 * JournalMonth.swift — a month of the journal on one page: the days written, how they were, who and
 * where came up, and a few of the owner's own sentences. All of it is counted and picked here. A
 * model may add a few words about it; what it says is checked for numbers nobody wrote.
 */

import Foundation

public struct JournalMonth: Equatable, Sendable {
    /// A person or a place an entry names.
    public struct Name: Hashable, Sendable {
        public enum Kind: Sendable { case person, place }
        public var name: String, kind: Kind
        public init(_ name: String, _ kind: Kind) { self.name = name; self.kind = kind }
    }

    /// The first of the month, and how many days it has.
    public let first: Date, length: Int
    /// "2026-12"
    public let key: String
    /// Oldest first.
    public let entries: [JournalEntry]
    /// The words written on each day.
    public let days: [Date: Int]
    public let words: Int
    /// 1 to 5, over the days that say.
    public let mood: Double?
    /// Mood, what else came back on three days or more, and the words.
    public let series: [JournalSeries]
    public let people: [JournalCounts.Topic], places: [JournalCounts.Topic]
    /// What else it was about.
    public let topics: [JournalCounts.Topic]
    /// The entries behind each of those names.
    public let about: [String: Set<UUID>]
    /// A few sentences as they were written, in order, each from another day.
    public let lines: [JournalEarlier.Line]
    public let photos: [Attachment]
    /// Changes with what was written: words about a month hold for as long as this is the same.
    public let stamp: String

    public static let wordsName = "Words"

    /// `names`: who and what is named in a text (the phone knows; there's nothing to do that with here).
    public init(_ month: Date, of all: [JournalEntry], calendar c: Calendar = .current, names: (String) -> [Name] = { _ in [] }) {
        let start = Self.first(of: c.startOfDay(for: month), c)
        first = start
        length = c.range(of: .day, in: .month, for: start)?.count ?? 30
        key = Self.key(start, c)
        let mine = all.filter { Self.first(of: JournalCounts.day($0.at, c), c) == start }.sorted { $0.at < $1.at }
        entries = mine
        days = mine.reduce(into: [:]) { $0[JournalCounts.day($1.at, c), default: 0] += max(1, $1.words) }
        words = mine.reduce(0) { $0 + $1.words }
        var s = JournalSeries.all(mine, calendar: c)
        let moods = s.first { $0.name == JournalSeries.mood }
        mood = moods?.average
        if !mine.isEmpty, !s.contains(where: { $0.name == Self.wordsName }) {
            s.append(.init(name: Self.wordsName, unit: "", chart: .columns, days: days.sorted { $0.key < $1.key }.map { .init(day: $0.key, value: Double($0.value)) }))
        }
        series = s

        // each name once an entry
        let named = Self.together(mine.map { e in Set(JournalEarlier.texts(e).flatMap(names)) })
        let who = Self.most(named, .person), places = Self.most(named, .place)
        let have = (who + places).map { Self.plain($0.name) }
        let rest = Array(JournalCounts(mine, calendar: c).topics.filter { t in
            let n = Self.plain(t.name)
            return !have.contains { $0 == n || $0.hasPrefix(n + " ") }   // it's there already, with a last name
        }.prefix(6))
        people = who; self.places = places; topics = rest
        var of: [String: Set<UUID>] = [:]
        for t in rest { of[t.name] = Set(mine.filter { $0.topics.contains(t.name) }.map(\.id)) }
        for (n, at) in named { of[n.name] = Set(at.map { mine[$0].id }) }
        about = of
        lines = Self.pick(mine, about: (who + places + rest).map(\.name), c)
        photos = mine.flatMap(\.photos)
        stamp = Self.stamp(mine)
    }

    // MARK: which months there are

    static func first(of d: Date, _ c: Calendar) -> Date { c.dateInterval(of: .month, for: d)?.start ?? d }

    static func key(_ d: Date, _ c: Calendar) -> String {
        let p = c.dateComponents([.year, .month], from: d)
        return String(format: "%04d-%02d", p.year ?? 0, p.month ?? 0)
    }

    /// The month an entry from then is in.
    public static func key(of at: Date, calendar c: Calendar = .current) -> String { key(JournalCounts.day(at, c), c) }

    /// This month and every one that was written in, newest first.
    public static func months(_ all: [JournalEntry], now: Date = Date(), calendar c: Calendar = .current) -> [Date] {
        Set(all.map { first(of: JournalCounts.day($0.at, c), c) } + [first(of: JournalCounts.day(now, c), c)]).sorted(by: >)
    }

    /// The one it opens on: this month, or the last one while this one has only begun.
    public static func opening(_ all: [JournalEntry], now: Date = Date(), calendar c: Calendar = .current) -> Date {
        let months = months(all, now: now, calendar: c), this = first(of: JournalCounts.day(now, c), c)
        let days = Set(all.map { JournalCounts.day($0.at, c) }.filter { $0 >= this })
        guard days.count < 3, let i = months.firstIndex(of: this), months.indices.contains(i + 1), let last = c.date(byAdding: .month, value: -1, to: this), months[i + 1] == last else { return this }
        return last
    }

    // MARK: who and where

    static func plain(_ s: String) -> String { s.lowercased().folding(options: .diacriticInsensitive, locale: nil) }

    /// Which of the entries each name is in. "Tom’s" is Tom, "Tom" is Tom Baker when there's only one,
    /// and what's a person here and a place there is what it is more often.
    static func together(_ found: [Set<Name>]) -> [Name: Set<Int>] {
        func clean(_ n: Name) -> Name? {
            var t = n.name.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            for end in ["'s", "’s"] where t.lowercased().hasSuffix(end) { t = String(t.dropLast(2)) }
            guard t.count > 1, let f = t.first(where: \.isLetter), !f.isLowercase else { return nil }
            return Name(t, n.kind)
        }
        let all = found.map { Set($0.compactMap(clean)) }
        let whole = Set(all.flatMap { $0 }.map(\.name))
        func full(_ t: String) -> String {
            let longer = whole.filter { $0.hasPrefix(t + " ") }
            return longer.count == 1 ? longer.first! : t
        }
        var n: [Name: Set<Int>] = [:]
        for (i, e) in all.enumerated() { for x in e { n[Name(full(x.name), x.kind), default: []].insert(i) } }
        for (x, at) in n where x.kind == .place {
            guard let other = n[Name(x.name, .person)] else { continue }
            let kind: Name.Kind = other.count >= at.count ? .person : .place
            n[Name(x.name, .person)] = nil; n[Name(x.name, .place)] = nil
            n[Name(x.name, kind)] = at.union(other)
        }
        return n
    }

    private static func most(_ n: [Name: Set<Int>], _ kind: Name.Kind) -> [JournalCounts.Topic] {
        let all = n.filter { $0.key.kind == kind }.map { JournalCounts.Topic(name: $0.key.name, count: $0.value.count) }
        return Array(all.sorted { ($0.count, $1.name) > ($1.count, $0.name) }.prefix(6))
    }

    // MARK: their own sentences

    /// Whole thoughts of a readable length, rather about what the month was about and from the days
    /// that stood out, one from each part of the month. Never from an entry that sounds serious.
    static func pick(_ entries: [JournalEntry], about: [String], _ c: Calendar, most: Int = 4) -> [JournalEarlier.Line] {
        let calm = entries.filter { !JournalReading.isWorrying(JournalEarlier.texts($0).joined(separator: "\n")) }
        let moods = calm.compactMap(\.mood), high = moods.max() ?? 0, low = moods.min() ?? 0
        let names = about.map { JournalEarlier.keys(JournalEarlier.words($0)) }.filter { !$0.isEmpty }
        var all: [(score: Double, day: Date, line: JournalEarlier.Line)] = []
        for e in calm {
            for l in JournalEarlier.lines(of: e) {
                let w = JournalEarlier.words(l.text), n = w.count
                // a script without spaces counts its characters
                let long = w.contains { $0.first.map(JournalEarlier.hasNoSpaces) ?? false } ? n / 2 : n
                guard (5...34).contains(long), l.text.count <= 220, !Remembering.isSecret(l.text) else { continue }
                let k = JournalEarlier.keys(w)
                var score = 1 - abs(Double(long) - 13) / 26
                score += 0.7 * Double(min(2, names.filter { $0.contains { x in k.contains { JournalEarlier.alike($0, x) } } }.count))
                if let m = e.mood, high > low, m == high || m == low { score += 0.8 }
                if l.text.hasSuffix("?") || l.text.hasSuffix(":") { score -= 0.6 }
                all.append((score, JournalCounts.day(e.at, c), l))
            }
        }
        all = all.enumerated().sorted { ($0.element.score, $1.offset) > ($1.element.score, $0.offset) }.map(\.element)
        func part(_ d: Date) -> Int { (c.component(.day, from: d) - 1) * most / 31 }
        var out: [(day: Date, line: JournalEarlier.Line)] = [], said = Set<[String]>()
        for apart in [true, false] {
            for x in all where out.count < most && !out.contains(where: { $0.day == x.day || apart && part($0.day) == part(x.day) }) && said.insert(JournalEarlier.words(x.line.text)).inserted {
                out.append((x.day, x.line))
            }
        }
        return out.map(\.line).sorted { $0.at < $1.at }
    }

    // MARK: a few words about it, by a model

    /// The same for the same entries, on every start of the app (`Hasher` isn't).
    static func stamp(_ entries: [JournalEntry]) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for e in entries { for b in "\(e.id)|\(e.mood ?? 0)|\(JournalEarlier.texts(e).joined(separator: "|"))\n".utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 } }
        return String(h, radix: 36)
    }

    /// There's enough to say something about.
    public var isWorthTelling: Bool { days.count >= 3 && words >= 60 }

    /// What a model may go by. `made`: "2 songs", "1 report".
    func facts(made: [String], letters: Int = 6000, date: (Date) -> String) -> String {
        let calm = entries.filter { !$0.text.isEmpty && !JournalReading.isWorrying(JournalEarlier.texts($0).joined(separator: "\n")) }
        let each = max(120, min(500, letters / max(1, calm.count)))
        func list(_ t: [JournalCounts.Topic]) -> String { t.map { "\($0.name) (\($0.count))" }.joined(separator: ", ") }
        var out = ["Days written: \(days.count)"]
        if let m = mood { out.append("Mood on average: \(JournalAsk.short((m * 10).rounded() / 10)) of 5") }
        for s in series where s.name != JournalSeries.mood && s.name != Self.wordsName {
            let n = s.days.filter { $0.value > 0 }.count
            out.append(s.chart == .dots ? "\(s.name): on \(n) days" : "\(s.name): \(JournalAsk.short((s.average * 10).rounded() / 10))\(s.unit.isEmpty ? "" : " \(s.unit)") on average")
        }
        if !people.isEmpty { out.append("People, by entries: \(list(people))") }
        if !places.isEmpty { out.append("Places, by entries: \(list(places))") }
        if !topics.isEmpty { out.append("Subjects, by entries: \(list(topics))") }
        if !made.isEmpty { out.append("Made: \(made.joined(separator: ", "))") }
        var room = letters
        var texts: [String] = []
        for e in calm {
            let t = "\(date(e.at)): \(e.text.prefix(each))"
            guard t.count <= room else { break }
            room -= t.count
            texts.append(t)
        }
        return out.joined(separator: "\n") + "\n\nEntries:\n" + texts.joined(separator: "\n")
    }

    public func prompt(made: [String], date: (Date) -> String) -> String {
        """
        Below is one month of someone's journal. Say what the month was about in two or three short, plain sentences, to them, as "you", in the language of the entries.
        Use only what stands below. Leave out numbers, or take them exactly as they are. No advice, no praise, no guesses about why, no heading.

        \(facts(made: made, date: date))
        """
    }

    /// The model's words, if they can stand on the page: at most three sentences, no number that isn't
    /// in what it was given, and none that speaks as if it were the owner.
    public func read(_ reply: String, made: [String], date: (Date) -> String) -> String? {
        let known = JournalReading.numbers(in: facts(made: made, date: date)).union([1])
        let plain = reply.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "\n", with: " ")
        guard !plain.contains("```"), !plain.hasPrefix("#") else { return nil }
        let good = Sentences.split(plain).filter { s in
            let w = s.split { !$0.isLetter && $0 != "'" && $0 != "’" }.map { $0.replacingOccurrences(of: "’", with: "'") }
            let isTheirs = w.contains { ["I", "I'm", "I've", "I'd", "I'll"].contains($0) || ["me", "my", "myself", "ich", "yo", "ik", "я"].contains($0.lowercased()) }
            return !isTheirs && !s.hasSuffix(":") && JournalReading.numbers(in: s).isSubset(of: known)
        }
        let out = good.prefix(3).joined(separator: " ")
        return (12...600).contains(out.count) ? out : nil
    }
}
