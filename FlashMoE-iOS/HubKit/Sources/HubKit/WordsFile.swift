/*
 * WordsFile.swift — a dictionary on the phone, read from its file (tools/language/words_*.py make it): every word
 * by any way it's written, its readings and meanings, the words from common to rare, and a word by what it means.
 * The entries lie in the order of how common they are, so an entry's number is its place.
 */

import Foundation

public struct WordsFile: LanguageLexicon {
    public let box: WordsBox
    public let ranked: Int
    public let longest: Int
    let keys: WordsKeys
    private let costs: WordsBox.Part, entryAt: WordsBox.Part, entries: WordsBox.Part
    private let saidAt: WordsBox.Part, said: WordsBox.Part, saidTo: WordsBox.Part, saidIn: WordsBox.Part

    /// `file`: the pack's file for `.words`.
    public init(_ file: URL) throws { try self.init(WordsBox(file)) }

    init(_ b: WordsBox) throws {
        guard b.head.part == "words" else { throw WordsBox.Trouble.notOne }
        box = b; keys = WordsKeys(b)
        costs = b.part("keyCost"); entryAt = b.part("entryAt"); entries = b.part("entries")
        saidAt = b.part("saidAt"); said = b.part("said"); saidTo = b.part("saidTo"); saidIn = b.part("saidIn")
        ranked = min(max(0, b.head.counts["ranked"] ?? 0), max(0, entryAt.count - 1)); longest = min(64, max(0, b.head.counts["longest"] ?? 0))
    }

    /// How many entries there are.
    public var count: Int { max(0, entryAt.count - 1) }

    private func entry(_ b: UnsafeRawBufferPointer, _ i: Int) -> LanguageWord {
        let r = b.row(entryAt, entries, i)
        var at = r.lowerBound
        func next() -> String { b.field(&at, r.upperBound) }
        func list() -> [String] { let s = next(); return s.isEmpty ? [] : s.split(separator: "\n").map(String.init) }
        let text = next(), reading = next(), meanings = list(), also = list(), kind = next(), with = next(), sense = next()
        return LanguageWord(text, reading: reading, meanings: meanings, also: also, kind: kind, with: with, rank: i < ranked ? i + 1 : nil, sense: sense)
    }

    private static func bytes(_ s: String) -> [UInt8] { Array(LanguageText.fold(s).utf8) }

    public func entries(_ text: String) -> [LanguageWord] {
        box.read { b in keys.find(b, Self.bytes(text)).map { keys.numbers(b, $0).filter { $0 < count }.map { entry(b, $0) } } ?? [] }
    }
    public func has(_ text: String) -> Bool { box.read { keys.find($0, Self.bytes(text)) != nil } }

    public func common(from: Int, count n: Int) -> [LanguageWord] {
        let a = max(0, from - 1), b = min(ranked, a + max(0, n))
        return a < b ? box.read { p in (a..<b).map { entry(p, $0) } } : []
    }

    /// What form of its word this is: "I, present" for hablo, "plural" for casas. Empty: the word itself, or nobody says.
    public func form(_ text: String) -> String {
        let forms = box.part("keyForm"), at = box.part("formAt"), names = box.part("forms")
        return box.read { b in
            guard forms.bytes > 0, let i = keys.find(b, Self.bytes(text)), i * 2 < forms.bytes else { return "" }
            let n = Int(b[forms.from + i * 2])
            return n == 0 || n >= at.count ? "" : b.string(b.row(at, names, n - 1))
        }
    }

    // MARK: by what it means

    /// The entries a word of a meaning is in, in their order. An odd number: the word is all there is to one of its meanings.
    private func posts(_ b: UnsafeRawBufferPointer, _ word: String) -> [Int] {
        let key = Array(word.utf8), n = max(0, saidAt.count - 1), i = WordsKeys.first(b, saidAt, said, key, 0..<n)
        guard i < n, b[b.row(saidAt, said, i)].elementsEqual(key) else { return [] }
        let r = b.row(saidTo, saidIn, i)
        var at = r.lowerBound, last = 0, out: [Int] = []
        while at < r.upperBound { last += b.short(&at, r.upperBound); out.append(last) }
        return out
    }

    public func meaning(_ text: String, most: Int = 3) -> [LanguageWord] {
        var want: [String] = []
        for t in LanguageTasks.tokens(text) where !want.contains(t) { want.append(t) }
        guard !want.isEmpty, most > 0 else { return [] }
        let found = search(want, most)
        if !found.isEmpty { return found }
        // umbrellas, crying, tried: as a dictionary has it
        let bare = want.map { w -> [String] in
            for (end, new) in [("ies", "y"), ("ied", "y"), ("ing", ""), ("ing", "e"), ("ed", ""), ("ed", "e"), ("es", ""), ("s", "")] where w.count > end.count + 2 && w.hasSuffix(end) {
                let t = String(w.dropLast(end.count)) + new
                if box.read({ !posts($0, t).isEmpty }) { return [t] }
            }
            return [w]
        }.flatMap { $0 }
        return bare == want ? [] : search(bare, most)
    }

    private func search(_ want: [String], _ most: Int) -> [LanguageWord] {
        box.read { b in
            let lists = want.map { posts(b, $0) }.sorted { $0.count < $1.count }
            guard let short = lists.first, !short.isEmpty else { return [] }
            let others = lists.dropFirst().map { Set($0.map { $0 / 2 }) }
            var hits: [(score: Int, word: LanguageWord)] = [], tried = 0, exact = 0
            // a word alone: first those that mean just that, then a few that mean it among other things
            for pass in want.count == 1 ? [1, 0] : [0] {
                for p in short where want.count > 1 || p & 1 == pass {
                    let i = p / 2
                    guard i < count, others.allSatisfy({ $0.contains(i) }) else { continue }
                    tried += 1
                    if tried > 1500 || exact >= most * 4 { break }
                    let w = entry(b, i), all = w.meanings.map(LanguageTasks.tokens)
                    // "right, correct" is right, and it's correct
                    func isJust(_ k: Int) -> Bool { Set(all[k]) == Set(want) || w.meanings[k].contains(", ") && w.meanings[k].components(separatedBy: ", ").contains { Set(LanguageTasks.tokens($0)) == Set(want) } }
                    // what stands first weighs more than being common
                    if let k = all.indices.first(where: isJust) { exact += 1; hits.append(((i + 30) * [1, 3, 6][min(2, k)], w)) }
                    else if all.contains(where: { $0.count <= want.count + 1 && Set(want).isSubset(of: $0) }) { hits.append((i * 20 + 1_000_000, w)) }
                    if pass == 0, want.count == 1, hits.count >= most * 4 { break }
                }
                if exact >= most { break }
            }
            return hits.sorted { $0.score < $1.score }.prefix(most).map(\.word)
        }
    }

    // MARK: a line cut into words

    /// The words that begin at each place of a line, with what each costs: the rarer, the more.
    func begins(_ c: [Character]) -> [[(size: Int, cost: Double)]] {
        let bytes = c.map { Array(LanguageText.fold(String($0)).utf8) }
        return box.read { b in
            c.indices.map { i in
                var out: [(Int, Double)] = [], key: [UInt8] = [], r = 0..<keys.count
                for j in i..<min(c.count, i + max(1, longest)) {
                    key += bytes[j]
                    let from = WordsKeys.first(b, keys.at, keys.text, key, r)
                    guard from < r.upperBound else { break }
                    let row = b.row(keys.at, keys.text, from)
                    guard row.count >= key.count, b[row.prefix(key.count)].elementsEqual(key) else { break }
                    if row.count == key.count { out.append((j - i + 1, from < costs.bytes ? Double(b[costs.from + from]) / 10 : 20)) }
                    r = from..<WordsKeys.first(b, keys.at, keys.text, key, from..<r.upperBound, past: true)
                }
                return out
            }
        }
    }

    public func cut(_ line: [Character], with more: Set<String>) -> [LanguageCut]? { box.head.language.hasPrefix("zh") ? WordsCut.cut(line, begins(line), more, self) : nil }
}
