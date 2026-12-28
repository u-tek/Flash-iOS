/*
 * Receipts.swift — claims that can be checked against the page they came from.
 *
 * A model is shown a page as numbered sentences and answers with a sentence number
 * per claim, so the quote is the page's own text, never the model's copy of it.
 * `ClaimCheck` then compares claim and quote without a model: numbers in the claim
 * must be in the quote, and so must its names. `QuoteCheck` is for quotes a model did
 * write out: it finds them on the page, or says they aren't there.
 */

import Foundation

// MARK: - Sentences

public enum Sentences {
    /// Full stops and question marks of other scripts: Hindi, Arabic, Urdu, Amharic, Armenian, Burmese, Khmer, Tibetan.
    private static let otherStops: Set<Character> = ["।", "॥", "؟", "۔", "።", "\u{589}", "။", "។", "།"]

    /// Splits text into sentences. Lines are kept apart; abbreviations, initials and
    /// decimals don't end a sentence. Very long ones are cut at a comma or a space.
    public static func split(_ text: String, maxLength: Int = 420) -> [String] {
        var out: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let chars = Array(line)
            var start = 0, i = 0
            while i < chars.count {
                let c = chars[i]
                if c == "." || c == "!" || c == "?" || c == "。" || c == "！" || c == "？" || otherStops.contains(c) {
                    var end = i + 1
                    while end < chars.count, "\"'”’)]".contains(chars[end]) || chars[end] == "." { end += 1 }
                    end = afterCitations(chars, end)
                    let cjk = c != "." && c != "!" && c != "?"
                    let atEnd = end >= chars.count
                    let spaced = !atEnd && chars[end].isWhitespace
                    if cjk || atEnd || (spaced && !(c == "." && isAbbreviation(chars, start, i)) && startsSentence(chars, end)) {
                        append(String(chars[start..<end]), maxLength, &out)
                        start = end
                    }
                    i = end
                } else {
                    i += 1
                }
            }
            if start < chars.count { append(String(chars[start...]), maxLength, &out) }
        }
        return out
    }

    /// Source numbers right after a full stop belong to its sentence: "… in 1956.[1][2] Then".
    private static func afterCitations(_ chars: [Character], _ at: Int) -> Int {
        var end = at
        while end < chars.count, chars[end] == "[" {
            var i = end + 1
            while i < chars.count, chars[i].isNumber || chars[i] == "," || chars[i] == " " { i += 1 }
            guard i > end + 1, i < chars.count, chars[i] == "]", chars[end + 1].isNumber else { break }
            end = i + 1
        }
        return end
    }

    /// "[1] First sentence.\n[2] …", as shown to a model.
    public static func numbered(_ sentences: [String], from first: Int = 1) -> String {
        sentences.enumerated().map { "[\($0.offset + first)] \($0.element)" }.joined(separator: "\n")
    }

    private static func append(_ s: String, _ maxLength: Int, _ out: inout [String]) {
        var rest = Substring(s.trimmingCharacters(in: .whitespaces))
        while rest.count > maxLength {
            let head = rest.prefix(maxLength)
            let cut = head.lastIndex(where: { ",;:，；".contains($0) }).map { head.index(after: $0) }
                ?? head.lastIndex(of: " ") ?? head.endIndex
            guard cut > rest.startIndex else { break }
            out.append(rest[..<cut].trimmingCharacters(in: .whitespaces))
            rest = Substring(rest[cut...].trimmingCharacters(in: .whitespaces))
        }
        if rest.contains(where: { $0.isLetter || $0.isNumber }) { out.append(String(rest)) }
    }

    private static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "prof", "sr", "jr", "st", "vs", "etc", "inc", "ltd", "co", "corp", "no", "vol", "fig",
        "e.g", "i.e", "approx", "dept", "gen", "gov", "sen", "rep", "rev", "u.s", "u.k", "a.m", "p.m", "al", "ca", "pp",
        "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec",
    ]

    private static func isAbbreviation(_ c: [Character], _ start: Int, _ dot: Int) -> Bool {
        var j = dot
        while j > start, !c[j - 1].isWhitespace, !"(\"“‘".contains(c[j - 1]) { j -= 1 }
        let word = String(c[j..<dot]).lowercased()
        if word.count == 1, word.first!.isLetter { return true }   // an initial: "J. Smith"
        return abbreviations.contains(word)
    }

    /// Whether what follows the full stop looks like a new sentence.
    private static func startsSentence(_ c: [Character], _ from: Int) -> Bool {
        var k = from
        while k < c.count, c[k].isWhitespace || "\"'“‘([".contains(c[k]) { k += 1 }
        return k >= c.count || !c[k].isLowercase
    }
}

// MARK: - Quotes on a page

public enum QuoteCheck {
    /// The page's own text for a quote, or nil if it isn't on the page. Case, spacing,
    /// quote marks, dashes and reference marks like [12] don't count; words do. A quote
    /// shortened with "…" must have its parts in order and close together.
    public static func find(_ quote: String, in page: String) -> String? {
        let p = Folded(page)
        let parts = quote.replacingOccurrences(of: "...", with: "…").replacingOccurrences(of: "[…]", with: "…")
            .split(separator: "…").map { Folded(String($0)).chars }.filter { !$0.isEmpty }
        let length = parts.reduce(0) { $0 + $1.count }
        guard length >= 12, parts.allSatisfy({ $0.count >= 4 }) else { return nil }   // too short to prove anything

        var from = 0
        while let first = p.range(of: parts[0], from: from) {
            var end = first.upperBound, ok = true
            for part in parts.dropFirst() {
                guard let r = p.range(of: part, from: end), r.lowerBound - end <= 600 else { ok = false; break }
                end = r.upperBound
            }
            if ok { return p.original(first.lowerBound..<end) }
            from = first.lowerBound + 1
        }
        return nil
    }

    /// Text reduced to what matters for comparing, with the way back to the original.
    struct Folded {
        var chars: [Character] = []
        private var at: [String.Index] = []
        private let source: String

        init(_ s: String) {
            source = s
            var i = s.startIndex
            while i < s.endIndex {
                let c = s[i]
                // reference marks: [12], [a], [citation needed]
                if c == "[", let close = s[i...].prefix(20).firstIndex(of: "]") {
                    let inside = s[s.index(after: i)..<close]
                    if inside.allSatisfy(\.isNumber) || inside.count == 1 || inside == "citation needed" {
                        i = s.index(after: close); continue
                    }
                }
                if c.isLetter || c.isNumber || "%$€£+".contains(c) {
                    for f in String(c).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) { chars.append(f); at.append(i) }
                } else if (c == "." || c == ","), let last = chars.last, last.isNumber,
                          s.index(after: i) < s.endIndex, s[s.index(after: i)].isNumber {
                    chars.append(c); at.append(i)      // 3.5 is not 35
                } else if !isInvisible(c), let last = chars.last, last != " ", !(c == "'" || c == "’") {
                    chars.append(" "); at.append(i)
                }
                i = s.index(after: i)
            }
            while chars.last == " " { chars.removeLast(); at.removeLast() }
        }

        private func isInvisible(_ c: Character) -> Bool {
            c.unicodeScalars.allSatisfy { $0.properties.generalCategory == .format }
        }

        /// Whole words only: "art" is not found in "start".
        func range(of needle: [Character], from: Int) -> Range<Int>? {
            guard !needle.isEmpty, chars.count >= needle.count else { return nil }
            var i = max(0, from)
            while i + needle.count <= chars.count {
                if chars[i] == needle[0], (i == 0 || chars[i - 1] == " "),
                   (i + needle.count == chars.count || chars[i + needle.count] == " "),
                   chars[i..<(i + needle.count)].elementsEqual(needle) {
                    return i..<(i + needle.count)
                }
                i += 1
            }
            return nil
        }

        func original(_ r: Range<Int>) -> String {
            var end = source.index(after: at[r.upperBound - 1])
            while end < source.endIndex, ".!?”\"’)".contains(source[end]) { end = source.index(after: end) }
            return String(source[at[r.lowerBound]..<end])
        }
    }
}

// MARK: - Does the quote back the claim?

public enum ClaimCheck {
    public enum Verdict: Codable, Hashable, Sendable {
        /// Every number and name in the claim is in the quote.
        case backed
        /// These aren't in the quote.
        case missing([String])
        /// The two share too few words to be about the same thing.
        case unrelated
        public var isBacked: Bool { self == .backed }
    }

    /// `context` is text that may supply names but not numbers: the page's title and the
    /// sentence before the quote ("The company…" after "Apple said…").
    public static func check(_ claim: String, quote: String, context: String = "") -> Verdict {
        let have = Set(numbers(in: quote))
        var missing: [String] = []
        for n in numberWords(in: claim) where !have.contains(where: { same($0, n.value) }) { missing.append(n.text) }
        let words = Set(tokens(quote + " " + context))
        for name in names(in: claim) where !tokens(name).allSatisfy({ w in words.contains(w) || words.contains(where: { sameStem($0, w) }) }) {
            missing.append(name)
        }
        if !missing.isEmpty { return .missing(missing) }
        let mine = Set(tokens(claim)).subtracting(stopWords)
        guard !mine.isEmpty else { return .unrelated }
        let shared = mine.filter { w in words.contains(w) || words.contains(where: { sameStem($0, w) }) }
        return Double(shared.count) / Double(mine.count) >= 0.34 ? .backed : .unrelated
    }

    // MARK: Numbers

    public static func numbers(in text: String) -> [Double] { numberWords(in: text).map(\.value) }

    private static let small: [String: Double] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "half": 0.5, "twice": 2, "dozen": 12,
        "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]
    private static let scales: [String: Double] = [
        "hundred": 100, "thousand": 1e3, "k": 1e3, "million": 1e6, "m": 1e6, "mn": 1e6, "billion": 1e9, "bn": 1e9, "b": 1e9, "trillion": 1e12, "tn": 1e12,
    ]

    /// Numbers as written and as values: "1,200", "3.5 million", "$2bn", "seven".
    static func numberWords(in text: String) -> [(text: String, value: Double)] {
        var out: [(String, Double)] = []
        let c = Array(text)
        var i = 0
        while i < c.count {
            if c[i].isASCII, c[i].isNumber {
                // digits inside a word (A20, Qwen4) name something; they aren't amounts
                if i > 0, c[i - 1].isLetter || (c[i - 1] == "-" && i > 1 && c[i - 2].isLetter) {
                    while i < c.count, c[i].isLetter || c[i].isNumber { i += 1 }
                    continue
                }
                var j = i, digits = ""
                while j < c.count {
                    if c[j].isASCII, c[j].isNumber { digits.append(c[j]); j += 1 }
                    else if c[j] == ",", j + 3 < c.count + 0, c[(j + 1)...].prefix(3).allSatisfy({ $0.isASCII && $0.isNumber }),
                            c[(j + 1)...].prefix(3).count == 3 { j += 1 }
                    else if c[j] == ".", j + 1 < c.count, c[j + 1].isASCII, c[j + 1].isNumber, !digits.contains(".") { digits.append("."); j += 1 }
                    else { break }
                }
                var value = Double(digits) ?? 0, end = j
                // a scale after it: "3.5 million", "2bn"
                var k = j
                if k < c.count, c[k] == " " || c[k] == "-" { k += 1 }
                var w = k
                while w < c.count, c[w].isLetter { w += 1 }
                let word = String(c[k..<w]).lowercased()
                if let s = scales[word], word.count > 1 || k == j { value *= s; end = w }
                out.append((String(c[i..<end]), value))
                i = max(end, j)
            } else if c[i].isLetter {
                var j = i
                while j < c.count, c[j].isLetter || c[j].isNumber { j += 1 }
                var raw = String(c[i..<j])
                if var v = small[raw.lowercased()], raw.lowercased() != "one" {   // "one" is mostly a pronoun
                    if v >= 20, j < c.count, c[j] == "-" {   // "twenty-five"
                        var k = j + 1
                        while k < c.count, c[k].isLetter { k += 1 }
                        if let unit = small[String(c[(j + 1)..<k]).lowercased()], unit >= 1, unit < 10 { v += unit; raw = String(c[i..<k]); j = k }
                    }
                    out.append((raw, v))
                }
                i = j
            } else { i += 1 }
        }
        return out
    }

    /// Equal, or the claim rounded the quote's figure (11.3 → 11, 98,020 → 98,000).
    static func same(_ quote: Double, _ claim: Double) -> Bool {
        if quote == claim { return true }
        guard claim != 0, quote != 0, !(1500...2100).contains(claim) || claim.rounded() != claim else { return false }
        return abs(quote - claim) / abs(quote) <= 0.03 && (claim.rounded() == claim || abs(quote - claim) < 0.051)
    }

    // MARK: Names and words

    /// Capitalised words that don't start a sentence, neighbours joined ("Washington University").
    static func names(in text: String) -> [String] {
        var out: [String] = [], current: [String] = []
        var starts = true
        for raw in text.split(separator: " ") {
            let word = raw.trimmingCharacters(in: .punctuationCharacters)
            let capital = word.first?.isUppercase == true && word.count > 1
            let allCaps = word.count > 1 && word.allSatisfy { $0.isUppercase || $0.isNumber } && word.contains(where: \.isLetter)
            let digitName = word.contains(where: \.isNumber) && word.first?.isLetter == true
            if (capital && !starts) || allCaps || digitName { current.append(word) }
            else if !current.isEmpty { out.append(current.joined(separator: " ")); current = [] }
            let ends = raw.last.map { ".!?:".contains($0) } ?? false
            if ends || raw.last == ",", !current.isEmpty { out.append(current.joined(separator: " ")); current = [] }
            starts = ends
        }
        if !current.isEmpty { out.append(current.joined(separator: " ")) }
        return out
    }

    static func tokens(_ s: String) -> [String] {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "’s", with: "").replacingOccurrences(of: "'s", with: "")
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    /// "improves" and "improved", "Japan" and "Japanese".
    static func sameStem(_ a: String, _ b: String) -> Bool {
        let n = min(a.count, b.count)
        guard n >= 4 else { return false }
        return a.commonPrefix(with: b).count >= max(4, Int((Double(max(a.count, b.count)) * 0.6).rounded(.up)))
    }

    static let stopWords: Set<String> = [
        "the", "a", "an", "and", "or", "of", "to", "in", "on", "at", "for", "with", "by", "from", "as", "is", "are", "was", "were",
        "be", "been", "has", "have", "had", "it", "its", "this", "that", "these", "those", "than", "then", "but", "not", "no", "can",
        "could", "will", "would", "may", "might", "which", "who", "what", "when", "where", "how", "about", "into", "over", "their",
        "they", "he", "she", "his", "her", "also", "more", "most", "some", "such", "there", "one", "only", "both", "each", "other",
    ]
}
