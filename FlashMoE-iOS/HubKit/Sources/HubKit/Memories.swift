/*
 * Memories.swift — what chats know about the user: what they were asked to remember, and what
 * was picked up from talking. Something said to a model on the phone or the user's own computer
 * is only ever shown to those; a cloud model gets what was asked for or said to one.
 */

import Foundation

public struct Memories: Codable, Hashable, Sendable {
    /// Asked for, or said in a chat with a cloud model: any model may see it.
    public var open: [Remembered]
    /// Said to a model on the phone or the user's computer: only those see it.
    public var closed: [Remembered]

    public init(open: [Remembered] = [], closed: [Remembered] = []) { self.open = open; self.closed = closed }

    /// The newest first.
    public var all: [Remembered] { (open + closed).sorted { $0.learned > $1.learned } }

    /// The user asked for this one.
    public mutating func tell(_ m: Remembered) {
        closed.removeAll { Remembering.alike($0.text, m.text) }
        open = Remembering.merge([m], into: open, most: 300)
    }

    /// Picked up from a chat.
    public mutating func learn(_ new: [Remembered], isPrivate: Bool) {
        if isPrivate { closed = Remembering.merge(new.filter { n in !open.contains { Remembering.alike($0.text, n.text) } }, into: closed, most: 300) }
        else { open = Remembering.merge(new.filter { n in !closed.contains { Remembering.alike($0.text, n.text) } }, into: open, most: 300) }
    }

    /// Takes out what the words are about, and says what that was.
    public mutating func forget(_ what: String) -> [String] {
        let (left, gone) = Remembering.without(what, open + closed)
        let ids = Set(left.map(\.id))
        open.removeAll { !ids.contains($0.id) }
        closed.removeAll { !ids.contains($0.id) }
        return gone
    }

    /// The user put it right. It stays with the models it was for.
    public mutating func correct(_ id: UUID, to text: String) {
        for k in [\Memories.open, \Memories.closed] {
            guard let i = self[keyPath: k].firstIndex(where: { $0.id == id }) else { continue }
            // another number in it may be another date
            if self[keyPath: k][i].text.filter(\.isNumber) != text.filter(\.isNumber) { self[keyPath: k][i].day = nil }
            self[keyPath: k][i].text = text
        }
    }

    public mutating func remove(_ id: UUID) {
        open.removeAll { $0.id == id }
        closed.removeAll { $0.id == id }
    }

    /// One that was taken out goes back as it was `before`. What changed since then stays changed.
    public mutating func putBack(_ id: UUID, from before: Memories) {
        guard !(open + closed).contains(where: { $0.id == id }) else { return }
        for k in [\Memories.open, \Memories.closed] {
            guard let i = before[keyPath: k].firstIndex(where: { $0.id == id }) else { continue }
            self[keyPath: k].insert(before[keyPath: k][i], at: min(i, self[keyPath: k].count))
        }
    }

    /// What a model is told. A model on the phone keeps the start of a chat in its cache, so there
    /// `text` stays empty and `at` is when the chat began: the same lines for as long as it goes on.
    public func section(isPrivate: Bool, about text: String = "", at: Date, most: Int, calendar: Calendar = .current) -> String? {
        let known = (isPrivate ? open + closed : open).filter { $0.learned <= at && (Remembering.days(until: $0, from: at, calendar: calendar) ?? 0) > -60 }
        let picked = Remembering.fitting(known, to: text, today: at, most: most, calendar: calendar).sorted { ($0.learned, $0.text) < ($1.learned, $1.text) }
        guard !picked.isEmpty else { return nil }
        return "What you know about the user, oldest first. Use it where it helps, and don't bring it up otherwise.\n"
            + picked.map(Self.line).joined(separator: "\n")
    }

    static func line(_ m: Remembered) -> String { "- \(m.text)" + (m.day.map { " (\($0))" } ?? "") }

    /// The memories that are in this prompt.
    public func given(in prompt: String) -> [Remembered] {
        let lines = Set(prompt.split(separator: "\n"))
        return all.filter { lines.contains(Self.line($0)[...]) }
    }

    // MARK: picking up

    /// What the user wrote since then, the newest that fit. Replies aren't in it: they can hold anything from the web.
    public static func said(_ messages: [Message], after: Date?, letters: Int = 3000) -> String {
        var out: [String] = [], room = letters
        for m in messages.reversed() where m.role == .user && !m.text.isEmpty && !RoutineLog.isRun(m.text) {
            if let after, m.createdAt <= after { break }
            let t = m.text.prefix(500).split(whereSeparator: \.isNewline).joined(separator: " ")
            guard t.count <= room else { break }
            room -= t.count
            out.append("- \(t)")
        }
        return out.reversed().joined(separator: "\n")
    }

    /// Asks a model what's worth keeping of it.
    public func prompt(today: String, said: String, isPrivate: Bool) -> String {
        """
        Today is \(today). Below is what someone wrote to an assistant. List what they say about themselves that will still matter in months: people in their life, work, home, plans with a date, lasting likes and dislikes, how they want answers.
        Most messages hold nothing: a question, a task, a text to work on or something they look up says nothing about them. If there's nothing, reply NONE.
        One per line, 8 words at most, in their language and without "the user", in this form: text | day | weight
        The day is YYYY-MM-DD for something that happens once, MM-DD for a birthday or a yearly day, or - for none. Work out days like "Tuesday" from today's date.
        The weight is 3 for close people and what must never be forgotten, 2 for plans and firm likes, 1 for small things.
        No guesses, no passwords, card or ID numbers\(isPrivate ? "" : ", nothing about health, faith, politics, love life or money").

        Already known:
        \(all.isEmpty ? "-" : all.prefix(40).map(\.text).joined(separator: "\n"))

        What they wrote:
        \(said)
        """
    }

    /// The model's list, without what nobody said. `chat`: where it was said.
    public static func found(_ reply: String, in said: String, chat: UUID? = nil, now: Date = Date()) -> [Remembered] {
        Remembering.read(reply, now: now).filter { isSaid($0.text, in: said) }.prefix(8).map { var m = $0; m.chat = chat; return m }
    }

    /// A word of it, or how that word starts, was in the messages.
    static func isSaid(_ fact: String, in said: String) -> Bool {
        let s = said.lowercased()
        return Remembering.words(fact).subtracting(["user", "they"]).contains { w in
            guard w.unicodeScalars.contains(where: { $0.value >= 0x2E80 }) else { return s.contains(w.count > 5 ? String(w.prefix(4)) : w) }
            let c = Array(w)   // no spaces between words: two characters in a row
            return (1..<c.count).contains { s.contains(String(c[($0 - 1)...$0])) }
        }
    }
}
