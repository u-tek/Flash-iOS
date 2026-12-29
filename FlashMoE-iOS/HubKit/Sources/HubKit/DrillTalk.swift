/*
 * DrillTalk.swift — a talk heard again from start to end: the teacher's lines in her voice, the learner's in their own.
 * Says whose line is whose, which of the recordings belongs to it, which lines are still to be said again because they
 * were put right or only typed, and what's left out. The recordings stay with the page, on the phone; this only
 * knows their names, and which of them can go.
 */

import Foundation

public struct DrillTalk: Codable, Hashable, Sendable {
    /// One recording of a line.
    public struct Take: Codable, Hashable, Sendable, Identifiable {
        public var id: String
        /// What the phone heard in it.
        public var heard: String
        public var seconds: Double
        public init(_ id: String, heard: String, seconds: Double) { self.id = id; self.heard = heard; self.seconds = seconds }
    }
    public struct Turn: Codable, Hashable, Sendable {
        public var isLearner: Bool
        public var text: String
        /// How it's right, where it was put right.
        public var better: String?
        /// The oldest first.
        public var takes: [Take]
        public init(isLearner: Bool, _ text: String, better: String? = nil, takes: [Take] = []) { self.isLearner = isLearner; self.text = text; self.better = better; self.takes = takes }
    }
    public var turns: [Turn]
    public init(_ turns: [Turn] = []) { self.turns = turns }

    public struct Line: Hashable, Sendable {
        /// Which turn it is.
        public let turn: Int
        public let isLearner: Bool
        /// What's heard: with a recording of the mended sentence that one, otherwise what they said.
        public let text: String
        /// Their recording. Nil on a line of theirs: there's none yet.
        public let take: String?
        /// What to say, when it's worth saying again before the talk is played.
        public let toSay: String?
    }
    public struct Script: Hashable, Sendable {
        public var lines: [Line] = []
        /// Turns that aren't in it: not in the language, or nothing in them.
        public var left: [Int] = []
        /// Recordings nobody needs any more.
        public var spare: [String] = []
        /// Something of theirs can be heard.
        public var isWorthIt: Bool { lines.contains { $0.isLearner && $0.take != nil } && lines.contains { !$0.isLearner } }
    }

    static let shortest = 0.4, longest = 25.0

    public func script(_ s: LanguageStudy) -> Script {
        var out = Script(), used = Set<String>()
        for (i, t) in turns.enumerated() {
            let said = Self.spoken(t.text, s), better = t.better.map { Self.spoken($0, s) }.flatMap { $0.isEmpty || LanguageText.bare($0) == LanguageText.bare(said) ? nil : $0 }
            guard !said.isEmpty || better != nil else { out.left.append(i); continue }
            guard t.isLearner else { out.lines.append(Line(turn: i, isLearner: false, text: said, take: nil, toSay: nil)); continue }
            let good = t.takes.filter { $0.seconds >= Self.shortest && $0.seconds <= Self.longest && !Self.spoken($0.heard, s).isEmpty }
            let line: Line
            if let b = better, let k = good.last(where: { Self.isSame($0.heard, b, s) }) { line = Line(turn: i, isLearner: true, text: b, take: k.id, toSay: nil) }
            // what they said at the time, for as long as nobody has said it better
            else if let k = good.last(where: { Self.isSame($0.heard, said, s) }) ?? good.first { line = Line(turn: i, isLearner: true, text: Self.isSame(k.heard, said, s) ? said : Self.spoken(k.heard, s), take: k.id, toSay: better ?? (Self.isSame(k.heard, said, s) ? nil : said)) }
            else { line = Line(turn: i, isLearner: true, text: better ?? said, take: nil, toSay: better ?? said) }
            line.take.map { _ = used.insert($0) }
            out.lines.append(line)
        }
        out.spare = turns.flatMap(\.takes).map(\.id).filter { !used.contains($0) }
        return out
    }

    /// The sentences of a line that are in the language: what was said between them in one's own isn't played.
    static func spoken(_ t: String, _ s: LanguageStudy) -> String {
        var out: [String] = [], now = ""
        func end() { let x = now.trimmingCharacters(in: .whitespacesAndNewlines); now = ""; if x.contains(where: \.isLetter), s.isInLanguage(x) { out.append(x) } }
        for c in t { now.append(c); if "。！？!?\n.…".contains(c) { end() } }
        end()
        return out.joined(separator: s.pack.hasSpaces ? " " : "")
    }

    /// The same said: other characters that sound the same are the phone's doing, not theirs.
    static func isSame(_ heard: String, _ want: String, _ s: LanguageStudy) -> Bool {
        if LanguageText.bare(heard) == LanguageText.bare(want) { return true }
        guard s.pack.aid != nil else { return false }
        func sounds(_ t: String) -> String { s.seen(t).filter { $0.piece.isWord }.map { $0.reading.isEmpty ? "?" + $0.text : $0.reading }.joined().replacingOccurrences(of: " ", with: "").lowercased() }
        let a = sounds(heard)
        return !a.isEmpty && !a.contains("?") && a == sounds(want)
    }
}
