import Foundation

// A reply that was cut short: by Stop, by a message sent over it, or by the app closing.

public extension Message {
    /// What a tool's result says when its reply was stopped first.
    static let stopped = "Stopped before it finished."

    /// Every tool call gets a result: providers refuse a chat with a call left hanging. The
    /// ones in `finished` keep theirs; the rest say they were stopped.
    static func closingCalls(_ messages: [Message], finished: [ToolResult] = []) -> [Message] {
        var out: [Message] = []
        var i = 0
        while i < messages.count {
            let m = messages[i]
            out.append(m)
            i += 1
            guard m.role == .assistant, !m.toolCalls.isEmpty else { continue }
            var results = Message(role: .tool, parts: [])
            if i < messages.count, messages[i].role == .tool { results = messages[i]; i += 1 }
            let have = Set(results.toolResults.map(\.callId))
            let open = m.toolCalls.filter { !have.contains($0.id) }
            for c in open {
                results.parts.append(.toolResult(finished.first { $0.callId == c.id }
                    ?? ToolResult(callId: c.id, name: c.name, content: Self.stopped, isError: true)))
            }
            out.append(results)
        }
        return out
    }
}

/// What a model on the phone still holds of a chat, so only what's new has to be read.
public enum HeldChat {
    /// How many of `now`'s entries the model has read already, or nil when it has to start
    /// over. Both are written the same way: the prompt's header, then "role:text" for each
    /// message. `cut`: the last reply it wrote was stopped, so the chat may have a word more
    /// or less of it, or (when it hadn't said anything yet) leave it out.
    public static func read(_ held: [String], cut: Bool, now: [String]) -> Int? {
        guard !held.isEmpty else { return nil }
        guard cut else { return now.count > held.count && Array(now.prefix(held.count)) == held ? held.count : nil }
        let before = held.count - 1, reply = held[before]
        guard before > 0, now.count > before, Array(now.prefix(before)) == Array(held.prefix(before)) else { return nil }
        var n = before
        if now[before].hasPrefix("assistant:") {
            let kept = now[before]
            guard !kept.contains("|call:"), !reply.contains("|call:"), kept.hasPrefix(reply) || reply.hasPrefix(kept) else { return nil }
            n += 1
        }
        return now.count > n ? n : nil
    }
}
