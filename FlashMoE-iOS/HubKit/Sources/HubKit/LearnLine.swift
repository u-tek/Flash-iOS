/*
 * LearnLine.swift — what the teacher says on the Learn page, cut into what's plain and what can be tapped: the exercise
 * she offers, and the words of the language in it. It works the same for a model's line and for the planner's plain words.
 */

import Foundation

public struct LearnPart: Hashable, Sendable {
    public enum Link: Hashable, Sendable {
        /// Begins what she offers.
        case begin
        /// A word of the language, as it stands in the dictionary.
        case word(String)
        /// Something the page itself knows: an exercise names its own ("tell", "say").
        case act(String)
    }
    public var text: String
    public var link: Link?
    public init(_ text: String, _ link: Link? = nil) { self.text = text; self.link = link }
}

public enum LearnLine {
    /// `step`: what she offers with this line.
    public static func parts(_ text: String, step: LanguageStep? = nil, _ s: LanguageStudy) -> [LearnPart] {
        let c = Array(text)
        var links: [(range: Range<Int>, link: LearnPart.Link)] = []
        if let step, let r = offer(in: text, step, s) { links.append((r, .begin)) }
        for r in LanguageText.stretches(text, s.pack, else: LanguageScript.named(LanguagePack(code: s.own).script)) {
            for p in s.pieces(String(c[r])) where p.isWord && !p.isName {
                guard let base = p.base else { continue }
                let at = (r.lowerBound + p.range.lowerBound)..<(r.lowerBound + p.range.upperBound)
                if !links.contains(where: { $0.range.overlaps(at) }) { links.append((at, .word(base))) }
            }
        }
        var out: [LearnPart] = [], at = 0
        for l in links.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            if l.range.lowerBound > at { out.append(LearnPart(String(c[at..<l.range.lowerBound]))) }
            out.append(LearnPart(String(c[l.range]), l.link)); at = l.range.upperBound
        }
        if at < c.count { out.append(LearnPart(String(c[at...]))) }
        // the stars around a word were for the check
        for i in out.indices { out[i].text = out[i].text.replacingOccurrences(of: "*", with: "") }
        return out.filter { !$0.text.isEmpty }
    }

    /// Where she names the exercise: the planner's words for it, else its name, else what else it's called.
    static func offer(in text: String, _ step: LanguageStep, _ s: LanguageStudy) -> Range<Int>? {
        let a = s.activity(step.activity)
        for w in [s.line(step), a?.name].compactMap({ $0 }) + (a?.called ?? []).sorted(by: { $0.count > $1.count }) where w.count > 2 {
            guard let r = text.range(of: "(?i)(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: w) + "(?![\\p{L}\\p{N}])", options: [.regularExpression]) else { continue }
            return text.distance(from: text.startIndex, to: r.lowerBound)..<text.distance(from: text.startIndex, to: r.upperBound)
        }
        // "Shall we go through three of them?" is an offer too
        let c = Array(text)
        guard let end = c.lastIndex(of: "?") else { return nil }
        let before = c[..<end].lastIndex { ".!?。！？\n".contains($0) }.map { $0 + 1 } ?? 0
        let from = c[before..<end].firstIndex { !$0.isWhitespace } ?? before
        return end - from > 60 || end <= from ? nil : from..<end
    }
}

// MARK: - an answer or a question

extension LearnLine {
    /// While an exercise waits for an answer, what's typed can be that or something for the teacher. It's for her when it
    /// asks or tells her something; what the exercise takes for right never gets here.
    public static func isForTeacher(_ said: String) -> Bool {
        let t = said.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let last = t.last else { return false }
        if "?？".contains(last) { return true }
        let first = t.split { !$0.isLetter && $0 != "'" && $0 != "’" }.map(String.init)
        guard first.count > 1, let one = first.first else { return ["help", "stop", "skip", "pause"].contains(t) }
        return ["why", "what", "what's", "whats", "how", "when", "where", "who", "which", "can", "could", "should", "do", "does", "is", "are", "explain", "tell", "show", "give", "let's", "lets", "something", "skip", "stop", "i'm", "i’m", "please", "only", "no",
                "warum", "wie", "was", "pourquoi", "comment"].contains(one) && first.count > 2 || ["let's", "something", "only", "skip", "stop", "tell", "show", "explain", "why"].contains(one)
    }
}

// MARK: - two words side by side

/// What the board shows when a question is about two words: 两 and 二, ser and estar.
public struct LearnPair: Hashable, Sendable {
    public struct Side: Hashable, Sendable {
        public let word: LanguageWord
        /// A sentence of the rule with this word in it.
        public let example: LanguageRule.Example?
    }
    public let left: Side
    public let right: Side

    /// From the rule a question is about, or from the two words in it. Nil: it isn't about two.
    public static func about(_ said: String, _ s: LanguageStudy, screen: LanguageScreen = LanguageScreen()) -> LearnPair? {
        guard LanguageRule.asksWhy(said) || said.lowercased().contains(" or ") else { return nil }
        let f = LanguageTeacher.facts(said, s, screen: screen)
        let named = f.words.filter { LanguageText.holds(LanguageText.fold(said), LanguageText.fold($0.text), spaced: s.pack.hasSpaces) }
        var two = named.reduce(into: [LanguageWord]()) { out, w in if !out.contains(where: { $0.text == w.text }) { out.append(w) } }
        let rule = f.rules.first
        if two.count < 2, let rule { for t in rule.words where two.count < 2 && !two.contains(where: { $0.text == t }) { two.append(s.words.entries(t).first ?? LanguageWord(t)) } }
        guard two.count >= 2 else { return nil }
        // an example shows the one word, not the other
        func side(_ w: LanguageWord, not other: LanguageWord) -> Side {
            let all = rule?.right.filter { LanguageText.holds(LanguageText.fold($0.text), LanguageText.fold(w.text), spaced: s.pack.hasSpaces) } ?? []
            return Side(word: w, example: all.first { !LanguageText.holds(LanguageText.fold($0.text), LanguageText.fold(other.text), spaced: s.pack.hasSpaces) } ?? all.first)
        }
        return LearnPair(left: side(two[0], not: two[1]), right: side(two[1], not: two[0]))
    }
}
