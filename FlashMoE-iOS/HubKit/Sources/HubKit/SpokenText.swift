/*
 * SpokenText.swift — what a speech model hears, as text for a message. The model reads the
 * same growing sound again and again while someone talks; `SpokenText` keeps the words it has
 * settled on and says how much of the sound is done with, and `Dictated` tidies the words and
 * fits them into what's already typed.
 */

import Foundation

/// One word, in seconds from the start of the sound it was heard in.
public struct HeardWord: Sendable, Equatable {
    public var text: String
    public var start: Double
    public var end: Double
    public init(_ text: String, _ start: Double, _ end: Double) { self.text = text; self.start = start; self.end = end }
}

/// The words so far, from repeated readings of the sound since the last cut.
public struct SpokenText: Sendable {
    /// final: their sound is gone
    public private(set) var done: [String] = []
    /// the latest reading of the sound that's left
    public private(set) var words: [HeardWord] = []
    /// how many of `words` the last two readings agree on
    private var steady = 0
    /// the first word after the last cut, as it was written when the words before it were heard too
    private var carried: String?

    /// a model reads up to 15 s in one go: cut before that
    public static let cutAfter = 11.0
    /// without a full stop to cut at, any pause will do from here
    public static let cutAnywhereAfter = 20.0

    public init() {}

    public var text: String { (done + words.map(\.text)).joined(separator: " ") }
    /// The start of `text` that isn't expected to change.
    public var settled: String { (done + words.prefix(steady).map(\.text)).joined(separator: " ") }
    public var isEmpty: Bool { done.isEmpty && words.isEmpty }

    /// A new reading of `length` seconds of sound. Returns how many seconds at its start are
    /// done with and can be dropped (0: none).
    public mutating func read(_ heard: [HeardWord], length: Double) -> Double {
        var heard = heard
        if let c = carried, let first = heard.first, Self.same(first.text, c) { heard[0].text = Self.cased(first.text, like: c) }
        steady = zip(heard, words).prefix { $0.text == $1.text }.count
        words = heard
        guard length > Self.cutAfter, let at = cut(length) else { return 0 }
        let end = (heard[at].end + heard[at + 1].start) / 2
        done += heard[...at].map(\.text)
        carried = heard[at + 1].text
        words = heard[(at + 1)...].map { HeardWord($0.text, $0.start - end, $0.end - end) }
        steady = max(0, steady - at - 1)
        return end
    }

    /// The last word before a pause to cut at: at the end of a sentence, or after a while anywhere.
    private func cut(_ length: Double) -> Int? {
        guard words.count > 1 else { return nil }
        for i in (0..<(words.count - 1)).reversed() {
            let gap = words[i + 1].start - words[i].end
            // the last words can still change
            guard words[i + 1].end < length - 1 else { continue }
            if Dictated.endsSentence(words[i].text) ? gap >= 0.2 : (length > Self.cutAnywhereAfter && gap >= 0.35) { return i }
        }
        return nil
    }

    /// The first `n` words weren't for us. Returns how many seconds at the start of the sound go with them.
    public mutating func forget(first n: Int) -> Double {
        let gone = min(max(0, n), done.count)
        done.removeFirst(gone)
        let more = min(n - gone, words.count)
        guard more > 0 else { return 0 }
        let from = more < words.count ? max(words[more - 1].end, words[more].start - 0.1) : words[more - 1].end
        words = words[more...].map { HeardWord($0.text, $0.start - from, $0.end - from) }
        carried = nil
        steady = 0
        return from
    }

    static func bare(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
    static func same(_ a: String, _ b: String) -> Bool { !bare(a).isEmpty && bare(a) == bare(b) }
    static func cased(_ s: String, like c: String) -> String {
        guard let f = s.first, let g = c.first, f.isLetter, g.isLetter else { return s }
        return (g.isUppercase ? f.uppercased() : f.lowercased()) + s.dropFirst()
    }
}

public enum Dictated {
    /// How much of the first `n` characters is whole words: no word is cut in two.
    public static func wholeWords(_ s: String, _ n: Int) -> Int {
        let head = s.prefix(n)
        guard let next = s.dropFirst(head.count).first, let last = head.last, !next.isWhitespace, !last.isWhitespace else { return head.count }
        return head.lastIndex(where: \.isWhitespace).map { head.distance(from: head.startIndex, to: $0) + 1 } ?? 0
    }

    public static func endsSentence(_ s: String) -> Bool {
        guard let c = s.last(where: { !"\"”’')]".contains($0) }) else { return false }
        return ".!?…".contains(c)
    }

    /// The same words, whatever the punctuation and capitals: nothing new was said.
    public static func sameWords(_ a: String, _ b: String) -> Bool {
        Interruption.words(a) == Interruption.words(b)
    }

    // MARK: tidying

    /// Without "um" and stutters, and with "new line" and "new paragraph" done. `english`: the
    /// rules are for English ("um" is a word in German and Portuguese).
    public static func tidy(_ s: String, english: Bool) -> String {
        guard english else { return s }
        var words = s.split(separator: " ").map(String.init)
        var i = 0
        while i < words.count {
            let w = SpokenText.bare(words[i])
            if fillers.contains(w), !words[i].contains("-") {
                let ended = endsSentence(words[i])
                let wasFirst = i == 0 || endsSentence(words[i - 1])
                words.remove(at: i)
                if ended, i > 0, !endsSentence(words[i - 1]) {
                    words[i - 1] = words[i - 1].trimmingCharacters(in: CharacterSet(charactersIn: ",;:")) + "."
                } else if wasFirst, i < words.count {
                    words[i] = capital(words[i])
                } else if i > 0, words[i - 1].hasSuffix(","), small.contains(SpokenText.bare(words[i - 1])) {
                    words[i - 1].removeLast()   // "I, um, think"
                }
                continue
            }
            if i > 0, small.contains(w), words[i - 1].last?.isLetter == true || words[i - 1].hasSuffix(","), SpokenText.bare(words[i - 1]) == w {
                words.remove(at: i - 1)         // "the the": the second has the punctuation
                i -= 1
                if i == 0 || endsSentence(words[i - 1]) { words[i] = capital(words[i]) }
            }
            i += 1
        }
        return breaks(words.joined(separator: " "))
    }

    private static let fillers: Set<String> = ["um", "umm", "ummm", "uh", "uhh", "uhm", "erm", "hmm", "hmmm"]
    /// words nobody repeats on purpose, or puts a comma after
    private static let small: Set<String> = ["i", "the", "a", "an", "to", "and", "or", "but", "so", "we", "of", "in", "my", "it", "he", "she",
                                             "they", "you", "for", "with", "on", "at", "if", "because", "from", "your", "this", "is", "was", "are"]

    private static func capital(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    /// "New line" and "new paragraph" said as a sentence of their own.
    private static func breaks(_ s: String) -> String {
        guard s.range(of: "new line", options: .caseInsensitive) != nil || s.range(of: "new paragraph", options: .caseInsensitive) != nil,
              let r = try? NSRegularExpression(pattern: "(^|[.!?,;:\\n])\\s*new (line|paragraph)([.!?,;:]+\\s*|$)", options: .caseInsensitive) else { return s }
        var out = s
        while let m = r.firstMatch(in: out, range: NSRange(out.startIndex..., in: out)), let all = Range(m.range, in: out),
              let before = Range(m.range(at: 1), in: out), let kind = Range(m.range(at: 2), in: out) {
            var stop = String(out[before])
            if stop == "\n" || stop == "," || stop == ";" { stop = stop == "\n" ? "\n" : "" }
            let gap = out[kind].lowercased() == "line" ? "\n" : "\n\n"
            let rest = String(out[all.upperBound...])
            out = String(out[..<all.lowerBound]) + stop + gap + capital(rest)
        }
        return out
    }

    // MARK: fitting it in

    /// What was said, as it goes between what's typed before and after the cursor.
    public static func fit(_ spoken: String, before: String, after: String) -> String {
        var t = spoken.trimmingCharacters(in: CharacterSet(charactersIn: " "))
        guard !t.isEmpty else { return "" }
        let last = before.last { $0 != " " }
        if let last, last != "\n", !".!?…:".contains(last) {
            // goes on in the middle of a sentence
            let first = t.prefix { $0.isLetter }
            if starters.contains(first.lowercased()), first.dropFirst() == first.dropFirst().lowercased() { t = first.lowercased() + t.dropFirst(first.count) }
        }
        if let l = before.last, !l.isWhitespace, !"([{\"“‘/@#-".contains(l) { t = " " + t }
        let next = after.first { $0 != " " }
        if let next, next.isLowercase || ",;:.!?)".contains(next), t.hasSuffix("."), !t.hasSuffix("..") { t.removeLast() }
        if let n = after.first, !n.isWhitespace, !",;:.!?)]}\"”’".contains(n) { t += " " }
        return t
    }

    /// Words that only have a capital because they start a sentence.
    private static let starters: Set<String> = ["the", "a", "an", "and", "but", "so", "or", "it", "its", "that", "this", "these", "those", "we", "you", "he", "she",
        "they", "is", "are", "was", "were", "what", "when", "where", "how", "why", "which", "who", "if", "then", "in", "on", "at", "to", "for", "of", "with", "from",
        "by", "as", "can", "could", "should", "would", "will", "do", "does", "did", "have", "has", "had", "not", "no", "yes", "because", "also", "maybe", "just",
        "please", "my", "your", "his", "her", "our", "their", "there", "here", "make", "let", "about", "like", "really", "actually", "basically", "some", "all",
        "any", "every", "more", "after", "before", "until", "while", "than", "into", "over", "under", "without", "plus", "including", "especially"]

    // MARK: names

    /// The word with the capitals a name has inside it ("Comfyui" → "ComfyUI").
    public static func spelled(_ word: String, like names: [String]) -> String {
        for n in names.lazy.flatMap({ $0.split(separator: " ") }) where n.dropFirst().contains(where: \.isUppercase) {
            if let r = word.range(of: n, options: .caseInsensitive),
               !word[..<r.lowerBound].contains(where: \.isLetter), word[r.upperBound...].first?.isLetter != true {
                return word.replacingCharacters(in: r, with: n)
            }
        }
        return word
    }

    /// Names and terms in `text` that a speech model may not know how to spell, the most used first.
    public static func names(in text: String, limit: Int = 40) -> [String] {
        var t = text
        for p in ["```[\\s\\S]*?(```|$)", "`[^`\\n]*`", "https?://\\S+", "\\[[^\\]]*\\]\\([^)]*\\)"] {
            t = t.replacingOccurrences(of: p, with: " . ", options: .regularExpression)
        }
        var count: [String: Int] = [:], order: [String] = []
        for line in t.split(whereSeparator: \.isNewline) {
            var fresh = true       // the next word starts a sentence
            var run: [String] = [] // capitalised words in a row
            func close() {
                if !run.isEmpty, run.count <= 3 {
                    let n = run.joined(separator: " ")
                    if n.filter(\.isLetter).count >= 3 { if count[n] == nil { order.append(n) }; count[n, default: 0] += 1 }
                }
                run = []
            }
            for raw in line.split(separator: " ") {
                let w = raw.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
                let ends = raw.last.map { !$0.isLetter && !$0.isNumber } ?? true
                let plain = w.first?.isUppercase == true && w.dropFirst().allSatisfy { !$0.isUppercase }
                let mixed = w.dropFirst().contains(where: \.isUppercase) && w.contains(where: \.isLowercase)
                let ordinary = w.count > 24 || w.contains("/") || w.contains("'") || w.contains("’") || starters.contains(w.lowercased()) || w == "I"
                // shouting and abbreviations are spelled right anyway
                let named = !ordinary && !w.isEmpty && w.first!.isLetter && (mixed || (plain && !fresh))
                if named { run.append(w) } else { close() }
                if ends { close() }
                fresh = raw.last.map { ".!?:*#-–—•|\"“(".contains($0) } ?? true || w.isEmpty
            }
            close()
        }
        return order.enumerated().sorted { (count[$0.element]!, -$0.offset) > (count[$1.element]!, -$1.offset) }.prefix(limit).map(\.element)
    }

    // MARK: long recordings

    /// Sentences with the second they start at, none much longer than `longest`.
    public static func sentences(_ words: [HeardWord], longest: Double = 25) -> [(start: Double, text: String)] {
        var out: [(start: Double, text: String)] = []
        var now: [HeardWord] = []
        func close() {
            if let f = now.first { out.append((f.start, now.map(\.text).joined(separator: " "))) }
            now = []
        }
        for (i, w) in words.enumerated() {
            now.append(w)
            guard i + 1 < words.count else { break }
            let gap = words[i + 1].start - w.end, long = w.end - now[0].start
            if endsSentence(w.text) && (long > 4 || gap > 0.8) || gap > 2 || long > longest { close() }
        }
        close()
        return out
    }
}
