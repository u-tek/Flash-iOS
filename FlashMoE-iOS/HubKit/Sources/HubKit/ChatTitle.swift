import Foundation

/// What a chat is called: the point of its first message until a model has named it, and
/// whether what a model wrote is a name at all.
public enum ChatTitle {
    /// "can you create a beautiful landing page for my café" → "Create a beautiful landing page for my café"
    public static func plain(_ message: String, most: Int = 48) -> String {
        let flat = message.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let all = sentences(flat)
        // the first sentence that says something: not "Hi there!"
        guard let pick = all.lazy.map({ asked($0) }).first(where: { !$0.isEmpty }) else { return capital(short(flat, most)) }
        return capital(short(pick, most))
    }

    /// What chats were called before: the first letters of the message, as typed.
    public static func typed(_ message: String) -> String { String(message.replacingOccurrences(of: "\n", with: " ").prefix(48)) }

    /// Nothing but a hello: there's no name in it yet.
    public static func isGreeting(_ message: String) -> Bool {
        let w = words(message)
        return !w.isEmpty && w.count <= 5 && hellos.contains(w[0]) && w.dropFirst().allSatisfy { small.contains($0) || hellos.contains($0) }
    }

    /// What a model wrote, as a name; nil when it answered the message instead.
    public static func named(_ raw: String) -> String? {
        var t = raw.components(separatedBy: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        t = t.trimmingCharacters(in: .whitespaces)
        for lead in ["title:", "**title:**", "**title**:"] where t.lowercased().hasPrefix(lead) { t = String(t.dropFirst(lead.count)) }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " \"'“”‘’*#.`"))
        guard !t.isEmpty, !isReply(t), words(t).count <= 12 else { return nil }
        return capital(short(t, 60))
    }

    /// Words said to someone, not a name for something: "Hello! How can I help you today?"
    public static func isReply(_ title: String) -> Bool {
        let w = words(title)
        guard let first = w.first else { return true }
        let said = w.joined(separator: " ")
        if ["how can i help", "how may i help", "how can i assist", "how may i assist", "what can i do for you", "as an ai"].contains(where: said.contains) { return true }
        if hellos.contains(first) {
            // "Hello world in Python" is a name
            return w.count == 1 || w[1] != "world" && (title.contains("!") || title.contains(",") || w.contains("help"))
        }
        if ["sure", "certainly", "absolutely"].contains(first), title.contains("!") || title.contains(",") { return true }
        return ["i'm sorry", "i am sorry", "i'm unable", "i cannot", "i can't", "i can help", "i'd be happy", "i'm here to"].contains { said.hasPrefix($0) }
    }

    /// The line under a title only says the title again.
    public static func repeats(_ line: String, _ title: String) -> Bool {
        let b = words(title)
        guard !b.isEmpty else { return false }
        // the name may leave out how the message began, and stop short of its end
        return [words(line), words(plain(line, most: 400))].contains { a in a.starts(with: b) && (b.count > 1 || a.count == 1) }
    }

    // MARK: pieces

    private static let hellos: Set<String> = ["hi", "hello", "hey", "hiya", "yo", "sup", "howdy", "morning", "evening", "greetings", "test", "testing"]
    private static let small: Set<String> = ["there", "you", "u", "good", "how", "are", "how's", "it", "going", "what's", "up", "claude", "qwen", "again", "mate", "bro", "all", "everyone"]
    /// how a request begins before it says what it's for, besides what Errand knows
    private static let leads: [[String]] = Errand.polite + [
        ["hey", "there"], ["hi", "there"], ["hello", "there"], ["tell", "me", "about"], ["i", "want", "to"], ["i", "need", "to"], ["i'd", "like", "to"],
        ["i", "would", "like", "to"], ["i", "would", "like", "you", "to"], ["could", "u"], ["pls"], ["plz"], ["um"], ["uh"], ["well"], ["alright"], ["bro"],
    ].sorted { $0.count > $1.count }
    private static let loose: Set<String> = ["a", "an", "the", "of", "in", "on", "to", "and", "or", "with", "for", "that", "my", "is", "at", "by", "from", "as"]

    private static func words(_ s: String) -> [String] {
        s.replacingOccurrences(of: "’", with: "'").lowercased()
            .split { !($0.isLetter || $0.isNumber || $0 == "'") }.map(String.init)
    }

    /// Cut after . ! ? where a space follows, so "3.5" stays whole.
    private static func sentences(_ s: String) -> [String] {
        var out: [String] = [], now = ""
        for w in s.split(separator: " ") {
            now += now.isEmpty ? String(w) : " " + w
            if let l = w.last, ".!?".contains(l), w.count > 2 || l != "." { out.append(now); now = "" }
        }
        if !now.isEmpty { out.append(now) }
        return out
    }

    /// Without "hey, can you please": empty when that's all there is.
    private static func asked(_ sentence: String) -> String {
        if isGreeting(sentence) { return "" }
        var w = sentence.split(separator: " ").map(String.init)
        func bare(_ x: String) -> String { x.replacingOccurrences(of: "’", with: "'").lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",.!?:;-…")) }
        while let p = leads.first(where: { p in w.count >= p.count && zip(p, w).allSatisfy { $0 == bare($1) } }) {
            let rest = Array(w.dropFirst(p.count))
            if rest.isEmpty { return "" }
            // "can you swim" is about swimming, but "Swim" says less than what was typed
            if rest.count < 2 { break }
            w = rest
        }
        while w.count > 2, let l = w.last, ["please", "pls", "plz", "thanks"].contains(bare(l)) { w.removeLast() }
        return w.joined(separator: " ")
    }

    /// Whole words only, and no "for the" hanging off the end.
    private static func short(_ s: String, _ most: Int) -> String {
        var t = s
        if s.count > most {
            var kept: [Substring] = [], n = 0
            for w in s.split(separator: " ") {
                if n + w.count + (n > 0 ? 1 : 0) > most { break }
                n += w.count + (n > 0 ? 1 : 0)
                kept.append(w)
            }
            while kept.count > 2, let l = kept.last, loose.contains(l.lowercased()) { kept.removeLast() }
            t = kept.isEmpty ? String(s.prefix(most)) : kept.joined(separator: " ")
        }
        while let l = t.last, ".,;:!-–—".contains(l) || l == " " { t.removeLast() }
        return t.isEmpty ? String(s.prefix(most)) : t
    }

    /// A capital to begin with; "iPhone" and "https://…" stay as they are.
    private static func capital(_ s: String) -> String {
        guard let f = s.first, f.isLowercase, let w = s.split(separator: " ").first, w == w.lowercased(), !w.contains("/"), !w.contains(".") else { return s }
        return f.uppercased() + s.dropFirst()
    }
}
