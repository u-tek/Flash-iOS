/*
 * Asides.swift — what the app tells a model besides what the user wrote: the time, a memory that
 * fits the question, how a page is built here. It used to stand in the instructions, at the very
 * beginning, so the beginning was new with every message and a cloud service had to read the
 * whole chat again, at the full price. Now it goes with the message it belongs to and stays
 * there: what a service has read once is the same the next time. The chat doesn't show it.
 */

import Foundation

public struct Aside: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case time, memory, skill
        /// what the user set in the last reply's card
        case card
        /// how to build a site here, and which files it has
        case site, files
        /// the part of a page the user tapped
        case part
        /// how the page looks
        case look
        /// the widget or the profile this chat changes, as it is now
        case state
        case other

        // a kind from a newer version of the app must not take the chat with it
        public init(from d: Decoder) throws { self = Kind(rawValue: try d.singleValueContainer().decode(String.self)) ?? .other }
    }
    public var kind: Kind
    public var text: String
    public var picture: Attachment?

    public init(_ kind: Kind, _ text: String, picture: Attachment? = nil) { self.kind = kind; self.text = text; self.picture = picture }

    /// It holds until something else is said of it: saying it again would only cost.
    var lasts: Bool { [.skill, .site, .files, .state].contains(kind) }

    /// The same as when it was told, but `since` then something can have changed it and the user taken that back:
    /// what the model did last isn't how it is.
    func mayHaveMoved(_ since: ArraySlice<Message>) -> Bool {
        switch kind {
        case .state: return since.contains { $0.role == .assistant }   // a change can be in the words of a reply
        case .files: return since.contains { !$0.toolCalls.isEmpty }
        default: return false
        }
    }
}

public extension Message {
    /// As a model reads it, with what the app told along with it: ahead of the user's own words, or after a tool's results.
    var told: [Message] {
        guard let aside, !aside.isEmpty else { return [self] }
        let words = "<app>\n" + aside.map(\.text).joined(separator: "\n\n") + "\n</app>"
        let parts: [ContentPart] = aside.compactMap { $0.picture.map { .attachment($0) } } + [.text(words)]
        var m = self
        m.aside = nil
        guard role == .user else { return [m, Message(id: id, role: .user, parts: parts, createdAt: createdAt)] }
        m.parts = parts + self.parts
        return [m]
    }
}

public extension [Message] {
    /// Tells it along with the newest question, unless it was the last thing said of this already.
    mutating func tell(_ a: Aside) {
        guard !a.text.isEmpty, let k = lastIndex(where: { $0.role == .user }) else { return }
        if a.lasts {
            func said(_ m: Message) -> Aside? { m.aside?.last { $0.kind == a.kind } }
            // a reply that's written on goes with what its question had
            if said(self[k]) != nil { return }
            if let j = self[..<k].lastIndex(where: { said($0) != nil }), said(self[j]) == a, !a.mayHaveMoved(self[j..<k]) { return }
        }
        self[k].aside = (self[k].aside ?? []) + [a]
    }

    /// What was told goes through `f`: nil takes it out.
    mutating func asides(_ f: (Aside) -> Aside?) {
        for i in indices {
            guard let was = self[i].aside else { continue }
            let now = was.compactMap(f)
            self[i].aside = now.isEmpty ? nil : now
        }
    }

    /// These messages with what `others`, the same ones, were told.
    func told(like others: [Message]) -> [Message] {
        let by = Dictionary(others.map { ($0.id, $0.aside) }, uniquingKeysWith: { a, _ in a })
        return map { m in var m = m; if let a = by[m.id] { m.aside = a }; return m }
    }

    /// All that was told, in one piece.
    var allTold: String { compactMap(\.aside).joined().map(\.text).joined(separator: "\n") }
}

public extension Memories {
    /// What a cloud model is told with a question: the memories that fit it and that it hasn't
    /// had yet, neither in the instructions nor with an earlier message.
    func more(isPrivate: Bool, about text: String, had: String, at: Date, most: Int = 40, calendar: Calendar = .current) -> Aside? {
        guard let s = section(isPrivate: isPrivate, about: text, at: at, most: most, calendar: calendar) else { return nil }
        let there = Set(had.split(separator: "\n")), new = s.split(separator: "\n").dropFirst().filter { !there.contains($0) }
        guard !new.isEmpty else { return nil }
        return Aside(.memory, "More of what you know about the user:\n" + new.joined(separator: "\n"))
    }

    /// The same, without what has been forgotten, put right or closed since.
    func still(_ a: Aside, isPrivate: Bool) -> Aside? {
        guard a.kind == .memory else { return a }
        let known = Set((isPrivate ? open + closed : open).map(Self.line)), lines = a.text.split(separator: "\n")
        let left = lines.dropFirst().filter { known.contains(String($0)) }
        guard let head = lines.first, !left.isEmpty else { return nil }
        return Aside(.memory, ([head] + left).joined(separator: "\n"))
    }
}
