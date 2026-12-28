/*
 * Shape.swift — the short answer inside a long one, and the line above the ask box
 * that says where a question will go and what it will cost.
 */

import Foundation

public enum AnswerShape {
    /// A reply's opening sentences (its short answer) and everything after them. Both
    /// together are the whole reply. No lead when the reply starts with a heading, a
    /// list, a table or code, or is only small talk.
    public static func split(_ reply: String, maxLead: Int = 280) -> (lead: String, rest: String) {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = text.first, !"#-*+>|`0123456789$<".contains(first) || text.hasPrefix("**") else { return ("", text) }
        let end = text.range(of: "\n")?.lowerBound ?? text.endIndex
        let paragraph = text[..<end]
        var cut: String.Index?
        if paragraph.count <= maxLead, !paragraph.hasSuffix(":") {
            cut = end
        } else {
            for i in sentenceEnds(paragraph) {
                let n = paragraph[..<i].count
                if n > maxLead || paragraph[..<i].hasSuffix(":") { break }
                cut = i
                if n >= 60 { break }
            }
        }
        guard let cut else { return ("", text) }
        let lead = String(text[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = String(text[cut...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if rest.isEmpty && lead.count < 40 { return ("", text) }
        return (lead, rest)
    }

    /// The first sentence of a reply, when it's a short answer worth setting in large type,
    /// and the rest. Nothing for small talk, for a reply that's something written for them
    /// (a poem, a letter), or for one that starts with a heading, a list or a table.
    /// `asked`: the question. `writing`: the reply is still coming in.
    public static func headline(_ reply: String, asked: String? = nil, longest: Int = 110, writing: Bool = false) -> (lead: String, rest: String) {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if let asked, isForWriting(asked) { return ("", text) }
        guard let first = text.first, !"#-*+>|`$<".contains(first) || (text.hasPrefix("**") && !isBoldLine(text)) else { return ("", text) }
        if text.range(of: #"^\d{1,2}[.)]\s"#, options: .regularExpression) != nil { return ("", text) }   // a list
        let line = text.range(of: "\n")?.lowerBound ?? text.endIndex
        if line < text.endIndex {
            // lines right under each other: verse, an address, a letter
            let next = text[text.index(after: line)...]
            if let n = next.first, !n.isNewline { return ("", text) }
        }
        let paragraph = text[..<line]
        guard let cut = sentenceEnds(paragraph).first else { return ("", text) }
        let lead = String(paragraph[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
        let words = plain(lead)
        let rest = String(text[cut...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.count <= longest, !isGreeting(words) else { return ("", text) }
        if !writing || !rest.isEmpty {
            guard let last = words.last, ".!?…”\")".contains(last) else { return ("", text) }
            if rest.isEmpty, words.count < 12 { return ("", text) }
        }
        return (lead, rest)
    }

    /// Asked to write, change or play something: the reply is the thing itself, not an answer.
    static func isForWriting(_ asked: String) -> Bool {
        let w = asked.lowercased().split { !$0.isLetter && $0 != "'" && $0 != "’" }.prefix(8).map(String.init)
        guard let first = w.first else { return false }
        let polite = ["please", "can", "could", "would", "you", "help", "me", "i", "want", "to", "a", "an", "the", "just"]
        let verb = w.first { !polite.contains($0) } ?? first
        return ["write", "draft", "compose", "rewrite", "rephrase", "translate", "make", "create", "generate", "continue", "improve",
                "fix", "edit", "reply", "respond", "pretend", "act", "imagine", "sing", "code", "design", "hi", "hello", "hey", "thanks",
                "thank", "story", "poem"].contains(verb)
    }

    private static func isGreeting(_ s: String) -> Bool {
        let w = s.lowercased().split { !$0.isLetter && $0 != "'" && $0 != "’" }
        guard let first = w.first.map(String.init) else { return true }
        if ["hi", "hello", "hey", "sure", "certainly", "absolutely", "okay", "ok", "thanks"].contains(first), w.count < 9 { return true }
        let start = w.prefix(2).joined(separator: " ")
        return ["great question", "good question", "of course", "thank you", "here is", "here are", "here's a", "here’s a", "let me", "let's", "i'll look", "i'll search", "i'll check", "i’ll look", "i’ll search", "i’ll check"].contains(start)
    }

    /// The whole first line is bold: a heading, not an answer.
    private static func isBoldLine(_ text: String) -> Bool {
        let line = text.prefix { !$0.isNewline }.trimmingCharacters(in: .whitespaces)
        return line.hasPrefix("**") && line.hasSuffix("**") && !line.dropFirst(2).dropLast(2).contains("**")
    }

    /// Without bold marks, citations and the addresses of links, as it's read.
    public static func plain(_ s: String) -> String {
        guard s.utf8.contains(where: { $0 == UInt8(ascii: "*") || $0 == UInt8(ascii: "[") }) else { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        return s.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: #"\s*\[\[\d+\]\]\([^)]*\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*\[\d+(?:,\s*\d+)*\](?!\()"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What's enough to show of the rest until more is asked for: its first paragraph. Nil
    /// when leaving the others out wouldn't save much.
    /// `alone`: no short answer stands above it, so what's shown is never empty: a title
    /// brings the paragraph under it, and a reply that opens with a list or code is whole.
    public static func brief(_ rest: String, saving least: Int = 280, alone: Bool = false) -> String? {
        if InReply.shows(rest) { return nil }   // what was asked for may be the drawing in it
        let first = rest.range(of: "\n\n").map { String(rest[..<$0.lowerBound]) } ?? rest
        var shown = isProse(first) && (alone || first.count <= 420) ? first : ""
        if alone, shown.isEmpty {
            guard let titled = titledParagraph(rest) else { return nil }
            shown = titled
        }
        return plain(rest).count - plain(shown).count >= least ? shown : nil
    }

    /// One paragraph of plain sentences: no title, list, table, code or verse.
    private static func isProse(_ block: String) -> Bool {
        guard let c = block.first, !block.contains("\n") else { return false }
        if block.range(of: #"^\d{1,2}[.)]\s"#, options: .regularExpression) != nil { return false }
        return !"#-*+>|`$".contains(c) || (block.hasPrefix("**") && !isBoldLine(block))
    }

    /// The titles a reply opens with and the paragraph under them; nil when it's something else.
    private static func titledParagraph(_ reply: String) -> String? {
        var titles: [String] = []
        for (i, line) in reply.components(separatedBy: "\n").enumerated() {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { continue }
            if l.hasPrefix("#") || isBoldLine(l) { titles.append(l); continue }
            let lines = reply.components(separatedBy: "\n")
            let next = i + 1 < lines.count ? lines[i + 1].trimmingCharacters(in: .whitespaces) : ""
            return !titles.isEmpty && next.isEmpty && isProse(l) ? (titles + [l]).joined(separator: "\n\n") : nil
        }
        return nil
    }

    /// Ends of sentences, with the citations that follow them ("… in 1956.[1][2]").
    static func sentenceEnds(_ s: Substring) -> [String.Index] {
        var out: [String.Index] = []
        var from = s.startIndex
        for sentence in Sentences.split(String(s), maxLength: 10_000) {
            guard let r = s.range(of: sentence, range: from..<s.endIndex) else { break }
            from = r.upperBound
            out.append(from)
        }
        return out
    }
}

/// Where a message goes when it's sent, and about what it costs.
public struct SendPlan: Hashable, Sendable {
    public enum Place: Hashable, Sendable {
        case phone
        /// A computer or server of the user's own.
        case computer(String)
        case cloud(String)
    }
    public var place: Place
    /// US dollars; nil when the price isn't known.
    public var cost: Double?
    /// The reply may search the web, so search words leave the phone.
    public var searches: Bool

    public init(place: Place, cost: Double? = nil, searches: Bool = false) {
        self.place = place; self.cost = cost; self.searches = searches
    }

    public var text: String {
        switch place {
        case .phone: return searches ? "Answers on your phone, searches the web" : "Stays on your phone"
        case .computer(let name): return "Goes to \(name)"
        case .cloud(let name):
            guard let cost else { return "Goes to \(name)" }
            return "Goes to \(name), \(Self.money(cost))"
        }
    }

    public static func money(_ d: Double) -> String {
        if d <= 0 { return "free" }
        if d < 0.01 { return "under 1¢" }
        if d < 0.995 { return "about \(Int((d * 100).rounded()))¢" }
        return String(format: "about $%.2f", d)
    }

    /// Roughly how many tokens some text is: about four characters each, or one for
    /// each character of Chinese, Japanese or Korean.
    public static func tokens(_ s: String) -> Int {
        var wide = 0, narrow = 0
        for u in s.unicodeScalars { if u.value >= 0x2E80 { wide += 1 } else { narrow += 1 } }
        return wide + (narrow + 3) / 4
    }

    /// The whole chat is sent again with each message, so a long chat costs more.
    public static func estimate(price: ModelPrice, history: [Message], draft: String, images: Int, system: Int = 600, reply: Int = 600) -> Double {
        var input = system + tokens(draft) + images * 1_100
        for m in history {
            input += tokens(m.text) + 6
            for r in m.toolResults { input += tokens(r.content) }
            input += m.attachments.filter { $0.kind == .image }.count * 1_100
        }
        return price.cost(Usage(inputTokens: input, outputTokens: reply))
    }
}
