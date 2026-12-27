/*
 * JournalText.swift — where things stand in an entry: its sentences, the one a question is about,
 * and the words each noted figure was read from.
 */

import Foundation

public enum JournalText {
    /// The sentences with the spaces after them. Put together they are the text.
    public static func sentences(_ t: String) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = [], start = t.startIndex, i = t.startIndex
        while i < t.endIndex {
            let c = t[i]
            i = t.index(after: i)
            guard c.isNewline || ".!?…。！？".contains(c) else { continue }
            while i < t.endIndex, ".!?…”\"’')»".contains(t[i]) { i = t.index(after: i) }
            // "7.5" goes on
            guard c.isNewline || i == t.endIndex || t[i].isWhitespace || "。！？".contains(c) else { continue }
            while i < t.endIndex, t[i].isWhitespace { i = t.index(after: i) }
            out.append(start..<i)
            start = i
        }
        if start < t.endIndex { out.append(start..<t.endIndex) }
        return out
    }

    /// Which sentence a question is about: by the words the model quoted, or else by the question's own.
    public static func about(_ question: String, quote: String? = nil, in text: String) -> Int? {
        let all = sentences(text).map { words(String(text[$0])) }
        func best(_ w: Set<String>, least: Int) -> Int? {
            let n = all.map { $0.intersection(w).count }
            guard let top = n.max(), top >= least else { return nil }
            return n.firstIndex(of: top)
        }
        if let q = quote.map(words), !q.isEmpty, let i = best(q, least: min(2, q.count)) { return i }
        return best(words(question).filter { $0.count > 3 }, least: 1)
    }

    private static func words(_ t: String) -> Set<String> {
        Set(t.lowercased().replacingOccurrences(of: "’", with: "'").split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init))
    }

    /// Where each number and habit noted about an entry is said, by its name: "7.5 hours", "two coffees", "Ran".
    public static func places(in e: JournalEntry) -> [String: Range<String.Index>] {
        let t = e.text, tokens = t.matches(of: #/\d+(?:[.,:]\d+)*|\p{L}+/#).map(\.range)
        var out: [String: Range<String.Index>] = [:]
        func isFree(_ r: Range<String.Index>) -> Bool { !out.values.contains { $0.overlaps(r) } }
        for n in e.numbers {
            let bones = JournalReading.skeleton(n.name)
            var found: (range: Range<String.Index>, score: Int)?
            for i in tokens.indices {
                guard !JournalReading.numbers(in: String(t[tokens[i]])).isEmpty else { continue }
                // "seven and a half" is four words
                guard let last = (i..<min(i + 4, tokens.count)).first(where: { JournalReading.numbers(in: String(t[tokens[i].lowerBound..<tokens[$0].upperBound])).contains(n.value) }) else { continue }
                var r = tokens[i].lowerBound..<tokens[last].upperBound, score = 0
                if last + 1 < tokens.count {
                    let next = String(t[tokens[last + 1]])
                    let isUnit = !n.unit.isEmpty && JournalReading.unit(next) == n.unit, isIt = bones.count > 1 && JournalReading.skeleton(next).hasPrefix(bones)
                    if isUnit || isIt { r = r.lowerBound..<tokens[last + 1].upperBound; score = 2 }
                }
                // the thing itself is named close by: "Slept 7.5 hours"
                let near = tokens[max(0, i - 4)..<min(tokens.count, last + 4)]
                if near.contains(where: { JournalReading.skeleton(String(t[$0])).hasPrefix(String(bones.prefix(3))) }) { score += 1 }
                if isFree(r), score > (found?.score ?? -1) { found = (r, score) }
            }
            if let f = found { out[n.name] = f.range }
        }
        for d in e.did {
            let bones = JournalReading.skeleton(d)
            if let r = tokens.first(where: { JournalReading.skeleton(String(t[$0])).hasPrefix(bones) && isFree($0) }) { out[d] = r }
        }
        return out
    }

    /// The text cut where one of these begins or ends, so each piece can look different.
    public struct Piece: Equatable, Sendable {
        public var text: String
        /// in the sentence that stays bright
        public var isLit: Bool
        /// which of the marked places it is
        public var mark: Int?
    }

    public static func pieces(_ t: String, lit: Range<String.Index>?, marks: [Range<String.Index>]) -> [Piece] {
        var cuts = Set([t.startIndex, t.endIndex])
        for r in marks + (lit.map { [$0] } ?? []) { cuts.insert(r.lowerBound); cuts.insert(r.upperBound) }
        let c = cuts.sorted()
        return zip(c, c.dropFirst()).map { a, b in
            Piece(text: String(t[a..<b]), isLit: lit.map { $0.contains(a) } ?? true, mark: marks.firstIndex { $0.contains(a) })
        }
    }
}

extension JournalAsk {
    /// Questions the journal can answer with what's in it.
    public static func ideas(_ series: [JournalSeries], topics: [String], not asked: [String] = [], most: Int = 4) -> [String] {
        let named = series.filter { $0.name != JournalSeries.mood }, hasMood = named.count < series.count
        let habits = named.filter { $0.chart == .dots }, amounts = named.filter { $0.chart != .dots }
        var out: [String] = []
        if hasMood, let h = habits.first { out.append("Am I happier on \(h.name.lowercased()) days?") }
        if let a = amounts.first(where: { !$0.unit.isEmpty }), let b = amounts.first(where: { $0.unit.isEmpty }) { out.append("Does \(b.name.lowercased()) change my \(a.name.lowercased())?") }
        if let t = topics.first { out.append("When did I last write about \(t)?") }
        if let a = amounts.first { out.append("How has my \(a.name.lowercased()) been?") }
        if hasMood { out.append("How has my mood been?") }
        if topics.count > 1 { out.append("What did I write about \(topics[1])?") }
        return Array(out.filter { q in !asked.contains { $0.lowercased() == q.lowercased() } }.prefix(most))
    }
}
