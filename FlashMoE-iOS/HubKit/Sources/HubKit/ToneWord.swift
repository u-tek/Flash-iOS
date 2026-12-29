/*
 * ToneWord.swift — a word as its tones are said: 你好 is written nǐ hǎo and said ní hǎo. Which tones change is in
 * the language's pack; this turns a reading into syllables, each with the tone it should have when it's spoken.
 */

import Foundation

public struct ToneWord: Hashable, Sendable {
    public struct Syllable: Hashable, Sendable {
        /// The letters without a tone: "hao".
        public var letters: String
        public var character: String
        /// The tone it's written with, and the one it's said with there.
        public var written: Int
        public var said: Int
        /// Others that are fine as well.
        public var also: [Int]
        /// It begins without a voice; nil: nobody knows.
        public var isGapped: Bool?
        /// A third tone that stays low, because something follows it.
        public var isHalf: Bool
        public var right: [Int] { [said] + also }
        public var isChanged: Bool { said != written }
    }
    public let syllables: [Syllable]
    public var tones: [Int] { syllables.map(\.said) }

    /// Nil when the reading can't be told apart into syllables: then nothing is said about its tones.
    public init?(_ reading: String, of text: String = "", _ pack: LanguagePack) {
        guard !pack.tones.isEmpty else { return nil }
        let silent = pack.tones.first { $0.mark.isEmpty }?.number, numbers = Set(pack.tones.map(\.number))
        let parts = Self.parts(reading)
        // several syllables and no tone anywhere: it's written without them
        guard !parts.isEmpty, parts.count == 1 || parts.contains(where: { !LanguageReading.sound($0, pack).tones.isEmpty }), let s = parts.map({ LanguageReading.sound($0, pack) }) as [LanguageReading.Sound]?, s.allSatisfy({ !$0.letters.isEmpty && $0.tones.count <= 1 }) else { return nil }
        let written = s.compactMap { $0.tones.first ?? silent }
        guard written.count == s.count, written.allSatisfy(numbers.contains) else { return nil }
        // which character each one is on; 点儿 is one syllable with two of them
        var c = text.filter { $0.isLetter }.map(String.init)
        if c.count > s.count { c = Self.joined(c, to: s.count) }
        let isEven = c.count == s.count
        var out = s.indices.map { i in Syllable(letters: s[i].letters, character: isEven ? c[i] : "", written: written[i], said: written[i], also: [], isGapped: Self.isGapped(s[i].letters), isHalf: false) }
        for i in out.indices.reversed() {
            let t = written[i], after = i + 1 < out.count ? written[i + 1] : nil
            for ch in pack.toneChanges where ch.from == t && (ch.of.isEmpty || out[i].character.hasPrefix(ch.of)) {
                if ch.before.isEmpty { out[i].also += ch.to; continue }   // said both ways
                guard let after, ch.before.contains(after), let to = ch.to.first else { continue }
                if ch.of == "一", isEven, Self.counts(c, i) { out[i].also.append(to); break }
                out[i].said = to
                // a word that's known for changing is also said as it's written, when counting; and in a row of
                // three, only the last but one has to change
                if !ch.of.isEmpty || out[i + 1].isChanged { out[i].also.append(t) }
                break
            }
            // 看一看, 好不好: light between the same word twice. 一动不动, 一天一天 and 数一数二 aren't that
            if isEven, let silent, t != silent, i == 1, out.count > 2, "一不".contains(c[1]), c[0] == c[2], !"零〇一二三四五六七八九十百千万时時".contains(c[0]), out.count == 3 || c[3] != "二" {
                out[1].also = out[1].right; out[1].said = silent
            }
            // 对不起: light, but nobody is wrong who says 不 with its tone
            if isEven, t == silent, c[i] == "不" || c[i] == "一", let after {
                let mine = pack.toneChanges.filter { $0.of == c[i] && !$0.before.isEmpty }
                out[i].also += [mine.first { $0.before.contains(after) }?.to.first ?? mine.first?.from].compactMap { $0 }
            }
            // 小姐: the light one was a third tone too, and the one before it still changes
            if isEven, let silent, after == silent, out[i].said == t, Self.lifts(c[i], c[i + 1]), let to = pack.toneChanges.first(where: { $0.of.isEmpty && $0.from == t && $0.before.contains(t) })?.to.first { out[i].said = to; out[i].also = [t] }
            // what's low and rises at the end, said alone, only stays low when something follows
            if out[i].said == t, i + 1 < out.count, let c = pack.tones.first(where: { $0.number == t })?.course, c.count > 2, let low = c.min(), c[0] > low, c[c.count - 1] > low { out[i].isHalf = true }
        }
        syllables = out
    }

    /// 一 keeps its own tone in a number, when it means the first, and at the end of a word that goes on: 十一月, 第一次, 一号, 统一战线.
    private static func counts(_ c: [String], _ i: Int) -> Bool {
        let before = i > 0 ? c[i - 1] : "", after = i + 1 < c.count ? c[i + 1] : ""
        if before == "第" || before == "初" || i + 2 < c.count && ["数", "數"].contains(before) && c[i + 2] == "二" { return true }
        if ["百", "千", "万", "亿", "萬", "億"].contains(after) { return false }
        if !before.isEmpty, "零〇一二三四五六七八九十百千万亿萬億统統唯".contains(before) { return true }
        return !after.isEmpty && "零〇一二三四五六七八九十月号號楼樓等".contains(after) || after == "年" && i + 2 < c.count && "级級".contains(c[i + 2])
    }

    /// Words whose light second half was a third tone, and still changes the one before it. 姐姐 and 奶奶 don't: theirs stays low.
    private static func lifts(_ a: String, _ b: String) -> Bool {
        a == b ? "想走等讲講洗写寫打躲找选選改管数數跑比考请請".contains(a) : ["小姐", "哪里", "哪裡", "晌午", "打手", "把手", "打点", "打點", "想起", "找补", "找補"].contains(a + b)
    }

    /// "ní hǎo": as it's said, for the ones that change.
    public func line(_ pack: LanguagePack) -> String { sounds(pack).joined(separator: " ") }
    /// The same, syllable by syllable. `written`: as it's in the dictionary.
    public func sounds(_ pack: LanguagePack, written: Bool = false) -> [String] {
        syllables.map { s in
            guard let t = pack.tones.first(where: { $0.number == (written ? s.written : s.said) }), !t.mark.isEmpty else { return s.letters }
            return Self.mark(s.letters, t.mark)
        }
    }

    /// The mark goes over a or e, over the o of ou, and otherwise over the last vowel.
    static func mark(_ letters: String, _ mark: String) -> String {
        let l = Array(letters), vowels = l.indices.filter { "aeiouüêơưăâôy".contains(l[$0]) }
        let at = vowels.first { l[$0] == "a" || l[$0] == "e" } ?? (letters.contains("ou") ? vowels.first { l[$0] == "o" } : nil) ?? vowels.last
        guard let at else { return letters }
        return (String(l[...at]) + mark + String(l[(at + 1)...])).precomposedStringWithCanonicalMapping
    }

    // MARK: apart

    private static func isGapped(_ letters: String) -> Bool? { letters.first.map { !"mnlrwyaoeiuüvêơưăâô".contains($0) } }

    /// "nǐ hǎo", "ni3 hao3", "ni3hao3", "nǐhǎo", "xī'ān": each syllable by itself.
    static func parts(_ reading: String) -> [String] {
        var out: [String] = []
        for p in reading.lowercased().split(whereSeparator: { $0.isWhitespace || "'’-·,/".contains($0) }) {
            // a digit ends one
            var one = ""
            var pieces: [String] = []
            for ch in p { one.append(ch); if ch.isASCII && ch.isNumber { pieces.append(one); one = "" } }
            if !one.isEmpty { pieces.append(one) }
            for q in pieces {
                // 点儿 is dian3 r5 in dictionaries: one syllable all the same
                if q == "r" || q == "r5", let last = out.popLast() { out.append(last.last.map { $0.isASCII && $0.isNumber } == true ? last.dropLast() + "r" + String(last.last!) : last + "r"); continue }
                out += split(q)
            }
        }
        return out
    }

    private static func isVowel(_ c: Character) -> Bool {
        guard let u = String(c).decomposedStringWithCanonicalMapping.unicodeScalars.first else { return false }
        return "aeiouvü".unicodeScalars.contains(u)
    }
    private static let ends = try? NSRegularExpression(pattern: "(?:[zcs]h|[bpmfdtnlgkhjqxzcsrwy])?V+(?:ngr?(?!V)|nr?(?!V)|r(?!V))?".replacingOccurrences(of: "V", with: "[aeiouvü]"))

    /// Several syllables written as one word: a consonant between two vowels begins the next one, as pinyin has it.
    private static func split(_ p: String) -> [String] {
        guard let r = ends else { return [p] }
        // the same letters without what's over them, one for one
        let whole = p.precomposedStringWithCanonicalMapping, l = Array(whole)
        let bare = String(l.map { c -> Character in isVowel(c) ? (String(c).decomposedStringWithCanonicalMapping.unicodeScalars.contains { $0.value == 0x308 } ? "ü" : String(c).decomposedStringWithCanonicalMapping.first.map { Character(String($0.unicodeScalars.first!)) } ?? c) : c })
        guard bare.count == l.count else { return [p] }
        let found = r.matches(in: bare, range: NSRange(bare.startIndex..., in: bare)).compactMap { Range($0.range, in: bare) }
        let parts = found.map { f in String(l[bare.distance(from: bare.startIndex, to: f.lowerBound)..<bare.distance(from: bare.startIndex, to: f.upperBound)]) }
        return parts.joined() == whole ? parts : [p]
    }

    /// 点 儿 as 点儿, when there's one syllable less than characters.
    private static func joined(_ c: [String], to count: Int) -> [String] {
        var c = c
        while c.count > count, let i = c.lastIndex(of: "儿"), i > 0 { c[i - 1] += c.remove(at: i) }
        return c
    }
}
