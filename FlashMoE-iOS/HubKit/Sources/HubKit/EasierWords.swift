/*
 * EasierWords.swift — which words a learner knows could have been said instead of the ones that are too hard.
 */

import Foundation

public extension LanguageStudy {
    /// Words they know that mean about the same as one they don't: 高兴 for 愉快. None: there's nothing easier.
    func easier(_ word: String, most: Int = 2, at now: Date = Date()) -> [LanguageWord] {
        guard let w = words.entries(word).first else { return [] }
        var out: [LanguageWord] = []
        for m in w.meanings.prefix(3) {
            for o in words.meaning(m, most: 6) where out.count < most && o.text != w.text && o.kind == w.kind && !out.contains(where: { $0.text == o.text }) && (o.rank ?? .max) < (w.rank ?? .max) && known(o.item, at: now).isKnown { out.append(o) }
        }
        return out
    }
}

public extension LanguageAsking {
    /// The words that were too hard, each with an easier one where there is one: "愉快 (say 高兴), 氛围".
    static func named(_ words: [String], _ s: LanguageStudy, at now: Date = Date()) -> String {
        words.map { w in let e = s.easier(w, at: now); return e.isEmpty ? w : w + " (say " + e.map(\.text).joined(separator: " or ") + ")" }.joined(separator: ", ")
    }

    /// A partner's reply that's too hard to follow, asked for once more in easier words. Nil: it's fine as it is. This
    /// takes a second answer's time, so a talk only does it when the learner would be lost.
    static func easier(_ r: LanguageRequest, _ a: LanguageAnswer, _ s: LanguageStudy, at now: Date = Date()) -> LanguageRequest? {
        guard r.kind == .reply, a.isUsable, let f = a.fit, f.isMeasured, f.outside >= 2, f.share < 0.8 else { return nil }
        var n = r
        n.turns += [LanguageTurn(isLearner: false, a.text), LanguageTurn(isLearner: true, "(The learner doesn't know these words: \(named(Array(f.unknown.prefix(8)), s, at: now)). Say the same again without them, shorter. Only the answer.)")]
        return n
    }
}
