/*
 * LearnDays.swift — what's behind today's sheet on the Learn page: what happened each day (words met, stories, talks, photos),
 * and the page of all words known, bright where they're sure and faint where they're being lost. Also an exercise that
 * was left half done, so it goes on where it stopped.
 */

import Foundation

// MARK: - what happened

public struct LearnEvent: Codable, Hashable, Sendable, Identifiable {
    /// Open, so an exercise can bring a kind of its own.
    public struct What: RawRepresentable, Hashable, Codable, Sendable, ExpressibleByStringLiteral {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(stringLiteral value: String) { rawValue = value }
        public init(from d: Decoder) throws { rawValue = try d.singleValueContainer().decode(String.self) }
        public func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(rawValue) }
        public static let word: Self = "word"
        public static let story: Self = "story"
        public static let talk: Self = "talk"
        public static let photo: Self = "photo"
        /// An audio lesson: its script is in `text`.
        public static let lesson: Self = "lesson"
    }
    public var id: UUID
    public var what: What
    public var at: Date
    /// The word, or a story's, a talk's or a photo's title.
    public var title: String
    /// The same in the learner's own language.
    public var own: String
    /// Which of the words written like this it is.
    public var sense: String
    /// A story's text, a photo's words.
    public var text: String
    /// What was said in a talk.
    public var turns: [LanguageTurn]
    /// The one sentence of a talk that was put right.
    public var was: String
    public var now: String
    /// A photo's file, in the folder of the language.
    public var file: String
    /// A talk that was kept with the learner's voice; the recordings lie beside it.
    public var tape: DrillTalk?

    public init(id: UUID = UUID(), _ what: What, _ title: String, own: String = "", sense: String = "", text: String = "", turns: [LanguageTurn] = [], was: String = "", now: String = "", file: String = "", tape: DrillTalk? = nil, at: Date = Date()) {
        self.id = id; self.what = what; self.at = at; self.title = title; self.own = own; self.sense = sense; self.text = text; self.turns = turns
        self.was = was; self.now = now; self.file = file; self.tape = tape
    }
    private enum CodingKeys: String, CodingKey { case id, what, at, title, own, sense, text, turns, was, now, file, tape }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        what = try c.decode(What.self, forKey: .what); title = try c.decode(String.self, forKey: .title)
        id = c.or(.id, UUID()); at = c.or(.at, .distantPast); own = c.or(.own, ""); sense = c.or(.sense, ""); text = c.or(.text, "")
        turns = c.each(.turns); was = c.or(.was, ""); now = c.or(.now, ""); file = c.or(.file, "")
        tape = (try? c.decodeIfPresent(DrillTalk.self, forKey: .tape)) ?? nil
    }
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(what, forKey: .what); try c.encode(at, forKey: .at); try c.encode(title, forKey: .title)
        for (k, v) in [(CodingKeys.own, own), (.sense, sense), (.text, text), (.was, was), (.now, now), (.file, file)] where !v.isEmpty { try c.encode(v, forKey: k) }
        if !turns.isEmpty { try c.encode(turns, forKey: .turns) }
        try c.encodeIfPresent(tape, forKey: .tape)
    }

    public var item: LanguageItem { .word(title, of: sense) }
}

public struct LearnDay: Hashable, Sendable, Identifiable {
    public let start: Date
    /// A month that's over, all of it in one piece.
    public let isMonth: Bool
    public var events: [LearnEvent]
    public var id: Date { start }
}

/// Everything that happened in one language.
public struct LearnDays: Codable, Hashable, Sendable {
    public private(set) var events: [LearnEvent] = []
    public init() {}
    private enum CodingKeys: String, CodingKey { case events }
    public init(from d: Decoder) throws { events = try d.container(keyedBy: CodingKeys.self).each(.events) }

    /// A word is there once, on the day it was met; anything else as often as it happened.
    public mutating func add(_ e: LearnEvent) {
        guard !e.title.isEmpty else { return }
        if e.what == .word, events.contains(where: { $0.what == .word && $0.title == e.title && $0.sense == e.sense }) { return }
        if let i = events.firstIndex(where: { $0.id == e.id }) { events[i] = e } else { events.append(e) }
    }
    /// What came of a round: the words that were met in it.
    public mutating func add(_ results: [LanguageResult], _ s: LanguageStudy) {
        for r in results where r.how == .met && r.item.kind == .word {
            let w = s.word(r.item)
            add(LearnEvent(.word, r.item.text, own: w?.meaning ?? "", sense: r.item.of, at: r.at))
        }
    }
    public mutating func remove(_ id: UUID) { events.removeAll { $0.id == id } }

    /// The oldest first. The last weeks by day, what's before them by month.
    public func days(now: Date = Date(), calendar: Calendar = .current) -> [LearnDay] {
        let recent = calendar.date(byAdding: .day, value: -27, to: calendar.startOfDay(for: now)) ?? now
        let month = calendar.dateInterval(of: .month, for: now)?.start ?? now
        var all: [Date: LearnDay] = [:]
        for e in events.sorted(by: { ($0.at, $0.id.uuidString) < ($1.at, $1.id.uuidString) }) {
            let isMonth = e.at < recent && e.at < month
            let start = isMonth ? calendar.dateInterval(of: .month, for: e.at)?.start ?? e.at : calendar.startOfDay(for: e.at)
            // a month can begin on a day that has a place of its own
            let key = isMonth ? start.addingTimeInterval(-1) : start
            all[key, default: LearnDay(start: key, isMonth: isMonth, events: [])].events.append(e)
        }
        return all.values.sorted { $0.start < $1.start }
    }
}

// MARK: - the page of words

public struct LearnKept: Hashable, Sendable, Identifiable {
    public let item: LanguageItem
    public let reading: String
    public let meaning: String
    /// How sure it is, 0 to 1.
    public let how: Double
    /// They knew it once, and it's more likely gone than not.
    public let isFading: Bool
    public var id: LanguageItem { item }
    public init(_ item: LanguageItem, reading: String = "", meaning: String = "", how: Double, isFading: Bool = false) {
        self.item = item; self.reading = reading; self.meaning = meaning; self.how = how; self.isFading = isFading
    }

    /// They know it, as far as can be told, or are learning it.
    public static func has(_ i: LanguageItem, _ s: LanguageStudy, at now: Date = Date()) -> Bool { s.known(i, at: now).isKnown || isLearned(i, s) }
    /// It was taught or asked. Having stood in a text they read isn't enough.
    public static func isLearned(_ i: LanguageItem, _ s: LanguageStudy) -> Bool { s.learner.mark(i).map { $0.wasTaught || $0.asked > $0.missed } ?? false }

    /// All the words they know or knew, the most common first. Goes through the common ones until none of them is known any more: do it off the main thread.
    public static func all(_ s: LanguageStudy, most: Int = 12_000, at now: Date = Date()) -> [LearnKept] {
        var out: [LearnKept] = [], seen: Set<LanguageItem> = [], from = 1
        func add(_ w: LanguageWord?, _ i: LanguageItem, _ how: LanguageKnown) -> Bool {
            guard how.isKnown || isLearned(i, s) || (s.learner.mark(i)?.passed ?? 0) > 0 else { return false }
            out.append(LearnKept(i, reading: w?.reading ?? "", meaning: w?.meaning ?? "", how: how.chance, isFading: !how.isKnown))
            return true
        }
        if s.hasList, !s.level.isNew {
            while from <= s.words.ranked, out.count < most {
                let some = s.words.common(from: from, count: 250)
                guard !some.isEmpty else { break }
                var found = 0
                for w in some where seen.insert(w.item).inserted { if add(w, w.item, s.known(w.item, at: now)) { found += 1 } }
                from += some.count
                if found == 0 { break }
            }
        }
        // what they learned beside the common ones: those with a place first, then by day
        let rest = s.learner.marks.keys.filter { $0.kind == .word && !seen.contains($0) }.map { i in (i, s.word(i), s.learner.mark(i)?.at ?? .distantPast) }
        for (i, w, _) in rest.sorted(by: { ($0.1?.rank ?? .max, $0.2, $0.0.text) < ($1.1?.rank ?? .max, $1.2, $1.0.text) }) { _ = add(w, i, s.known(i, at: now)) }
        return out
    }
}

/// The page set in lines, so that only the ones that are seen have to be drawn.
public struct LearnRow: Hashable, Sendable, Identifiable {
    public struct Piece: Hashable, Sendable {
        /// Which word, in the list the page was made from.
        public let word: Int
        public let text: String
        public let x: Double
        public let width: Double
    }
    public let id: Int
    public var pieces: [Piece]

    /// The word at a place across the line.
    public func word(at x: Double) -> Int? { pieces.first { x >= $0.x && x < $0.x + $0.width }?.word ?? pieces.min { abs($0.x + $0.width / 2 - x) < abs($1.x + $1.width / 2 - x) }.flatMap { p in abs(p.x + p.width / 2 - x) < p.width / 2 + 24 ? p.word : nil } }

    /// Characters stand side by side without a gap, a word going on in the next line where it has to.
    public static func solid(_ words: [String], perLine: Int, cell: Double) -> [LearnRow] {
        var out: [LearnRow] = [], row: [Piece] = [], at = 0
        let most = max(1, perLine)
        for (i, w) in words.enumerated() {
            var rest = Substring(w)
            while !rest.isEmpty {
                let part = rest.prefix(most - at)
                row.append(Piece(word: i, text: String(part), x: Double(at) * cell, width: Double(part.count) * cell))
                at += part.count; rest = rest.dropFirst(part.count)
                if at == most { out.append(LearnRow(id: out.count, pieces: row)); row = []; at = 0 }
            }
        }
        if !row.isEmpty { out.append(LearnRow(id: out.count, pieces: row)) }
        return out
    }
    /// Words with a space between them, each whole.
    public static func spaced(_ words: [String], width: Double, gap: Double, measure: (String) -> Double) -> [LearnRow] {
        var out: [LearnRow] = [], row: [Piece] = [], x = 0.0
        for (i, w) in words.enumerated() {
            let long = measure(w)
            if !row.isEmpty, x + long > width { out.append(LearnRow(id: out.count, pieces: row)); row = []; x = 0 }
            row.append(Piece(word: i, text: w, x: x, width: long)); x += long + gap
        }
        if !row.isEmpty { out.append(LearnRow(id: out.count, pieces: row)) }
        return out
    }
}

// MARK: - find

/// What's typed into "Find": it goes through the days and the page of words.
public struct LearnFind: Hashable, Sendable {
    private let want: [String]
    public init(_ text: String) { want = Self.plain(text).split { $0.isWhitespace }.map(String.init) }
    public var isEmpty: Bool { want.isEmpty }

    static func plain(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased() }
    /// "yusan" finds yǔ sǎn, "umb" finds umbrella.
    private func fits(_ all: [String]) -> Bool {
        guard !want.isEmpty else { return true }
        let text = all.map(Self.plain).joined(separator: " "), tight = all.map { Self.plain($0).filter { !$0.isWhitespace } }
        return want.allSatisfy { w in
            text.hasPrefix(w) || text.contains(" " + w) || w.count > 2 && tight.contains { $0.hasPrefix(w) } || w.unicodeScalars.contains { $0.value >= 0x2E80 } && text.contains(w)
        }
    }
    public func fits(_ k: LearnKept) -> Bool { fits([k.item.text, k.reading, k.meaning]) }
    /// `day`: how the day is written, so "tuesday" and "14 dec" work too. `reading`: of a word.
    public func fits(_ e: LearnEvent, day: String = "", reading: String = "") -> Bool {
        fits([e.title, e.own, reading, e.what == .word ? "" : e.what.rawValue, day, e.what == .story || e.what == .photo ? e.text : "", e.now])
    }
}

// MARK: - half done

/// An exercise with the answers there are so far. It's written down after every answer.
public struct LearnRound: Codable, Hashable, Sendable {
    public var step: LanguageStep
    public var results: [LanguageResult]
    /// Seconds spent on it, without the time it lay there.
    public var seconds: Double
    public var at: Date
    /// Anything an exercise needs to go on: a story's text, what was said in a talk.
    public var kept: String

    public init(_ step: LanguageStep, results: [LanguageResult] = [], seconds: Double = 0, kept: String = "", at: Date = Date()) {
        self.step = step; self.results = results; self.seconds = seconds; self.kept = kept; self.at = at
    }
    private enum CodingKeys: String, CodingKey { case step, results, seconds, at, kept }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        step = try c.decode(LanguageStep.self, forKey: .step)
        results = c.each(.results); seconds = c.or(.seconds, 0); at = c.or(.at, .distantPast); kept = c.or(.kept, "")
    }

    /// The answer to a task. A second one to the same task is the one that counts less: the first stays.
    public mutating func take(_ r: LanguageResult) {
        if !results.contains(where: { $0.item == r.item && $0.side == r.side && $0.activity == r.activity }) { results.append(r) }
        seconds += min(60, max(0, r.seconds ?? 5)); at = r.at
    }
    public func isDone(_ t: LanguageTask) -> Bool { results.contains { $0.item == t.item && $0.activity == t.activity } }
    /// The first task without an answer.
    public func next(_ all: [LanguageTask]) -> Int? { all.firstIndex { !isDone($0) } }
    /// It goes on the same day, and for a while after midnight; later what was answered counts and the rest is left.
    public func isFresh(_ now: Date = Date(), calendar: Calendar = .current) -> Bool { calendar.isDate(at, inSameDayAs: now) || now.timeIntervalSince(at) < 6 * 3600 }
}
