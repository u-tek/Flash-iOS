/*
 * SiriWords.swift — what's said to the app from outside it (Siri, Shortcuts, the Action button),
 * where a word or two decides what is meant. No model is asked.
 */

import Foundation

public enum SiriWords {
    /// "Remember that the car is on level 3" → "The car is on level 3". Nil: it's something else.
    public static func toRemember(_ said: String) -> String? {
        let t = said.replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
        let start = #"^(?:please\s+)?(?:remember|keep in mind|don't forget|merk dir|merke dir|vergiss nicht)(?:\s*,)?(?:\s+(?:that|dass))?[\s,:]+"#
        guard let r = t.range(of: start, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let fact = t[r.upperBound...].trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        // "remember to call Anna" is a reminder, "remember when we…" a question
        guard fact.count > 3, !fact.hasSuffix("?"), fact.range(of: #"^(?:to|when|how|what|who|where|me|zu)\b"#, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
        return fact.prefix(1).uppercased() + String(fact.dropFirst())
    }

    /// "With Opus: who won yesterday?" or "Opus, who won yesterday?": the model that's meant, and the question.
    /// `models`: their ids and what each is called. Nil: no model is named first.
    public static func addressed(_ said: String, _ models: [(id: String, names: [String])]) -> (id: String, question: String)? {
        var rest = Substring(said.trimmingCharacters(in: .whitespacesAndNewlines)), isLed = false
        if let r = rest.range(of: #"^(?:please\s+)?(?:ask|use|with|mit|frage?|nimm)\s+"#, options: [.regularExpression, .caseInsensitive]) {
            rest = rest[r.upperBound...]
            isLed = true
        }
        var best: (id: String, length: Int, end: Substring.Index)?
        for m in models {
            for n in m.names {
                let letters = n.lowercased().filter { $0.isLetter || $0.isNumber }
                guard letters.count > 1, letters.count > best?.length ?? 0, let end = after(letters, in: rest) else { continue }
                best = (m.id, letters.count, end)
            }
        }
        guard let best else { return nil }
        var q = rest[best.end...].trimmingCharacters(in: .whitespaces)
        // without "ask" or "with", only a pause says it was the model that's spoken to
        guard isLed || q.first == "," || q.first == ":" else { return nil }
        q = q.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",:")))
        if isLed, let r = q.range(of: #"^(?:to|and ask)\s+"#, options: [.regularExpression, .caseInsensitive]) { q = String(q[r.upperBound...]) }
        guard q.count > 1 else { return nil }
        return (best.id, q.prefix(1).uppercased() + q.dropFirst())
    }

    /// Where the words go on after a name, however it's spaced ("Qwen4 35B", "qwen 4 35b"). Nil: they don't start with it.
    private static func after(_ letters: String, in t: Substring) -> Substring.Index? {
        var want = letters[...], i = t.startIndex
        while let next = want.first {
            guard i < t.endIndex else { return nil }
            let c = t[i]
            if c.isLetter || c.isNumber {
                guard c.lowercased() == String(next) else { return nil }
                want = want.dropFirst()
            } else if !" -._".contains(c) { return nil }
            i = t.index(after: i)
        }
        if i < t.endIndex, t[i].isLetter || t[i].isNumber { return nil }
        return i
    }

    /// With the phone locked, what a chat begun there may not use: the app itself (its chats and
    /// pages, and the tools made for a profile, which can see those), what it knows about its owner
    /// or was taught, and their files, photos, contacts, accounts and computers. Calendar and reminders stay: Siri has them there too.
    public static func isKept(_ tool: String) -> Bool {
        ["app_", "my_", "profile_", "skill_", "companion_", "ssh_", "pc_agent_", "browser_", "github_"].contains { tool.hasPrefix($0) }
            || tool.contains("__")   // an MCP server's
            || ["remember", "forget", "run_shortcut", "find", "search_photos", "contacts_search",
                "quiz_me", "list_files", "read_file", "write_file", "edit_file", "delete_file"].contains(tool)
    }

    /// Whether a picture may be made of this. Never anything sexual, whoever asks and wherever it's drawn.
    public static func mayDraw(_ prompt: String) -> Bool { !CompanionPhoto.isSexual(prompt) }

    /// A reply Siri says out loud: no Markdown, and not for minutes.
    public static func spoken(_ reply: String, most: Int = 1200) -> String {
        let t = Speakable.text(reply)
        guard t.count > most else { return t }
        let cut = t.prefix(most)
        // to the end of a sentence, when there's one near
        if let end = cut.lastIndex(where: { ".!?".contains($0) }), t.distance(from: t.startIndex, to: end) > most / 2 { return String(cut[...end]) }
        return cut + "…"
    }
}
