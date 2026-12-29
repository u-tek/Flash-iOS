/*
 * DrillSound.swift — what the page needs to play a talk with the learner's own voice, and an audio lesson: a line's sound cut
 * to where somebody speaks and made as loud as the others, its wave, how the lesson's lines stand beside each other on the
 * two pages of the open phone, which of its words is being said, and what there is to make a lesson from today.
 */

import Foundation

// MARK: - a line's sound

public enum VoiceWave {
    /// How loud each hundredth of a second is.
    private static func loud(_ s: [Float], _ step: Int) -> [Float] {
        stride(from: 0, to: s.count, by: step).map { i in
            let w = s[i..<min(s.count, i + step)]
            return (w.reduce(Float(0)) { $0 + ($1.isFinite ? $1 * $1 : 0) } / Float(w.count)).squareRoot()
        }
    }

    /// Without the quiet before and after what's said. Empty: nobody spoke.
    public static func trimmed(_ s: [Float], rate: Double) -> [Float] {
        let step = max(1, Int(rate / 100)), all = loud(s, step)
        guard let most = all.max(), most > 0.004 else { return [] }
        let quiet = all.sorted()[all.count / 10], line = max(0.003, most * 0.07, min(quiet * 2.5, most * 0.4))
        // a knock on the phone is shorter than any sound of a voice
        func isVoice(_ i: Int) -> Bool { all[i] > line && (i > 0 && all[i - 1] > line || i + 1 < all.count && all[i + 1] > line) }
        guard let first = all.indices.first(where: isVoice), let last = all.indices.last(where: isVoice), last - first >= 6 else { return [] }
        return Array(s[max(0, (first - 12) * step)..<min(s.count, (last + 21) * step)])
    }

    /// As loud as a voice of the phone, and never so loud that it breaks.
    public static func leveled(_ s: [Float]) -> [Float] {
        let all = loud(s, 160), peak = s.reduce(Float(0)) { max($0, abs($1)) }
        guard peak > 0.001, let most = all.max(), most > 0 else { return s }
        let said = all.filter { $0 > most * 0.2 }, mean = said.reduce(0, +) / Float(max(1, said.count))
        let gain = min(12, 0.12 / max(0.0001, mean), 0.92 / peak)
        return s.map { $0 * gain }
    }

    /// `count` bars, 0 to 1, the loudest of them 1.
    public static func bars(_ s: [Float], _ count: Int) -> [Double] {
        guard count > 0, !s.isEmpty else { return [] }
        let all = (0..<count).map { i -> Double in
            let a = i * s.count / count, b = max(a + 1, (i + 1) * s.count / count)
            return Double((s[a..<min(s.count, b)].reduce(Float(0)) { $0 + $1 * $1 } / Float(b - a)).squareRoot())
        }
        guard let most = all.max(), most > 0 else { return all.map { _ in 0 } }
        return all.map { pow($0 / most, 0.7) }
    }
    /// The same wave with fewer bars, as many as there's room for.
    public static func fewer(_ b: [Double], _ count: Int) -> [Double] {
        guard count > 0, b.count > count else { return b }
        return (0..<count).map { i in
            let part = b[(i * b.count / count)..<max(i * b.count / count + 1, (i + 1) * b.count / count)]
            return (part.reduce(0, +) / Double(part.count) + (part.max() ?? 0)) / 2
        }
    }

    // MARK: the file

    public static func file(_ s: [Float], rate: Int) -> Data { GrowingSound.header(samples: s.count, rate: rate) + GrowingSound.bytes(s) }
    /// What `file` wrote.
    public static func read(_ d: Data) -> [Float] {
        guard d.count > 46, d.prefix(4) == Data("RIFF".utf8) else { return [] }
        let b = [UInt8](d.dropFirst(44))
        return stride(from: 0, to: b.count - 1, by: 2).map { Float(Int16(bitPattern: UInt16(b[$0]) | UInt16(b[$0 + 1]) << 8)) / 32_767 }
    }
}

// MARK: - the talk

extension LearnTalked {
    /// Which of `told` a turn is.
    private func place(_ turn: Int) -> Int? {
        guard turns.indices.contains(turn), turns[turn].isLearner else { return nil }
        let k = turns[..<turn].filter(\.isLearner).count
        return told.indices.contains(k) ? k : nil
    }
    /// They said a turn again, or for the first time aloud.
    public mutating func add(_ take: DrillTalk.Take, to turn: Int) { if let k = place(turn) { told[k].takes = (told[k].takes ?? []) + [take] } }
    /// Where the sentence stands that was put right.
    public var mendedTurn: Int? { was.isEmpty ? nil : turns.lastIndex { $0.isLearner && $0.text == was } }
    /// The talk with what there is of their voice.
    public var tape: DrillTalk {
        DrillTalk(turns.indices.map { i in
            let k = place(i)
            return DrillTalk.Turn(isLearner: turns[i].isLearner, turns[i].text, better: k.flatMap { told[$0].better }, takes: k.flatMap { told[$0].takes } ?? [])
        })
    }
}

// MARK: - the lesson on the page

extension DrillLesson {
    /// What stands side by side on the open phone, and close together on the shut one.
    public struct Row: Hashable, Sendable, Identifiable {
        public let id: Int
        /// The line in the learner's own language, and the one in the other.
        public var own: Int?
        public var other: Int?
        /// In the order they're said.
        public var lines: [Int] { [own, other].compactMap { $0 }.sorted() }
    }
    /// A meaning stands with what it's the meaning of, a question with its answer; the rest alone.
    public var rows: [Row] {
        var out: [Row] = []
        for (i, l) in lines.enumerated() {
            let last = out.last, before = i > 0 ? lines[i - 1] : nil
            if l.who == 0 {
                if let last, last.own == nil, let b = before, b.who == 1, b.gap <= 0.4 { out[out.count - 1].own = i; continue }
                out.append(Row(id: i, own: i, other: nil))
            } else {
                if let last, last.other == nil, let b = before, b.who == 0, b.text.hasSuffix("?") || b.pieces.count > 1 { out[out.count - 1].other = i; continue }
                out.append(Row(id: i, own: nil, other: i))
            }
        }
        return out
    }
    /// About where a line begins.
    public func seconds(before line: Int) -> Double { Self.seconds(Array(lines.prefix(max(0, line)))) }

    /// The lines that answer the row's question: nobody sees them before they're said.
    public var answers: Set<Int> {
        Set(rows.compactMap { r in r.own.flatMap { a in r.other.flatMap { b in a < b && lines[a].text.hasSuffix("?") ? b : nil } } })
    }

    /// A word of a line, with where it stands in its piece as a voice counts it.
    public struct Word: Hashable, Sendable, Identifiable {
        public let id: Int
        public let piece: Int
        /// It's of the language that's learned.
        public let isOther: Bool
        /// With the marks that belong to it.
        public var text: String
        public let from: Int
    }
    /// A line word by word.
    public static func words(_ line: Line, _ s: LanguageStudy) -> [Word] {
        var out: [Word] = []
        for (k, p) in line.pieces.enumerated() {
            if p.language == s.pack.id { out += cut(p.text, k, out.count, s); continue }
            var at = 0
            for w in p.text.split(separator: " ", omittingEmptySubsequences: false) {
                if !w.isEmpty { out.append(Word(id: out.count, piece: k, isOther: false, text: String(w), from: at)) }
                at += w.utf16.count + 1
            }
        }
        return out
    }
    private static func cut(_ text: String, _ piece: Int, _ first: Int, _ s: LanguageStudy) -> [Word] {
        var out: [Word] = [], open = "", at = 0
        for p in s.pieces(text) {
            defer { at += p.text.utf16.count }
            if p.isWord { out.append(Word(id: first + out.count, piece: piece, isOther: true, text: open + p.text, from: at - open.utf16.count)); open = ""; continue }
            for c in p.text where !c.isWhitespace {
                if out.isEmpty || !open.isEmpty || "“‘«¿¡([《「『（【".contains(c) { open.append(c) } else { out[out.count - 1].text.append(c) }
            }
        }
        if !open.isEmpty { if out.isEmpty { out = [Word(id: first, piece: piece, isOther: true, text: open, from: 0)] } else { out[out.count - 1].text += open } }
        return out
    }
    /// The one a voice is at in a piece.
    public static func word(at place: Int, _ piece: Int, _ all: [Word]) -> Int? {
        let here = all.filter { $0.piece == piece }
        return here.last { $0.from <= place }?.id ?? here.first?.id
    }

    /// "let me listen", "a lesson for the walk": asked for, not an answer to something.
    public static func isWanted(_ text: String) -> Bool {
        let t = text.lowercased().replacingOccurrences(of: "’", with: "'").components(separatedBy: CharacterSet(charactersIn: ".,!?\n")).joined(separator: " ").split(separator: " ").joined(separator: " ")
        let way = "(?:a |the |my )?(?:walk|run|jog|drive|commute|way|road|train|bus|gym|ride|car|way home|way to work|dishes)"
        let some = "(?:something|a lesson|an audio lesson|audio lesson|lesson|the lesson|audio|a podcast|it|today|today's words|today's story|today's lesson|the words)"
        let polite = "(?:(?:please|ok|okay|hey|now|just) )*", wish = "(?:(?:can|could|may) (?:i|we)|i want to|i'd like to|i would like to|i'd love to|i wanna|let's|let me|i need to)"
        let ask = "\(polite)(?:(?:can|could) (?:i|you|we) )?(?:(?:i want|i'd like|i would like|i'd love|let's|let me|give me|make me|play me|play|make|i need|do you have|have) )*"
        // "listen" alone is what a word means
        return ["\(polite)\(wish) (?:just )?listen(?: (?:to )?\(some))?(?: (?:for|on|in|while) .{2,30})?", "\(polite)listen to \(some)", "\(ask)(?:an? |the |today's )?(?:audio|listening) lesson(?: (?:for|on|about|with) .{2,40})?",
                "\(ask)(?:\(some)) (?:to listen to|for (?:my ears|listening)|(?:for|on) \(way))(?: (?:for|on) \(way))?"]
            .contains { t.range(of: "^\($0)(?: please| now| today)*$", options: .regularExpression) != nil }
    }
}

// MARK: - what there is to listen to

public struct LearnToHear: Hashable, Sendable {
    public var words: [LanguageItem]
    public var story: String?
    /// It's from today, enough for a lesson, and there's none with it yet.
    public var isNew: Bool
    public var isEmpty: Bool { words.isEmpty && story == nil }
}

extension LearnDays {
    /// Today's words and story; with too little today, the last ones. A long text isn't one for the ear.
    public func toHear(hasSpaces: Bool, now: Date = Date(), calendar: Calendar = .current) -> LearnToHear {
        let all = events.filter { $0.at <= now }.sorted { $0.at < $1.at }, long = hasSpaces ? 1_300 : 420
        func story(_ e: [LearnEvent]) -> LearnEvent? { e.last { $0.what == .story && !$0.text.isEmpty && $0.text.count <= long } }
        func words(_ e: [LearnEvent]) -> [LearnEvent] { Array(e.filter { $0.what == .word }.suffix(8)) }
        let today = all.filter { calendar.isDate($0.at, inSameDayAs: now) }, w = words(today), s = story(today)
        if w.count >= 3 || s != nil {
            let last = (w + [s].compactMap { $0 }).map(\.at).max() ?? now
            return LearnToHear(words: w.map(\.item), story: s?.text, isNew: !today.contains { $0.what == .lesson && $0.at >= last })
        }
        return LearnToHear(words: words(all).map(\.item), story: story(all.filter { now.timeIntervalSince($0.at) < 7 * 86_400 })?.text, isNew: false)
    }
}
