/*
 * WordsParts.swift — what a character is made of, read from its own file (tools/language/parts_zh.py makes it): the
 * part that gives the meaning, the part that gives the sound, and the other characters a part stands in.
 */

import Foundation

public struct WordsCharacter: Hashable, Sendable {
    public enum How: String, Sendable { case picture = "pictographic", idea = "ideographic", meaningAndSound = "pictophonetic" }
    public let text: String
    /// Its parts, as they're drawn: 女 and 子 for 好.
    public let parts: [String]
    /// How they stand: ⿰ beside each other, ⿱ one over the other, ⿺ round it. Empty: it has none.
    public let shape: String
    public let radical: String
    /// Nil: nobody says how it came about.
    public let how: How?
    /// For a picture or an idea, what it shows, in English.
    public let story: String
    /// The part that says what it's about and the one that says how it sounds, where it has them.
    public let meaningPart: String, soundPart: String
    /// Characters it stands in itself, the most common first.
    public let isIn: [String]
    public let meaning: String
}

public struct WordsParts: Sendable {
    public let box: WordsBox
    private let keys: WordsKeys, entryAt: WordsBox.Part, entries: WordsBox.Part

    /// `file`: the pack's file for `.parts`.
    public init(_ file: URL) throws { try self.init(WordsBox(file)) }
    init(_ b: WordsBox) throws {
        guard b.head.part == "parts" else { throw WordsBox.Trouble.notOne }
        box = b; keys = WordsKeys(b); entryAt = b.part("entryAt"); entries = b.part("entries")
    }

    public func character(_ c: String) -> WordsCharacter? {
        box.read { b in
            guard let k = keys.find(b, Array(c.utf8)), let i = keys.numbers(b, k).first, i < entryAt.count - 1 else { return nil }
            let r = b.row(entryAt, entries, i)
            var at = r.lowerBound
            func next() -> String { b.field(&at, r.upperBound) }
            let text = next(), shape = next(), radical = next(), how = next(), hint = next(), meaning = next(), sound = next(), others = next(), means = next()
            let parts = shape.filter { !("\u{2FF0}"..."\u{2FFF}").contains($0) && $0 != "？" }.map(String.init)
            return WordsCharacter(text: text, parts: parts == [text] ? [] : parts, shape: parts == [text] ? "" : shape, radical: radical == text ? "" : radical, how: .init(rawValue: how), story: hint, meaningPart: meaning, soundPart: sound, isIn: others.map(String.init), meaning: means)
        }
    }

    /// The characters of a word, each once.
    public func characters(_ word: String) -> [WordsCharacter] {
        var had = Set<Character>()
        return word.filter { had.insert($0).inserted }.compactMap { character(String($0)) }
    }
}
