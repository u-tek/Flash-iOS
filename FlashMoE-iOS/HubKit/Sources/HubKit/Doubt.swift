/*
 * Doubt.swift — the names, dates and numbers a model on the phone wasn't sure of.
 *
 * The engines report how likely each written token was and what else was likely in its
 * place. Most uncertainty is only wording ("big" or "large"), so this looks at facts
 * alone, and counts only rivals of the same kind: another number for a number, another
 * name for a name. It can't see mistakes the model is confident about.
 */

import Foundation

/// How sure the model was of one token it wrote.
public struct TokenScore: Codable, Hashable, Sendable {
    public struct Rival: Codable, Hashable, Sendable {
        public var text: String
        public var probability: Double
        public init(_ text: String, _ probability: Double) { self.text = text; self.probability = probability }
    }
    public var text: String
    public var probability: Double
    /// The other likely tokens at this place, likeliest first (not the one written).
    public var rivals: [Rival]
    public init(_ text: String, _ probability: Double, rivals: [Rival] = []) {
        self.text = text; self.probability = probability; self.rivals = rivals
    }
}

public struct Doubt: Codable, Hashable, Sendable {
    /// The words, as they stand in the reply.
    public var text: String
    /// Which occurrence of `text` in the reply it is, from 0.
    public var occurrence: Int
    /// 0…1: how much of the model's weight was on what it wrote.
    public var confidence: Double
    /// What it nearly wrote ("…": it would have gone on differently from there).
    public var nearly: [String]
    /// The sentence around it, for checking online.
    public var sentence: String
    /// Checked online and found right: nothing to mark any more.
    public var settled: Bool?

    public init(text: String, occurrence: Int, confidence: Double, nearly: [String], sentence: String) {
        self.text = text; self.occurrence = occurrence; self.confidence = confidence; self.nearly = nearly; self.sentence = sentence
    }

    /// Where the doubts are in the text as shown (Markdown marks may be gone from it).
    public static func ranges(_ doubts: [Doubt], in shown: String) -> [(doubt: Doubt, range: Range<String.Index>)] {
        doubts.compactMap { d in
            var from = shown.startIndex, last: Range<String.Index>?, n = 0
            while let r = shown.range(of: d.text, range: from..<shown.endIndex) {
                last = r
                if n == d.occurrence { break }
                n += 1
                from = r.upperBound
            }
            return last.map { (d, $0) }
        }
    }
}

public enum DoubtFinder {
    /// `tokens`: the reply's tokens in order. Ones that aren't in `reply` (end marks,
    /// tool calls) are passed over. At most `limit` doubts, the strongest.
    public static func find(in reply: String, tokens: [TokenScore], threshold: Double = 0.6, limit: Int = 12) -> [Doubt] {
        let c = Array(reply)
        let owner = align(c, tokens)
        var found: [(range: Range<Int>, confidence: Double, nearly: [String])] = []
        for w in facts(c) {
            guard let d = weigh(w, c, owner, tokens), d.confidence < threshold else { continue }
            if let last = found.last, last.range.upperBound + 1 == w.range.lowerBound, c[last.range.upperBound] == " " {
                // "Marie Curie" is one doubt, not two
                let worse = d.confidence < last.confidence
                let head = String(c[last.range]) + " "
                found[found.count - 1] = (last.range.lowerBound..<w.range.upperBound, min(last.confidence, d.confidence),
                                          worse ? d.nearly.map { head + $0 } : last.nearly)
            } else {
                found.append((w.range, d.confidence, d.nearly))
            }
        }
        let kept = Set(found.indices.sorted { found[$0].confidence < found[$1].confidence }.prefix(limit))
        return found.indices.filter { kept.contains($0) }.map { i in
            let f = found[i], text = String(c[f.range])
            return Doubt(text: text, occurrence: count(of: Array(text), in: c, before: f.range.lowerBound),
                         confidence: (f.confidence * 1000).rounded() / 1000, nearly: f.nearly, sentence: sentence(around: f.range, c))
        }
    }

    /// The tokens of the answer: those after the thinking. Empty when the reply never
    /// left it.
    public static func afterThinking(_ tokens: [TokenScore], startsInside: Bool) -> [TokenScore] {
        var tail = "", cut: Int?
        for (i, t) in tokens.enumerated() {
            tail = String((tail + t.text).suffix(t.text.count + 8))
            if tail.contains("</think>") { cut = i + 1; tail = "" }
        }
        if let cut { return Array(tokens[cut...]) }
        return startsInside ? [] : tokens
    }

    // MARK: Lining tokens up with the reply

    /// For each character of the reply, the token that wrote it (-1: unknown).
    static func align(_ c: [Character], _ tokens: [TokenScore]) -> [Int] {
        var owner = [Int](repeating: -1, count: c.count)
        var at = 0
        var part: Int?   // it wrote only some of a character's bytes: an emoji takes a few of them
        for (i, t) in tokens.enumerated() where at < c.count {
            let piece = Array(t.text)
            if piece.contains("\u{FFFD}") { part = part ?? i; continue }
            guard !piece.isEmpty else { continue }
            defer { part = nil }
            if matches(c, at, piece) {
                for k in 0..<piece.count { owner[at + k] = i }
                at += piece.count
                continue
            }
            if let p = part, let jump = (at..<min(c.count, at + 8)).first(where: { matches(c, $0, piece) }) {
                for k in at..<jump { owner[k] = p }
                for k in 0..<piece.count { owner[jump + k] = i }
                at = jump + piece.count
                continue
            }
            // spaces the app trimmed, at the start of the reply or around a tool call
            let bare = Array(t.text.drop(while: \.isWhitespace))
            var p = at
            while p < c.count, c[p].isWhitespace { p += 1 }
            if !bare.isEmpty, matches(c, p, bare) {
                for k in 0..<bare.count { owner[p + k] = i }
                at = p + bare.count
            } else if bare.count >= 4, let jump = (at..<min(c.count, at + 80)).first(where: { matches(c, $0, bare) }) {
                for k in 0..<bare.count { owner[jump + k] = i }
                at = jump + bare.count
            }
        }
        return owner
    }

    private static func matches(_ c: [Character], _ at: Int, _ piece: [Character]) -> Bool {
        guard at + piece.count <= c.count else { return false }
        for k in 0..<piece.count where c[at + k] != piece[k] { return false }
        return true
    }

    // MARK: Facts

    enum Kind { case number, name }
    struct Fact { var range: Range<Int>; var kind: Kind }

    /// Numbers, and capitalised words that aren't just starting a sentence. Code,
    /// links, citations, list numbers and headings are left out.
    static func facts(_ c: [Character]) -> [Fact] {
        var out: [Fact] = []
        var i = 0, lineStart = true, sentenceStart = true, heading = false
        while i < c.count {
            let ch = c[i]
            if ch.isNewline { lineStart = true; sentenceStart = true; heading = false; i += 1; continue }
            if ch == "`" {
                let fence = i + 2 < c.count && c[i + 1] == "`" && c[i + 2] == "`"
                var j = i + (fence ? 3 : 1)
                if fence { while j + 2 < c.count, !(c[j] == "`" && c[j + 1] == "`" && c[j + 2] == "`") { j += 1 }; j += 3 }
                else { while j < c.count, c[j] != "`", !c[j].isNewline { j += 1 }; j += 1 }
                i = min(j, c.count); lineStart = false; sentenceStart = false; continue
            }
            if lineStart, ch == "#" { heading = true }
            if ch == "[", let close = c[i...].prefix(12).firstIndex(of: "]"), c[(i + 1)..<close].allSatisfy({ $0.isNumber || $0 == "," || $0 == " " }) {
                i = close + 1; continue                       // [3]
            }
            if ch == "(", i > 0, c[i - 1] == "]" {             // a link's address
                while i < c.count, c[i] != ")", !c[i].isWhitespace { i += 1 }
                continue
            }
            guard ch.isLetter || ch.isNumber else {
                if ".!?:".contains(ch) { sentenceStart = true }
                else if !ch.isWhitespace, !"*_\"“‘'(->•#|".contains(ch) { sentenceStart = false }
                i += 1; continue
            }
            var j = i
            while j < c.count {
                if c[j].isLetter || c[j].isNumber { j += 1; continue }
                let inner = j + 1 < c.count && (c[j + 1].isLetter || c[j + 1].isNumber)
                if inner, "'’-".contains(c[j]) { j += 1; continue }
                if inner, ".,:/".contains(c[j]), c[j - 1].isNumber, c[j + 1].isNumber { j += 1; continue }
                break
            }
            let word = i..<j
            if String(c[word]).hasPrefix("http") {
                while j < c.count, !c[j].isWhitespace, c[j] != ")" { j += 1 }
            } else if ch.isNumber {
                let listMark = lineStart && j < c.count && (c[j] == "." || c[j] == ")") && c[word].allSatisfy(\.isNumber)
                if !listMark { out.append(Fact(range: word, kind: .number)) }
            } else if ch.isUppercase, !heading, word.count > 1 {
                let hasDigit = c[word].contains(where: \.isNumber)
                let contraction = c[word].prefix(2).elementsEqual(["I", "'"]) || c[word].prefix(2).elementsEqual(["I", "’"])
                if (!sentenceStart || hasDigit), !contraction { out.append(Fact(range: word, kind: .name)) }
            }
            lineStart = false
            sentenceStart = false
            i = j
        }
        return out
    }

    // MARK: Weighing

    private static func weigh(_ w: Fact, _ c: [Character], _ owner: [Int], _ tokens: [TokenScore]) -> (confidence: Double, nearly: [String])? {
        var confidence = 1.0, worst = 1.0
        var nearly: [String] = []
        var i = w.range.lowerBound
        var known = false
        while i < w.range.upperBound {
            let t = owner[i]
            guard t >= 0 else { i += 1; continue }
            known = true
            var end = i
            while end < w.range.upperBound, owner[end] == t { end += 1 }
            let first = i == w.range.lowerBound
            let head = String(c[w.range.lowerBound..<i]), rest = String(c[i..<w.range.upperBound])
            var against = 0.0
            var seen: [(String, Double)] = []
            for r in tokens[t].rivals {
                let bare = r.text.trimmingCharacters(in: .whitespaces)
                if first {
                    guard let k = kind(bare), k == w.kind, !agrees(bare, rest) else { continue }
                    seen.append((bare, r.probability))
                } else if r.text.first?.isWhitespace == true || bare.isEmpty || bare.first.map({ ".,;:)".contains($0) }) == true {
                    guard w.kind == .number else { continue }     // the number could have ended here: 15, not 150
                    seen.append(("", r.probability))
                } else {
                    guard bare.first?.isNumber == (c[i].isNumber), !agrees(bare, rest) else { continue }
                    seen.append((bare, r.probability))
                }
                against += r.probability
            }
            let mine = tokens[t].probability
            let sure = against > 0 ? mine / (mine + against) : 1
            confidence *= sure
            if sure < worst {
                worst = sure
                var list: [String] = []
                for (text, p) in seen where p >= 0.08 && list.count < 2 {
                    let whole = head + text
                    let more = !text.isEmpty && (w.kind == .number ? end < w.range.upperBound : text.count < 4)
                    let shown = more ? whole + "…" : whole
                    if !whole.isEmpty, !list.contains(shown) { list.append(shown) }
                }
                nearly = list
            }
            i = end
        }
        return known ? (confidence, nearly) : nil
    }

    private static func kind(_ s: String) -> Kind? {
        guard let f = s.first(where: { !"$€£~(\"“*".contains($0) }) else { return nil }
        return f.isNumber ? .number : f.isUppercase ? .name : nil
    }

    /// Whether the rival token would have led to the same word ("Ky" for "Kyoto").
    private static func agrees(_ rival: String, _ word: String) -> Bool {
        let a = rival.lowercased(), b = word.lowercased()
        return b.hasPrefix(a) || a.hasPrefix(b) && a.dropFirst(b.count).first.map { !$0.isLetter && !$0.isNumber } ?? true
    }

    // MARK: Around it

    private static func count(of needle: [Character], in c: [Character], before: Int) -> Int {
        var n = 0, i = 0
        while i < before {
            if matches(c, i, needle) { n += 1; i += needle.count } else { i += 1 }
        }
        return n
    }

    private static func sentence(around r: Range<Int>, _ c: [Character]) -> String {
        func stop(_ i: Int) -> Bool { c[i].isNewline || (".!?".contains(c[i]) && (i + 1 >= c.count || c[i + 1].isWhitespace)) }
        var a = r.lowerBound, b = r.upperBound
        while a > 0, !stop(a - 1) { a -= 1 }
        while b < c.count, !stop(b) { b += 1 }
        if b < c.count, !c[b].isNewline { b += 1 }
        return String(c[a..<b]).replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: " -*•#"))
    }
}
