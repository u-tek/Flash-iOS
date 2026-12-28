/*
 * Verdict.swift — two or three answers to one question, side by side: what they all say, where
 * they part, and what only one of them says. The model that reads them doesn't know who wrote
 * which, and it isn't asked who is right: agreeing isn't the same as being true.
 */

import Foundation

public struct Verdict: Equatable, Sendable, Codable {
    /// What one answer says about something they differ on.
    public struct Side: Equatable, Sendable, Codable {
        /// which answer (0 is the first)
        public var who: Int
        public var says: String
        public init(who: Int, says: String) { self.who = who; self.says = says }
    }
    public struct Split: Equatable, Sendable, Codable {
        public var about: String
        public var sides: [Side]
        public init(about: String, sides: [Side]) { self.about = about; self.sides = sides }
    }

    public var agree: [String] = []
    public var split: [Split] = []
    public var alone: [Side] = []

    public init(agree: [String] = [], split: [Split] = [], alone: [Side] = []) { self.agree = agree; self.split = split; self.alone = alone }

    public var isEmpty: Bool { agree.isEmpty && split.isEmpty && alone.isEmpty }

    // MARK: asking for it

    static let letters = ["A", "B", "C", "D"]

    public static let system = """
    You compare answers to the same question. You don't answer it yourself and you don't say which answer is best or right.
    Write only these lines, each on one line, in the language of the question:
    SAME: something every answer says (at most 3 lines)
    SPLIT: what it is about | A: what A says | B: what B says (at most 3 lines, only where they contradict each other)
    ONLY A: something that matters and only this answer says (at most 3 lines in all)
    Keep every part under 15 words. Differences in wording or length don't count. Leave out a kind of line when there is nothing for it.
    """

    /// `limit`: how many characters all the answers may take.
    public static func prompt(question: String, answers: [String], limit: Int = 12_000) -> String {
        let each = max(400, limit / max(1, answers.count))
        var out = "Question: \(question.prefix(1500))\n"
        for (i, a) in answers.prefix(letters.count).enumerated() {
            let t = a.trimmingCharacters(in: .whitespacesAndNewlines)
            out += "\n<answer \(letters[i])>\n\(t.count > each ? t.prefix(each) + " …" : t[...])\n</answer \(letters[i])>\n"
        }
        return out
    }

    // MARK: reading it

    /// What came back; lines that can't be read are left out. Nil when there are none that can.
    public init?(reading text: String, count: Int) {
        func who(_ s: Substring) -> Int? {
            let t = s.trimmingCharacters(in: CharacterSet(charactersIn: " *`").union(.whitespaces)).uppercased()
            let l = t.hasPrefix("ANSWER ") ? String(t.dropFirst(7)) : t
            return Self.letters.prefix(count).firstIndex(of: l)
        }
        func clean(_ s: Substring) -> String { s.trimmingCharacters(in: CharacterSet(charactersIn: " *`|").union(.whitespaces)) }
        for raw in text.split(whereSeparator: \.isNewline) {
            var line = raw.drop { $0.isWhitespace || "-*•#`".contains($0) }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let head = line[..<colon].trimmingCharacters(in: CharacterSet(charactersIn: " *`")).uppercased()
            line = line[line.index(after: colon)...]
            switch head {
            case "SAME":
                let t = clean(line)
                if !t.isEmpty, agree.count < 3 { agree.append(t) }
            case "SPLIT":
                let parts = line.split(separator: "|").map { $0 }
                guard parts.count >= 3, split.count < 3 else { continue }
                let sides = parts.dropFirst().compactMap { p -> Side? in
                    guard let c = p.firstIndex(of: ":"), let w = who(p[..<c]) else { return nil }
                    let t = clean(p[p.index(after: c)...])
                    return t.isEmpty ? nil : Side(who: w, says: t)
                }
                // two who say the same thing don't differ
                if Set(sides.map(\.who)).count > 1, Set(sides.map { $0.says.lowercased() }).count > 1 { split.append(Split(about: clean(parts[0]), sides: sides)) }
            default:
                guard head.hasPrefix("ONLY "), let w = who(head.dropFirst(5)) else { continue }
                let t = clean(line)
                if !t.isEmpty, alone.count < 3 { alone.append(Side(who: w, says: t)) }
            }
        }
        if isEmpty { return nil }
    }

    /// "Both say", "All three say".
    public static func all(_ count: Int) -> String { count == 2 ? "Both say" : "All \(count == 3 ? "three" : "\(count)") say" }
}
