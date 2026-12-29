/*
 * ToneActivities.swift — saying the tones of a word, as an activity of the framework. Only for a language that has tones.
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
