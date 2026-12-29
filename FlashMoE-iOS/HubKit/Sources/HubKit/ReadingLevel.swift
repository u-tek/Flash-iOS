/*
 * ReadingLevel.swift — how a text fits a learner: how much of it they know, which new words it brings, which of those
 * are too hard, and what a model could have said instead.
 */

import Foundation

public struct ReadingLevel: Hashable, Sendable {
    public struct New: Hashable, Sendable {
        public let word: LanguageWord
        /// As it stands in the text.
        public let text: String
        public let times: Int
        /// Far from what they know, or too rare to be worth it now.
        public let isHard: Bool
    }
    public enum How: String, Sendable { case easy, right, hard, tooHard }
    public let fit: LanguageFit
    /// The words they don't know, the most common first.
    public let new: [New]
    public var share: Double { fit.share }
    /// To read by oneself about one word in twenty may be new, with help one in ten.
    public var how: How { fit.words == 0 || share >= 0.98 ? .easy : share >= 0.93 ? .right : share >= 0.85 ? .hard : .tooHard }
    /// Those worth learning from it.
    public var worth: [LanguageItem] { new.filter { !$0.isHard }.map(\.word.item) }
    public var hard: [String] { new.filter(\.isHard).map(\.text) }
}

public extension LanguageStudy {
    /// `with`: words that count as known here, such as those a story was asked to bring.
    func level(of text: String, with: [String] = [], at now: Date = Date()) -> ReadingLevel {
        let f = fit(text, with: with, at: now), reach = max(300, size + size / 2 + 200)
        var times: [String: Int] = [:]
        for p in f.pieces where p.isWord && !p.isName { times[LanguageText.fold(p.text), default: 0] += 1 }
        let new = f.unknown.map { t -> ReadingLevel.New in
            let w = words.entries(t).first ?? LanguageWord(LanguageText.fold(t))
            return .init(word: w, text: t, times: times[LanguageText.fold(t)] ?? 1, isHard: w.rank.map { $0 > reach } ?? true)
        }
        return ReadingLevel(fit: f, new: new.sorted { ($0.word.rank ?? .max, $0.text) < ($1.word.rank ?? .max, $1.text) })
    }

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
