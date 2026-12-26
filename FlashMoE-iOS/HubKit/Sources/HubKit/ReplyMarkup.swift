// ReplyMarkup — turns the citations and the doubts in a reply into links of the app's own
// ("cite:0", "doubt:2"), so the page can draw them its way and knows which one was tapped.

import Foundation

public enum ReplyMarkup {
    /// A citation as it stands in the text.
    public struct Cite: Hashable, Sendable {
        /// The number in the brackets.
        public var number: Int
        /// The sentence it follows, without marks.
        public var claim: String
    }

    /// `text` with "[3]" as "[[3]](cite:k)", k counting from `firstCite`, and each doubt as a
    /// link to its place in `doubts`. Citations of numbers that aren't in `known` are dropped.
    /// Code is left as it is.
    public static func link(_ text: String, known: Set<Int>, doubts: [Doubt] = [], firstCite: Int = 0) -> (text: String, cites: [Cite]) {
        if doubts.isEmpty, !text.utf8.contains(UInt8(ascii: "[")) { return (text, []) }
        struct Mark { var range: Range<String.Index>; var with: String }
        var marks: [Mark] = [], cites: [Cite] = []
        let code = codeRanges(text)
        func inCode(_ r: Range<String.Index>) -> Bool { code.contains { $0.overlaps(r) } }

        if let re = numbered {
            for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let whole = Range(m.range, in: text), let inner = Range(m.range(at: 1), in: text), !inCode(whole) else { continue }
                let numbers = text[inner].split { !$0.isNumber }.compactMap { Int($0) }
                let good = numbers.filter(known.contains)
                // "[2024]" in a text without such a source is just words
                guard !good.isEmpty || (!known.isEmpty && numbers.allSatisfy { $0 < 100 }) else { continue }
                let claim = good.isEmpty ? "" : sentence(before: whole.lowerBound, in: text)
                var out = ""
                for n in good {
                    out += "[[\(n)]](cite:\(firstCite + cites.count))"
                    cites.append(Cite(number: n, claim: claim))
                }
                marks.append(Mark(range: whole, with: out))
            }
        }
        for (k, d) in doubts.enumerated() {
            guard let r = place(d, in: text), !inCode(r), !marks.contains(where: { $0.range.overlaps(r) }), !inLink(r, text) else { continue }
            marks.append(Mark(range: r, with: "[\(text[r])](doubt:\(k))"))
        }
        var out = "", at = text.startIndex
        for m in marks.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            out += text[at..<m.range.lowerBound] + m.with
            at = m.range.upperBound
        }
        return (out + text[at...], cites)
    }

    /// Which of the doubts are in the first `lead` of a reply and which in the `rest`, each
    /// counted again within its part. The others are nil.
    /// Nil in, nil out: a doubt that isn't shown keeps its place.
    public static func share(_ doubts: [Doubt?], lead: String, rest: String) -> (lead: [Doubt?], rest: [Doubt?]) {
        var a: [Doubt?] = [], b: [Doubt?] = []
        for d in doubts {
            guard let d else { a.append(nil); b.append(nil); continue }
            let n = count(d.text, in: lead)
            var later = d
            later.occurrence -= n
            a.append(d.occurrence < n ? d : nil)
            b.append(d.occurrence < n ? nil : later)
        }
        return (a, b)
    }

    /// Same as above for doubts with gaps, keeping their places as the links' numbers.
    public static func link(_ text: String, known: Set<Int>, doubts: [Doubt?], firstCite: Int = 0) -> (text: String, cites: [Cite]) {
        // a doubt that isn't in this part has an occurrence nothing reaches
        link(text, known: known, doubts: doubts.map { $0 ?? Doubt(text: "\u{1}", occurrence: 0, confidence: 1, nearly: [], sentence: "") }, firstCite: firstCite)
    }

    /// The numbers of the links with this scheme in some linked text.
    public static func targets(_ scheme: String, in text: String) -> [Int] {
        var out: [Int] = [], from = text.startIndex
        while let r = text.range(of: "](\(scheme):", range: from..<text.endIndex) {
            let digits = text[r.upperBound...].prefix { $0.isNumber }
            if let n = Int(digits) { out.append(n) }
            from = r.upperBound
        }
        return out
    }

    private static let numbered = try? NSRegularExpression(pattern: #"\[(\d+(?:,\s*\d+)*)\](?!\()"#)
    private static let codeMarks = try? NSRegularExpression(pattern: "```[\\s\\S]*?(?:```|$)|`[^`\n]*`")

    // MARK: Places

    private static func place(_ d: Doubt, in text: String) -> Range<String.Index>? {
        guard !d.text.isEmpty else { return nil }
        var from = text.startIndex, n = 0
        while let r = text.range(of: d.text, range: from..<text.endIndex) {
            if n == d.occurrence { return r }
            n += 1
            from = r.upperBound
        }
        return nil
    }

    static func count(_ needle: String, in text: String) -> Int {
        guard !needle.isEmpty else { return 0 }
        var from = text.startIndex, n = 0
        while let r = text.range(of: needle, range: from..<text.endIndex) { n += 1; from = r.upperBound }
        return n
    }

    private static func codeRanges(_ text: String) -> [Range<String.Index>] {
        guard text.utf8.contains(UInt8(ascii: "`")), let re = codeMarks else { return [] }
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
    }

    /// Inside the words or the address of a link that's already there.
    private static func inLink(_ r: Range<String.Index>, _ text: String) -> Bool {
        let after = text[r.upperBound...].prefix { !$0.isNewline }
        guard let close = after.firstIndex(where: { "[]()".contains($0) }) else { return false }
        if after[close] == "]" { return after[after.index(after: close)...].first == "(" }
        guard after[close] == ")" else { return false }
        let before = text[..<r.lowerBound].reversed().prefix { !$0.isNewline }
        return String(before.reversed()).range(of: #"\]\([^)\s]*$"#, options: .regularExpression) != nil
    }

    /// The sentence that ends at `i` (its full stop may come before or after the citation).
    private static func sentence(before i: String.Index, in text: String) -> String {
        let head = text[..<i]
        let start = head.range(of: "\n", options: .backwards)?.upperBound ?? text.startIndex
        let line = String(text[start..<i]).replacingOccurrences(of: #"\s*\[\d+(?:,\s*\d+)*\]"#, with: "", options: .regularExpression)
        let last = Sentences.split(line, maxLength: 2_000).last ?? line
        return AnswerShape.plain(last).trimmingCharacters(in: CharacterSet(charactersIn: " -*•#|>"))
    }
}

/// The words on a page that back a claim.
public enum QuoteFinder {
    /// The sentence closest to what the claim says, if the page really has one like it.
    public static func best(for claim: String, in page: String) -> (quote: String, backed: Bool)? {
        let want = Set(ClaimCheck.tokens(claim)).subtracting(ClaimCheck.stopWords)
        guard want.count >= 2 else { return nil }
        var best: (String, Double, Bool)?
        for s in Sentences.split(page) where s.count >= 12 {
            let have = ClaimCheck.tokens(s)
            let hits = want.filter { w in have.contains { $0 == w || ClaimCheck.sameStem($0, w) } }.count
            let share = Double(hits) / Double(want.count)
            guard share >= 0.4 else { continue }
            let backed = ClaimCheck.check(claim, quote: s).isBacked
            let score = share + (backed ? 0.5 : 0)
            if score > (best.map { $0.1 } ?? 0) { best = (s, score, backed) }
        }
        return best.map { ($0.0, $0.2) }
    }
}

/// Settles a doubt with what web pages say, without a model.
public enum DoubtCheck {
    public enum Result: Hashable, Sendable {
        /// A page has the same thing (its place in `pages`).
        case agrees(page: Int)
        /// Pages have this instead.
        case says(String, page: Int)
        case unclear
    }

    public static func settle(_ d: Doubt, pages: [String]) -> Result {
        let mine = Set(ClaimCheck.tokens(d.text))
        let about = Set(ClaimCheck.tokens(d.sentence)).subtracting(ClaimCheck.stopWords).subtracting(mine).filter { !($0.first?.isNumber ?? true) }
        guard about.count >= 2 else { return .unclear }
        let number = ClaimCheck.numbers(in: d.text).first
        var agrees: [Int: Int] = [:], others: [String: (count: Int, page: Int)] = [:]
        for (i, page) in pages.enumerated() {
            for s in Sentences.split(page) {
                let words = ClaimCheck.tokens(s)
                let hits = about.filter { w in words.contains { $0 == w || ClaimCheck.sameStem($0, w) } }.count
                guard Double(hits) / Double(about.count) >= 0.5 else { continue }
                if let number {
                    let found = ClaimCheck.numberWords(in: s)
                    if found.contains(where: { $0.value == number }) { agrees[i, default: 0] += 1 }
                    else if found.count == 1, let other = found.first { others[other.text, default: (0, i)].count += 1 }
                } else if mine.isSubset(of: Set(words)) {
                    agrees[i, default: 0] += 1
                } else if let other = d.nearly.first(where: { !$0.hasSuffix("…") && Set(ClaimCheck.tokens($0)).isSubset(of: Set(words)) }) {
                    others[other, default: (0, i)].count += 1
                }
            }
        }
        let best = others.max { $0.value.count < $1.value.count }
        if let page = agrees.keys.min(), agrees.values.reduce(0, +) >= (best?.value.count ?? 0) { return .agrees(page: page) }
        if let best { return .says(best.key, page: best.value.page) }
        return .unclear
    }
}

extension MarkdownBlock {
    /// Everything written in it, code aside.
    public var words: [String] {
        switch self {
        case .heading(_, let t), .paragraph(let t): return [t]
        case .list(let items): return items.map(\.text)
        case .quote(let inner): return inner.flatMap(\.words)
        case .table(let header, _, let rows): return header + rows.flatMap { $0 }
        case .code, .math, .rule: return []
        }
    }
}
