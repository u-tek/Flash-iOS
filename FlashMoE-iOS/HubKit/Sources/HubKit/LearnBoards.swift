/*
 * LearnBoards.swift — what the larger exercises of the Learn page keep and decide, without any page: a story with its one
 * question, a talk in a scene, the gap made from a mistake, a character with strokes missing, a word without its accent.
 * Whatever a model says about a story is held against the story: a question whose answer doesn't stand in it isn't asked.
 */

import Foundation

// MARK: - a story

public struct LearnStory: Codable, Hashable, Sendable {
    public enum From: String, Codable, Sendable { case made, pasted }
    /// The same when it goes on another day: what's in the column, and where a word was met.
    public var id = UUID()
    public var text: String
    public var title: String
    /// The title in the learner's language.
    public var own: String
    /// One question about it, its answer, both in the learner's language, and the words of the story that say so.
    public var question: String
    public var answer: String
    public var quote: String
    public var from: From
    /// Words that were tapped, and those of them that were kept.
    public var looked: [String]
    public var page: Int
    /// The question was asked, and how it went.
    public var isAsked: Bool

    public init(_ text: String, title: String = "", own: String = "", question: String = "", answer: String = "", quote: String = "", from: From = .made) {
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = title; self.own = own; self.question = question; self.answer = answer; self.quote = quote; self.from = from
        looked = []; page = 0; isAsked = false
    }
    private enum CodingKeys: String, CodingKey { case id, text, title, own, question, answer, quote, from, looked, page, isAsked }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(try c.decode(String.self, forKey: .text), title: c.or(.title, ""), own: c.or(.own, ""), question: c.or(.question, ""), answer: c.or(.answer, ""), quote: c.or(.quote, ""), from: c.or(.from, .made))
        id = c.or(.id, id)
        looked = c.or(.looked, []); page = max(0, c.or(.page, 0)); isAsked = c.or(.isAsked, false)
    }

    public var hasQuestion: Bool { !question.isEmpty && !answer.isEmpty }

    /// What the learner takes in of it. Put away before its end, only the words that were tapped say something.
    public func read(_ s: inout LanguageStudy, isWhole: Bool) {
        if isWhole || isAsked { s.read(text, looked: looked) } else if !looked.isEmpty { s.read(looked.joined(separator: " "), looked: looked) }
    }

    /// The story in pieces that fit on the folded phone, each made of whole sentences.
    public static func pages(_ text: String, letters: Int) -> [String] {
        var out: [String] = []
        for s in Sentences.split(text) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { continue }
            if let l = out.last, l.count + t.count < letters { out[out.count - 1] = l + (l.last.map { $0.unicodeScalars.contains { $0.value >= 0x2E80 } } == true ? "" : " ") + t } else { out.append(t) }
        }
        return out.isEmpty ? [text] : out
    }

    /// Its title where nobody gave it one: how it begins.
    public var named: String {
        if !title.isEmpty { return title }
        let first = Sentences.split(text).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? text
        return first.count > 24 ? String(first.prefix(23)) + "…" : first
    }

    // MARK: its question

    public struct Told: Hashable, Sendable {
        public var title: String, own: String, question: String, answer: String, quote: String
    }

    /// What a model wrote about `text`. Nil: nothing of it is to be used. The question is only there when its answer is copied from the text.
    static func told(_ raw: String, of text: String, _ s: LanguageStudy) -> Told? {
        let rows = LanguageAsking.rows(raw), bare = LanguageText.bare(text)
        var out = Told(title: "", own: "", question: "", answer: "", quote: "")
        for r in rows {
            if r.count >= 3, out.question.isEmpty, r[0].contains(where: { "?？".contains($0) }) {
                let q = LanguageText.bare(r[2])
                if r[0].count <= 140, !r[1].isEmpty, r[1].count <= 80, q.count >= 2, bare.contains(q) {
                    out.question = r[0]; out.answer = r[1].trimmingCharacters(in: CharacterSet(charactersIn: " .。")); out.quote = r[2]
                }
            } else if r.count == 2, out.title.isEmpty, r[0].count <= 40, !r[1].isEmpty, r[1].count <= 80, r[0].contains(where: s.pack.way.has), s.isInLanguage(r[0]), !s.isInLanguage(r[1]) || !s.pack.way.isApart(from: LanguageScript.named(LanguagePack(code: s.own).script)) {
                out.title = r[0]; out.own = r[1]
            }
        }
        return out.title.isEmpty && out.question.isEmpty ? nil : out
    }
    public mutating func take(_ raw: String, _ s: LanguageStudy) {
        guard let t = Self.told(raw, of: text, s) else { return }
        if title.isEmpty { title = t.title; own = t.own }
        question = t.question; answer = t.answer; quote = t.quote
    }

    /// Whether what they said is the answer. Nil: code can't tell, so they look at it themselves.
    public func judge(_ said: String, _ s: LanguageStudy) -> LanguageResult.How? {
        let mine = LanguageText.bare(said), right = LanguageText.bare(quote)
        guard !mine.isEmpty else { return .wrong }
        if said.contains(where: s.pack.way.has), mine.count >= 2, right.contains(mine) || mine.contains(right) { return .right }
        let a = Set(LanguageTasks.tokens(said)), b = Set(LanguageTasks.tokens(answer))
        guard !b.isEmpty else { return nil }
        return b.isSubset(of: a) || a.isSubset(of: b) && a.count * 2 >= b.count ? .right : nil
    }
}

public extension LanguageAsking {
    /// A title for a text and one question about it, with the words that answer it: those are looked for in the text.
    static func question(_ text: String, _ s: LanguageStudy) -> LanguageRequest {
        let own = LanguageNames.name(s.own, locale: Locale(identifier: "en"))
        return LanguageRequest(.question, system: "", """
        Here is a short text in \(s.pack.name).

        \(text)

        Answer on two lines and nothing else.
        First line: a title of at most six words in \(s.pack.name), made of words from the text | the same in \(own)
        Second line: one easy question in \(own) about something the text says | the answer in \(own), one to five words | the words of the text that say so, copied exactly
        """, maxTokens: 160, temperature: 0.3, source: text)
    }
}

// MARK: - a talk

/// A talk in a scene as far as it has come.
public struct LearnTalked: Codable, Hashable, Sendable {
    /// Something the learner said, how it should be where somebody looked, and whether it was spoken.
    public struct Said: Codable, Hashable, Sendable {
        public var text: String, better: String?, isSpoken: Bool
        /// Their recordings of it, the oldest first.
        public var takes: [DrillTalk.Take]?
        public init(_ text: String, better: String? = nil, isSpoken: Bool, takes: [DrillTalk.Take]? = nil) { self.text = text; self.better = better; self.isSpoken = isSpoken; self.takes = takes }
    }
    /// The same when it goes on later: what's in the column, and where a word was met.
    public var id = UUID()
    public var scene: String
    public var turns: [LanguageTurn]
    /// The sentence of theirs that was put right, and how it is now.
    public var was: String
    public var now: String
    /// What the learner takes in at the end: their own sentences, and the words that were tapped.
    public var told: [Said] = []
    public var looked: [String] = []
    /// Their recordings stay once the talk is put away.
    public var isKept = false
    /// How often the learner answers before the partner says goodbye.
    public static let answers = 3

    public init(_ scene: String, turns: [LanguageTurn] = [], was: String = "", now: String = "") {
        self.scene = scene; self.turns = turns; self.was = was; self.now = now
    }
    private enum CodingKeys: String, CodingKey { case id, scene, turns, was, now, told, looked, isKept }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(c.or(.scene, ""), turns: c.each(.turns), was: c.or(.was, ""), now: c.or(.now, ""))
        id = c.or(.id, id); told = c.or(.told, []); looked = c.or(.looked, []); isKept = c.or(.isKept, false)
    }

    /// They answered.
    public mutating func say(_ text: String, isSpoken: Bool, take: DrillTalk.Take? = nil) {
        turns.append(LanguageTurn(isLearner: true, text)); told.append(Said(text, isSpoken: isSpoken, takes: take.map { [$0] }))
    }
    /// Their last sentence was looked at.
    public mutating func mended(_ better: String) { if !told.isEmpty { told[told.count - 1].better = better } }

    /// What the learner takes in of it, at its end or when it's put away before.
    public func read(_ s: inout LanguageStudy) {
        for x in told { s.said(x.text, better: x.better, wasSpoken: x.isSpoken) }
        s.read(turns.filter { !$0.isLearner }.map(\.text).joined(separator: "\n"), looked: looked)
    }

    public var said: Int { turns.filter(\.isLearner).count }
    /// The answer that's asked for now is the partner's last.
    public var isLast: Bool { said >= Self.answers }
    /// Nobody has to say anything more.
    public var isDone: Bool { isLast && turns.last?.isLearner == false }
    public var theirs: String { turns.last { !$0.isLearner }?.text ?? "" }
    public var mine: String { turns.last?.isLearner == false ? turns.dropLast().last { $0.isLearner }?.text ?? "" : turns.last?.text ?? "" }

    /// The first sentence that had something wrong is the one the talk ends with; one where a word was changed for another comes before one where a word is only missing.
    public mutating func take(_ r: LanguageRepair, _ s: LanguageStudy) {
        guard !r.isSame, was.isEmpty || LearnGap.from(r, s) != nil && LearnGap.from(LanguageAsking.compare(was, now, s), s) == nil else { return }
        was = r.said; now = r.better
    }

    /// The scene for a talk that's wanted: one it's about, else the one that was longest ago.
    public static func scene(_ about: String?, _ s: LanguageStudy, had: [String]) -> LanguageScene {
        let all = s.pack.scenes, want = about?.lowercased() ?? ""
        if !want.isEmpty {
            if let hit = all.first(where: { want.contains($0.id) || $0.title.lowercased().contains(want) || want.contains($0.title.lowercased()) }) { return hit }
            return s.pack.scene("free")
        }
        // never first, then the one furthest back
        return all.filter { $0.id != "free" }.min { a, b in (had.lastIndex(of: a.title) ?? -1) < (had.lastIndex(of: b.title) ?? -1) } ?? s.pack.scene(nil)
    }
}

// MARK: - a gap made from a mistake

/// A sentence with the word missing that was mixed up, and the two to choose from.
public struct LearnGap: Hashable, Sendable {
    public let before: String, after: String
    public let right: String, wrong: String
    /// What the sentence means; empty: nobody said.
    public let meaning: String
    public var sentence: String { before + right + after }
    /// In an order that has nothing to do with which is right.
    public var choices: [String] { LanguageTasks.number(sentence + right) % 2 == 0 ? [right, wrong] : [wrong, right] }

    /// Nil: no word was changed for another one, so there's nothing to choose. The sentence is one of the rule's where a rule is
    /// about the two, for there the other word is surely wrong; else it's their own.
    public static func from(_ r: LanguageRepair, _ s: LanguageStudy) -> LearnGap? {
        var before = "", gone = "", new = "", i = 0
        while i < r.parts.count, new.isEmpty || gone.isEmpty {
            if r.parts[i].how == .same { before += gone.isEmpty ? new : ""; before += r.parts[i].text; gone = ""; new = "" }
            else if r.parts[i].how == .gone { gone = r.parts[i].text } else { new = r.parts[i].text }
            i += 1
        }
        let stops = CharacterSet.whitespaces.union(.punctuationCharacters).union(.symbols)
        let right = new.trimmingCharacters(in: stops), wrong = gone.trimmingCharacters(in: stops)
        guard !right.isEmpty, !wrong.isEmpty, LanguageText.fold(right) != LanguageText.fold(wrong), let at = new.range(of: right) else { return nil }
        for rule in s.pack.rules where rule.words.contains(where: { same($0, right) }) && rule.words.contains(where: { same($0, wrong) }) {
            for e in rule.right where LanguageText.bare(e.text) != LanguageText.bare(r.better) {
                guard let p = s.pieces(e.text).first(where: { $0.isWord && same($0.text, right) }) else { continue }
                let c = Array(e.text)
                return LearnGap(before: String(c[..<p.range.lowerBound]), after: String(c[p.range.upperBound...]), right: p.text, wrong: wrong, meaning: e.meaning)
            }
        }
        return LearnGap(before: before + new[..<at.lowerBound], after: new[at.upperBound...] + r.parts[i...].filter { $0.how != .gone }.map(\.text).joined(), right: right, wrong: wrong, meaning: "")
    }
    private static func same(_ a: String, _ b: String) -> Bool { LanguageText.fold(a) == LanguageText.fold(b) }
}

// MARK: - a character with strokes missing

/// A character that's there but for a few strokes: the dots of 雨, or its last one. They're put in with a finger, in any order.
public struct StrokeGap: Sendable {
    public let character: StrokeCharacter
    /// The stroke the teacher stands in for.
    public let hers: Int?
    /// What was missing at first, and what still is.
    public let all: [Int]
    public private(set) var missing: [Int]
    public private(set) var slips = 0
    public private(set) var shown = 0
    private let strict: Double

    public init(_ c: StrokeCharacter, strict: Double = 0.2) {
        character = c; self.strict = strict
        let dots = c.dots
        hers = dots.count > 1 ? dots.first : nil
        all = dots.count > 1 ? Array(dots.dropFirst()) : dots.count == 1 && c.strokes.count > 1 ? dots : c.strokes.isEmpty ? [] : [c.strokes.count - 1]
        missing = all
    }
    public var isDone: Bool { missing.isEmpty }

    /// The stroke that was put in, or what was wrong with it.
    public mutating func draw(_ p: [StrokePoint]) -> (put: Int?, found: StrokeFound) {
        var first: StrokeFound?
        for i in missing {
            var w = StrokeWriting(character, strict: strict)
            while w.next < i { w.show() }
            let f = w.judge(p)
            if f == .right { missing.removeAll { $0 == i }; return (i, .right) }
            if first == nil || first == .shape || first == .place { first = f }
        }
        if !missing.isEmpty { slips += 1 }
        // which comes first doesn't matter here
        switch first ?? .again(0) {
        case .early, .again: return (nil, .place)
        case let f: return (nil, f)
        }
    }
    /// "I don't know": the next one is put in for them.
    public mutating func show() -> Int? {
        guard let i = missing.first else { return nil }
        missing.removeFirst(); shown += 1
        return i
    }

    public func result(seconds: Double? = nil, at: Date = Date()) -> LanguageResult {
        let how: LanguageResult.How = shown > 0 ? .helped : slips == 0 ? .right : slips == 1 ? .almost : .helped
        return LanguageResult("trace", .init(.character, String(character.character)), .writing, how, seconds: seconds, at: at)
    }
}

// MARK: - a word without its accent

public struct LearnAccent: Hashable, Sendable {
    public enum Mark: String, Sendable { case acute, tilde }
    /// Where it was put.
    public enum Found: Sendable { case right, otherVowel, no }
    public let word: String
    public let plain: String
    /// Which letter it belongs to, counted from 0.
    public let at: Int
    public let mark: Mark

    /// Nil: it has none, or more than one.
    public init?(_ word: String) {
        let c = Array(word.precomposedStringWithCanonicalMapping)
        let there = c.indices.filter { "áéíóúñÁÉÍÓÚÑ".contains(c[$0]) }
        guard there.count == 1, let i = there.first, c.count > 1, c.count <= 14, !word.contains(" ") else { return nil }
        self.word = String(c); at = i
        mark = "ñÑ".contains(c[i]) ? .tilde : .acute
        plain = String(c[..<i]) + LanguageTasks.plain(String(c[i])) + String(c[(i + 1)...])
    }
    public func put(_ i: Int) -> Found {
        let c = Array(plain)
        guard i != at else { return .right }
        return mark == .acute && c.indices.contains(i) && "aeiouAEIOU".contains(c[i]) ? .otherVowel : .no
    }

    /// Whether a language writes where a word is loud this way.
    public static func fits(_ p: LanguagePack) -> Bool { p.short == "es" }
}

public extension LanguageNeed {
    /// The language marks a vowel or an n with a sign over it, and forgetting it is a mistake.
    static let accents: Self = "accents"
}

public extension LanguageActivity {
    /// The accent is missing and is put back with a finger.
    static let accent = LanguageActivity(id: "accent", name: "Accents", called: ["accent", "accent marks", "tilde", "spelling"], family: "writing", side: .writing, needs: [[.words], [.finger], [.accents]],
        seconds: 8, guess: 0.3, line: { "Put the accent back on \(count($0.items))" }, task: { item, _ in
        LearnAccent(item.text).map { LanguageTask("accent", item, .writing, ask: $0.plain, say: item.text, answer: $0.word) }
    })
}

// MARK: - a text, word by word

/// A word of a text with the stops that stand against it, so no line begins with one.
public struct LearnToken: Hashable, Sendable, Identifiable {
    public let id: Int
    public var before: String, after: String
    public let seen: WordsSeen
    /// A line of the text ends behind it.
    public var isLast: Bool
    public var text: String { seen.text }
    /// It can be tapped.
    public var isWord: Bool { seen.word != nil }

    public static func all(_ seen: [WordsSeen]) -> [LearnToken] {
        var out: [LearnToken] = [], open = "", last: Character = " "
        for s in seen {
            if s.piece.isWord { out.append(LearnToken(id: out.count, before: open, after: "", seen: s, isLast: false)); open = ""; last = s.text.last ?? last; continue }
            for c in s.text {
                defer { last = c }
                if c.isNewline { if !out.isEmpty { out[out.count - 1].isLast = true }; continue }
                if c.isWhitespace { continue }
                let opens = "“‘«¿¡([《「『（【".contains(c) || "\"'".contains(c) && (last.isWhitespace || "：:".contains(last))
                if opens || out.isEmpty || !open.isEmpty { open.append(c) } else { out[out.count - 1].after.append(c) }
            }
        }
        if !open.isEmpty, !out.isEmpty { out[out.count - 1].after += open }
        return out
    }
}

/// Small numbers the way they're said.
public enum LearnCount {
    private static let names = ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"]
    public static func words(_ n: Int) -> String { names.indices.contains(n) ? names[n] : "\(n)" }
}
