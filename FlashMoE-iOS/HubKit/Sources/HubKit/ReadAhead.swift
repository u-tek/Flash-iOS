// ReadAhead — which part of a message that's still being typed is safe for the phone's
// model to start reading. Text is only ever cut in front of a single space, where the
// model's own word pieces begin, so reading it in parts gives the same tokens as at once.

import Foundation

public enum ReadAheadText {
    /// The words that are finished: everything before the last one, which may still change.
    public static func settled(_ s: String) -> Substring {
        var i = s.endIndex
        while let cut = s[..<i].lastIndex(of: " ") {
            if isCut(cut, s) { return s[..<cut] }
            i = cut
        }
        return s[..<s.startIndex]
    }

    /// Splits text into short runs, so the model can stop soon after it's asked to.
    public static func pieces(_ s: Substring, size: Int = 48) -> [Substring] {
        var out: [Substring] = []
        var rest = s
        while rest.count > size {
            let from = rest.index(rest.startIndex, offsetBy: size)
            guard let cut = rest[from...].firstIndex(where: { $0 == " " }).flatMap({ nextCut(from: $0, in: rest) }) else { break }
            out.append(rest[..<cut])
            rest = rest[cut...]
        }
        if !rest.isEmpty { out.append(rest) }
        return out
    }

    private static func nextCut(from i: Substring.Index, in s: Substring) -> Substring.Index? {
        var at: Substring.Index? = i
        while let c = at {
            if isCut(c, s) { return c }
            at = s[s.index(after: c)...].firstIndex(of: " ")
        }
        return nil
    }

    /// A single space with a word on both sides (the word after may not be there yet).
    private static func isCut<S: StringProtocol>(_ i: S.Index, _ s: S) -> Bool {
        guard s[i] == " ", i > s.startIndex, !s[s.index(before: i)].isWhitespace else { return false }
        let next = s.index(after: i)
        return next == s.endIndex || !s[next].isWhitespace
    }
}

extension QwenChatFormat {
    /// A request whose last message is still being typed, up to where the typing is:
    /// what comes before it, and the typed text itself. `after`: only the messages the
    /// model hasn't read (see `continuation`).
    public func opening(_ messages: [Message], continuing: Bool) -> (head: String, typed: String)? {
        guard let last = messages.last, last.role == .user else { return nil }
        let full = continuing ? continuation(messages) : prompt(messages)
        let tail = "<|im_end|>\n" + generationPrompt
        var typed = userText(last)
        if style == .qwen35 { typed = typed.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard full.hasSuffix(typed + tail) else { return nil }
        return (String(full.dropLast(tail.count + typed.count)), typed)
    }
}
