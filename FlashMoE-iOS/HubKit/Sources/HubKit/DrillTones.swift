/*
 * DrillTones.swift — hearing the tones: she says a word, and two or more drawn curves are there to choose from. The words and
 * the wrong curves come from what this learner mixes up, heard or spoken: both are kept on the side `.tone`.
 * Everything is as it's said, not as it's written: 你好 is 2 and 3, and no curves are offered that nobody could tell
 * apart, such as two third tones beside a second and a third.
 *
 *     let ear = DrillEar(sounds, study), q = ear.round(10)[0]
 *     q.say                          // for the voice
 *     q.choices[i].curves            // to draw: one for each syllable, 1 low to 5 high
 *     q.result(i, seconds: 2.1)      // for study.finish
 *     q.choices[i].word              // to hear beside it afterwards, where there is one
 */

import Foundation

// MARK: - the words

/// The common words whose tones can be asked for, found by how they sound. Made once for a language.
public struct DrillSounds: Sendable {
    struct Entry: Hashable, Sendable {
        var word: LanguageWord
        /// "mai", "ni hao"
        var letters: String
        var syllables: [ToneWord.Syllable]
        var tones: [Int] { syllables.map(\.said) }
    }
    let pack: LanguagePack
    let all: [Entry]
    private let by: [String: [Int]]
    private let at: [LanguageItem: Int]
    public var isEmpty: Bool { all.isEmpty }

    /// `among`: how many of the most common words are looked at.
    public init(_ pack: LanguagePack, _ words: any LanguageLexicon, among: Int = 4_000) {
        self.pack = pack
        var all: [Entry] = [], by: [String: [Int]] = [:], at: [LanguageItem: Int] = [:]
        if !pack.tones.isEmpty {
            let light = pack.plainTone, numbers = Set(pack.askedTones.map(\.number))
            for w in words.common(from: 1, count: among) where (1...2).contains(w.text.count) && at[w.item] == nil {
                guard Self.isSure(w, words, pack), let t = ToneWord(w.reading, of: w.text, pack), t.syllables.count == w.text.count else { continue }
                // a light syllable isn't asked for, nor one that may be said lightly
                guard t.syllables.allSatisfy({ s in !s.right.contains { $0 == light } && numbers.contains(s.said) && !s.letters.hasSuffix("r") || s.letters == "er" }) else { continue }
                let e = Entry(word: w, letters: t.syllables.map(\.letters).joined(separator: " "), syllables: t.syllables)
                at[w.item] = all.count; by[e.letters, default: []].append(all.count); all.append(e)
            }
        }
        self.all = all; self.by = by; self.at = at
    }

    /// Whether a voice that's given only the word is sure to say it like that.
    private static func isSure(_ w: LanguageWord, _ words: any LanguageLexicon, _ pack: LanguagePack) -> Bool {
        guard !w.reading.isEmpty, !w.meanings.isEmpty, w.text.allSatisfy(pack.way.has) else { return false }
        let read = Set(words.entries(w.text).map { $0.reading.lowercased() })
        guard pack.short == "zh" else { return read.count == 1 }
        // 早上, 知道, 回来: the second half is said lightly as often as not, whatever the dictionary has
        if w.text.count == 2, let last = w.text.last, "里上下来去子头们个道候处边面家気气起亲晨净算".contains(last) || ["看见", "听见", "遇见", "碰见", "玩意"].contains(w.text) || w.text.first == last { return false }
        // what's called out has the tone of the moment
        if w.text.count == 1, "嗨呃哎唉唔嘘砰呦哟嘿噢哦嗯喔哇诶咦哼啊呀嘛呢吧喂哈呵咳呸啦".contains(w.text) { return false }
        // the other readings of these are never what the character alone is taken for
        return read.count == 1 || usual[w.text] == w.reading
    }
    private static let usual = ["好": "hǎo", "说": "shuō", "会": "huì", "看": "kàn", "听": "tīng", "大": "dà", "喝": "hē", "六": "liù", "打": "dǎ", "见": "jiàn", "跑": "pǎo", "写": "xiě",
                                "车": "chē", "红": "hóng", "猫": "māo", "女": "nǚ", "远": "yuǎn", "南": "nán", "脚": "jiǎo", "骑": "qí", "雨": "yǔ", "草": "cǎo", "绿": "lǜ", "读": "dú", "鸟": "niǎo",
                                "汤": "tāng", "洗": "xǐ", "拉": "lā", "头": "tóu", "万": "wàn"]

    func entry(_ i: LanguageItem) -> Entry? { at[i].map { all[$0] } }
    /// The most common word with these sounds and tones.
    func word(_ letters: String, _ tones: [Int]) -> LanguageWord? { by[letters]?.first { all[$0].tones == tones }.map { all[$0].word } }
}

// MARK: - what's mixed up

/// Which tones somebody takes for each other.
public struct DrillToneMix: Hashable, Sendable {
    public struct Pair: Hashable, Sendable {
        public let a: Int, b: Int
        public init(_ a: Int, _ b: Int) { self.a = min(a, b); self.b = max(a, b) }
        func other(_ t: Int) -> Int? { t == a ? b : t == b ? a : nil }
    }
    /// The most mixed up first. Before anything is known: 2 and 3, then 1 and 4.
    public let pairs: [Pair]
    let weight: [Pair: Double]
    /// It comes from their own answers.
    public let isTheirs: Bool

    public init(_ s: LanguageStudy, at now: Date = Date()) {
        let tones = s.pack.askedTones, numbers = Set(tones.map(\.number)), l = s.learner
        var w: [Pair: Double] = [:]
        for (i, x) in tones.enumerated() { for y in tones[(i + 1)...] { w[Pair(x.number, y.number)] = 0.6 / (1 + Self.apart(x.course, y.course)) } }
        if s.pack.short == "zh" { for (p, v) in [(Pair(2, 3), 1.0), (Pair(1, 4), 0.7), (Pair(1, 2), 0.3), (Pair(3, 4), 0.25), (Pair(2, 4), 0.2), (Pair(1, 3), 0.15)] { w[p] = v } }
        var own = 0.0
        func add(_ a: Int, _ b: Int, _ v: Double) { if a != b, numbers.contains(a), numbers.contains(b) { w[Pair(a, b), default: 0] += v; own += v } }
        var told = Set<LanguageItem>()
        for x in l.slips where x.side == .tone {
            let said = Self.tones(x.said, s.pack), want = Self.tones(x.want, s.pack)
            guard said.count == want.count else { continue }
            told.insert(x.item)
            for (a, b) in zip(said, want) { if let a, let b { add(a, b, pow(2, -max(0, now.timeIntervalSince(x.at)) / 86_400 / 21)) } }
        }
        // a word whose tones are missed, where nobody kept how: what its tones are usually taken for
        for (i, sides) in l.marks where !told.contains(i) {
            guard let m = sides[.tone], m.missed > 0, m.left(now) < 0, let t = s.word(i).flatMap({ ToneWord($0.reading, of: $0.text, s.pack) }) else { continue }
            for x in t.tones { if let p = w.keys.filter({ $0.other(x) != nil }).max(by: { (w[$0]!, $1.a, $1.b) < (w[$1]!, $0.a, $0.b) }), let y = p.other(x) { add(x, y, 0.3 / Double(t.tones.count)) } }
        }
        weight = w; isTheirs = own >= 1
        pairs = w.keys.sorted { (w[$1]!, $0.a, $0.b) < (w[$0]!, $1.a, $1.b) }
    }

    func of(_ a: Int, _ b: Int) -> Double { weight[Pair(a, b)] ?? 0 }

    /// "2 3", "second tone", "mǎi": each syllable's tone. Nil: nobody knows that one.
    static func tones(_ t: String, _ pack: LanguagePack) -> [Int?] {
        if let x = pack.tones.first(where: { $0.name == t }) { return [x.number] }
        let p = t.split(separator: " ")
        if p.allSatisfy({ Int($0) != nil || $0 == "?" }) { return p.map { Int($0) } }
        return ToneWord(t, pack)?.tones.map { $0 } ?? []
    }
    private static func apart(_ a: [Double], _ b: [Double]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 9 }
        func at(_ c: [Double], _ x: Double) -> Double { let i = min(max(0, c.count - 2), Int(x * Double(c.count - 1))); return c.count == 1 ? c[0] : c[i] + (c[i + 1] - c[i]) * (x * Double(c.count - 1) - Double(i)) }
        return [0, 0.5, 1].reduce(0) { $0 + abs(at(a, $1) - at(b, $1)) }
    }
}

// MARK: - a question

public struct DrillTone: Hashable, Sendable, Identifiable {
    public struct Choice: Hashable, Sendable {
        /// As they're said: 2 and 3 for 你好.
        public let tones: [Int]
        /// To draw, one for each syllable: from 1, low, to 5, high, evenly apart in time.
        public let curves: [[Double]]
        /// "mǎi", as it's said.
        public let reading: String
        /// A word that sounds just like this, to hear beside the other. Nil: there's none.
        public let word: LanguageWord?
    }
    public let word: LanguageWord
    public let choices: [Choice]
    public let right: Int
    public var id: LanguageItem { word.item }
    /// For the voice.
    public var say: String { word.text }

    public func result(_ i: Int, seconds: Double? = nil, at: Date = Date()) -> LanguageResult {
        func line(_ c: Choice) -> String { c.tones.map(String.init).joined(separator: " ") }
        return LanguageResult("ear", word.item, .tone, i == right ? .right : .wrong, said: choices.indices.contains(i) ? line(choices[i]) : nil, want: line(choices[right]), seconds: seconds, at: at)
    }
}

// MARK: - choosing them

public struct DrillEar: Sendable {
    public let mix: DrillToneMix
    private let sounds: DrillSounds, s: LanguageStudy, now: Date
    /// One syllable at first; two once some of those are told apart.
    public let isAlone: Bool
    /// How many curves there are to choose from: two at first.
    public let count: Int

    public init(_ sounds: DrillSounds, _ s: LanguageStudy, at now: Date = Date()) {
        self.sounds = sounds; self.s = s; self.now = now
        mix = DrillToneMix(s, at: now)
        var one = 0, two = 0
        for (i, m) in s.learner.marks { if i.kind == .word, let t = m[.tone], t.asked > 0, t.left(now) > 0 { if i.text.count == 1 { one += 1 } else { two += 1 } } }
        isAlone = one < 8
        count = one + two < 20 ? 2 : one + two < 60 ? 3 : 4
    }

    /// `n` questions, the pairs they mix up most first and most often. The same learner gets the same ones, until something was answered.
    public func round(_ n: Int = 10, seed: UInt64 = 0) -> [DrillTone] {
        var dice = DrillDice(seed ^ LanguageTasks.number("ear\(s.learner.marks.count)|\(s.learner.done.count)")), out: [DrillTone] = [], had = Set<LanguageItem>(), last: Int?
        // the worst pair every other time, the next one half as often
        let order = [0, 1, 0, 2, 0, 1, 0, 3], pairs = mix.pairs
        guard !pairs.isEmpty else { return [] }
        for k in 0..<(n * 3) where out.count < n {
            let p = pairs[min(order[k % order.count], pairs.count - 1)], isTwo = !isAlone && k % 3 != 0
            // not the same answer three times, and not one after the other either
            let want = last == p.a ? (dice.roll(3) == 0 ? p.a : p.b) : last == p.b ? (dice.roll(3) == 0 ? p.b : p.a) : dice.roll(2) == 0 ? p.a : p.b
            guard let e = pick(p, want, isTwo, had, &dice) ?? pick(p, p.other(want)!, isTwo, had, &dice), let q = ask(e, p, &dice) else { continue }
            had.insert(e.word.item); out.append(q); last = want
        }
        return out
    }

    /// One word as a question. Nil: its tones can't be asked for like this.
    public func question(_ i: LanguageItem) -> DrillTone? {
        guard let e = sounds.entry(i) else { return nil }
        var dice = DrillDice(i.id + "\(s.learner.mark(i, .tone)?.asked ?? 0)")
        return ask(e, nil, &dice)
    }

    /// Words they know and haven't been asked for lately, those with a twin first (买 beside 卖).
    private func pick(_ p: DrillToneMix.Pair, _ t: Int, _ isTwo: Bool, _ had: Set<LanguageItem>, _ dice: inout DrillDice) -> DrillSounds.Entry? {
        let other = p.other(t)!
        var best: [(Double, DrillSounds.Entry)] = []
        for (k, e) in sounds.all.enumerated() where (e.syllables.count == 2) == isTwo && !had.contains(e.word.item) {
            guard let i = e.tones.firstIndex(of: t), !e.syllables[i].right.contains(other) else { continue }
            var twin = e.tones; twin[i] = other
            guard isSayable(twin) else { continue }
            let m = s.learner.mark(e.word.item, .tone)
            var score = Double(k) / 400 + Double(dice.roll(100)) / 50
            if let m { score += m.recall.isDue(now) ? -3 : max(0, 4 - now.timeIntervalSince(m.at) / 86_400) }
            if !s.known(e.word.item, at: now).isKnown { score += 2.5 }
            if sounds.word(e.letters, twin) != nil { score -= 1.5 }
            best.append((score, e))
        }
        return best.min { ($0.0, $0.1.word.text) < ($1.0, $1.1.word.text) }?.1
    }

    /// Tones that stay what they are when they're said one after the other: never 3 and 3.
    private func isSayable(_ t: [Int]) -> Bool {
        !zip(t, t.dropFirst()).contains { a, b in s.pack.toneChanges.contains { $0.of.isEmpty && $0.from == a && $0.before.contains(b) } }
    }

    private func ask(_ e: DrillSounds.Entry, _ p: DrillToneMix.Pair?, _ dice: inout DrillDice) -> DrillTone? {
        let mine = e.tones, all = s.pack.askedTones.map(\.number)
        var found: [(Double, [Int])] = []
        func add(_ t: [Int], _ score: Double) { if t != mine, isSayable(t), !found.contains(where: { $0.1 == t }) { found.append((score, t)) } }
        for i in mine.indices {
            for x in all where !e.syllables[i].right.contains(x) {
                var t = mine; t[i] = x
                let isPair = p.map { $0.other(mine[i]) == x } ?? false
                add(t, mix.of(mine[i], x) + (isPair ? 10 : 0) + (sounds.word(e.letters, t) != nil ? 0.3 : 0) + Double(dice.roll(100)) / 2_000)
            }
        }
        let wrong = found.sorted { ($1.0, $0.1.reduce(0) { $0 * 10 + $1 }) < ($0.0, $1.1.reduce(0) { $0 * 10 + $1 }) }.prefix(count - 1).map(\.1)
        guard !wrong.isEmpty else { return nil }
        let (tones, at) = dice.place(mine, among: wrong)
        return DrillTone(word: e.word, choices: tones.map { t in choice(e, t, t == mine ? e.word : sounds.word(e.letters, t)) }, right: at)
    }

    private func choice(_ e: DrillSounds.Entry, _ t: [Int], _ w: LanguageWord?) -> DrillTone.Choice {
        let curves = t.enumerated().map { i, n in Self.curve(n, isLast: i == t.count - 1, s.pack) }
        let reading = zip(e.syllables, t).map { x, n in ToneWord.mark(x.letters, s.pack.tones.first { $0.number == n }?.mark ?? "") }.joined(separator: " ")
        return .init(tones: t, curves: curves, reading: reading, word: w)
    }

    /// A tone's course. One that dips and rises, said alone, only stays low when something follows.
    public static func curve(_ n: Int, isLast: Bool, _ pack: LanguagePack) -> [Double] {
        guard let c = pack.tones.first(where: { $0.number == n })?.course else { return [] }
        if !isLast, c.count > 2, let low = c.min(), c[0] > low, c[c.count - 1] > low { return Array(c.dropLast()) }
        return c
    }

    /// Which voice says the next one, when there are several: another one each time.
    public static func voice(_ turn: Int, of count: Int, seed: UInt64 = 0) -> Int { count < 2 ? 0 : (Int(seed % UInt64(count)) + turn) % count }
}

public extension LanguageActivity {
    /// Hear a word and pick its curve. As a task its choices are readings as they're said; `DrillEar` has the curves.
    static func ear(_ sounds: DrillSounds) -> LanguageActivity {
        LanguageActivity(id: "ear", name: "Hear the tones", called: ["ear", "ear for tones", "tones", "hear tones", "tone ear", "which tone"], family: "listening", takes: [.word], side: .tone,
            needs: [[.words], [.tones], [.voice]], seconds: 6, guess: 0.5, line: { "Hear the tones of \(count($0.items))" }, task: { item, s in
            DrillEar(sounds, s).question(item).map { q in
                LanguageTask("ear", item, .tone, ask: "", say: q.say, answer: q.choices[q.right].reading, choices: q.choices.map(\.reading))
            }
        })
    }
}
