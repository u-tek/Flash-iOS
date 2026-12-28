/*
 * LanguageWords.swift — the things one learns and the word data they come from: an item (a word, a character,
 * a sentence), the sides of it that are known apart, a dictionary's entry, and the few questions a word list
 * has to answer. A list may be a file of a hundred thousand entries or the ten words a learner looked up;
 * whatever asks doesn't notice.
 */

import Foundation

// MARK: - what's learned

/// One thing to learn. `of` tells apart what's written the same: 长 "cháng" and 长 "zhǎng".
public struct LanguageItem: Hashable, Codable, Sendable, Identifiable {
    public struct Kind: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(stringLiteral value: String) { rawValue = value }
        public static let word: Self = "word"
        public static let character: Self = "character"
        /// A syllable with its tone, or a pair of them.
        public static let tone: Self = "tone"
        public static let sentence: Self = "sentence"
        public static let text: Self = "text"
        public static let scene: Self = "scene"
    }
    public var kind: Kind
    public var text: String
    public var of: String

    public init(_ kind: Kind, _ text: String, of: String = "") { self.kind = kind; self.text = text; self.of = of }
    public static func word(_ text: String, of: String = "") -> LanguageItem { .init(.word, text, of: of) }

    /// "word||天气", "word|zhǎng|长"
    public var id: String { "\(kind.rawValue)|\(of.replacingOccurrences(of: "|", with: "/"))|\(text)" }
    public init?(id: String) {
        let p = id.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard p.count == 3, !p[0].isEmpty, !p[2].isEmpty else { return nil }
        self.init(Kind(rawValue: p[0]), p[2], of: p[1])
    }

    public init(from d: Decoder) throws {
        let s = try d.singleValueContainer().decode(String.self)
        guard let i = LanguageItem(id: s) else { throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: "not an item: \(s)")) }
        self = i
    }
    public func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(id) }
}

/// What can be known about an item, each by itself. Open: another language may bring one of its own.
public struct LanguageSide: RawRepresentable, Hashable, Codable, Sendable, ExpressibleByStringLiteral {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { rawValue = value }
    public init(from d: Decoder) throws { rawValue = try d.singleValueContainer().decode(String.self) }
    public func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(rawValue) }
    public static let meaning: Self = "meaning"
    public static let sound: Self = "sound"
    public static let writing: Self = "writing"
    public static let tone: Self = "tone"
}

// MARK: - what a dictionary says

public struct LanguageWord: Codable, Hashable, Sendable {
    public enum Source: String, Codable, Sendable { case dictionary, translator, model, learner }
    /// As it's looked up.
    public var text: String
    /// Other ways it's written, and the forms it takes: 天氣; hablo, hablas.
    public var also: [String]
    /// How it sounds, syllables apart where the language has them: "tiān qì". Empty: not known.
    public var reading: String
    /// The shortest and most usual first.
    public var meanings: [String]
    /// "noun", "verb"
    public var kind: String
    /// What goes with it: a measure word (条), an article (la).
    public var with: String
    /// Where a list puts it: "HSK 3". Only to be shown, nothing is worked out from it.
    public var level: String
    /// Its place among all words by how common they are, from 1.
    public var rank: Int?
    /// Set when the same writing is learned as more than one thing: 长 zhǎng beside 长 cháng.
    public var sense: String
    public var source: Source

    public init(_ text: String, reading: String = "", meanings: [String] = [], also: [String] = [], kind: String = "", with: String = "", level: String = "",
                rank: Int? = nil, sense: String = "", source: Source = .dictionary) {
        self.text = text; self.reading = reading; self.meanings = meanings; self.also = also; self.kind = kind; self.with = with; self.level = level
        self.rank = rank; self.sense = sense; self.source = source
    }

    private enum CodingKeys: String, CodingKey { case text, also, reading, meanings, kind, with, level, rank, sense, source }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(try c.decode(String.self, forKey: .text), reading: c.or(.reading, ""), meanings: c.or(.meanings, []), also: c.or(.also, []), kind: c.or(.kind, ""),
                  with: c.or(.with, ""), level: c.or(.level, ""), rank: try? c.decodeIfPresent(Int.self, forKey: .rank), sense: c.or(.sense, ""), source: c.or(.source, .dictionary))
    }

    public var item: LanguageItem { .word(text, of: sense) }
    public var meaning: String { meanings.first ?? "" }

    /// "天气 (tiān qì): weather; with 个", for a model or a line on the page.
    public var line: String {
        text + (reading.isEmpty ? "" : " (\(reading))") + (meanings.isEmpty ? "" : ": " + meanings.prefix(3).joined(separator: "; "))
            + (kind.isEmpty ? "" : " [\(kind)]") + (with.isEmpty ? "" : ", goes with \(with)")
    }
}

/// A language's words. `common` is how the start, the level and new words are found, `entries` what everything else asks.
public protocol LanguageLexicon: Sendable {
    /// Every entry written like this, by its forms too; the most usual one first.
    func entries(_ text: String) -> [LanguageWord]
    func has(_ text: String) -> Bool
    /// `count` words from place `from` on (1: the most common one), the most common first.
    func common(from: Int, count: Int) -> [LanguageWord]
    /// How many words have a place.
    var ranked: Int { get }
    /// The longest entry, in characters.
    var longest: Int { get }
    /// Words that mean something: "umbrella" finds 雨伞. The most common first.
    func meaning(_ said: String, most: Int) -> [LanguageWord]
    /// A line without spaces cut into words, by a list that knows more about it than how common they are. `with`: words
    /// that count as well, folded. Nil: the usual way (LanguageText.pieces).
    func cut(_ line: [Character], with more: Set<String>) -> [LanguageCut]?
    /// What form of its word this is, in English: "I, present" for hablo. Empty: the word itself, or nobody says.
    func form(_ text: String) -> String
}

/// A word of a line.
public struct LanguageCut: Hashable, Sendable {
    public var range: Range<Int>
    /// Somebody's name, or a number no dictionary has.
    public var isName: Bool
    public init(_ range: Range<Int>, isName: Bool = false) { self.range = range; self.isName = isName }
}

public extension LanguageLexicon {
    func has(_ text: String) -> Bool { !entries(text).isEmpty }
    func cut(_ line: [Character], with more: Set<String>) -> [LanguageCut]? { nil }
    func form(_ text: String) -> String { "" }
    func rank(_ text: String) -> Int? { entries(text).first?.rank }
    /// Goes through the common words one by one. A list with an index of its own does it better.
    func meaning(_ said: String, most: Int = 3) -> [LanguageWord] {
        let want = LanguageTasks.tokens(said)
        guard !want.isEmpty else { return [] }
        var exact: [LanguageWord] = [], near: [LanguageWord] = [], from = 1
        while from <= ranked, from < 20_000, exact.count < most {
            let some = common(from: from, count: 1_000)
            guard !some.isEmpty else { break }
            for w in some {
                let all = w.meanings.map(LanguageTasks.tokens)
                if all.contains(want) { exact.append(w) } else if near.count < most, all.contains(where: { $0.count <= want.count + 1 && Set(want).isSubset(of: $0) }) { near.append(w) }
            }
            from += some.count
        }
        return Array((exact + near).prefix(most))
    }
    func entry(_ item: LanguageItem) -> LanguageWord? { let all = entries(item.text); return all.first { $0.sense == item.of } ?? all.first }
}

/// A list in memory. What the learner found by looking words up, a small pack, a test.
public struct LanguageWordList: LanguageLexicon {
    private let byText: [String: [Int]]
    private let words: [LanguageWord]
    private let order: [Int]
    public let longest: Int

    /// Words without a rank keep the order they're given in, after those that have one, and aren't counted as common.
    public init(_ words: [LanguageWord] = []) {
        self.words = words
        var by: [String: [Int]] = [:]
        for (i, w) in words.enumerated() { by[LanguageText.fold(w.text), default: []].append(i) }
        for (i, w) in words.enumerated() { for a in w.also where !(by[LanguageText.fold(a)] ?? []).contains(i) { by[LanguageText.fold(a), default: []].append(i) } }
        byText = by
        order = words.indices.filter { words[$0].rank != nil }.sorted { (words[$0].rank!, $0) < (words[$1].rank!, $1) }
        longest = by.keys.map(\.count).max() ?? 0
    }

    public var all: [LanguageWord] { words }
    var writings: Set<String> { Set(byText.keys) }
    public var ranked: Int { order.count }
    public func has(_ text: String) -> Bool { byText[LanguageText.fold(text)] != nil }
    public func entries(_ text: String) -> [LanguageWord] { (byText[LanguageText.fold(text)] ?? []).map { words[$0] } }
    public func common(from: Int, count: Int) -> [LanguageWord] {
        let a = max(0, from - 1)
        return a < order.count && count > 0 ? order[a..<min(order.count, a + count)].map { words[$0] } : []
    }
}

/// The dictionary first, then what the learner found where it has nothing.
struct LanguageBoth: LanguageLexicon {
    let first: any LanguageLexicon, second: LanguageWordList
    private let found: Set<String>
    init(first: any LanguageLexicon, second: LanguageWordList) { self.first = first; self.second = second; found = second.writings }
    func entries(_ text: String) -> [LanguageWord] { let a = first.entries(text); return a.isEmpty ? second.entries(text) : a }
    func has(_ text: String) -> Bool { first.has(text) || second.has(text) }
    func common(from: Int, count: Int) -> [LanguageWord] { first.common(from: from, count: count) }
    var ranked: Int { first.ranked }
    var longest: Int { max(first.longest, second.longest) }
    func meaning(_ said: String, most: Int) -> [LanguageWord] { let a = first.meaning(said, most: most); return a.isEmpty ? second.all.isEmpty ? [] : second.meaning(said, most: most) : a }
    func cut(_ line: [Character], with more: Set<String>) -> [LanguageCut]? { first.cut(line, with: found.isEmpty ? more : more.union(found)) }
    func form(_ text: String) -> String { first.form(text) }
}
