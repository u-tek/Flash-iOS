/*
 * SavedPrompts.swift — system prompts the user wrote and keeps under a name, to give to a chat
 * or to every chat. A chat has a copy of its own: changing one here changes no chat.
 */

import Foundation

public struct SavedPrompt: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var text: String
    /// It stands in for the app's own prompt instead of going before it.
    public var alone: Bool

    public init(id: UUID = UUID(), name: String = "", text: String = "", alone: Bool = false) {
        self.id = id; self.name = name; self.text = text; self.alone = alone
    }

    private enum CodingKeys: String, CodingKey { case id, name, text, alone }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(UUID.self, forKey: .id), name: try c.decodeIfPresent(String.self, forKey: .name) ?? "",
                  text: try c.decode(String.self, forKey: .text), alone: try c.decodeIfPresent(Bool.self, forKey: .alone) ?? false)
    }

    /// Says the same as what's in a field right now.
    public func says(_ text: String, alone: Bool) -> Bool { self.alone == alone && self.text == Self.trimmed(text) }

    public static func trimmed(_ t: String) -> String { t.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Without a name it's called by its first words.
    static func name(_ asked: String, for text: String) -> String {
        let given = asked.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard given.isEmpty else { return String(given.prefix(48)) }
        var out = ""
        for w in text.split(whereSeparator: \.isWhitespace) {
            let next = out.isEmpty ? String(w) : out + " " + w
            if next.count > 32 { break }
            out = next
        }
        if out.isEmpty { out = String(trimmed(text).prefix(32)) }   // one long word, or a script without spaces
        while let l = out.last, l.isPunctuation, out.count > 1 { out.removeLast() }
        return out
    }

    /// The list with this one in it, in its old place or at the end. Two never have the same name.
    /// Nothing changes when there is no text.
    public static func saving(_ p: SavedPrompt, into all: [SavedPrompt]) -> [SavedPrompt] {
        var p = p, out = all, n = 2
        p.text = trimmed(p.text)
        guard !p.text.isEmpty else { return all }
        let name = Self.name(p.name, for: p.text)
        p.name = name
        while all.contains(where: { $0.id != p.id && $0.name.lowercased() == p.name.lowercased() }) { p.name = "\(name) \(n)"; n += 1 }
        if let i = out.firstIndex(where: { $0.id == p.id }) { out[i] = p } else { out.append(p) }
        return out
    }

    /// What a chat is told: its own prompt, or else the one for every chat. Without a text there is nothing
    /// that could stand in for the app's.
    public static func told(chat: String?, alone: Bool, every: String, everyAlone: Bool) -> (text: String, alone: Bool) {
        if let chat, !trimmed(chat).isEmpty { return (chat, alone) }
        return trimmed(every).isEmpty ? ("", false) : (every, everyAlone)
    }
}
