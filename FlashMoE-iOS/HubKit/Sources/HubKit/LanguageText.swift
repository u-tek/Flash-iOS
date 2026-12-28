/*
 * LanguageText.swift — a text cut into words, for any script: at the spaces where there are some, otherwise
 * the way that uses the most common words. Also what of a mixed text is in the language, and whether two ways
 * of writing a reading say the same (tiānqì, tian1 qi4, tiān qì).
 */

import Foundation

/// A piece of a text: a word, or what's between two.
public struct LanguagePiece: Hashable, Sendable {
    public var text: String
    /// Its place in the text, counted in characters.
    public var range: Range<Int>
    public var isWord: Bool
    /// The dictionary's form of it: hablar for hablo. Nil: it isn't in there.
    public var base: String?
    /// Somebody's name, or a number: nothing to know.
    public var isName: Bool
}

public enum LanguageText {
    static func fold(_ s: String) -> String { s.precomposedStringWithCanonicalMapping.lowercased() }

    /// Whether `part` stands in `text`, as a word of its own where words have spaces. Both in small letters.
    static func holds(_ text: String, _ part: String, spaced: Bool) -> Bool {
        guard !part.isEmpty else { return false }
        guard spaced else { return text.contains(part) }
        var from = text.startIndex
        while let r = text.range(of: part, range: from..<text.endIndex) {
            let before = r.lowerBound == text.startIndex || !text[text.index(before: r.lowerBound)].isLetter
            if before, r.upperBound == text.endIndex || !text[r.upperBound].isLetter { return true }
            from = text.index(after: r.lowerBound)
        }
        // characters have no spaces around them, whatever the sentence is written in
        return part.unicodeScalars.contains { $0.value >= 0x2E80 } && text.contains(part)
    }

    /// All of `text` in order. `names`: people and set phrases that count as one word even when no dictionary has them.
    /// `tokens`: something that cuts a language nobody has a dictionary for, such as Apple's tokenizer.
    public static func pieces(_ text: String, _ pack: LanguagePack, _ words: any LanguageLexicon, names: [String] = [], tokens: ((String) -> [String])? = nil) -> [LanguagePiece] {
        let c = Array(text), way = pack.way
        var out: [LanguagePiece] = [], i = 0
        func add(_ r: Range<Int>, word: Bool, name: Bool = false) {
            guard !r.isEmpty else { return }
            let t = String(c[r])
            if !word, let last = out.last, !last.isWord { out[out.count - 1].text += t; out[out.count - 1].range = last.range.lowerBound..<r.upperBound; return }
            out.append(LanguagePiece(text: t, range: r, isWord: word, base: word && !name ? words.entries(t).first?.text : nil, isName: name))
        }
        let people = Set(names.map(fold))
        while i < c.count {
            let from = i
            if way.has(c[i]) {
                if pack.hasSpaces {
                    while i < c.count, way.has(c[i]) || (i > from && i + 1 < c.count && "'’-·".contains(c[i]) && way.has(c[i + 1])) { i += 1 }
                    let t = fold(String(c[from..<i]))
                    // l'eau, dell'arte: what's before the apostrophe is a word of its own when the whole isn't one
                    if let cut = c[from..<i].lastIndex(where: { "'’".contains($0) }), !words.has(t), words.has(String(c[(cut + 1)..<i])) {
                        add(from..<(cut + 1), word: false); add((cut + 1)..<i, word: true)
                    } else { add(from..<i, word: true, name: people.contains(t)) }
                } else {
                    while i < c.count, way.has(c[i]) { i += 1 }
                    for r in cut(Array(c[from..<i]), words, people, tokens) { add((from + r.lowerBound)..<(from + r.upperBound), word: true, name: people.contains(fold(String(c[(from + r.lowerBound)..<(from + r.upperBound)])))) }
                }
            } else if c[i].isLetter || c[i].isNumber {
                // another script, or a number
                while i < c.count, (c[i].isLetter || c[i].isNumber), !way.has(c[i]) { i += 1 }
                add(from..<i, word: true, name: true)
            } else { i += 1; add(from..<i, word: false) }
        }
        return out
    }

    /// The way through a line without spaces that's likeliest when each word is as common as its place says.
    private static func cut(_ c: [Character], _ words: any LanguageLexicon, _ people: Set<String>, _ tokens: ((String) -> [String])?) -> [Range<Int>] {
        let longest = max(words.longest, people.map(\.count).max() ?? 0)
        if longest == 0 {
            var out: [Range<Int>] = [], at = 0
            for t in tokens?(String(c)) ?? [] where !t.isEmpty && at + t.count <= c.count { out.append(at..<(at + t.count)); at += t.count }
            return at == c.count ? out : c.indices.map { $0..<($0 + 1) }
        }
        var best = [(cost: Double, from: Int)](repeating: (.infinity, 0), count: c.count + 1)
        best[0].cost = 0
        for end in 1...c.count {
            for size in 1...min(longest, end) {
                let from = end - size, t = String(c[from..<end])
                let cost: Double
                if people.contains(t) { cost = 5 }
                else if words.has(t) { cost = log(Double(words.rank(t) ?? 200_000)) + 2.3 }
                else if size == 1 { cost = 16 }
                else { continue }
                if best[from].cost + cost < best[end].cost { best[end] = (best[from].cost + cost, from) }
            }
        }
        var out: [Range<Int>] = [], at = c.count
        while at > 0 { out.append(best[at].from..<at); at = best[at].from }
        return out.reversed()
    }

    /// The stretches of a mixed text that are in the language: 天气很好 in "You wrote 天气很好, and that's right."
    /// `else`: the script around it. When the two share their letters, what's between quotes or stars counts.
    public static func stretches(_ text: String, _ pack: LanguagePack, else other: LanguageScript) -> [Range<Int>] {
        let c = Array(text), way = pack.way
        var out: [Range<Int>] = []
        if way.isApart(from: other) {
            var i = 0
            while i < c.count {
                guard way.has(c[i]) else { i += 1; continue }
                let from = i; var end = i + 1; i += 1
                // goes on over spaces and commas as long as the language does
                while i < c.count, way.has(c[i]) || c[i].isWhitespace && !c[i].isNewline || c[i].isPunctuation && !"()（）[]【】*_".contains(c[i]) || c[i].isNumber {
                    if way.has(c[i]) { end = i + 1 }
                    i += 1
                }
                // its own full stop belongs to it
                if end < c.count, "。！？؟।".contains(c[end]) { end += 1 }
                i = max(i, end)
                out.append(from..<end)
            }
            return out
        }
        let pairs: [(Character, Character)] = [("“", "”"), ("„", "“"), ("«", "»"), ("\"", "\""), ("*", "*"), ("‘", "’"), ("_", "_")]
        var i = 0
        while i < c.count {
            guard let p = pairs.first(where: { $0.0 == c[i] }) else { i += 1; continue }
            var from = i + 1
            while from < c.count, c[from] == c[i] { from += 1 }   // **so**
            if let end = c[from...].firstIndex(where: { $0 == p.1 || $0.isNewline }), c[end] == p.1, end > from {
                out.append(from..<end); i = end + 1
                while i < c.count, c[i] == p.1 { i += 1 }
            } else { i += 1 }
        }
        return out
    }

    /// A sentence without what doesn't count when two are compared: spaces, stops, capitals.
    static func bare(_ s: String) -> String { String(fold(s).filter { $0.isLetter || $0.isNumber }) }
}

// MARK: - readings

public enum LanguageReading {
    /// A reading as its letters and the tones over them, in order. Marks and digits come out the same.
    struct Sound: Equatable { var letters: String; var tones: [Int] }

    static func sound(_ reading: String, _ pack: LanguagePack) -> Sound {
        var s = reading.lowercased()
        for (a, b) in (pack.aid?.same ?? [:]).sorted(by: { ($1.key.count, $0.key) < ($0.key.count, $1.key) }) { s = s.replacingOccurrences(of: a, with: b) }
        let marks = Dictionary(pack.tones.compactMap { t in t.mark.unicodeScalars.first.map { ($0.value, t.number) } }, uniquingKeysWith: { a, _ in a })
        let numbers = Set(pack.tones.map(\.number)), silent = Set(pack.tones.filter(\.mark.isEmpty).map(\.number))
        var out = Sound(letters: "", tones: [])
        for u in s.decomposedStringWithCanonicalMapping.unicodeScalars {
            if let n = marks[u.value] { out.tones.append(n) }
            else if let n = u.properties.numericValue.map({ Int($0) }), numbers.contains(n), u.isASCII { if !silent.contains(n) { out.tones.append(n) } }
            else if (0x30A1...0x30F6).contains(u.value), let k = Unicode.Scalar(u.value - 0x60) { out.letters.unicodeScalars.append(k) }   // katakana as hiragana
            else if u.properties.isAlphabetic || u.value == 0x308 || u.properties.generalCategory == .nonspacingMark || u.value == 0x30FC { out.letters.unicodeScalars.append(u) }
        }
        out.letters = out.letters.precomposedStringWithCanonicalMapping
        return out
    }

    /// Whether it's written like a reading: it carries a tone, or it's in another script than the text.
    static func looksLikeOne(_ s: String, _ pack: LanguagePack) -> Bool {
        guard pack.aid != nil, s.contains(where: \.isLetter) else { return false }
        if !pack.tones.isEmpty { return !sound(s, pack).tones.isEmpty }
        // kana beside characters
        return s.filter { !$0.isWhitespace }.allSatisfy { $0.unicodeScalars.allSatisfy { (0x3040...0x30FF).contains($0.value) } }
    }

    /// How two readings compare. `of`: the word they're of, for tones that change in speech.
    public enum Match: Sendable { case same, otherTone, otherSound }

    public static func compare(_ said: String, to right: String, of word: String = "", _ pack: LanguagePack) -> Match {
        let a = sound(said, pack), b = sound(right, pack)
        guard a.letters == b.letters else { return .otherSound }
        guard !pack.tones.isEmpty, a.tones != b.tones else { return .same }
        // syllable by syllable where the right one has them apart, to know which character a tone is on
        let parts = right.split(whereSeparator: \.isWhitespace).map { sound(String($0), pack).tones }, c = Array(word)
        let isEven = parts.count == c.count && parts.allSatisfy { $0.count <= 1 }
        let want: [(tone: Int?, of: Character?)] = isEven ? zip(parts, c).map { ($0.first, $1) } : b.tones.map { ($0, nil) }
        let silent = pack.tones.first { $0.mark.isEmpty }?.number
        func fits(_ i: Int, _ k: Int) -> Bool {
            guard i < want.count else { return k == a.tones.count }
            guard let t = want[i].tone ?? silent else { return fits(i + 1, k) }   // no tone there: nothing to say about it
            var may = [t]
            for ch in pack.toneChanges where ch.from == t && (ch.of.isEmpty || want[i].of.map(String.init) == ch.of) {
                // at the end nobody knows what follows: only a word that's known for changing may have changed
                if i + 1 < want.count ? ch.before.isEmpty || (want[i + 1].tone ?? silent).map(ch.before.contains) ?? true : !ch.of.isEmpty || ch.before.isEmpty { may += ch.to }
            }
            if let s = silent, may.contains(s), fits(i + 1, k) { return true }
            return k < a.tones.count && may.contains(a.tones[k]) && fits(i + 1, k + 1)
        }
        return fits(0, 0) ? .same : .otherTone
    }
}
