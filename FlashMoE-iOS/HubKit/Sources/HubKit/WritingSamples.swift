// WritingSamples — what a small model learns someone's writing from. Their own messages are
// picked and cleaned here, the model rewrites each one plainly, and training teaches it to
// go back from the plain version to theirs. That way it learns how they write and leaves
// what they say to the words it's given.

import Foundation

/// The same thing said plainly, and the way the person said it.
public struct WritingPair: Codable, Hashable, Sendable {
    public var plain: String
    public var yours: String
    public init(plain: String, yours: String) { self.plain = plain; self.yours = yours }
}

public enum WritingSamples {
    /// Below this there's too little to learn a style from.
    public static let fewest = 40
    /// More than this makes the night longer without making it sound more like them.
    public static let most = 300

    /// The messages worth learning from, in the order given (newest first is best).
    /// Leaves out code, links and anything that looks like a private detail.
    public static func pick(from texts: [String], limit: Int = most) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for t in texts {
            for piece in pieces(t) where isWriting(piece) {
                let key = piece.lowercased().filter { $0.isLetter || $0.isNumber }
                guard seen.insert(key).inserted else { continue }
                out.append(piece)
                if out.count == limit { return out }
            }
        }
        return out
    }

    /// A short message whole; a long one by its paragraphs.
    static func pieces(_ text: String) -> [String] {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if words(t) <= 90 { return [t] }
        return t.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && words($0) <= 160 }
    }

    static func words(_ t: String) -> Int { t.split { $0.isWhitespace }.count }

    static func isWriting(_ t: String) -> Bool {
        guard words(t) >= 4, !t.contains("```"), !t.contains("://"), !t.contains("www.") else { return false }
        let odd = t.filter { "{}<>;=\\|_[]#$".contains($0) }.count
        guard Double(odd) / Double(t.count) < 0.03 else { return false }
        return !hasPrivateDetail(t)
    }

    /// Phone, card and account numbers, email addresses, keys and passwords: a trained model
    /// could repeat them word for word.
    static func hasPrivateDetail(_ t: String) -> Bool {
        var digits = 0
        for c in t {
            if c.isNumber { digits += 1; if digits >= 6 { return true } }
            else if !" -.()+".contains(c) { digits = 0 }
        }
        for w in t.split(whereSeparator: \.isWhitespace) {
            if w.dropFirst().dropLast().contains("@"), w.contains(".") { return true }
            // a long run of letters and digits mixed together is a key, not a word
            if w.count >= 20, w.contains(where: \.isNumber), w.contains(where: \.isLetter) { return true }
        }
        let low = t.lowercased()
        return ["password", "passcode", "pin is", "api key"].contains { low.contains($0) }
    }

    // MARK: Pairs

    /// What to ask the model for the plain version of a message.
    public static func plainly(_ yours: String) -> (system: String, prompt: String) {
        ("You rewrite messages in plain, standard English. Keep every fact and the same meaning, whether it's a question, a request or a statement. Don't answer it. Use correct spelling, capitals and punctuation, and no slang. Reply with the rewritten message only.",
         "Message:\n\(yours)")
    }

    /// Whether a plain version can be learned from: about as long, not an answer, not the same.
    public static func isUsable(_ p: WritingPair) -> Bool {
        let a = words(p.plain), b = words(p.yours)
        guard a >= 3, b >= 3, p.plain != p.yours else { return false }
        let r = Double(a) / Double(b)
        guard r > 0.4, r < 2.5 else { return false }
        // "?" missing from a rewritten question means it answered instead
        return !(p.yours.contains("?") && !p.plain.contains("?"))
    }

    /// What the person's side of the training chat says, and what the app says when it wants
    /// something written their way.
    public static func instruction(_ plain: String) -> String { "Write this the way I would:\n\(plain)" }

    /// Numbers, names, days and times in `plain` that aren't in `yours`: a small model
    /// copying a style can drop one, and a message without its time is worse than a stiff one.
    /// `names`: ones found another way. A capital can't tell a name from any other word at
    /// the start of a sentence, so those are left to the caller.
    public static func lost(_ plain: String, in yours: String, names: [String] = []) -> [String] {
        let values = ClaimCheck.numbers(in: yours), words = Set(ClaimCheck.tokens(yours))
        var out: [String] = []
        // a time is one thing: 6:50 isn't kept by a 6 and a 5, nor by a 50 elsewhere
        let kept = clockTimes(in: yours).found
        let times = clockTimes(in: plain)
        for t in times.found where !kept.contains(where: { $0.hour == t.hour && $0.minute == t.minute }) {
            if t.minute == 0, values.contains(Double(t.hour)) { continue }   // "at 6" for 6:00
            out.append(t.text)
        }
        for n in ClaimCheck.numberWords(in: times.rest) where !values.contains(n.value) { out.append(n.text) }
        let found = ClaimCheck.names(in: plain)
        for name in names.filter({ n in !found.contains { $0.contains(n) } }) + found {
            // "wed" and "thurs" are still Wednesday and Thursday
            let kept = ClaimCheck.tokens(name).allSatisfy { t in
                words.contains { $0 == t || ($0.count >= 3 && t.hasPrefix($0)) || ClaimCheck.sameStem($0, t) }
            }
            if !kept { out.append(name) }
        }
        return out
    }

    /// The clock times in a text ("6:50", or "6.50pm"), and the text without them.
    static func clockTimes(in text: String) -> (found: [(text: String, hour: Int, minute: Int)], rest: String) {
        guard let re = try? NSRegularExpression(pattern: "(?<![\\d:.,])(\\d{1,2})(?::([0-5]\\d)|\\.([0-5]\\d)(?= ?[ap]\\.?m))(?![\\d:])", options: [.caseInsensitive]) else { return ([], text) }
        var found: [(text: String, hour: Int, minute: Int)] = [], rest = text
        for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            func part(_ i: Int) -> Int? { Range(m.range(at: i), in: text).flatMap { Int(text[$0]) } }
            guard let all = Range(m.range, in: text), let h = part(1), let min = part(2) ?? part(3), h < 24 else { continue }
            found.insert((String(text[all]), h, min), at: 0)
            if let r = Range(m.range, in: rest) { rest.replaceSubrange(r, with: " ") }   // from the end, so earlier places hold
        }
        return (found, rest)
    }

    // MARK: How long

    /// Training steps for this many pairs: each is seen about three times, within reason.
    public static func steps(pairs: Int) -> Int { min(600, max(120, pairs * 3)) }

    /// Seconds for the whole job, from the model's writing speed: a plain version of each
    /// message, then the training, where one step costs about as much as writing 45 tokens.
    public static func seconds(messages: Int, tokensPerSecond: Double) -> Double {
        guard tokensPerSecond > 0 else { return .infinity }
        return (Double(messages) * 45 + Double(steps(pairs: messages)) * 45) / tokensPerSecond
    }
}
