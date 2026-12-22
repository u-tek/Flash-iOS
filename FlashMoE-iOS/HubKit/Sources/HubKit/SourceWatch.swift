// SourceWatch — whether the pages behind a report still say what it quotes. A quote that's
// gone is only worth a message when what replaced it no longer backs the claim, and only
// when the page really was read: a cookie notice or a paywall isn't a change.

import Foundation

public enum SourceWatch {
    public struct Change: Codable, Hashable, Sendable, Identifiable {
        /// The claim it's about.
        public var claim: Int
        public var page: Int
        public var was: String
        /// The closest thing the page says now, or nil when nothing like it is left.
        public var now: String?
        public var id: Int { claim }
        public init(claim: Int, page: Int, was: String, now: String?) { self.claim = claim; self.page = page; self.was = was; self.now = now }
    }

    /// Pages worth checking: the ones the report quotes.
    public static func pages(_ job: ResearchJob) -> [ResearchJob.Page] {
        let used = Set(job.claims.map(\.page))
        return job.pages.filter { used.contains($0.id) && $0.url.hasPrefix("http") }
    }

    /// What a page no longer backs. Nil: this doesn't look like the page that was quoted.
    public static func compare(_ job: ResearchJob, page id: Int, with text: String) -> [Change]? {
        guard let page = job.page(id) else { return nil }
        // quotes too short to look for can't be checked
        let claims = job.claims.filter { $0.page == id && QuoteCheck.find($0.quote, in: $0.quote) != nil }
        guard !claims.isEmpty else { return [] }
        let missing = claims.filter { QuoteCheck.find($0.quote, in: text) == nil }
        guard !missing.isEmpty else { return [] }
        let sentences = Sentences.split(text)
        var changes: [Change] = [], anyClose = false
        for c in missing {
            let near = closest(c.quote, in: sentences)
            if near != nil { anyClose = true }
            if let near, ClaimCheck.check(c.text, quote: near, context: page.title).isBacked { continue }   // only reworded
            changes.append(Change(claim: c.id, page: id, was: c.quote, now: near))
        }
        if missing.count == claims.count, !anyClose, !isSamePage(page, text) { return nil }
        return changes
    }

    /// Two readings of the same page have to agree before anyone is told.
    public static func agreed(_ a: [Change], _ b: [Change]) -> [Change] {
        let second = Set(b.map(\.claim))
        return a.filter { second.contains($0.claim) }
    }

    /// The sentence that shares most of the quote's words, if it's at least half of them.
    static func closest(_ quote: String, in sentences: [String]) -> String? {
        let want = Set(ClaimCheck.tokens(quote)).subtracting(ClaimCheck.stopWords)
        guard want.count >= 3 else { return nil }
        var best: (String, Double)?
        for s in sentences {
            let have = Set(ClaimCheck.tokens(s))
            let share = Double(want.intersection(have).count) / Double(want.count)
            if share >= 0.5, share > (best?.1 ?? 0) { best = (s, share) }
        }
        return best?.0
    }

    /// A long enough text that has most of the title's words in it.
    static func isSamePage(_ page: ResearchJob.Page, _ text: String) -> Bool {
        guard text.count > 800 else { return false }
        let title = Set(ClaimCheck.tokens(page.title)).subtracting(ClaimCheck.stopWords)
        guard !title.isEmpty else { return false }
        return Double(title.intersection(ClaimCheck.tokens(text)).count) / Double(title.count) >= 0.6
    }
}
