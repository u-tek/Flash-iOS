/*
 * FileReading.swift — a question about one document: what the model is told, and where in the
 * document its answer stands. The page and the sentence always come from the document's own
 * text; what the model copied is only used to find them.
 */

import Foundation

public enum FileReading {
    public struct Place: Codable, Hashable, Sendable {
        /// From 1.
        public var page: Int
        /// The page's own words, exactly as they stand there; nil when only the page is known.
        public var sentence: String?
        public init(page: Int, sentence: String? = nil) { self.page = page; self.sentence = sentence }
    }

    public struct Answer: Hashable, Sendable {
        public var text: String
        public var place: Place?
        public init(text: String, place: Place? = nil) { self.text = text; self.place = place }
    }

    public static let system = """
    You answer questions about one document. Use only what the document says. Answer in the question's language, in one to three short sentences, without a heading or a list.
    Then start a new line with QUOTE: and copy the one sentence from the document that says it, word for word.
    If the document doesn't say, answer that it doesn't, and write no QUOTE line.
    """

    public static func prompt(_ question: String, document: String) -> String {
        "<document>\n\(document)\n</document>\n\nQuestion: \(question)"
    }

    /// The document for the model: whole, with its page numbers, when it fits; else what bears on the question.
    public static func document(_ b: BookNotes, pages: [String], question: String, limit: Int) -> String {
        let size = pages.reduce(0) { $0 + $1.count + 12 }
        guard size > limit else {
            return b.hasPages ? pages.enumerated().map { "[page \($0.offset + 1)]\n\($0.element)" }.joined(separator: "\n\n") : pages.joined(separator: "\n\n")
        }
        return b.context(for: question, limit: limit)
    }

    /// What to show while the words still come in: nothing of the quote.
    public static func visible(_ said: String) -> String {
        if let r = said.range(of: #"\n?\s*\**QUOTE\**\s*:"#, options: [.regularExpression, .caseInsensitive]) {
            return String(said[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // the word itself may be half there
        let last = said.split(separator: "\n", omittingEmptySubsequences: false).last.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " *")) } ?? ""
        if said.contains("\n"), !last.isEmpty, "QUOTE:".hasPrefix(last.uppercased()) {
            return String(said[..<(said.lastIndex(of: "\n") ?? said.endIndex)]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return said.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The answer, and where it stands.
    public static func read(_ said: String, pages: [String]) -> Answer {
        let text = visible(said)
        guard let r = said.range(of: #"QUOTE\**\s*:"#, options: [.regularExpression, .caseInsensitive]) else { return Answer(text: text, place: nil) }
        let quote = String(said[r.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " \n\t*\"“”„«»"))
        guard !quote.isEmpty else { return Answer(text: text, place: nil) }
        for (i, p) in pages.enumerated() {
            if let s = QuoteCheck.find(quote, in: p) { return Answer(text: text, place: Place(page: i + 1, sentence: s)) }
        }
        return Answer(text: text, place: place(of: quote, in: pages) ?? place(of: text, in: pages))
    }

    /// The sentence of the document that says most of what `claim` says: at least half of its
    /// telling words, and all of its numbers. nil when no sentence comes that close.
    public static func place(of claim: String, in pages: [String]) -> Place? {
        let want = Set(Ranking.terms(claim))
        guard want.count >= 2 else { return nil }
        let numbers = Set(want.filter { $0.contains(where: \.isNumber) })
        var seen: [(page: Int, sentence: String, has: Set<String>)] = [], count: [String: Int] = [:]
        for (i, p) in pages.enumerated() {
            for s in PageText(p).sentences {
                let has = want.intersection(Ranking.terms(s))
                guard !has.isEmpty else { continue }
                has.forEach { count[$0, default: 0] += 1 }
                seen.append((i + 1, s, has))
            }
        }
        guard !seen.isEmpty else { return nil }
        // a word that's everywhere says nothing about where to look
        func weight(_ w: String) -> Double { log(1 + Double(seen.count) / Double(count[w] ?? 1)) }
        let known = want.filter { count[$0] != nil }
        let all = known.reduce(0) { $0 + weight($1) }
        guard known.count >= 2, all > 0 else { return nil }
        // a long reply says more than one sentence can: it needs a fixed number of its words, not a share of them
        let need = min(0.5, 4 / Double(known.count))
        var best: (Place, Double)?
        for s in seen where s.has.count >= 2 {
            let mine = s.has.reduce(0) { $0 + weight($1) } / all + (numbers.isEmpty ? 0 : 0.2 * Double(s.has.intersection(numbers).count) / Double(numbers.count))
            if mine >= need, mine > (best?.1 ?? 0) { best = (Place(page: s.page, sentence: s.sentence), mine) }
        }
        return best?.0
    }

    /// The marks of the strip at a document's edge: one a page, or fewer that stand for several.
    public static func marks(pages: Int, most: Int = 40) -> [Int] {
        guard pages > most else { return pages > 0 ? Array(1...pages) : [] }
        return (0..<most).map { 1 + Int((Double($0) * Double(pages - 1) / Double(most - 1)).rounded()) }
    }
}
