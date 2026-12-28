/*
 * Finding.swift — finding things by what they mean: a text cut into passages, the words of a
 * search and which of them tell something, and the part of a text to show for one. What's kept
 * about the passages, and the ranking, are in FindIndex.
 *
 * Nothing in here knows how a passage becomes a vector: the app does that on the phone.
 */

import Foundation

public enum Finding {
    // MARK: Passages

    /// Where a passage stands in its text, in bytes of UTF-8.
    public struct Passage: Equatable, Sendable {
        public var start: Int
        public var length: Int
        public init(start: Int, length: Int) { self.start = start; self.length = length }
    }

    /// Passages of about 80 words. They end where a sentence or a paragraph does; a text without
    /// either is cut at 120.
    public static func passages(_ text: String, words want: Int = 80, most: Int = 120) -> [Passage] {
        let b = Array(text.utf8)
        var out: [Passage] = [], sizes: [Int] = []
        // counted in halves: a sign of Japanese or Chinese is about half a word
        var start = -1, last = 0, halves = 0, inWord = false, i = 0
        func close(_ end: Int) {
            guard start >= 0, end > start else { return }
            out.append(Passage(start: start, length: end - start)); sizes.append(halves)
            start = -1; halves = 0; inWord = false
        }
        while i < b.count {
            let c = b[i], size = width(c)
            if c == 0x20 || (0x09...0x0D).contains(c) {
                // the whole gap, and whether a line or a paragraph ends in it
                var j = i, lines = 0
                while j < b.count, b[j] == 0x20 || (0x09...0x0D).contains(b[j]) { if b[j] == 0x0A { lines += 1 }; j += 1 }
                inWord = false
                if start >= 0 {
                    let ended = isEnd(b, before: last)
                    if halves >= most * 2 || (halves >= want * 2 && (ended || lines > 0)) || (lines > 1 && halves >= want * 5 / 4) { close(last) }
                }
                i = j
                continue
            }
            if start < 0 { start = i }
            let next = min(b.count, i + size)
            if isSign(b, i) {
                halves += 1
                inWord = false
            } else if isLetter(c) {
                if !inWord { halves += 2; inWord = true }
            } else if c != 0x27 {   // "don't" is one word
                inWord = false
            }
            last = next
            i = next
            // no gaps between sentences there
            if size == 3, halves >= want * 2, isEnd(b, before: last) || halves >= most * 2 { close(last) }
        }
        close(last)
        // a few words left over go with what's before them
        if out.count > 1, let tail = sizes.last, tail < 30, sizes[sizes.count - 2] + tail <= most * 2 + 30 {
            let t = out.removeLast()
            out[out.count - 1].length = t.start + t.length - out[out.count - 1].start
        }
        return out
    }

    private static func width(_ c: UInt8) -> Int { c < 0x80 ? 1 : c >= 0xF0 ? 4 : c >= 0xE0 ? 3 : c >= 0xC0 ? 2 : 1 }
    private static func isLetter(_ c: UInt8) -> Bool {
        c >= 0x80 || (0x30...0x39).contains(c) || (0x41...0x5A).contains(c) || (0x61...0x7A).contains(c)
    }
    /// Kana and Chinese characters: written without spaces.
    private static func isSign(_ b: [UInt8], _ i: Int) -> Bool {
        guard i + 2 < b.count else { return false }
        return (0xE4...0xE9).contains(b[i]) || (b[i] == 0xE3 && b[i + 1] >= 0x81)
    }
    /// A sentence ends right before this byte.
    private static func isEnd(_ b: [UInt8], before end: Int) -> Bool {
        var i = end - 1
        while i > 0, b[i] == 0x22 || b[i] == 0x27 || b[i] == 0x29 || b[i] == 0x5D || b[i] == 0x2A { i -= 1 }   // quotes, brackets, stars
        // a closing quote of three bytes: ” or ’
        if i > 2, b[i - 2] == 0xE2, b[i - 1] == 0x80, b[i] == 0x9D || b[i] == 0x99 { i -= 3 }
        guard i >= 0 else { return false }
        if b[i] == 0x2E || b[i] == 0x21 || b[i] == 0x3F { return true }
        guard i > 1 else { return false }
        switch (b[i - 2], b[i - 1], b[i]) {
        case (0xE2, 0x80, 0xA6), (0xE3, 0x80, 0x82), (0xEF, 0xBC, 0x81), (0xEF, 0xBC, 0x9F): return true   // … 。 ！ ？
        default: return false
        }
    }

    /// The words of a passage; nil when the text has changed so much that it isn't there.
    public static func text(_ p: Passage, of text: String) -> String? {
        let u = text.utf8
        guard p.start >= 0, p.length > 0, let a = u.index(u.startIndex, offsetBy: p.start, limitedBy: u.endIndex),
              let b = u.index(a, offsetBy: p.length, limitedBy: u.endIndex) else { return nil }
        return String(u[a..<b])
    }

    /// The same without the marks of markdown and the addresses of links: what's shown, and what's
    /// turned into a vector.
    public static func plain(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.utf8.count)
        var i = s.startIndex, lineStart = true
        while i < s.endIndex {
            let c = s[i]
            // [words](address)
            if c == "]", s[i...].hasPrefix("]("), let end = s[i...].firstIndex(of: ")") { i = s.index(after: end); continue }
            if c.isWhitespace {
                if !out.isEmpty, out.last != " " { out.append(" ") }
                if c.isNewline { lineStart = true }
            } else if c == "*" || c == "`" || c == "[" || c == "|" || c == "~" || (lineStart && (c == "#" || c == ">" || c == "-")) {
                // a mark
            } else {
                out.append(c)
                lineStart = false
            }
            i = s.index(after: i)
        }
        while out.last == " " { out.removeLast() }
        return out
    }

    // MARK: Words

    /// Words as they're compared: without capitals, accents and endings, numbers whole, pairs of
    /// signs where a language is written without spaces.
    public static func words(_ s: String) -> [String] {
        var out: [String] = []
        for w in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split(whereSeparator: { !$0.isLetter && !$0.isNumber }) where w.utf8.count <= 120 {
            if w.unicodeScalars.contains(where: { (0x3040..<0xA4D0).contains($0.value) }) {
                let c = Array(w)
                if c.count < 3 { out.append(String(w)) } else { for k in 0..<(c.count - 1) { out.append(String(c[k...(k + 1)])) } }
            } else {
                out.append(isNumber(w) ? String(w) : BookNotes.stem(String(w)))
            }
        }
        return out
    }

    static func isNumber(_ w: some StringProtocol) -> Bool { w.contains(where: \.isNumber) }

    /// The words of a search that say what it's about: "where did we talk about the boiler" is only
    /// the boiler. All of them when none is left.
    public static func telling(_ query: String) -> [String] {
        var seen = Set<String>()
        let all = words(query).filter { seen.insert($0).inserted }
        let kept = all.filter { !common.contains($0) && ($0.count > 1 || isNumber($0)) }
        return kept.isEmpty ? all : kept
    }

    /// As `words` leaves them. English, German, French, Spanish, Italian, Dutch and Portuguese.
    private static let common: Set<String> = Set(words("""
    a an the and or but not of to in on at by for from with without into about over under after before than then so as if is are was were be been being am do does did done has have had \
    i you he she it we they me him her us them my your his its our their this that these those there here what which who whom whose when where why how can could will would should shall may might must \
    some any all no yes just very more most much many also too only again still ever never \
    make made making get got go went come came take took give gave put use used using need want wanted know knew think thought work worked fix fixed try tried \
    good bad best better new old big small first last next other another same different way time times day days week weeks month months year years today yesterday lot bit kind part \
    find found search look looked show tell told talk talked say said says ask asked thing things something anything chat chats conversation message question answer file files recording journal \
    der die das dem ein eine einen einem einer und oder aber nicht von zu im am an auf bei mit ohne aus nach vor uber unter wie was wer wo wann warum welche welcher welches ist sind waren \
    sein haben hatte ich du er sie es wir ihr mich dich uns mein dein sein unser kann kannst noch auch nur sehr mehr als wenn dann hier da \
    le la les un une des du de et ou mais ne pas dans sur sous par pour avec sans est sont etait je tu il elle nous vous ils mon ton notre votre que qui quoi quand comment pourquoi \
    el los las una unos y o pero no en con sin por para es era yo tu el ella nosotros mi su nuestro como cuando donde cual \
    il lo gli i e ma non di da con su per tra io lui lei noi loro mio tuo suo che chi cosa quando come perche sono \
    het een van op met voor maar niet ik jij hij zij wij mijn jouw zijn waar wat wie hoe waarom naar \
    os as um uma ao em com sem nao eu ele ela nos meu seu quando onde
    """))

    static func hash(_ s: String) -> UInt32 {
        var h: UInt32 = 2_166_136_261
        for b in s.utf8 { h = (h ^ UInt32(b)) &* 16_777_619 }
        return h
    }

    /// A number for a text: another one when it changed.
    public static func mark(_ s: String) -> UInt64 {
        var h: UInt64 = 14_695_981_039_346_656_037
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1_099_511_628_211 }
        return h
    }

    // MARK: What's shown

    /// Where the searched words are in a line that's shown.
    public static func marks(in s: String, _ query: String) -> [Range<String.Index>] {
        if let r = s.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) { return [r] }
        let want = Set(telling(query))
        guard !want.isEmpty else { return [] }
        return tokens(s).filter { r in words(String(s[r])).contains { want.contains($0) } }
    }

    private static func tokens(_ s: String) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = [], from: String.Index?
        for i in s.indices {
            if s[i].isLetter || s[i].isNumber { if from == nil { from = i } } else if let f = from { out.append(f..<i); from = nil }
        }
        if let f = from { out.append(f..<s.endIndex) }
        return out
    }

    /// The part of a passage to show: around the searched words when they're in it, else its beginning.
    public static func snippet(_ passage: String, _ query: String, after: Int = 90) -> String {
        let s = plain(passage)
        if let x = Inbox.snippet(s, around: query, after: after) { return x }
        guard let best = sentence(of: s, for: query) else { return s.count > after + 20 ? String(s.prefix(after + 20)) + "…" : s }
        let part = String(s[best])
        // from the first of the words when the sentence is long
        guard part.count > after, let first = marks(in: part, query).first, let x = Inbox.snippet(String(part[first.lowerBound...]), around: String(part[first]), after: after) else {
            return part.trimmingCharacters(in: .whitespaces)
        }
        let isStart = first.lowerBound == part.startIndex && best.lowerBound == s.startIndex
        return isStart || x.hasPrefix("…") ? x : "…" + x
    }

    /// The sentence with the most of the searched words; nil when none has one.
    public static func sentence(of text: String, for query: String) -> Range<String.Index>? {
        let want = Set(telling(query))
        var best: (range: Range<String.Index>, n: Int)?
        for r in JournalText.sentences(text) {
            let n = want.intersection(words(String(text[r]))).count
            if n > (best?.n ?? 0) { best = (r, n) }
        }
        return best?.range
    }

    /// Of a list of texts (the lines of a recording, the pages of a book) the one with the most of the searched words.
    public static func best(_ texts: [String], for query: String) -> Int? {
        if let i = texts.firstIndex(where: { $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }) { return i }
        let want = Set(telling(query))
        let n = texts.map { want.intersection(words($0)).count }
        guard let top = n.max(), top > 0 else { return nil }
        return n.firstIndex(of: top)
    }

    /// Every telling word is in one of these texts.
    public static func has(_ query: String, in texts: String...) -> Bool {
        let want = telling(query)
        guard !want.isEmpty else { return false }
        let there = Set(texts.flatMap(words))
        return want.allSatisfy(there.contains)
    }

    /// The first of some texts with every telling word in it, and the passage of it that has the
    /// most of them: for what's too new to be in an index.
    public static func first(_ texts: [String], with query: String) -> (index: Int, passage: String)? {
        let want = telling(query)
        guard !want.isEmpty else { return nil }
        // looked for as letters first: going through all the words takes longer
        guard let i = texts.firstIndex(where: { t in
            want.allSatisfy { t.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil } && Set(words(t)).isSuperset(of: want)
        }) else { return nil }
        let all = passages(texts[i]).compactMap { text($0, of: texts[i]) }
        return all.isEmpty ? nil : (i, all[best(all, for: query) ?? 0])
    }

    // MARK: What it's measured against

    /// Plain sentences about nothing in particular. How near a search is to these says how near it
    /// is to any text at all, so a match means something even when only a few things are kept.
    public static let ordinary = [
        "The weather was fine this morning and we went for a walk in the park before lunch.",
        "Please send me the document by Friday so that I can read it over the weekend.",
        "She has been working for the same company for ten years and likes her colleagues.",
        "Mix the flour with two eggs and a little milk, then leave it to rest for half an hour.",
        "The train leaves at nine and arrives in the city shortly after noon.",
        "To install the program, open the settings and choose the version for your computer.",
        "The team won the match in the last minute and the crowd stayed long after the end.",
        "Our house has a small garden with an old apple tree and a bench under it.",
        "The government presented a new plan for schools and hospitals yesterday.",
        "He bought a used car, but the engine made a strange noise after a few days.",
        "The study compared three groups of patients over a period of six months.",
        "I would like to learn how to play the piano, but I never find the time.",
        "The price includes breakfast, and the rooms can be cancelled free of charge.",
        "Function returns the sum of all values in the list, or zero if the list is empty.",
        "My sister called to say that she is coming for dinner with the children.",
        "The film tells the story of a young woman who moves to a village by the sea.",
    ]
}
