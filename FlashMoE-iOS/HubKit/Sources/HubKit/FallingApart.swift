// FallingApart — whether a text a model wrote while its mood was pushed is still a text. Pushed
// too hard, a model says the same words again and again, breaks its words, slips into another
// script, or writes what it would itself hardly ever write. MoodMeasure looks for the strength
// where that begins, and the sliders stop well before it.

import Foundation

/// A short reply written to try a model out, and how likely its words are to the model left alone:
/// the natural logarithm of each one's chance.
public struct MoodReply: Sendable, Hashable {
    public var text: String
    /// On average.
    public var likelihood: Double
    /// Of the stretch it finds the least likely: a text can begin well and wander off.
    public var lowest: Double

    /// As many words as say something about a stretch.
    static let stretch = 24

    public init(text: String, likelihood: Double, lowest: Double? = nil) {
        self.text = text; self.likelihood = likelihood; self.lowest = lowest ?? likelihood
    }

    public init(text: String, each: [Double]) {
        guard !each.isEmpty else { self.init(text: text, likelihood: -.infinity); return }
        let n = min(Self.stretch, each.count)
        var now = each[..<n].reduce(0, +), least = now
        for i in n..<max(n, each.count) {
            now = each[(i - n + 1)...i].reduce(0, +)
            least = min(least, now)
        }
        self.init(text: text, likelihood: each.reduce(0, +) / Double(each.count), lowest: least / Double(n))
    }
}

public enum FallingApart: String, Sendable, Equatable {
    /// No words at all.
    case silent
    /// The same words, or the same sign, over and over.
    case repeats
    /// Words that aren't any.
    case broken
    /// The model finds its own text far less likely than what it writes unpushed.
    case unlikely

    /// How much less likely each word may get, on average (natural logarithms of the chances,
    /// so 0.8 is less than half as likely, word for word).
    public static let drop = 0.8

    /// What's wrong with `text`, or nil. `likelihood`: what the unpushed model gives each of its
    /// words on average, and `usual` what it gives the ones it writes unpushed.
    public static func sign(_ text: String, likelihood: Double? = nil, usual: Double? = nil) -> FallingApart? {
        let words = Self.words(text)
        if repeats(text, words) { return .repeats }
        if words.isEmpty { return .silent }
        if isBroken(text, words) { return .broken }
        if let likelihood, let usual, !likelihood.isFinite || usual - likelihood > drop { return .unlikely }
        return nil
    }

    /// What's wrong with replies written while the mood was pushed, next to the `usual` ones of
    /// the same model. What it does anyway, like answering with nothing but a table, isn't held against it.
    public static func sign(in replies: [MoodReply], usual: [MoodReply]) -> FallingApart? {
        guard !replies.isEmpty else { return .silent }
        let ways = Set(usual.compactMap { sign($0.text) })
        for r in replies { if let s = sign(r.text), !ways.contains(s) { return s } }
        let now = average(replies)
        return !now.isFinite || average(usual) - now > drop ? .unlikely : nil
    }

    /// Whether a model's usual replies are something to go by.
    public static func canCompare(_ usual: [MoodReply]) -> Bool {
        !usual.isEmpty && average(usual).isFinite && usual.filter { sign($0.text) != nil }.count * 2 < usual.count
    }

    private static func average(_ r: [MoodReply]) -> Double { r.reduce(0) { $0 + $1.likelihood } / Double(max(1, r.count)) }

    /// The words in small letters, without what stands around them.
    static func words(_ text: String) -> [String] {
        text.split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "\u{2019}" }.map { $0.lowercased() }
            .filter { $0.contains { $0.isLetter || $0.isNumber } }
    }

    // MARK: Again and again

    private static func repeats(_ text: String, _ words: [String]) -> Bool {
        // one sign many times over; lines, tables and headings are made of some of them
        var last: Character?, same = 0
        for c in text {
            if c == last { same += 1 } else { (last, same) = (c, 1) }
            // "sooooo" is lively, "sooooooooo" is lost
            if same >= (c.isLetter ? 7 : 5), !c.isWhitespace, !c.isNumber, !"-=_*#|.~`".contains(c) { return true }
            if same >= 3, c.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }) { return true }
        }
        // a word four times in a row, or a few words three times in a row
        for size in 1...8 {
            let need = size == 1 ? 4 : 3
            guard words.count >= size * need else { break }
            var run = 0
            for i in size..<words.count {
                run = words[i] == words[i - size] ? run + 1 : 0
                if run >= size * (need - 1) { return true }
            }
        }
        // the same few words in ever new order
        guard words.count >= 24 else { return false }
        for from in stride(from: 0, through: words.count - 24, by: 6) where Set(words[from..<(from + 24)]).count < 13 { return true }
        return false
    }

    // MARK: Words that aren't any

    private static func isBroken(_ text: String, _ words: [String]) -> Bool {
        if text.contains("\u{FFFD}") { return true }
        let scripts = words.map(script), main = Dictionary(grouping: scripts.compactMap { $0 }) { $0 }.max { $0.value.count < $1.value.count }?.key
        var odd = 0
        for (w, s) in zip(words, scripts) {
            if s == nil && w.contains(where: \.isLetter) || s != nil && s != main || isOdd(w) { odd += 1 }
        }
        return odd >= 2 && odd * 16 >= words.count
    }

    private enum Script { case latin, greek, cyrillic, east, other }

    /// Nil when it's written in more than one, or has no letters.
    private static func script(_ word: String) -> Script? {
        var found: Script?
        for u in word.unicodeScalars where u.properties.isAlphabetic {
            let s: Script
            switch u.value {
            case 0..<0x370, 0x1E00..<0x1F00: s = .latin
            case 0x370..<0x400, 0x1F00..<0x2000: s = .greek
            case 0x400..<0x530: s = .cyrillic
            case 0x3000..<0xA000, 0xAC00..<0xD7B0, 0xF900..<0xFB00: s = .east
            default: s = .other
            }
            if let found, found != s { return nil }
            found = s
        }
        return found
    }

    private static func isOdd(_ word: String) -> Bool {
        let letters = Array(word)
        guard script(word) == .latin, letters.allSatisfy(\.isLetter) else { return false }
        if letters.count > 24 { return true }
        // no language written in these letters has long words without a vowel; "https" and "html" are short
        guard letters.count >= 6 else { return false }
        return !word.folding(options: .diacriticInsensitive, locale: nil).contains { "aeiouyæœøı".contains($0) }
    }
}
