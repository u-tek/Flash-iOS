/*
 * SecondOpinion.swift — what the books on the phone have to say about a reply: its sentences
 * with figures, dates and names, where to look each of them up, and the passage of an article
 * that is about the same thing. It finds a passage or it doesn't; it never says that a
 * sentence is wrong, also when the passage has another figure. No model needed.
 */

import Foundation

/// A sentence of a reply that states something.
public struct Statement: Identifiable, Sendable {
    public let id: Int
    /// As the reply has it, without marks.
    public let text: String
    /// The names in it, as article titles.
    let titles: [String]
    /// What was spoken of before it: who "it" and "she" are.
    let about: [String]
    /// It opens with "it" or "she", so it's about something named before.
    let leans: Bool
    let meaning: Meaning

    /// Article titles that may be about it, the likeliest first.
    public var lookUp: [String] {
        (leans ? about + titles : titles + about).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

public enum SecondOpinion {
    /// The most sentences looked up for one reply.
    public static let most = 12

    /// The sentences that state facts, in order. Those with figures and dates go first when
    /// there are too many.
    public static func statements(in reply: String, question: String = "", most: Int = SecondOpinion.most) -> [Statement] {
        let lines = AnswerLine.all(in: reply)
        let asked = subjects(Meaning(question))
        var out: [(statement: Statement, telling: Bool)] = []
        var heading: [String] = [], spoken: [String] = []
        for l in lines {
            let m = Meaning(l.text)
            if l.place == .heading { heading = subjects(m).isEmpty ? [l.text] : subjects(m); spoken = []; continue }
            let own = subjects(m)
            if let telling = states(l.text, m) {
                var about: [String] = []
                for n in spoken + heading + asked where !about.contains(n) && !own.contains(n) { about.append(n) }
                out.append((Statement(id: out.count, text: l.text, titles: titles(m, l.text), about: Array(about.prefix(5)),
                                      leans: Quantity.fold(l.text.prefix { $0.isLetter }).isPronoun, meaning: m), telling))
            }
            // the last names spoken of, newest first
            if !own.isEmpty { spoken = Array((own + spoken.filter { !own.contains($0) }).prefix(4)) }
        }
        guard out.count > most else { return out.map(\.statement) }
        let kept = Set((out.filter(\.telling) + out.filter { !$0.telling }).prefix(most).map(\.statement.id))
        return out.map(\.statement).filter { kept.contains($0.id) }
    }

    /// Whether a sentence states something that can be looked up; true with a figure or a date
    /// in it, false with names alone, nil when it doesn't.
    static func states(_ text: String, _ m: Meaning) -> Bool? {
        guard let last = text.last, !"?？:：".contains(last) else { return nil }
        let words = text.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" }).map { Quantity.fold($0).replacingOccurrences(of: "’", with: "'") }
        guard let first = words.first else { return nil }
        if talk.contains(first) { return nil }
        if m.quantities.contains(where: \.isTelling), !(m.words.isEmpty && m.names.isEmpty) || text.contains(":") { return true }
        // to the reader: advice, not a fact
        if words.contains(where: { reader.contains($0) }) { return nil }
        if !m.quantities.isEmpty, m.words.count >= 2 { return false }
        return !m.names.isEmpty && m.words.count >= 4 ? false : nil
    }

    private static let talk: Set<String> = ["i", "i'm", "i'll", "i've", "i'd", "let's", "let", "would", "please", "sure", "sorry", "ich", "lass", "bitte", "gerne", "je", "j'ai", "voici", "yo", "io", "ik", "eu", "я"]
    private static let reader: Set<String> = ["you", "your", "you're", "you'll", "yours", "du", "dein", "deine", "deinen", "dir", "dich", "vous", "votre", "vos", "tu", "ton", "usted", "tuo", "tua", "je", "jouw", "você", "вы", "ваш"]

    /// The names in a sentence, and what it opens with.
    static func subjects(_ m: Meaning) -> [String] {
        (m.opening.map { [$0] } ?? []) + m.names.filter { $0 != m.opening }
    }

    /// Titles to try: a name as it stands, with the number after it ("Apollo 11"), and its parts.
    static func titles(_ m: Meaning, _ text: String) -> [String] {
        var out: [String] = []
        func add(_ s: String) { let t = s.trimmingCharacters(in: .whitespaces); if t.count > 1, !out.contains(t) { out.append(t) } }
        for n in subjects(m) {
            if let r = text.range(of: n) {
                let after = text[r.upperBound...]
                let number = after.dropFirst().prefix { $0.isNumber }
                if after.first == " ", !number.isEmpty, number.count < 5 { add(n + " " + number) }
            }
            add(n)
        }
        for n in subjects(m) {
            let w = n.split(separator: " ").map(String.init)
            guard w.count > 2 else { continue }
            add(w.suffix(2).joined(separator: " "))
            add(w.prefix(2).joined(separator: " "))
        }
        return out
    }
}

/// An article, read once and held against several statements.
public final class BookPage: @unchecked Sendable {
    public let title: String
    let read: ReadText
    let tongue: MeaningWords
    let name: Meaning
    let sentences: [Meaning]

    public init(title: String, text: String) {
        self.title = title
        read = ReadText(text)
        let t = MeaningWords.tongue(ofText: text)
        tongue = t
        name = Meaning(title, tongue: t)
        let r = read
        sentences = r.ranges.indices.map { i in
            let s = r.sentence(i)
            if s.hasPrefix("## ") { return Meaning("") }
            let m = Meaning(s, tongue: t)
            return i < 4 && Self.isLifespan(s) ? m.meaning("birth").meaning("death") : m
        }
    }

    /// "Albert Einstein (14 March 1879 – 18 April 1955) was …" says when he was born and died.
    static func isLifespan(_ s: String) -> Bool {
        guard s.contains("(") || s.contains("（") else { return false }
        return s.contains(#/[(（][^()（）]*\d{3,4}[^()（）\d]{0,24}\s*[–—‑-]\s*[^()（）]{0,60}\d{3,4}/#) || s.contains(#/[(（][^()（）]*[*†]\s*[^()（）]*\d{3,4}/#)
    }

    /// Whether a name is the article's title, or a part of it.
    private func isNamed(_ n: String) -> Bool { name.hasName(n) }

    /// The passage that is about what the statement says, or nil.
    public func passage(for s: Statement) -> BookPassage? {
        let claim = s.meaning
        let telling = claim.quantities.filter(\.isTelling)
        // who or what it's about has to be the article's subject, or stand in the passage
        let own = SecondOpinion.subjects(claim)
        let subjects = own.isEmpty || s.leans && !s.about.isEmpty ? s.about : own
        let core = claim.words.filter { !name.has($0) }
        // the figures are most of what it says when the title takes the rest
        var best: (score: Double, at: Int, figures: Int)?
        for i in sentences.indices {
            let m = sentences[i]
            guard !m.words.isEmpty || !m.quantities.isEmpty else { continue }
            let before = read.together(i - 1, i) ? sentences[i - 1] : nil
            func near(_ n: String) -> Bool { m.hasName(n) || before?.hasName(n) == true || isNamed(n) }
            let present = subjects.filter(near).count
            guard subjects.isEmpty || present > 0 else { continue }

            var here = 0.0, count = 0
            for w in core { if m.has(w) { here += 1; count += 1 } else if before?.has(w) == true { here += 0.5 } }
            let words = core.isEmpty ? 1 : here / Double(core.count)
            let figures = claim.quantities.filter { q in m.quantities.contains { q.says($0) } }.count
            let exact = telling.filter { q in m.quantities.contains { q.says($0) } }.count
            let alike = telling.contains { q in m.quantities.contains { q.isLike($0) } }
            let names = own.isEmpty ? 1 : Double(own.filter(near).count) / Double(own.count)

            let about: Bool
            if telling.isEmpty {
                about = words >= 0.6 && count >= min(2, core.count) && names >= 0.5 && !core.isEmpty
            } else if exact == telling.count {
                // the same figures about the same thing, in whatever words or language
                about = names >= 0.5 && (words >= 0.25 || (telling.contains(where: \.isRare) && !subjects.isEmpty)) || words >= 0.5 && subjects.contains(where: isNamed) && telling.contains(where: \.isRare)
            } else {
                about = alike && names >= 0.5 && count >= min(2, core.count) && words >= (exact > 0 ? 0.34 : 0.45) && !core.isEmpty
            }
            guard about else { continue }
            let share = claim.quantities.isEmpty ? 0 : Double(figures) / Double(claim.quantities.count)
            let score = words * 0.5 + names * 0.2 + share * 0.4 + (subjects.contains(where: isNamed) ? 0.15 : 0) - min(0.05, Double(i) * 0.0002)
            if best.map({ score > $0.score }) ?? true { best = (score, i, figures) }
        }
        guard let best else { return nil }
        return BookPassage(before: around(best.at, -1), words: read.sentence(best.at), after: around(best.at, 1), score: best.score,
                           hasAll: best.figures == claim.quantities.count)
    }

    /// The neighbour of a sentence in the same paragraph with the space between them, so that
    /// the parts together are the book's own text. Long ones are left out.
    private func around(_ i: Int, _ step: Int) -> String {
        let a = min(i, i + step), b = max(i, i + step)
        guard read.together(a, b), read.sentence(i + step).count <= 260 else { return "" }
        return String(step < 0 ? read.text[read.ranges[a].lowerBound..<read.ranges[b].lowerBound] : read.text[read.ranges[a].upperBound..<read.ranges[b].upperBound])
    }
}

/// Words of a book, as they stand in it.
public struct BookPassage: Hashable, Sendable {
    public var before: String
    /// The sentence that is about the same thing.
    public var words: String
    public var after: String
    /// To choose between articles.
    public var score: Double
    /// It has every figure of the statement, so there's no need to look further.
    public var hasAll: Bool

    public init(before: String = "", words: String, after: String = "", score: Double = 0, hasAll: Bool = false) {
        self.before = before; self.words = words; self.after = after; self.score = score; self.hasAll = hasAll
    }
}

private extension String {
    /// "it", "she", "its" (folded).
    var isPronoun: Bool {
        ["it", "its", "he", "his", "she", "her", "they", "their", "this", "these", "er", "es", "sie", "sein", "seine", "ihr", "ihre", "dieser", "diese", "dieses", "il", "elle", "ils", "elles", "sa", "son", "ses", "ce", "cette",
         "este", "esta", "ella", "ellos", "su", "sus", "esso", "essa", "lui", "lei", "suo", "sua", "het", "hij", "zij", "zijn", "haar", "ele", "ela", "seu", "он", "она", "оно", "они"].contains(self)
    }
}

extension Quantity {
    /// Unlikely to stand next to the same name by chance: a year, a day, three or more digits, a decimal.
    var isRare: Bool {
        if kind == .date { return days.contains { $0.year != nil || $0.day != nil } }
        return text.filter(\.isNumber).count >= 3 || text.contains(where: { ".,".contains($0) })
    }
}
