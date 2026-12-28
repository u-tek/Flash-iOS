/*
 * ReadingSentences.swift — sentences people wrote, with a translation, read from their own file
 * (tools/language/sentences_zh.py makes it): for a word, those that fit what the learner knows.
 */

import Foundation

public struct ReadingSentence: Hashable, Sendable, Identifiable {
    public let text: String, meaning: String
    /// Its number where it's from, and who wrote it and its translation: to be shown with it.
    public let id: String, by: String, meaningID: String, meaningBy: String
    public var link: URL? { URL(string: "https://tatoeba.org/en/sentences/show/" + id) }
}

public struct ReadingSentences: Sendable {
    public let box: WordsBox
    private let at: WordsBox.Part, keys: WordsBox.Part, inAt: WordsBox.Part, inside: WordsBox.Part, entryAt: WordsBox.Part, entries: WordsBox.Part

    /// `file`: the pack's file for `.sentences`.
    public init(_ file: URL) throws { try self.init(WordsBox(file)) }
    init(_ b: WordsBox) throws {
        guard b.head.part == "sentences" else { throw WordsBox.Trouble.notOne }
        box = b
        at = b.part("keyAt"); keys = b.part("keys"); inAt = b.part("inAt"); inside = b.part("in"); entryAt = b.part("entryAt"); entries = b.part("entries")
    }
    public var count: Int { max(0, entryAt.count - 1) }

    public subscript(_ i: Int) -> ReadingSentence? {
        guard (0..<count).contains(i) else { return nil }
        return box.read { b in
            let r = b.row(entryAt, entries, i)
            var at = r.lowerBound
            func next() -> String { b.field(&at, r.upperBound) }
            let text = next(), meaning = next(), id = next(), by = next(), en = next(), author = next()
            return ReadingSentence(text: text, meaning: meaning, id: id, by: by, meaningID: en, meaningBy: author)
        }
    }

    /// The sentences all these characters are in, by number, those by people who grew up with the language first.
    private func with(_ c: Set<Character>) -> [Int] {
        box.read { b in
            var out: [Int]?
            for x in c {
                let key = Array(String(x).utf8), n = max(0, at.count - 1), i = WordsKeys.first(b, at, keys, key, 0..<n)
                guard i < n, b[b.row(at, keys, i)].elementsEqual(key) else { return [] }
                let r = b.row(inAt, inside, i)
                var p = r.lowerBound, last = 0, mine: [Int] = []
                while p < r.upperBound { last += b.short(&p, r.upperBound); mine.append(last) }
                if let o = out { let s = Set(mine); out = o.filter(s.contains) } else { out = mine }
            }
            return out ?? []
        }
    }

    /// Sentences with a word in it, the ones the learner can read first. `reading`: only where it's read like that (长 as zhǎng).
    public func find(_ word: String, reading: String? = nil, _ s: LanguageStudy, most: Int = 3, at now: Date = Date()) -> [ReadingSentence] {
        let text = s.words.entries(word).first?.text ?? word, han = Set(text)
        guard !text.isEmpty, most > 0 else { return [] }
        var hits: [(score: Double, sentence: ReadingSentence)] = [], tried = 0
        for i in with(han) {
            guard let x = self[i], x.text.contains(text) else { continue }
            tried += 1
            if tried > 60 { break }
            // cut into words: 上海 isn't in 晚上海边
            guard s.seen(x.text).contains(where: { $0.text == text && (reading == nil || $0.reading == reading) }) else { continue }
            let f = s.fit(x.text, with: [text], at: now)
            hits.append((Double(f.outside) * 3 + Double(abs(x.text.count - 10)) * 0.15 + Double(hits.count) * 0.02, x))
            if hits.count >= most * 6, hits.filter({ $0.score < 2 }).count >= most { break }
        }
        return hits.sorted { $0.score < $1.score }.prefix(most).map(\.sentence)
    }
}
