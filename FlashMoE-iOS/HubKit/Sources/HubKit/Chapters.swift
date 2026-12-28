/*
 * Chapters.swift — a recording's name and chapters, from its transcript. The model is shown
 * the lines with their times and answers with a few of them and a name for each; a chapter
 * always starts where something was really said.
 */

import Foundation

public enum RecordingReading {
    public struct Line: Codable, Hashable, Sendable {
        /// Seconds from the start.
        public var start: Double
        public var text: String
        /// who says it (WhoSays.swift); nil when there's only one voice
        public var who: String?
        public init(start: Double, text: String, who: String? = nil) { self.start = start; self.text = text; self.who = who }

        /// "Anna: We'll let you know."
        var said: String {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return who.map { "\($0): \(t)" } ?? t
        }
    }

    public struct Chapter: Codable, Hashable, Sendable {
        public var title: String
        public var start: Double
        public init(title: String, start: Double) { self.title = title; self.start = start }
    }

    public static let system = """
    You name a recording and its chapters from its transcript. Reply with these lines only, in the transcript's language:
    TITLE: what it is about, at most 5 words
    [m:ss] a chapter's name, at most 4 words
    Write 3 to 8 chapters, in order, each with the time of the line it starts at. For a recording under three minutes write only the TITLE line.
    """

    public static func clock(_ s: Double) -> String {
        let t = max(0, Int(s))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }

    /// The transcript with its times, in at most `most` characters: every line shortened alike when it's too long.
    public static func outline(_ lines: [Line], most: Int) -> String {
        let all = lines.filter { !$0.text.allSatisfy(\.isWhitespace) }
        func out(_ l: [Line], _ n: Int) -> String {
            l.map { "[\(clock($0.start))] \($0.said.prefix(n))" }.joined(separator: "\n")
        }
        let whole = out(all, .max)
        guard whole.count > most, !all.isEmpty else { return whole }
        let each = most / all.count - 12
        if each >= 40 { return out(all, each) }
        // too many lines: some of them, evenly
        let keep = max(1, most / 72)
        let some = (0..<keep).map { all[$0 * all.count / keep] }
        return out(some, 60)
    }

    /// The times in a text: "[12:05]", "(1:02:11)", in order.
    public static func times(in t: String) -> [Double] {
        t.matches(of: #/[\[(](?:(\d{1,2}):)?(\d{1,2}):(\d{2})[\])]/#).compactMap { m in
            guard let min = Double(m.2), let sec = Double(m.3), sec < 60 else { return nil }
            return (m.1.flatMap { Double($0) } ?? 0) * 3600 + min * 60 + sec
        }
    }

    /// The text without its times.
    public static func withoutTimes(_ t: String) -> String {
        t.replacing(#/\s*[\[(](?:\d{1,2}:)?\d{1,2}:\d{2}[\])]/#, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The line that's being said at a time: the last one that started.
    public static func line(at t: Double, in lines: [Line]) -> Int? {
        guard let first = lines.first, first.start <= t + 0.1 else { return nil }
        var lo = 0, hi = lines.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lines[mid].start <= t + 0.1 { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// The name and the chapters a model gave. A chapter starts at a line of the transcript
    /// (the one its time falls in), the first one at the start, none twice.
    public static func read(_ said: String, lines: [Line]) -> (title: String?, chapters: [Chapter]) {
        var title: String?, out: [Chapter] = []
        for raw in said.split(whereSeparator: \.isNewline) {
            let l = raw.trimmingCharacters(in: CharacterSet(charactersIn: " *#-•\t"))
            if l.uppercased().hasPrefix("TITLE:") {
                if title == nil { title = name(String(l.dropFirst(6)), words: 8) }
            } else if let t = times(in: l).first, let i = line(at: t, in: lines) ?? (lines.isEmpty ? nil : 0), let n = name(withoutTimes(l), words: 7) {
                let at = out.isEmpty ? min(lines[i].start, lines[0].start) : lines[i].start
                if out.isEmpty || at > out[out.count - 1].start { out.append(Chapter(title: n, start: at)) }
            }
        }
        return (title, out.count < 2 ? [] : Array(out.prefix(8)))
    }

    private static func name(_ s: String, words: Int) -> String? {
        let t = s.trimmingCharacters(in: CharacterSet(charactersIn: " :.–-*\"“”"))
        guard !t.isEmpty, t.count <= 90, t.split(separator: " ").count <= words * 2 else { return nil }
        return t.split(separator: " ").prefix(words).joined(separator: " ")
    }

    /// A name without a model: how the recording begins.
    public static func plainTitle(_ lines: [Line]) -> String? {
        let words = lines.prefix(3).map(\.text).joined(separator: " ").split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return nil }
        var out: [Substring] = []
        for w in words.prefix(6) {
            out.append(w)
            if let c = w.last, ".!?".contains(c), out.count > 1 { break }
        }
        return out.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:!?"))
    }

    /// Which lines stand in which chapter.
    public static func lines(_ lines: [Line], in chapters: [Chapter]) -> [Range<Int>] {
        guard !chapters.isEmpty else { return lines.isEmpty ? [] : [0..<lines.count] }
        let starts = chapters.enumerated().map { k, c in k == 0 ? 0 : lines.firstIndex { $0.start >= c.start - 0.05 } ?? lines.count }
        return starts.enumerated().map { k, s in s..<max(s, k + 1 < starts.count ? starts[k + 1] : lines.count) }
    }

    public static let answering = """
    You answer questions about a recording from its transcript. Use only what was said. Answer in the question's language, in one to three short sentences. After each thing you say, write the time of the line it comes from, like [12:05]. If it wasn't said, answer that it wasn't.
    """
}
