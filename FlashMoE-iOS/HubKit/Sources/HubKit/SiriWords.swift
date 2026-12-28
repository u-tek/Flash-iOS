/*
 * SiriWords.swift — what's said to the app from outside it (Siri, Shortcuts, the Action button),
 * where a word or two decides what is meant. No model is asked.
 */

import Foundation

public enum SiriWords {
    /// "Remember that the car is on level 3" → "The car is on level 3". Nil: it's something else.
    public static func toRemember(_ said: String) -> String? {
        let t = said.replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
        let start = #"^(?:please\s+)?(?:remember|keep in mind|don't forget|merk dir|merke dir|vergiss nicht)(?:\s*,)?(?:\s+(?:that|dass))?[\s,:]+"#
        guard let r = t.range(of: start, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let fact = t[r.upperBound...].trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        // "remember to call Anna" is a reminder, "remember when we…" a question
        guard fact.count > 3, !fact.hasSuffix("?"), fact.range(of: #"^(?:to|when|how|what|who|where|me|zu)\b"#, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
        return fact.prefix(1).uppercased() + String(fact.dropFirst())
    }

    /// Whether a picture may be made of this. Never anything sexual, whoever asks and wherever it's drawn.
    public static func mayDraw(_ prompt: String) -> Bool { !CompanionPhoto.isSexual(prompt) }

    /// A reply Siri says out loud: no Markdown, and not for minutes.
    public static func spoken(_ reply: String, most: Int = 1200) -> String {
        let t = Speakable.text(reply)
        guard t.count > most else { return t }
        let cut = t.prefix(most)
        // to the end of a sentence, when there's one near
        if let end = cut.lastIndex(where: { ".!?".contains($0) }), t.distance(from: t.startIndex, to: end) > most / 2 { return String(cut[...end]) }
        return cut + "…"
    }
}
