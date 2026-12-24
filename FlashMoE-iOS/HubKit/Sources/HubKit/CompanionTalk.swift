/*
 * CompanionTalk.swift — a companion's chat, between what's on the screen and what a model reads.
 *
 * In a companion's chat they may write first, twice in a row, or send a photo by themselves.
 * Most models are only taught turns that alternate and start with the user.
 */

import Foundation

public enum CompanionTalk {
    /// On messages they sent by themselves (`Message.modelLabel`).
    public static let first = "first"

    /// The chat as a model can read it.
    public static func readable(_ messages: [Message]) -> [Message] {
        var out: [Message] = []
        for m in messages where m.error == nil || !m.text.isEmpty {
            var m = m
            if m.role == .assistant {
                m.parts = m.parts.map { p in
                    if case .attachment(let a) = p { return .text(a.mimeType.hasPrefix("audio/") ? "(You sent this as a voice note.)\n" : "(You sent a photo of you: \(a.displayName))\n") }
                    return p
                }
                if let l = out.last, l.role == .assistant, l.toolCalls.isEmpty, m.toolCalls.isEmpty {
                    out[out.count - 1].parts = [.text([l.text, m.text].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n"))]
                    continue
                }
                if out.isEmpty { out.append(.user("(You write first.)")) }
            }
            out.append(m)
        }
        return out
    }

    /// Puts a note with the last thing the user said.
    public static func noted(_ messages: [Message], _ note: String) -> [Message] {
        var out = messages
        if let k = out.lastIndex(where: { $0.role == .user }) { out[k].parts.append(.text("\n\n" + note)) }
        return out
    }

    /// Messages they sent by themselves since the user last wrote, and since that day.
    public static func unanswered(_ messages: [Message], since: Date = .distantPast) -> Int {
        messages.reversed().prefix { $0.role != .user }.filter { $0.modelLabel == first && $0.createdAt > since }.count
    }

    /// The latest talk as plain lines, for learning from it and for writing first.
    public static func transcript(_ messages: [Message], name: String, after: Date? = nil, most: Int = 24, letters: Int = 5000) -> String {
        var lines: [String] = [], room = letters
        for m in messages.reversed() where lines.count < most {
            if let after, m.createdAt <= after { break }
            let t = CompanionVoice.shown(m.text).prefix(600)
            guard m.role == .user || m.role == .assistant, !t.isEmpty, m.error == nil else { continue }
            guard t.count <= room else { break }
            room -= t.count
            lines.append("\(m.role == .user ? "User" : name): \(t)")
        }
        return lines.reversed().joined(separator: "\n")
    }

    /// A message written ahead, as it can be shown. Nil when the model wrote something else.
    public static func clean(_ raw: String, name: String) -> String? {
        var t = CompanionVoice.shown(raw)
        if t.lowercased().hasPrefix(name.lowercased() + ":") { t = String(t.dropFirst(name.count + 1)).trimmingCharacters(in: .whitespaces) }
        for (a, b) in [("\"", "\""), ("“", "”")] where t.count > 2 && t.hasPrefix(a) && t.hasSuffix(b) { t = String(t.dropFirst().dropLast()) }
        guard (2...280).contains(t.count), !t.hasPrefix("("), !t.hasPrefix("{"), !t.contains("<tool"), !CompanionVoice.isRefusal(t), t.split(whereSeparator: \.isNewline).count <= 3 else { return nil }
        return t
    }

    /// "2026-12-29 18:30" (or with a T), on the user's clock, for when they said they'd write.
    public static func moment(_ text: String, calendar: Calendar = .current) -> Date? {
        let n = text.split { !$0.isNumber }.compactMap { Int($0) }
        guard n.count >= 5, (2000...2200).contains(n[0]), (1...12).contains(n[1]), (1...31).contains(n[2]), n[3] < 24, n[4] < 60 else { return nil }
        return calendar.date(from: DateComponents(year: n[0], month: n[1], day: n[2], hour: n[3], minute: n[4]))
    }
}
