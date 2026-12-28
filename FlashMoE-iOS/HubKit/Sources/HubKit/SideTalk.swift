/*
 * SideTalk.swift — a question beside the chat: about some words of a reply, answered without
 * the chat hearing of it. What's asked, and what the model is given to answer it.
 */

import Foundation

public struct SideNote: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    /// the words that were marked (empty: the whole reply)
    public var words: String
    public var question: String
    public var answer: String
    public var model: String?
    public var at: Date

    public init(id: UUID = UUID(), words: String = "", question: String, answer: String, model: String? = nil, at: Date = Date()) {
        self.id = id; self.words = words; self.question = question; self.answer = answer; self.model = model; self.at = at
    }
}

public enum SideTalk {
    public static let system = """
    The user is reading a reply in a chat and asks something on the side about it, often about words they marked. \
    Answer that and nothing else, in two or three plain sentences, in the language they ask in. \
    Say so when you don't know. Don't repeat the reply and don't go on with the chat.
    """

    /// What the model gets. The reply comes first in the room there is, then what was already
    /// asked on the side, then the chat before it, newest first.
    public static func prompt(_ question: String, words: String, reply: String, before: [Message], notes: [SideNote], limit: Int) -> String {
        let mark = words.trimmingCharacters(in: .whitespacesAndNewlines)
        var room = max(800, limit) - question.count - min(mark.count, 1200)
        func take(_ s: String) -> String? {
            guard room > 80 else { return nil }
            let t = s.count > room ? around(s, mark, room) : s
            room -= t.count
            return t
        }
        let text = take(reply) ?? ""
        var side: [String] = []
        for n in notes.suffix(4).reversed() {
            guard let t = take("Q: \(n.words.isEmpty ? "" : "[“\(n.words.prefix(200))”] ")\(n.question)\nA: \(n.answer)") else { break }
            side.insert(t, at: 0)
        }
        var chat: [String] = []
        for m in before.suffix(6).reversed() where !m.text.isEmpty && (m.role == .user || m.role == .assistant) {
            guard let t = take((m.role == .user ? "User: " : "Reply: ") + m.text.prefix(1500)) else { break }
            chat.insert(t, at: 0)
        }
        var out = ""
        if !chat.isEmpty { out += "<chat>\n\(chat.joined(separator: "\n"))\n</chat>\n\n" }
        out += "<reply>\n\(text)\n</reply>\n\n"
        if !side.isEmpty { out += "Asked on the side before:\n\(side.joined(separator: "\n"))\n\n" }
        if !mark.isEmpty { out += "Marked words: “\(mark.prefix(1200))”\n\n" }
        return out + "Question: \(question)"
    }

    /// A part of a long reply that has the marked words in it.
    static func around(_ s: String, _ mark: String, _ room: Int) -> String {
        guard !mark.isEmpty, let r = s.range(of: mark) else { return String(s.prefix(room)) + " …" }
        let at = s.distance(from: s.startIndex, to: r.lowerBound)
        let from = max(0, min(at - room / 3, s.count - room))
        return (from > 0 ? "… " : "") + s.dropFirst(from).prefix(room) + (from + room < s.count ? " …" : "")
    }

    /// What can be asked with one tap.
    public static func questions(marked: Bool) -> [String] {
        marked ? ["What does this mean?", "Give an example", "Are you sure?"] : ["Say it simpler", "Give an example", "Are you sure?"]
    }
}
