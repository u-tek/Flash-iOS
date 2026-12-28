/*
 * OtherWords.swift — what a model nearly wrote: the words of a reply that can be tapped, what
 * else was likely at each of them, and where they are in the text as it's shown.
 *
 * The engines report tokens, pieces of words, with how likely each was. A word forks at the
 * piece that begins it, or at a later one when only that was in question ("1956": the digits
 * are written one by one). Shares are those of that one piece, never of a word made whole
 * afterwards. Code, addresses of links and source numbers aren't words here.
 */

import Foundation

/// The words of one reply, with what was likely at each.
public struct ReplyWords: Sendable {
    public struct Word: Hashable, Sendable {
        /// Its characters in the reply.
        public var range: Range<Int>
        /// The token where it would have gone another way.
        public var fork: Int
        /// Something else was really likely here.
        public var isOpen: Bool
    }

    public let words: [Word]
    public let tokens: [TokenScore]
    let text: [Character]
    /// For each token the first character it wrote, -1 when it isn't in the reply.
    private let starts: [Int]
    /// The letters and digits that are shown (fenced code and addresses aren't), by their place.
    private let letters: [Int]

    /// The least another word needs to be worth showing.
    static let least = 0.01
    /// From here on it's a word that could easily have been another one.
    static let close = 0.2

    public init(_ reply: String, tokens: [TokenScore]) {
        let c = Array(reply)
        let owner = DoubtFinder.align(c, tokens)
        var starts = [Int](repeating: -1, count: tokens.count)
        for (i, t) in owner.enumerated() where t >= 0 && starts[t] < 0 { starts[t] = i }
        text = c; self.tokens = tokens; self.starts = starts
        let read = Self.read(c, owner)
        letters = read.letters

        var out: [Word] = [], likely: [(word: Int, share: Double)] = []
        for r in read.words {
            guard let first = r.first(where: { owner[$0] >= 0 }), first == r.lowerBound, tokens[owner[first]].probability >= 0 else { continue }
            var fork = owner[first]
            func other(_ t: Int) -> Double { Self.rivals(at: t, of: r, c, starts, tokens).first { !$0.isStart }?.share ?? 0 }
            var best = other(fork)
            if best < 0.05 {
                // the start was clear: it may have been open how it goes on
                var seen = fork
                for i in r where owner[i] > seen {
                    seen = owner[i]
                    let here = other(seen)
                    if here >= 0.1, here > best { fork = seen; best = here }
                }
            }
            let long = r.count >= 3 || c[r.lowerBound].isNumber || Self.isUnspaced(c[r.lowerBound])
            if long, best >= Self.close { likely.append((out.count, best)) }
            out.append(Word(range: r, fork: fork, isOpen: false))
        }
        // a line under every other word would say nothing
        for w in likely.sorted(by: { $0.share > $1.share }).prefix(max(3, out.count / 7)) { out[w.word].isOpen = true }
        words = out
    }

    /// The word a doubt stands on.
    public func word(of d: Doubt) -> Int? {
        let needle = Array(d.text)
        guard !needle.isEmpty, needle.count <= text.count else { return nil }
        var n = 0, i = 0
        while i + needle.count <= text.count {
            guard text[i] == needle[0], text[i..<(i + needle.count)].elementsEqual(needle) else { i += 1; continue }
            if n == d.occurrence { return words.firstIndex { $0.range.overlaps(i..<(i + needle.count)) } }
            n += 1
            i += needle.count
        }
        return nil
    }

    public func text(of word: Int) -> String { String(text[words[word].range]) }

    /// Whether these are the tokens of this reply: nearly all of it was written by them.
    public static func fits(_ reply: String, _ tokens: [TokenScore]) -> Bool {
        let c = Array(reply)
        guard !c.isEmpty, !tokens.isEmpty else { return false }
        return Double(DoubtFinder.align(c, tokens).filter { $0 >= 0 }.count) >= Double(c.count) * 0.8
    }

    // MARK: What was likely

    /// What else could have stood there, the likeliest first.
    public func others(at word: Int, most: Int = 3) -> OtherWords? {
        guard words.indices.contains(word) else { return nil }
        let w = words[word], start = starts[w.fork], token = tokens[w.fork]
        guard start >= 0 else { return nil }
        let head = start > w.range.lowerBound ? String(text[w.range.lowerBound..<start]) : ""
        var options = [OtherWords.Option(id: 0, piece: token.text, name: String(text[w.range]), share: token.probability, isCurrent: true, isWhole: true)]
        for r in Self.rivals(at: w.fork, of: w.range, text, starts, tokens).prefix(most) {
            options.append(.init(id: options.count, piece: r.piece, name: head + r.word + (r.isWhole ? "" : "…"), share: r.share, isCurrent: false, isWhole: r.isWhole, isStart: r.isStart))
        }
        // the three words before it, on the same line where there are any
        let from = words[max(0, word - 3)..<word].map(\.range.lowerBound).first { i in !text[i..<w.range.lowerBound].contains { $0.isNewline } }
        let lead = from.map { AnswerShape.plain(String(text[$0..<w.range.lowerBound])).filter { !"*_`#|>".contains($0) }.trimmingCharacters(in: .whitespaces) } ?? ""
        return OtherWords(word: word, fork: w.fork, before: String(text[..<start]), head: head, lead: lead + (head.isEmpty || lead.isEmpty ? "" : " ") + head,
                          isFirst: word == 0, options: options)
    }

    /// `isStart`: the word that's there begins the same way, so it may come to that one again.
    private struct Rival { var piece: String, word: String, share: Double, isWhole: Bool, isStart = false }

    /// The other tokens at one place that make another word of it. `piece` is what goes into
    /// the reply after everything before that place.
    private static func rivals(at fork: Int, of word: Range<Int>, _ c: [Character], _ starts: [Int], _ tokens: [TokenScore]) -> [Rival] {
        let start = starts[fork], token = tokens[fork]
        guard start >= 0, !token.rivals.isEmpty, !isBroken(token.text), fork == 0 || !tokens[fork - 1].text.isEmpty else { return [] }
        let inside = start > word.lowerBound
        let spaced = c[start].isWhitespace
        let mine = String(c[max(start, word.lowerBound)..<word.upperBound]).lowercased()
        var out: [Rival] = []
        for r in token.rivals where r.probability >= least {
            guard !isBroken(r.text), !r.text.contains("<|"), !r.text.contains(where: \.isNewline) else { continue }
            let gap = r.text.first?.isWhitespace == true
            let bare = Array(r.text.drop(while: \.isWhitespace))
            var new: Rival
            if inside, gap || bare.first.map({ !isLetter($0) }) ?? false {
                // the word could have been over here: 15, not 150
                new = Rival(piece: r.text, word: "", share: r.probability, isWhole: true)
            } else {
                guard let f = bare.first, isLetter(f) else { continue }
                // without its space it would only have made the word before it longer
                if !inside, spaced, !gap, !isUnspaced(f) { continue }
                let end = WordEnd.end(of: bare[...])
                let name = String(bare[..<end])
                guard name.lowercased() != mine else { continue }
                new = Rival(piece: gap && !spaced ? String(bare) : r.text, word: name, share: r.probability,
                            isWhole: end < bare.count || isUnspaced(bare[end - 1]))
                new.isStart = !new.isWhole && mine.hasPrefix(name.lowercased())
            }
            if let i = out.firstIndex(where: { $0.word == new.word && $0.isWhole == new.isWhole }) { out[i].share += new.share } else { out.append(new) }
        }
        return out.sorted { $0.share > $1.share }
    }

    /// Only a part of a character's bytes, or a mark that isn't written.
    static func isBroken(_ s: String) -> Bool { s.isEmpty || s.contains("\u{FFFD}") }
    static func isLetter(_ c: Character) -> Bool { c.isLetter || c.isNumber }

    /// Written without spaces between words: there a piece is as good as a word.
    static func isUnspaced(_ c: Character) -> Bool {
        guard let u = c.unicodeScalars.first?.value, u >= 0x0E00 else { return false }
        switch u {
        case 0x0E00...0x0FFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3005...0x3007, 0x3040...0x30FF, 0x31F0...0x31FF,
             0x3400...0x9FFF, 0xF900...0xFAFF, 0xFF66...0xFF9D, 0x20000...0x3FFFF: return true
        default: return false
        }
    }

    // MARK: Reading

    /// The words, and all letters that are on the screen.
    private static func read(_ c: [Character], _ owner: [Int]) -> (words: [Range<Int>], letters: [Int]) {
        var words: [Range<Int>] = [], letters: [Int] = []
        var i = 0
        func fence(_ i: Int) -> Bool { i + 2 < c.count && c[i] == "`" && c[i + 1] == "`" && c[i + 2] == "`" }
        while i < c.count {
            let ch = c[i]
            if ch == "`" {
                if fence(i) {
                    i += 3
                    while i < c.count, !fence(i) { i += 1 }
                    i = min(i + 3, c.count)
                } else if let close = c[(i + 1)...].prefix(while: { !$0.isNewline }).firstIndex(of: "`") {
                    for k in (i + 1)..<close where isLetter(c[k]) { letters.append(k) }
                    i = close + 1
                } else { i += 1 }
                continue
            }
            if ch == "[", let close = c[i...].prefix(12).firstIndex(of: "]"), close > i + 1, c[(i + 1)..<close].allSatisfy({ $0.isNumber || $0 == "," || $0 == " " }) {
                for k in (i + 1)..<close where c[k].isNumber { letters.append(k) }
                i = close + 1                                   // [3]
                continue
            }
            if ch == "(", i > 0, c[i - 1] == "]" {              // a link's address
                while i < c.count, c[i] != ")", !c[i].isWhitespace { i += 1 }
                continue
            }
            guard isLetter(ch) else { i += 1; continue }
            var j: Int
            if isUnspaced(ch) {
                j = i + 1
                while j < c.count, isLetter(c[j]), isUnspaced(c[j]), owner[j] == owner[i], owner[i] >= 0 { j += 1 }
            } else {
                j = WordEnd.end(of: c[i...])
                if let u = c[i..<j].firstIndex(where: isUnspaced) { j = u }
            }
            if ch == "h" || ch == "w", String(c[i..<j]).hasPrefix("http") || String(c[i..<j]) == "www" {
                while j < c.count, !c[j].isWhitespace, c[j] != ")", c[j] != "]" { j += 1 }
            } else {
                words.append(i..<j)
            }
            for k in i..<j where isLetter(c[k]) { letters.append(k) }
            i = j
        }
        return (words, letters)
    }

    // MARK: Where they are on the screen

    /// A word in a piece of text as it's shown.
    public struct Place: Hashable, Sendable {
        public var range: Range<Int>
        public var word: Int
        public var isOpen: Bool
    }

    /// Finds the words in the pieces a reply is shown in, one after the other from its start:
    /// marks, numbers of lists and code are gone from them. Only letters are compared; a word
    /// that isn't there as it stands in the reply is left out.
    public struct Finder {
        private let r: ReplyWords
        private let wordAt: [Int]
        private var at = 0

        public init(_ r: ReplyWords) {
            self.r = r
            var w = [Int](repeating: -1, count: r.text.count)
            for (n, word) in r.words.enumerated() { for i in word.range { w[i] = n } }
            wordAt = w
        }

        public mutating func next(_ shown: String) -> [Place] {
            let s = Array(shown), here = s.indices.filter { ReplyWords.isLetter(s[$0]) }
            // as many letters as there are, then fewer: something may be written another way in them
            var found: Int?
            for n in [24, 10, 6, 3] where found == nil && !here.isEmpty { found = find(here[...], s, from: at, within: min(n, here.count) < 6 ? 60 : 900, matching: n) }
            guard let start = found else { return [] }
            var place = [Int: Int]()   // in the reply → as shown
            var i = 0, k = start
            while i < here.count, k < r.letters.count {
                if s[here[i]] == r.text[r.letters[k]] { place[r.letters[k]] = here[i]; i += 1; k += 1; continue }
                guard let (di, dk) = rejoin(here, s, i, k) else { break }
                i += di; k += dk
            }
            at = k
            var out: [Place] = [], last = -1
            for l in r.letters[start..<k] where wordAt[l] > last {
                last = wordAt[l]
                let w = r.words[last]
                guard w.range.lowerBound == l, let a = place[l], a + w.range.count <= s.count,
                      s[a..<(a + w.range.count)].elementsEqual(r.text[w.range]) else { continue }
                // the letters around it have to be apart from it here too
                if !ReplyWords.isUnspaced(s[a]) {
                    if a > 0, ReplyWords.isLetter(s[a - 1]), !ReplyWords.isUnspaced(s[a - 1]) { continue }
                    if a + w.range.count < s.count, case let n = s[a + w.range.count], ReplyWords.isLetter(n), !ReplyWords.isUnspaced(n) { continue }
                }
                out.append(Place(range: a..<(a + w.range.count), word: last, isOpen: w.isOpen))
            }
            return out
        }

        private func find(_ here: ArraySlice<Int>, _ s: [Character], from: Int, within: Int, matching most: Int) -> Int? {
            let n = min(most, here.count), end = min(r.letters.count - n, from + within)
            guard from <= end else { return nil }
            return (from...end).first { k in
                var j = 0
                while j < n, s[here[here.startIndex + j]] == r.text[r.letters[k + j]] { j += 1 }
                return j == n
            }
        }

        /// How much to pass over on either side until they say the same again.
        private func rejoin(_ here: [Int], _ s: [Character], _ i: Int, _ k: Int) -> (Int, Int)? {
            for sum in 1...80 {
                for di in 0...min(sum, 24) where i + di < here.count {
                    if find(here[(i + di)...], s, from: k + sum - di, within: 0, matching: 6) != nil { return (di, sum - di) }
                }
            }
            return nil
        }
    }

    // MARK: Going another way

    /// The scores of a reply that went another way: what stays of the old ones, the piece that
    /// was put in, and what the model wrote after it.
    public static func joined(_ old: [TokenScore], fork: Int, put: String, share: Double, then new: [TokenScore]) -> [TokenScore] {
        guard old.indices.contains(fork) else { return new }
        let was = old[fork]
        let others = was.rivals.filter { !put.hasPrefix($0.text) && $0.text.trimmingCharacters(in: .whitespaces) != put.trimmingCharacters(in: .whitespaces) }
        let rivals = ([.init(was.text, was.probability)] + others).sorted { $0.probability > $1.probability }
        return Array(old[..<fork]) + [TokenScore(put, share, rivals: rivals)] + new
    }

    /// The scores of what's there of a reply that was cut off. Those of words that were taken
    /// back go: the next ones stand right behind its last letter.
    public static func kept(_ tokens: [TokenScore], of text: String) -> [TokenScore] {
        guard let last = DoubtFinder.align(Array(text), tokens).max(), last >= 0 else { return text.isEmpty ? [] : [unknown(text)] }
        // the bytes of an emoji at its end may have no letter yet
        return Array(tokens[...last]) + tokens[(last + 1)...].prefix { $0.text.contains("\u{FFFD}") }
    }

    /// Text whose tokens nobody kept.
    public static func unknown(_ text: String) -> TokenScore { TokenScore(text, -1) }
}

/// What the panel over a tapped word shows.
public struct OtherWords: Hashable, Sendable {
    public struct Option: Hashable, Sendable, Identifiable {
        public var id: Int
        /// What goes into the reply, right after `before`.
        public var piece: String
        /// The word it makes, with "…" as long as only its beginning is known.
        public var name: String
        public var share: Double
        public var isCurrent: Bool
        public var isWhole: Bool
        /// The word that's there begins with it too: it may come to that one again.
        public var isStart = false
    }
    public let word: Int
    public let fork: Int
    /// The reply up to there: it stays exactly as it is.
    public let before: String
    /// What of the word is in `before` already.
    public let head: String
    /// The words before it, as they're read.
    public let lead: String
    public let isFirst: Bool
    public private(set) var options: [Option]

    /// Everything that isn't listed.
    public var rest: Double { max(0, 1 - options.reduce(0) { $0 + $1.share }) }
    /// What only its beginning is known of.
    public var begun: [Option] { options.filter { !$0.isWhole } }

    /// The model wrote on from a piece. One that comes to a word that's there already goes.
    public mutating func finish(_ id: Int, _ whole: String) {
        guard let i = options.firstIndex(where: { $0.id == id }) else { return }
        let name = head + whole.trimmingCharacters(in: .whitespaces)
        if options.contains(where: { $0.id != id && $0.name.lowercased() == name.lowercased() }) { options.remove(at: i); return }
        options[i].piece = whole; options[i].name = name; options[i].isWhole = true
    }
}

/// Where a word ends.
public enum WordEnd {
    /// `piece` and what the model wrote after it, up to the end of the word. Nil while it may
    /// go on. `over`: the model had nothing more to write.
    public static func whole(_ piece: String, then more: String, over: Bool = false) -> String? {
        let c = Array(piece + more)
        guard let from = c.firstIndex(where: ReplyWords.isLetter) else { return nil }
        let e = end(of: c[from...])
        guard over || e < c.count else { return nil }
        // "don'" can still become "don't"
        if !over, e == c.count - 1, "'’".contains(c[e]) || (c[e - 1].isNumber && ".,:".contains(c[e])) { return nil }
        return String(c[..<max(e, piece.count)])
    }

    /// The end of the word that starts here.
    static func end(of c: ArraySlice<Character>) -> Int {
        var j = c.startIndex
        while j < c.endIndex {
            if ReplyWords.isLetter(c[j]) { j += 1; continue }
            guard j > c.startIndex, j + 1 < c.endIndex, ReplyWords.isLetter(c[j + 1]) else { break }
            if "'’".contains(c[j]) || (".,:".contains(c[j]) && c[j - 1].isNumber && c[j + 1].isNumber) { j += 1; continue }
            break
        }
        return j
    }
}

/// The scores of a chat's newest replies, in a file beside the chat. Rows of the same thing
/// are kept together, and only what can be seen: a share is in thousandths.
public struct WordShelf: Codable, Equatable, Sendable {
    public struct Reply: Codable, Equatable, Sendable {
        /// The version of the reply (`Message.version`).
        public var id: UUID
        /// The model that wrote it, the only one its shares are true for.
        public var provider: UUID
        public var model: String
        private var t: [String]
        private var p: [Int]
        /// The others: the token they belong to, what they are, how likely they were.
        private var o: [Int]
        private var ot: [String]
        private var op: [Int]

        public init(id: UUID, provider: UUID, model: String, tokens: [TokenScore]) {
            self.id = id; self.provider = provider; self.model = model
            let kept = tokens.prefix(WordShelf.longest)
            t = kept.map(\.text)
            p = kept.map { $0.probability < 0 ? -1 : Int(($0.probability * 1000).rounded()) }
            o = []; ot = []; op = []
            for (i, k) in kept.enumerated() {
                for r in k.rivals.prefix(6) where r.probability >= ReplyWords.least {
                    o.append(i); ot.append(r.text); op.append(Int((r.probability * 1000).rounded()))
                }
            }
        }

        public var tokens: [TokenScore] {
            var out = zip(t, p).map { TokenScore($0, $1 < 0 ? -1 : Double($1) / 1000) }
            for ((i, text), share) in zip(zip(o, ot), op) where out.indices.contains(i) { out[i].rivals.append(.init(text, Double(share) / 1000)) }
            return out
        }
    }

    public static let most = 30, longest = 4000
    /// The newest last.
    public private(set) var replies: [Reply] = []

    public init() {}

    public subscript(_ id: UUID) -> Reply? { replies.last { $0.id == id } }

    public mutating func keep(_ r: Reply) {
        replies.removeAll { $0.id == r.id }
        replies.append(r)
        if replies.count > Self.most { replies.removeFirst(replies.count - Self.most) }
    }

    /// For a chat that shares only some of the replies.
    public func only(_ ids: Set<UUID>) -> WordShelf {
        var s = self
        s.replies.removeAll { !ids.contains($0.id) }
        return s
    }
}
