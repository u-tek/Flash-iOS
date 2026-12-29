/*
 * StrokeActivities.swift — writing characters as activities of the framework: how strict to be, what comes of it,
 * and which characters to write. `write` itself is in LanguageActivity.swift. Only for a language with characters.
 */

import Foundation

public extension StrokeWriting {
    /// How strict to be, from how well the character is known.
    static func strict(_ known: LanguageKnown) -> Double { max(0, min(1, known.chance * (0.4 + 0.6 * known.sure))) }

    /// For the framework, once it's done.
    func result(_ activity: String = "write", seconds: Double? = nil, at: Date = Date()) -> LanguageResult {
        let n = character.strokes.count, bad = Set(slips.map(\.at)).union(shown).count
        let how: LanguageResult.How = shown.count * 2 > n ? .wrong : bad == 0 ? .right : bad == 1 && n > 3 || bad * 5 <= n ? .almost : shown.isEmpty && bad * 2 <= n ? .helped : .wrong
        return LanguageResult(activity, .init(.character, String(character.character)), .writing, how, said: slips.isEmpty ? nil : slips.map { $0.found.words($0.at) }.joined(separator: " "), seconds: seconds, at: at)
    }
}

public extension LanguageActivity {
    /// Follow a character's strokes while they're shown, before writing it from memory.
    static let trace = LanguageActivity(id: "trace", name: "Trace", called: ["follow", "copy", "stroke order"], family: "writing", takes: [.character], side: .writing, depth: 0,
        needs: [[.characters], [.finger], [.strokes]], seconds: 20, guess: 0.4, isExtra: true, task: { item, _ in LanguageTask("trace", item, .writing, ask: item.text, say: item.text, answer: item.text) })
}

public extension LanguageStudy {
    /// The characters of the words they know, the most common words first, for `ahead`: one writes what one can read.
    func charactersToWrite(_ book: StrokeBook, most: Int = 200) -> [LanguageItem] {
        guard pack.has.contains(.characters) else { return [] }
        var seen = Set<Character>(), out: [LanguageItem] = []
        for w in words.common(from: 1, count: 3000) where known(w.item).isKnown {
            for c in w.text where out.count < most && seen.insert(c).inserted && book.has(c) { out.append(.init(.character, String(c))) }
            if out.count >= most { break }
        }
        return out
    }
}
