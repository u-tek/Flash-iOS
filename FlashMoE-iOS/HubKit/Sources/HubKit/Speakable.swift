/*
 * Speakable.swift — replies as speech: Markdown to words worth saying, cutting a reply
 * into pieces while it's still being written, evening out the pauses between them, and
 * telling a person's words from the voice's own when both reach the microphone.
 */

import Foundation

public enum Speakable {
    /// A whole reply as speakable text: no Markdown, links, code or citation numbers.
    public static func text(_ markdown: String) -> String {
        var cutter = SpeechCutter()
        return cutter.take(markdown, final: true).joined(separator: " ")
    }

    /// One line of Markdown as words. A heading or list item gets the full stop it lacks.
    public static func line(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if isRule(s) { return "" }
        s = s.replacing(#"^(>\s*)+"#, "")
        s = s.replacing(#"^#{1,6}\s+"#, "")
        s = s.replacing(#"^([-*+•]|\d{1,3}[.)])\s+"#, "")
        s = s.replacing(#"^\[[ xX]\]\s+"#, "")
        if s.hasPrefix("|") {
            s = s.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
        }
        s = inline(s)
        guard s.contains(where: { $0.isLetter || $0.isNumber }) else { return "" }
        if let last = s.last, !".!?…:;,。！？：；，、".contains(last), !"\"')”’」』）》".contains(last) { s += "." }
        return s
    }

    static func isRule(_ s: String) -> Bool {
        s.range(of: #"^([-*_=]\s*){3,}$|^\|?[\s:|-]*-{2,}[\s:|-]*$"#, options: .regularExpression) != nil
    }

    /// The marks inside a line.
    static func inline(_ line: String) -> String {
        var s = line
        // sources: [1], [2, 3], [^4], 【5†…】
        s = s.replacing(#"\s*(\[\^?\d{1,3}(\s*[,–-]\s*\d{1,3})*\](?:\([^)\s]*\))?|【[^】]*】)"#, "")
        s = s.replacing(#"!\[([^\]]*)\]\([^)]*\)"#, "$1")
        s = s.replacing(#"\[([^\]]+)\]\([^)]*\)"#, "$1")
        s = s.replacing(#"<(https?://[^>\s]+)>"#, "$1")
        s = s.replacing(#"https?://(?:www\.)?([^\s/?#)\]]+)[^\s)\]]*?(?=[.,;:!?]?(?:[\s)\]]|$))"#, "$1")
        s = s.replacing(#"</?[A-Za-z][^<>]*>"#, " ")
        for (a, b) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        s = math(s)
        s = s.replacing(#"(?<=\d)\s*[*×]\s*(?=\d)"#, " times ")
        s = s.replacing(#"\*{1,3}|~~|`+"#, "")
        s = s.replacing(#"(?<![\p{L}\p{N}])_{1,3}(?=\S)|(?<=\S)_{1,3}(?![\p{L}\p{N}])"#, "")
        for (a, b) in [("→", " to "), ("⇒", " so "), ("≈", " about "), ("≤", " at most "), ("≥", " at least "), ("≠", " is not "), ("•", ", ")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        s = String(String.UnicodeScalarView(s.unicodeScalars.filter { !isPicture($0) }))
        s = s.replacing(#"\s+"#, " ")
        s = s.replacing(#"\s+([.,;:!?])"#, "$1")
        s = s.replacing(#"\(\s*\)"#, "")
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// The commonest LaTeX, said in words.
    private static func math(_ line: String) -> String {
        guard line.contains("\\") || line.contains("$$") else { return line }
        var s = line.replacing(#"\\[()\[\]]|\$\$"#, "")
        s = s.replacing(#"\\d?frac\{([^{}]*)\}\{([^{}]*)\}"#, "$1 over $2")
        s = s.replacing(#"\\sqrt\{([^{}]*)\}"#, "the square root of $1")
        s = s.replacing(#"\\(?:text|mathrm|mathbf|mathit)\{([^{}]*)\}"#, "$1")
        s = s.replacing(#"\^\{?2\}?(?!\d)"#, " squared").replacing(#"\^\{?3\}?(?!\d)"#, " cubed")
        for (a, b) in [("times", "times"), ("cdot", "times"), ("div", "divided by"), ("approx", "is about"), ("leq", "at most"),
                       ("geq", "at least"), ("neq", "is not"), ("pm", "plus or minus"), ("rightarrow", "to"), ("to", "to")] {
            s = s.replacing("\\\\" + a + "(?![A-Za-z])", " " + b + " ")
        }
        return s.replacing(#"\\([A-Za-z]+)"#, "$1").replacing(#"[{}\\]"#, "")
    }

    /// Emoji and the marks that shape them.
    private static func isPicture(_ u: Unicode.Scalar) -> Bool {
        if u.properties.isEmojiPresentation { return true }
        switch u.value {
        case 0x200D, 0x20E3, 0xFE0E, 0xFE0F, 0xE0020...0xE007F: return true
        default: return u.properties.isEmoji && u.value > 0x2100
        }
    }
}

/// Cuts a reply into pieces to say while it is still being written: whole sentences, except
/// that the first piece may end at a comma so speech starts sooner.
public struct SpeechCutter: Sendable {
    private var seen = ""
    /// where `seen` has been cut up to, in UTF-8 bytes
    private var done = 0
    private var inCode = false
    private var started = false
    /// the line being read has already lost its beginning to an earlier piece
    private var midLine = false
    /// a block that's shown in the reply instead of its code: it's called by its name once it's there
    private var drawn: (language: String, code: String)?
    /// a drawing without a fence around it
    private var bare = false

    public static let codeNotice = "The code is on screen."
    /// Words before a comma worth starting with.
    static let opening = 4

    public init() {}

    /// Pieces that became ready, given the whole reply so far. With `final`, the rest too.
    public mutating func take(_ reply: String, final: Bool = false) -> [String] {
        let said = seen.utf8.prefix(done)
        if !reply.utf8.starts(with: said) {
            if said.starts(with: reply.utf8) { return [] }   // only its end was trimmed
            restart()                                        // a draft was thrown away: read the new one
        }
        seen = reply
        var out: [String] = []
        var rest = Substring(reply)[reply.utf8.index(reply.startIndex, offsetBy: done)...]
        while !rest.isEmpty {
            let end = rest.firstIndex(where: \.isNewline)
            let line = rest[..<(end ?? rest.endIndex)]
            let whole = end != nil || final
            if let fence = midLine ? nil : isFence(line, whole: whole) {
                guard fence else { break }          // may still become a fence
                guard whole else { break }
                if inCode { name(&out) } else {
                    let language = line.trimmingCharacters(in: CharacterSet(charactersIn: "`~ \t"))
                    if InReply.form(language, "") != nil { drawn = (language, "") } else if !TouchCard.isCard(language) { say(Self.codeNotice, &out) }
                }
                inCode.toggle()
                rest = next(rest, end)
                continue
            }
            if !inCode, !midLine, line.drop(while: { $0 == " " }).prefix(4).lowercased() == "<svg" { inCode = true; bare = true; drawn = ("svg", "") }
            if inCode {
                guard whole else { break }
                drawn?.code += line + "\n"
                if bare, line.range(of: "</svg>", options: .caseInsensitive) != nil { name(&out); inCode = false }
                rest = next(rest, end)
                continue
            }
            if whole {
                for piece in sentences(line) { say(clean(piece), &out) }
                midLine = false
                rest = next(rest, end)
                continue
            }
            // a table row or a rule only makes sense whole
            if !midLine, let first = line.first(where: { !$0.isWhitespace }), first == "|" { break }
            guard let cut = lastSentence(line) ?? (started ? nil : clause(line)) else { break }
            for piece in sentences(line[..<cut]) { say(clean(piece), &out) }
            midLine = true
            rest = rest[cut...]
            break
        }
        if final, inCode { name(&out) }
        done = reply.utf8.distance(from: reply.startIndex, to: rest.startIndex)
        return out
    }

    private mutating func name(_ out: inout [String]) {
        guard let d = drawn else { return }
        drawn = nil; bare = false
        say(InReply.name(d.language, d.code).map { Speakable.line($0) } ?? Self.codeNotice, &out)
    }

    private mutating func restart() { done = 0; inCode = false; started = false; midLine = false; drawn = nil; bare = false }

    private mutating func say(_ s: String, _ out: inout [String]) {
        guard !s.isEmpty else { return }
        started = true
        out.append(s)
    }

    private func next(_ s: Substring, _ end: Substring.Index?) -> Substring {
        end.map { s[s.index(after: $0)...] } ?? s[s.endIndex...]
    }

    /// true: a code fence (or the start of one still arriving); nil: not one.
    private func isFence(_ line: Substring, whole: Bool) -> Bool? {
        let t = line.drop(while: \.isWhitespace)
        if t.hasPrefix("```") || t.hasPrefix("~~~") { return true }
        return !whole && !t.isEmpty && t.count < 3 && (t.allSatisfy { $0 == "`" } || t.allSatisfy { $0 == "~" }) ? false : nil
    }

    private func clean(_ piece: Substring) -> String {
        // only the last piece of a line can be missing its full stop
        Speakable.line(String(piece))
    }

    private func sentences(_ line: Substring) -> [Substring] {
        var out: [Substring] = []
        var start = line.startIndex
        for end in ends(line) where end < line.endIndex { out.append(line[start..<end]); start = end }
        out.append(line[start...])
        return out
    }

    private func lastSentence(_ line: Substring) -> Substring.Index? { ends(line).last }

    /// Places where a sentence ends and another starts.
    private func ends(_ s: Substring) -> [Substring.Index] {
        var out: [Substring.Index] = []
        var i = s.startIndex
        while i < s.endIndex {
            guard ".!?…。！？".contains(s[i]) else { i = s.index(after: i); continue }
            let mark = i, isWide = "。！？".contains(s[i])   // Chinese and Japanese leave no space after it
            while i < s.endIndex, ".!?…。！？".contains(s[i]) { i = s.index(after: i) }
            let single = s.distance(from: mark, to: i) == 1 && s[mark] == "."
            // closing quotes and marks, and the sources that follow a sentence
            while i < s.endIndex {
                if "\"')]”’*_`」』）".contains(s[i]) { i = s.index(after: i) }
                else if s[i] == "[" || s[i] == "【", let close = s[i...].firstIndex(where: { $0 == "]" || $0 == "】" }),
                        s[i..<close].contains(where: \.isNumber), s.distance(from: i, to: close) < 24 { i = s.index(after: close) }
                else { break }
            }
            guard i < s.endIndex, isWide || s[i].isWhitespace, let after = s[i...].firstIndex(where: { !$0.isWhitespace }) else { continue }
            if single, s[after].isLowercase || isShort(s[..<mark], before: s[after]) { continue }
            out.append(after)
            i = after
        }
        return out
    }

    private static let short: Set<String> = [
        "mr", "mrs", "ms", "dr", "prof", "st", "sr", "jr", "vs", "e.g", "i.e", "approx", "fig", "inc", "ltd", "co", "mt", "gen", "sen", "rep", "est", "dept", "vol", "pp",
    ]

    /// The full stop belongs to an abbreviation, an initial or a list number.
    private func isShort(_ before: Substring, before next: Character) -> Bool {
        let start = before.lastIndex(where: { $0.isWhitespace || "(\"*".contains($0) }).map(before.index(after:)) ?? before.startIndex
        let word = before[start...]
        guard !word.isEmpty else { return true }
        if word.count == 1, word.first!.isUppercase, word != "I" { return true }
        if word.count <= 3, word.allSatisfy(\.isNumber) { return before.dropLast(word.count).allSatisfy { $0.isWhitespace || "*_#>".contains($0) } }
        if word.lowercased() == "no" { return next.isNumber }
        return Self.short.contains(word.lowercased())
    }

    /// After the first comma that has a few words before it.
    private func clause(_ line: Substring) -> Substring.Index? {
        guard let lead = line.first(where: { !$0.isWhitespace }), !"#>-*+•|".contains(lead) || line.contains("**") else { return nil }
        var i = line.startIndex
        while i < line.endIndex {
            let after = line.index(after: i)
            if ",;:—–".contains(line[i]), after < line.endIndex, line[after].isWhitespace {
                let head = line[..<after]
                let words = head.split(whereSeparator: \.isWhitespace).count
                // not inside a link, bold text or brackets
                let open = head.filter { $0 == "[" || $0 == "(" }.count > head.filter { $0 == "]" || $0 == ")" }.count
                let bold = head.components(separatedBy: "**").count % 2 == 0
                if words >= Self.opening, !open, !bold { return line.index(after: after) }
            }
            i = after
        }
        return nil
    }
}

/// Speech models leave most of a second of silence around each sentence. This passes the
/// samples through with a short, even pause instead, keeping the pauses inside a sentence.
public struct PauseTrimmer: Sendable {
    /// samples in a 10 ms window
    private let window: Int
    private let lead: Int
    private let tail: Int
    private let floor: Float
    private var held: [Float] = []
    private var part: [Float] = []
    private var speaking = false

    /// `pause`: silence kept after the last sound, in seconds.
    public init(sampleRate: Double, pause: Double = 0.24, lead: Double = 0.03, floor: Float = 0.006) {
        window = max(1, Int(sampleRate / 100))
        self.lead = Int(sampleRate * lead)
        tail = Int(sampleRate * pause)
        self.floor = floor
    }

    /// The pause that suits how a piece ends.
    public static func pause(after text: String) -> Double {
        switch text.last {
        case ",", ";", "—", "–": return 0.12
        case ":": return 0.2
        default: return 0.28
        }
    }

    public mutating func add(_ samples: [Float]) -> [Float] {
        part += samples
        var out: [Float] = []
        var at = 0
        while part.count - at >= window {
            let w = part[at..<(at + window)]
            at += window
            var sum: Float = 0
            for x in w { sum += x * x }
            if (sum / Float(window)).squareRoot() > floor {
                out += speaking ? held[...] : held.suffix(lead)
                out += w
                held.removeAll(keepingCapacity: true)
                speaking = true
            } else {
                held += w
            }
        }
        part.removeFirst(at)
        return out
    }

    /// The end of the piece: what's left, and its pause.
    public mutating func finish() -> [Float] {
        defer { held = []; part = []; speaking = false }
        guard speaking else { return [] }
        let rest = held + part
        return rest.count >= tail ? Array(rest.prefix(tail)) : rest + [Float](repeating: 0, count: tail - rest.count)
    }
}

/// Someone talking over the voice. The microphone may still hear a little of the voice
/// itself, so words the voice is saying don't count.
public enum Interruption {
    private static let enough: Set<String> = ["stop", "wait", "pause", "no", "hey", "enough", "quiet", "okay", "ok", "hold"]

    static func words(_ s: String) -> [String] {
        s.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }
            .map { $0.replacingOccurrences(of: "’", with: "'") }
    }

    /// The person's own words in what was heard while `saying` was being read out.
    public static func own(_ heard: String, saying: String) -> [String] {
        let voice = words(saying)
        let all = words(heard)
        guard !voice.isEmpty else { return all }
        // drop every run of two or more words that the voice said in that order
        var out: [String] = []
        var i = 0
        while i < all.count {
            var best = 0
            for j in voice.indices where voice[j] == all[i] {
                var n = 1
                while i + n < all.count, j + n < voice.count, all[i + n] == voice[j + n] { n += 1 }
                best = max(best, n)
            }
            if best >= 2 || (best == 1 && all.count <= 2) { i += best } else { out.append(all[i]); i += 1 }
        }
        return out
    }

    /// What was heard is a person cutting in: a couple of their own words, or one that means stop.
    public static func cutsIn(_ heard: String, saying: String) -> Bool {
        let mine = own(heard, saying: saying)
        if mine.count == 1 { return enough.contains(mine[0]) }
        // a stray misheard word or two in a long echo isn't a person
        return mine.count >= 2 && mine.count * 2 >= words(heard).count
    }
}

private extension String {
    func replacing(_ pattern: String, _ with: String) -> String {
        replacingOccurrences(of: pattern, with: with, options: .regularExpression)
    }
}
