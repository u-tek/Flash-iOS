/*
 * Journal.swift — what a journal entry holds, what a model may note down from it, and the counting.
 *
 * The model only reads and asks. Every number in a chart is one the user wrote (or tapped), and every
 * count, average and comparison is worked out here, never by the model.
 */

import Foundation

public struct JournalEntry: Codable, Identifiable, Hashable, Sendable {
    public struct Number: Codable, Hashable, Sendable {
        public var name: String, value: Double, unit: String
        public init(_ name: String, _ value: Double, _ unit: String = "") { self.name = name; self.value = value; self.unit = unit }
    }
    public struct Answer: Codable, Hashable, Sendable {
        public var question: String, answer: String
        public init(question: String, answer: String) { self.question = question; self.answer = answer }
    }

    public var id = UUID()
    public var at: Date
    public var text: String
    /// 1 (rough) to 5 (great), as the user picked it.
    public var mood: Int?
    public var numbers: [Number] = []
    /// Things done that day, without a number: "run", "gym".
    public var did: [String] = []
    public var topics: [String] = []
    public var debrief: [Answer] = []
    public var photos: [Attachment] = []

    public init(at: Date, text: String, mood: Int? = nil) { self.at = at; self.text = text; self.mood = mood }

    public var words: Int { text.split { $0.isWhitespace }.count }
}

// MARK: - Reading an entry

public enum JournalReading {
    public struct Notes: Equatable, Sendable {
        public var mood: Int?
        public var numbers: [JournalEntry.Number] = []
        public var did: [String] = []
        public var topics: [String] = []
        public var keep: [Remembered] = []
        public var questions: [String] = []
        /// the sentence the first question is about
        public var about: Int?
        public var needsCare = false
    }

    /// One line per thing, a form that small models keep to.
    public static func prompt(_ e: JournalEntry, today: String, names: [String], topics: [String], known: [Remembered]) -> String {
        """
        Note down what's in a journal entry, one thing per line, in these forms only:
        mood | 1 to 5 (1 rough, 3 okay, 5 great)
        number | what | amount | unit
        did | sport, hobby or habit, one word
        about | a person or subject, one or two words (at most 4 lines)
        keep | a fact that still matters in weeks | its day as YYYY-MM-DD, or - | 1 to 3
        ask | one short, warm question about their feelings or a choice they face | the first words of the sentence it's about

        Example, written on Monday 2026-03-02:
        "Slept six hours. Gym before work, then two teas and a long call with Tom. He's getting married on 12 June and wants me to be best man. Nervous about the speech."
        mood | 4
        number | Sleep | 6 | h
        number | Tea | 2 | cups
        did | Gym
        about | Tom
        about | Wedding
        keep | Tom's wedding, I'm best man | 2026-06-12 | 3
        ask | What would you want Tom to feel when you give that speech? | Nervous about the

        Leave out a line when the entry has nothing for it; a short entry may need only mood and ask. Only amounts and activities the entry says. No advice, no passwords or card numbers. Write in the entry's language.
        If they may hurt themselves, or someone is hurting them, write only: care
        \(names.isEmpty ? "" : "Use these names when they fit: \(names.prefix(12).joined(separator: ", ")).\n")\(topics.isEmpty ? "" : "Subjects so far: \(topics.prefix(12).joined(separator: ", ")).\n")Already known, so not again: \(known.isEmpty ? "-" : known.suffix(20).map(\.text).joined(separator: "; "))

        Today is \(today).
        The entry:
        \(e.text.prefix(6000))
        """
    }

    public static func read(_ reply: String, of entry: JournalEntry, names: [String] = [], topics: [String] = [], now: Date = Date()) -> Notes {
        var n = Notes()
        let said = Self.numbers(in: entry.text), bones = Set(entry.text.split { !$0.isLetter }.map { skeleton(String($0)) })
        for raw in reply.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: " -*•\t"))
            var p = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            let kind = p.removeFirst().lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " :."))
            guard let first = p.first, !first.isEmpty else {
                if kind == "care" { n.needsCare = true }
                continue
            }
            switch kind {
            case "care": n.needsCare = true
            case "mood": if let m = first.first?.wholeNumberValue, (1...5).contains(m) { n.mood = m }
            case "number":
                // an amount the entry doesn't say is made up
                guard p.count >= 2, let v = Double(p[1].replacingOccurrences(of: ",", with: ".")), v.isFinite, said.contains(where: { abs($0 - v) < 0.001 }) else { continue }
                let name = same(first, among: names)
                if name.count <= 24, !n.numbers.contains(where: { $0.name == name }) { n.numbers.append(.init(name, v, p.count > 2 ? unit(p[2]) : "")) }
            case "did":
                let name = same(first, among: names), b = skeleton(first)
                if name.count <= 24, !b.isEmpty, !Self.everyday.contains(b), bones.contains(where: { $0.hasPrefix(b) }), !n.did.contains(name) { n.did.append(name) }
            case "about":
                let t = same(first, among: topics)
                if t.count <= 24, n.topics.count < 4, !n.topics.contains(t) { n.topics.append(t) }
            case "keep":
                // small models sometimes leave the fact out and write only a day
                guard first.filter(\.isLetter).count >= 4 else { continue }
                n.keep += Remembering.read(p.prefix(3).joined(separator: " | "), now: now)
            case "ask":
                guard first.hasSuffix("?"), first.count <= 140, n.questions.count < 2 else { continue }
                n.questions.append(first)
                if n.questions.count == 1 { n.about = JournalText.about(first, quote: p.count > 1 ? p[1] : nil, in: entry.text) }
            default: continue
            }
        }
        if isWorrying(entry.text) { n.needsCare = true }
        if n.needsCare { n.questions = []; n.about = nil }
        return n
    }

    /// Verbs that say nothing about a habit.
    static let everyday = Set(["saw", "see", "watched", "watch", "eat", "ate", "went", "go", "said", "talked", "talk", "slept", "sleep", "called", "call", "met", "got", "had", "worked", "work", "snapped", "wrote", "felt", "thought", "came"].map(skeleton))

    /// "Runs" and "run" are the same thing as before; a new name starts with a capital.
    static func same(_ name: String, among known: [String]) -> String {
        func plain(_ s: String) -> String {
            let l = s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            return l.count > 3 && l.hasSuffix("s") && !l.hasSuffix("ss") ? String(l.dropLast()) : l
        }
        if let k = known.first(where: { plain($0) == plain(name) }) { return k }
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    static func unit(_ s: String) -> String {
        switch s.lowercased() {
        case "hours", "hour", "hrs", "hr": "h"
        case "minutes", "minute", "mins": "min"
        case "kilometres", "kilometers", "kms": "km"
        case "cups", "cup", "times", "time", "-", "none", "": ""
        default: String(s.prefix(8))
        }
    }

    /// A word without its vowels, so "ran", "run" and "running" meet.
    static func skeleton(_ w: String) -> String {
        let l = w.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        return String(l.prefix(1)) + l.dropFirst().filter { !"aeiou".contains($0) }
    }

    /// The amounts an entry says, in digits or in words: "7.5", "seven and a half", "an hour".
    static func numbers(in text: String) -> Set<Double> {
        var out: Set<Double> = []
        let t = text.lowercased()
        for m in t.matches(of: #/\d+(?:[.,]\d+)?/#) {
            if let v = Double(m.output.replacingOccurrences(of: ",", with: ".")) { out.insert(v) }
            if let v = Double(m.output.replacingOccurrences(of: ",", with: "")) { out.insert(v) } // 1,450
        }
        for m in t.matches(of: #/(\d+):(\d\d)/#) { if let h = Double(m.output.1), let s = Double(m.output.2) { out.insert(h + s / 60) } }
        let small = ["a": 1, "an": 1, "one": 1, "once": 1, "two": 2, "twice": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
                     "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90, "half": 0.5]
        let w = t.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        for (i, x) in w.enumerated() {
            guard let v = small[x] ?? Double(x) else { continue }
            out.insert(v)
            if v >= 20, i + 1 < w.count, let u = small[w[i + 1]], u < 10, u >= 1 { out.insert(v + u) }
            if w.dropFirst(i + 1).prefix(3).elementsEqual(["and", "a", "half"]) { out.insert(v + 0.5) }
            if x == "half", i + 2 < w.count, w[i + 1] == "an", w[i + 2] == "hour" { out.insert(30) }
        }
        return out
    }

    // MARK: when it's serious

    /// Words that need a person, whatever the model makes of them.
    public static func isWorrying(_ text: String) -> Bool {
        text.lowercased().replacingOccurrences(of: "’", with: "'").contains(#/kill myself|killing myself|suicid|end my life|ending my life|want to die|wanna die|hurt myself|hurting myself|harm myself|self[- ]harm|better off without me|don't want to (be here|live) any ?more|no reason to live/#)
    }

    /// Someone to talk to now, by country.
    public static func line(region: String?) -> (name: String, call: String?) {
        switch region {
        case "US", "CA": ("988 Lifeline", "988")
        case "GB", "IE": ("Samaritans", "116123")
        case "AU": ("Lifeline", "131114")
        case "NZ": ("1737", "1737")
        default: ("findahelpline.com", nil)
        }
    }
}

// MARK: - Counting

/// How many, how often and how long in a row. A day ends at four in the morning, so writing after
/// midnight still counts for the day it's about.
public struct JournalCounts: Equatable, Sendable {
    public var entries = 0, words = 0
    /// Days in a row up to today, or up to yesterday while today isn't written yet.
    public var run = 0
    public var longest = 0
    /// Days with an entry in a week, over the last four weeks (or since the first entry).
    public var perWeek = 0.0
    public var hours = [Int](repeating: 0, count: 24)
    /// Most written about first.
    public var topics: [Topic] = []
    public var wroteToday = false
    public struct Topic: Equatable, Sendable { public var name: String, count: Int }

    public static func day(_ d: Date, _ c: Calendar = .current) -> Date { c.startOfDay(for: d.addingTimeInterval(-4 * 3600)) }

    public init(_ all: [JournalEntry], now: Date = Date(), calendar c: Calendar = .current) {
        entries = all.count
        words = all.reduce(0) { $0 + $1.words }
        guard !all.isEmpty else { return }
        for e in all { hours[c.component(.hour, from: e.at)] += 1 }
        var n: [String: Int] = [:]
        for t in all.flatMap({ Set($0.topics) }) { n[t, default: 0] += 1 }
        topics = n.map { Topic(name: $0.key, count: $0.value) }.sorted { ($0.count, $1.name) > ($1.count, $0.name) }
        let days = Set(all.map { Self.day($0.at, c) }), today = Self.day(now, c)
        func before(_ d: Date, _ k: Int = 1) -> Date { c.date(byAdding: .day, value: -k, to: d) ?? d }
        wroteToday = days.contains(today)
        var d = wroteToday ? today : before(today)
        while days.contains(d) { run += 1; d = before(d) }
        var streak = 0, last: Date?
        for x in days.sorted() {
            streak = last.map { before(x) == $0 } == true ? streak + 1 : 1
            longest = max(longest, streak)
            last = x
        }
        let since = (c.dateComponents([.day], from: days.min() ?? today, to: today).day ?? 0) + 1, span = min(28, max(7, since))
        let from = before(today, span - 1)
        perWeek = (Double(days.filter { $0 >= from && $0 <= today }.count) * 7 / Double(span) * 10).rounded() / 10
    }
}

// MARK: - What it tracks

/// Something that comes back in the entries, day by day, and the chart that suits it.
public struct JournalSeries: Equatable, Sendable, Identifiable {
    public enum Chart: String, Sendable { case line, columns, dots }
    public struct Day: Equatable, Sendable { public var day: Date, value: Double }
    public var name: String, unit: String, chart: Chart
    public var days: [Day]
    public var id: String { name }
    public var average: Double { days.isEmpty ? 0 : days.reduce(0) { $0 + $1.value } / Double(days.count) }
    public static let mood = "Mood"

    /// Everything mentioned on three days or more, mood first, then by how often.
    public static func all(_ entries: [JournalEntry], calendar c: Calendar = .current) -> [JournalSeries] {
        let byDay = Dictionary(grouping: entries.sorted { $0.at < $1.at }) { JournalCounts.day($0.at, c) }, days = byDay.keys.sorted()
        var out: [JournalSeries] = []
        let moods = days.compactMap { d -> Day? in
            let m = byDay[d]!.compactMap(\.mood)
            return m.isEmpty ? nil : Day(day: d, value: Double(m.reduce(0, +)) / Double(m.count))
        }
        if !moods.isEmpty { out.append(.init(name: mood, unit: "", chart: .line, days: moods)) }
        var found: [JournalSeries] = []
        for name in Set(entries.flatMap { $0.numbers.map(\.name) }) {
            let units = entries.flatMap(\.numbers).filter { $0.name == name }.map(\.unit), u = Dictionary(grouping: units) { $0 }.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key ?? ""
            // counts and distances add up over a day; hours slept or a weight don't
            let adds = ["", "km", "min", "mi"].contains(u)
            let v = days.compactMap { d -> Day? in
                let x = byDay[d]!.flatMap(\.numbers).filter { $0.name == name && $0.unit == u }.map(\.value)
                return x.last.map { Day(day: d, value: adds ? x.reduce(0, +) : $0) }
            }
            // a number that hardly moves (a weight) needs a line; from zero up, it would look flat
            let lo = v.map(\.value).min() ?? 0, hi = v.map(\.value).max() ?? 0
            found.append(.init(name: name, unit: u, chart: hi > 0 && lo > 0 && (hi - lo) / hi < 0.25 && !adds ? .line : .columns, days: v))
        }
        for name in Set(entries.flatMap(\.did)) where !found.contains(where: { $0.name == name }) {
            found.append(.init(name: name, unit: "", chart: .dots, days: days.map { d in Day(day: d, value: byDay[d]!.contains { $0.did.contains(name) } ? 1 : 0) }))
        }
        func times(_ s: JournalSeries) -> Int { s.chart == .dots ? s.days.filter { $0.value > 0 }.count : s.days.count }
        return out + found.filter { times($0) >= 3 }.sorted { (times($0), $1.name) > (times($1), $0.name) }
    }
}

// MARK: - Asking it

public enum JournalAsk {
    /// What to work out for a question.
    public enum Plan: Equatable, Sendable { case compare(String, by: String), over(String, days: Int), find(String) }

    /// `marks`: the days it's made of.
    public struct Group: Equatable, Sendable { public var label: String, average: Double, days: Int, marks: [JournalSeries.Day] = [] }

    public static func prompt(_ question: String, names: [String], topics: [String]) -> String {
        """
        The user asks something about their journal. It tracks: \(names.joined(separator: ", ")). Subjects: \(topics.prefix(20).joined(separator: ", ")).
        Pick what to look up. Reply with one line, in one of these forms, with names from the lists:
        compare | what changes | what it may go with
        over | name | number of days
        find | a few words to look for in the entries

        Examples:
        Am I happier when I go to the gym? -> compare | Mood | Gym
        How much tea did I drink this month? -> over | Tea | 30
        What did Tom say about the wedding? -> find | Tom wedding

        \(question) ->
        """
    }

    public static func plan(_ reply: String, question: String, names: [String], topics: [String]) -> Plan {
        func known(_ s: String, _ list: [String]) -> String? { list.first { $0.lowercased() == JournalReading.same(s, among: list).lowercased() } }
        for l in reply.split(whereSeparator: \.isNewline) {
            let p = l.split(separator: "|").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " -*•`")) }
            guard p.count >= 2 else { continue }
            switch p[0].lowercased() {
            case "compare", "over": // small models mix the two up, but the names and days say which it is
                guard let a = known(p[1], names) else { continue }
                if p.count > 2, let b = known(p[2], names + topics), a != b { return .compare(a, by: b) }
                return .over(a, days: days(p.count > 2 ? p[2] : ""))
            case "find": return .find(p[1])
            default: continue
            }
        }
        // no usable line: go by the names in the question itself
        let bones = question.split { !$0.isLetter }.map { JournalReading.skeleton(String($0)) }
        let said = (names + topics).filter { n in let b = JournalReading.skeleton(n); return b.count > 1 && bones.contains { $0.hasPrefix(b) } }
        if let a = said.first(where: names.contains), let b = said.first(where: { $0 != a }) { return .compare(a, by: b) }
        if let a = said.first(where: names.contains) { return .over(a, days: 30) }
        return .find(question)
    }

    /// "90", "3 months", "a year".
    static func days(_ s: String) -> Int {
        let n = Int(s.drop { !$0.isNumber }.prefix { $0.isNumber }) ?? 1, l = s.lowercased()
        let d = l.contains("year") ? n * 365 : l.contains("month") ? n * 30 : l.contains("week") ? n * 7 : l.contains(where: \.isNumber) ? n : 30
        return min(730, max(7, d))
    }

    /// The days with more of one thing against the days with less, or with it against without it.
    /// Nil when either side has fewer than five days, which says nothing.
    public static func compare(_ what: String, by: String, in entries: [JournalEntry], health: JournalHealth = JournalHealth(), calendar c: Calendar = .current) -> [Group]? {
        let all = JournalSeries.all(entries, health: health, calendar: c)
        guard let a = all.first(where: { $0.name == what }) else { return nil }
        var with: [JournalSeries.Day] = [], without: [JournalSeries.Day] = [], labels = ("Without", "With")
        if let b = all.first(where: { $0.name == by }) {
            let v = Dictionary(b.days.map { ($0.day, $0.value) }) { $1 }
            if b.chart == .dots { labels = ("Without", by) } else {
                let s = b.days.map(\.value).sorted()
                guard let lo = s.first, let hi = s.last, lo < hi else { return nil }
                var cut = s[s.count / 2]
                if cut == lo { cut = s.first { $0 > lo } ?? hi }
                let most = s.last { $0 < cut } ?? lo, u = b.unit.isEmpty ? "" : " \(b.unit)"
                labels = (most == 0 ? "None" : "Up to \(short(most))\(u)", "\(short(cut))\(u) or more")
                for d in a.days { if let x = v[d.day] { if x >= cut { with.append(d) } else { without.append(d) } } }
            }
            if b.chart == .dots { for d in a.days { if let x = v[d.day] { if x > 0 { with.append(d) } else { without.append(d) } } } }
        } else {
            let on = Set(entries.filter { $0.topics.contains(by) }.map { JournalCounts.day($0.at, c) })
            guard !on.isEmpty else { return nil }
            labels = ("Other days", by)
            for d in a.days { if on.contains(d.day) { with.append(d) } else { without.append(d) } }
        }
        guard with.count >= 5, without.count >= 5 else { return nil }
        func mean(_ x: [JournalSeries.Day]) -> Double { x.reduce(0) { $0 + $1.value } / Double(x.count) }
        return [Group(label: labels.0, average: mean(without), days: without.count, marks: without), Group(label: labels.1, average: mean(with), days: with.count, marks: with)]
    }

    public static func short(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }

    /// The entries that fit a question best, newest first among equals.
    public static func fitting(_ entries: [JournalEntry], to question: String, most: Int = 6) -> [JournalEntry] {
        let w = Remembering.words(question)
        guard !w.isEmpty else { return [] }
        return entries.map { e -> (Int, JournalEntry) in
            let t = Remembering.words(e.text + " " + e.topics.joined(separator: " ") + " " + e.debrief.map(\.answer).joined(separator: " "))
            return (w.filter { x in t.contains { $0.hasPrefix(x) || (x.hasPrefix($0) && $0.count > 3) } }.count, e)
        }.filter { $0.0 > 0 }.sorted { ($0.0, $0.1.at) > ($1.0, $1.1.at) }.prefix(most).map(\.1)
    }

    /// The answer in words. The figures come from here; the model only says them.
    public static func answering(_ question: String, figures: String, entries: [JournalEntry], known: [Remembered], date: (Date) -> String) -> String {
        """
        Answer the user's question about their own journal, in their language, in one to three short sentences, as "you".
        Use only the figures and entries below, and never change a number. Things that go together aren't proof that one causes the other, so say "on days when". If it isn't in there, say so.
        \(figures.isEmpty ? "" : "\nFigures: \(figures)\n")
        Known: \(known.isEmpty ? "-" : known.map(\.text).joined(separator: "; "))

        Entries:
        \(entries.isEmpty ? "-" : entries.map { "\(date($0.at)): \($0.text.prefix(700))" }.joined(separator: "\n\n"))

        Question: \(question)
        """
    }
}

// MARK: - Before and after writing

public enum JournalQuestions {
    static let plain = ["What happened today?", "What’s on your mind?", "What was the best part of today?", "What did you find hard today?", "Who did you talk to today?", "What did you learn today?", "What do you want to remember about today?"]

    static func due(_ known: [Remembered], now: Date, calendar c: Calendar) -> Remembered? {
        known.filter { (-1...0).contains(Remembering.days(until: $0, from: now, calendar: c) ?? 99) && !$0.followedUp }.max { $0.weight < $1.weight }
    }

    /// What the page opens with when no model has written a better one: something that was due, or a plain one.
    public static func today(_ known: [Remembered], now: Date = Date(), calendar c: Calendar = .current) -> String {
        if let m = due(known, now: now, calendar: c) { return "\(m.text): how did it go?" }
        return plain[(c.ordinality(of: .day, in: .era, for: JournalCounts.day(now, c)) ?? 0) % plain.count]
    }

    /// Nil when nothing was due: the plain questions do then.
    public static func prompt(_ known: [Remembered], last: JournalEntry?, now: Date = Date(), calendar c: Calendar = .current) -> String? {
        guard let m = due(known, now: now, calendar: c), let n = Remembering.days(until: m, from: now, calendar: c) else { return nil }
        return """
        Write the one question that stands at the top of the user's empty journal page, 8 words at most, warm and plain, in their language. It asks how this went: \(m.text) (\(n == 0 ? "today" : "yesterday")).
        \(last.map { "Their last entry: \($0.text.prefix(400))\n" } ?? "")
        Examples: "Dentist (yesterday)" -> How was the dentist?
        "Tom's wedding, I'm best man (today)" -> How did your speech for Tom go?
        """
    }

    public static func read(_ reply: String) -> String? {
        let l = reply.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”*-")) } ?? ""
        return l.hasSuffix("?") && (6...80).contains(l.count) ? l : nil
    }

    /// The last thing it asks.
    public static func close(hour: Int) -> String { (4..<12).contains(hour) ? "What would make today a good day?" : "Anything to carry into tomorrow?" }
}

extension JournalEntry {
    /// The whole journal as one Markdown file, for the user to keep.
    public static func markdown(_ all: [JournalEntry], date: (Date) -> String) -> String {
        all.sorted { $0.at < $1.at }.map { e in
            var bits: [String] = []
            if let m = e.mood { bits.append("Mood \(m)/5") }
            bits += e.numbers.map { "\($0.name) \(JournalAsk.short($0.value))\($0.unit.isEmpty ? "" : " \($0.unit)")" } + e.did
            return (["## \(date(e.at))"] + (bits.isEmpty ? [] : ["*\(bits.joined(separator: " · "))*"]) + [e.text] + e.debrief.filter { !$0.answer.isEmpty }.map { "**\($0.question)**\n\($0.answer)" }).joined(separator: "\n\n")
        }.joined(separator: "\n\n") + "\n"
    }
}
