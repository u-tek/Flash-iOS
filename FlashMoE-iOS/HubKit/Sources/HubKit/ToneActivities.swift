/*
 * ToneActivities.swift — saying the tones of a word, as an activity of the framework, and words to practise a pair
 * of tones with. They're only there for a language that has tones.
 */

import Foundation

public extension LanguageActivity {
    /// Say a word and see its tones: what was asked for and what was said, as curves.
    static let sayTones = LanguageActivity(id: "saytones", name: "Say the tones", called: ["say tones", "tone practice", "speak tones", "pitch", "tone pairs"], family: "speaking", takes: [.word, .tone],
        side: .tone, depth: 1, needs: [[.tones], [.microphone]], seconds: 10, line: { "Say the tones of \(count($0.items))" }, task: { item, s in
        let word = item.kind == .tone ? nil : s.word(item), reading = item.kind == .tone ? item.text : word?.reading ?? ""
        guard let w = ToneWord(reading, of: item.kind == .tone ? "" : item.text, s.pack), w.syllables.count <= 4 else { return nil }
        return LanguageTask("saytones", item, .tone, ask: item.text, say: item.text, answer: w.line(s.pack), also: [reading])
    })
}

public extension LanguageStudy {
    /// Common words said with just these tones, the best known first: for practising 2 after 3.
    func words(tones: [Int], most: Int = 6, among: Int = 1500) -> [LanguageWord] {
        guard !pack.tones.isEmpty, !tones.isEmpty else { return [] }
        let fits = words.common(from: 1, count: among).filter { w in w.text.count == tones.count && ToneWord(w.reading, of: w.text, pack)?.tones == tones }
        let known = fits.filter { self.known($0.item).isKnown }
        return Array((known + fits.filter { w in !known.contains { $0.item == w.item } }).prefix(most))
    }

    /// The word's tones as they're said. Nil: there are none, or its reading isn't known.
    func tones(of text: String) -> ToneWord? { word(.word(text)).flatMap { ToneWord($0.reading, of: $0.text, pack) } }
}
