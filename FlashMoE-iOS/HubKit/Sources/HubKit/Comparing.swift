/*
 * Comparing.swift — the same question answered by two or three models: what is asked again,
 * which of them may start (one at a time on the same device), and what the chat looks like
 * once one answer is kept.
 */

import Foundation

public enum Comparing {
    /// The last question of a chat, with what came before it and what was answered.
    public struct Question: Sendable {
        public var before: [Message]
        public var asked: Message
        /// the last words of the reply (nil: none came, or it failed)
        public var reply: Message?
        /// what the reply's tools found, so the others answer from the same
        public var found: String

        public init(before: [Message], asked: Message, reply: Message? = nil, found: String = "") {
            self.before = before; self.asked = asked; self.reply = reply; self.found = found
        }

        /// What a model is sent.
        public var messages: [Message] {
            var before = before
            before.asides { _ in nil }   // the instructions here say all of that themselves
            guard !found.isEmpty else { return before + [asked] }
            var m = asked
            m.appendText("\n\nWhat was looked up for this:\n<found>\n\(found)\n</found>")
            return before + [m]
        }
    }

    /// The last question of a chat; `most` is how much of what was found goes along, in characters.
    public static func last(in msgs: [Message], most: Int = 12_000) -> Question? {
        guard let i = msgs.lastIndex(where: { $0.role == .user && !($0.text.isEmpty && $0.attachments.isEmpty) }) else { return nil }
        let after = msgs[(i + 1)...]
        let reply = after.last { $0.role == .assistant && $0.toolCalls.isEmpty && !$0.saysNothing && $0.error == nil }
        let results = after.flatMap(\.toolResults).filter { !$0.isError && !$0.content.isEmpty }
        let each = results.isEmpty ? 0 : most / results.count
        return Question(before: Array(msgs[..<i]), asked: msgs[i], reply: reply,
                        found: results.map { String($0.content.prefix(each)) }.joined(separator: "\n\n"))
    }

    /// The chat with this reply to that question. A question the chat already has gets this
    /// reply in place of its own; a new one is added with it.
    public static func keeping(_ reply: Message, to asked: Message, in msgs: [Message]) -> [Message] {
        guard let i = msgs.firstIndex(where: { $0.id == asked.id }) else { return msgs + [asked, reply] }
        let next = msgs[(i + 1)...].firstIndex { $0.role == .user } ?? msgs.endIndex
        return Array(msgs[...i]) + [reply] + Array(msgs[next...])
    }

    /// Whether a chat with a model in one place may go to a model in another without being
    /// asked: what stays on the phone or the user's own computer isn't sent to a cloud by itself.
    public static func mayGo(from: SendPlan.Place, to: SendPlan.Place) -> Bool {
        if case .cloud = from { return true }
        if case .cloud = to { return false }
        return true
    }

    /// Models on one device answer one after the other; every cloud model has a line of its own.
    public static func line(_ place: SendPlan.Place) -> String? {
        switch place {
        case .phone: return "phone"
        case .computer(let name): return "computer " + name
        case .cloud: return nil
        }
    }

    /// Which of those waiting may start now, first come first served.
    public static func starting(_ lines: [String?], waiting: Set<Int>, running: Set<Int>) -> [Int] {
        var busy = Set(running.compactMap { lines[$0] })
        return waiting.sorted().filter { i in
            guard let l = lines[i] else { return true }
            return busy.insert(l).inserted
        }
    }

    /// "3.2 s", "1:12".
    public static func time(_ s: Double) -> String {
        if s < 60 { return String(format: "%.1f s", max(0, s)) }
        let t = Int(s.rounded())
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}
