/*
 * Ways.swift — a reply that went another way keeps the ways before it. The one that's shown is
 * the message itself; the others wait in it and swap places with it.
 */

import Foundation

public struct Ways: Codable, Hashable, Sendable {
    /// The versions before and after the one that's shown. Each has an id of its own.
    public var earlier: [Message]
    public var later: [Message]
    /// The id of the one that's shown.
    public var now: UUID

    public init(earlier: [Message], now: UUID = UUID(), later: [Message] = []) {
        self.earlier = earlier; self.now = now; self.later = later
    }

    public var place: Int { earlier.count + 1 }
    public var count: Int { earlier.count + 1 + later.count }
}

public extension Message {
    /// Which version of the reply is shown. A reply with only one is its own.
    var version: UUID { ways?.now ?? id }
    /// All of them, in the order they were written.
    var versions: [UUID] { (ways?.earlier.map(\.id) ?? []) + [version] + (ways?.later.map(\.id) ?? []) }

    private var alone: Message {
        var m = self
        m.id = version
        m.ways = nil
        return m
    }

    private func shown(_ m: Message, _ earlier: [Message], _ later: [Message]) -> Message {
        var out = m
        out.id = id
        out.ways = Ways(earlier: earlier, now: m.id, later: later)
        return out
    }

    /// Shows the version before or after this one.
    mutating func turn(back: Bool) {
        guard let w = ways, let to = back ? w.earlier.last : w.later.first else { return }
        self = back ? shown(to, w.earlier.dropLast(), [alone] + w.later) : shown(to, w.earlier + [alone], Array(w.later.dropFirst()))
    }

    /// Shows the version with this id.
    mutating func turn(to id: UUID) {
        guard ways != nil, let n = versions.firstIndex(of: id) else { return }
        while let at = ways?.place, at != n + 1 { turn(back: at > n + 1) }
    }

    /// The version that begins with these words already, if there's another one. `isWhole`: the
    /// last word is over there, "a" isn't the start of "about".
    func version(from start: String, isWhole: Bool = false) -> UUID? {
        guard let w = ways else { return nil }
        let n = start.count
        return (w.earlier + w.later).last { m in
            guard m.text.hasPrefix(start) else { return false }
            guard isWhole, let end = start.last, ReplyWords.isLetter(end), !ReplyWords.isUnspaced(end) else { return true }
            return WordEnd.end(of: Array(m.text)[(n - 1)...]) == n
        }?.id
    }

    /// A new version after all the others, with only the beginning of this one.
    func another(from start: String) -> Message {
        var m = self
        m.parts = parts.compactMap { if case .reasoning = $0 { return $0 }; return nil } + (start.isEmpty ? [] : [.text(start)])
        m.createdAt = Date()
        m.error = nil; m.trouble = nil; m.usage = nil; m.tokensPerSecond = nil; m.doubts = nil; m.memories = nil
        m.ways = Ways(earlier: (ways?.earlier ?? []) + [alone] + (ways?.later ?? []))
        return m
    }
}
