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
