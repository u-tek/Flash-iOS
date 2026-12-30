/*
 * DrillSentences.swift — sentences by hand, without a model: put a word where it belongs, find the one that's too many,
 * build a sentence from its words. From sentences people wrote, a story that was read, or anything else in the
 * language. Only what `DrillParse` understands is used, and only questions with one right answer; where another place or
 * another order is just as good, it's accepted too. The meaning is always shown with it: it's part of the question.
 *
 *     let g = sentences.gap("也", study)!
 *     g.words, g.word                   // 我 喜欢 茶, 也
 *     g.isRight(1)                      // before the word at 1
 */

import Foundation

/// A word that's taken out, to be put back.
public struct DrillGap: Hashable, Sendable {
    public let word: String
    /// The others, in order.
    public let words: [String]
    /// Before which of them it belongs, the usual place first; `words.count` is the end.
    public let places: [Int]
    public let sentence: DrillSentence
    /// The note in the pack it's about.
    public let rule: String?
    public func isRight(_ place: Int) -> Bool { places.contains(place) }
    /// The sentence with the word at a place.
    public func text(_ place: Int) -> String { var w = words; w.insert(word, at: max(0, min(w.count, place))); return w.joined() + sentence.end }
    /// Its answer, for the word itself.
    public func result(_ place: Int, seconds: Double? = nil, at: Date = Date()) -> LanguageResult {
        LanguageResult("putin", .word(word), .use, isRight(place) ? .right : .wrong, said: text(place), want: sentence.text, seconds: seconds, at: at)
    }
}

/// A sentence with one word too many.
public struct DrillExtra: Hashable, Sendable {
    public let words: [String]
    /// The one that has to go.
    public let extra: Int
    public let sentence: DrillSentence
    public let rule: String?
    public func result(_ i: Int, seconds: Double? = nil, at: Date = Date()) -> LanguageResult {
        var w = words; if w.indices.contains(i) { w.remove(at: i) }
        return LanguageResult("onetoomany", .word(words[extra]), .use, i == extra ? .right : .wrong, said: w.joined() + sentence.end, want: sentence.text, seconds: seconds, at: at)
    }
}

/// A sentence to build from its words.
public struct DrillOrder: Hashable, Sendable {
    /// Mixed.
    public let tiles: [String]
    /// The orders that are right, the usual one first.
    public let right: [[String]]
    /// Orders that may be said, but hardly are: not wrong, and not to be learned.
    let unsure: [[String]]
    public let sentence: DrillSentence
    /// Nil: it may be said like that. Show the usual one, without calling theirs wrong.
    public func judge(_ words: [String]) -> LanguageResult.How? {
        let t = words.joined()
        return right.contains { $0.joined() == t } ? .right : unsure.contains { $0.joined() == t } ? nil : .wrong
    }
    /// `item`: the word it was asked for with.
    public func result(_ words: [String], _ item: LanguageItem, seconds: Double? = nil, at: Date = Date()) -> LanguageResult {
        LanguageResult("build", item, .use, judge(words) ?? .almost, said: words.joined(), want: sentence.text, seconds: seconds, at: at)
    }
}

public struct DrillSentence: Hashable, Sendable {
    public let text: String
    public let meaning: String
    /// Who wrote it, to be shown with it. Nil: it's from a story or their own.
    public let source: ReadingSentence?
    public init(_ text: String, meaning: String, source: ReadingSentence? = nil) { self.text = text; self.meaning = meaning; self.source = source }
    /// Its last sign.
    public var end: String { text.last.map { "。！？.!?".contains($0) ? String($0) : "" } ?? "" }
}

public extension LanguageSide {
    /// Putting a word to use in a sentence.
    static let use: Self = "use"
}

public struct DrillSentences: Sendable {
    public let book: ReadingSentences
    private let parsed = Parsed()
    public init(_ book: ReadingSentences) { self.book = book }

    /// What was read of the book so far: the planner asks for the same words again after every answer.
    private final class Parsed: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [Int: DrillParse?] = [:]
        func get(_ i: Int, _ make: () -> DrillParse?) -> DrillParse? {
            lock.lock(); if let p = all[i] { lock.unlock(); return p }; lock.unlock()
            let p = make()
            lock.lock(); if all.count > 6_000 { all = [:] }; all[i] = .some(p); lock.unlock()
            return p
        }
    }

    /// The words that can be put in, and those that can be one too many.
    public static let placed = ["吗", "很", "不", "是", "也", "都", "了", "在", "的", "没", "会", "能", "可以", "得", "比"]
    public static let tooMany = ["很", "也", "都", "不", "的", "吗", "了", "会", "能"]
    static let rules = ["也": "ye", "都": "ye", "了": "le", "很": "hen", "不": "not", "没": "not", "没有": "not", "比": "bi", "得": "de", "的": "de", "吗": "ma"]
    static func rule(_ w: String, _ s: LanguageStudy) -> String? {
        let id = rules[w] ?? (DrillParse.measures.contains(w) ? "measure" : "")
        return s.pack.rules.first { $0.id == id }?.id
    }

    // MARK: from the book

    public func gap(_ word: String, _ s: LanguageStudy, at now: Date = Date()) -> DrillGap? { !Self.placed.contains(word) && !DrillParse.measures.contains(word) ? nil : pick(word, s, .init(.word, word), now) { Self.gap($0, word, $1, s) } }
    public func extra(_ word: String, _ s: LanguageStudy, at now: Date = Date()) -> DrillExtra? {
        // the word that's too many needn't be in the sentence to begin with
        guard Self.tooMany.contains(word) else { return nil }
        let there = ["的": "我", "吗": "什么", "了": "没"][word] ?? word
        return pick(there, s, .init(.word, word), now) { Self.extra($0, word, $1, s) } ?? (word == "很" ? pick("我", s, .init(.word, word), now) { Self.extra($0, word, $1, s) } : nil)
    }
    public func order(_ word: String, _ s: LanguageStudy, at now: Date = Date()) -> DrillOrder? {
        let item = s.word(.word(word))?.item ?? .word(word)
        return pick(word, s, item, now) { Self.order($0, $1, seed: LanguageTasks.number($1.text)) }
    }

    /// Among some sentences with a word that something can be made of, the one that fits the learner best; another one each time.
    private func pick<T>(_ word: String, _ s: LanguageStudy, _ item: LanguageItem, _ now: Date, _ make: (DrillParse, DrillSentence) -> T?) -> T? {
        let text = s.words.entries(word).first?.text ?? word, all = book.with(Set(text))
        guard !text.isEmpty, !all.isEmpty else { return nil }
        let turn = s.learner.mark(item, .use)?.asked ?? 0
        var best: (score: Double, made: T)?, found = 0, read = 0, cut = 0
        // those by people who grew up with it come first: begin among them, somewhere else every time
        let from = turn == 0 ? 0 : (turn * 997) % max(1, all.count)
        for k in all.indices {
            guard read < 1_200, cut < 160, found < 8 else { break }
            read += 1
            let i = all[(from + k) % all.count]
            guard let x = book[i], x.text.count <= 15, x.text.contains(text), !x.meaning.isEmpty else { continue }
            cut += 1
            guard let p = parsed.get(i, { DrillParse.read(x.text, s) }), p.words.contains(text), let made = make(p, DrillSentence(x.text, meaning: x.meaning, source: x)) else { continue }
            found += 1
            let score = Double(s.fit(x.text, with: [text], at: now).outside) * 3 + Double(abs(p.words.count - 5)) * 0.3 + Double(found) * 0.05
            if best == nil || score < best!.score { best = (score, made) }
        }
        return best?.made
    }

    // MARK: any sentence

    /// From a story, or a sentence of their own. `meaning`: what it means, shown with it; without one hardly anything is sure.
    public static func gap(_ word: String, in x: DrillSentence, _ s: LanguageStudy) -> DrillGap? { DrillParse.read(x.text, s).flatMap { gap($0, word, x, s) } }
    public static func extra(_ word: String, in x: DrillSentence, _ s: LanguageStudy) -> DrillExtra? { DrillParse.read(x.text, s).flatMap { extra($0, word, x, s) } }
    public static func order(_ x: DrillSentence, _ s: LanguageStudy) -> DrillOrder? { DrillParse.read(x.text, s).flatMap { order($0, x, seed: LanguageTasks.number(x.text)) } }

    static func gap(_ p: DrillParse, _ w: String, _ x: DrillSentence, _ s: LanguageStudy) -> DrillGap? {
        guard isMeant(p, x.meaning), p.words.count >= 3, let places = places(p, w) else { return nil }
        var rest = p.words; rest.remove(at: p.words.firstIndex(of: w)!)
        return DrillGap(word: w, words: rest, places: places, sentence: x, rule: rule(w, s))
    }

    /// Whether the meaning asks where the sentence does: 你明天想去那里 isn't "Where do you want to go tomorrow?".
    static func isMeant(_ p: DrillParse, _ meaning: String) -> Bool {
        guard !meaning.isEmpty else { return false }
        guard meaning.contains(where: \.isLetter) else { return true }
        let isAsked = meaning.contains("?") || meaning.contains("？")
        let asks = meaning.lowercased().split { !$0.isLetter && $0 != "'" }.contains { w in ["what", "where", "who", "whom", "whose", "why", "how", "which", "when"].contains { w == $0 || w.hasPrefix($0 + "'") } }
        guard isAsked == p.isAsked, !isAsked || asks == p.hasAskingWord else { return false }
        // and says no where the sentence does: 我们不在一个水平上 isn't "We are on the same level."
        let no = meaning.range(of: noInEnglish, options: [.regularExpression, .caseInsensitive]) != nil
        return no == p.words.contains { w in w.contains { "不没别无非未".contains($0) } && !["不错", "特别", "分别", "别人", "非常", "差不多", "不同", "不好意思", "非洲", "南非"].contains(w) }
    }
    private static let noInEnglish = "n[’']t\\b|\\b(not|no|never|none|nobody|nothing|nowhere|neither|nor|cannot|without|hardly|unable|fail(s|ed)?|refused?|refuses|lacks?|free from|un(?!cle|der|ion|it|iver|iq|til)[a-z]{3,}|in(correct|visible|different|expensive|formal|edible)|im(possible|patient|polite)|dis(like|likes|liked|agree|agrees|honest)|ir(regular|responsible)|il(legal|logical)|[a-z]{3,}less)\\b"

    /// Where a word may stand once it's taken out, the usual place first. Nil: that isn't sure.
    static func places(_ p: DrillParse, _ w: String) -> [Int]? {
        guard p.count(w) == 1, let i = p.words.firstIndex(of: w) else { return nil }
        let t = p.words, others = Set(p.adverbs.filter { $0 != i }.map { t[$0] }), isAdverb = p.adverbs.contains(i)
        // 我明天也去 and 我也明天去; 我也在家吃饭 and 我在家也吃饭
        let isTight = !p.isTimeAfter && p.place == nil
        if i == p.measure { return [i] }
        switch w {
        case "也" where p.kind == .how, "都" where p.kind == .how:
            // 她也唱得很好 and 她唱得也很好
            return isAdverb && isTight && others.isEmpty && (w == "也" || p.isMany) ? [i, p.what!.lowerBound - 1] : nil
        case "也": return isAdverb && isTight && others.isSubset(of: ["很", "不", "没"]) || p.kind == .than && isAdverb && !p.isTimeAfter && others.isEmpty ? [i] : nil
        case "都": return isAdverb && p.isMany && isTight && others.isSubset(of: ["很"]) && !p.hasAskingWord ? [i] : nil
        case "很":
            if p.kind == .how { return p.likes == 1 && p.what?.lowerBound == i ? [i] : nil }
            guard isAdverb, i == p.verb - 1, others.isSubset(of: ["也", "都"]), !p.isTimeAfter || others.isEmpty else { return nil }
            return p.kind == .like && p.likes == 1 || p.kind == .plain && p.likes == 0 && DrillParse.feelings.contains(t[p.verb]) && !p.isDeeper ? [i] : nil
        case "不", "没":
            return isAdverb && isTight && i == p.verb - 1 && others.isSubset(of: ["也"]) && !p.isDeeper && p.can == nil && (p.kind == .plain || p.kind == .like && w == "不" && p.likes == 1) && p.after == nil ? [i] : nil
        case "会", "能", "可以": return p.can == i && isTight && p.adverbs.isEmpty && !p.isDeeper && p.kind == .plain ? [i] : nil
        case "是": return p.kind == .isA && p.verb == i && p.who.count == 1 && p.adverbs.isEmpty && p.time == nil ? [i] : nil
        case "得": return p.kind == .how && p.count("得") == 1 && p.verb + 1 == i ? [i] : nil
        case "比": return p.kind == .than && p.adverbs.isEmpty && p.place!.count == 2 && p.who.count == 1 ? [i] : nil
        case "在": return p.kind == .at && p.verb == i && others.isEmpty ? [i] : nil
        case "吗": return p.isAsked && !p.hasAskingWord && i == t.count - 1 ? [i] : nil
        case "的":
            // 这是我的书: with somebody, 他是我朋友的 would be a sentence too
            guard p.kind == .isA, let o = p.what, o.count == 3, i == o.lowerBound + 1, DrillParse.pronouns.contains(t[o.lowerBound]), !["", "个", "位", "名", "口", "家"].contains(p.with) else { return nil }
            return [i]
        case "了":
            guard p.can == nil, others.isSubset(of: ["也", "都", "已经", "刚"]), !p.isDeeper, p.after == i || p.ends.first == i else { return nil }
            if p.kind == .like { return p.ends.first == i && !others.contains("都") ? [i] : nil }
            guard p.kind == .plain, !DrillParse.states.contains(t[p.verb]) else { return nil }
            // done, or new: 我买了书, 我买书了
            let behind = p.verb + 1, last = t.count - 1 - p.ends.filter { $0 != i }.count
            // 吃过药了; 买两个了 would be about how many so far
            guard !DrillParse.staying.contains(t[p.verb]), p.after == nil || p.after == i else { return p.ends.first == i && p.after != nil && t[p.after!] == "过" ? [i] : nil }
            if p.isCounted { return p.after == i ? [i] : nil }
            let other = i == behind ? last : behind
            return other == i ? [i] : [i, other]
        default: return nil
        }
    }

    static func extra(_ p: DrillParse, _ w: String, _ x: DrillSentence, _ s: LanguageStudy) -> DrillExtra? {
        guard isMeant(p, x.meaning), p.words.count >= 3, p.words.count <= 8, let at = tooMany(p, w, x.meaning) else { return nil }
        var all = p.words; all.insert(w, at: at)
        return DrillExtra(words: all, extra: at, sentence: x, rule: w == "很" && p.kind == .than ? s.pack.rules.first { $0.id == "bi" }?.id : rule(w, s))
    }

    /// Where a word can be put so that it's wrong there, and only taking it out again makes it right.
    private static func tooMany(_ p: DrillParse, _ w: String, _ meaning: String) -> Int? {
        let t = p.words, isDeed = p.kind == .plain && DrillParse.deeds.contains(t[p.verb]) && p.place == nil && p.after == nil && p.can == nil
        switch w {
        case "的":
            return isDeed && p.isPronoun && p.who.count == 1 && p.verb == p.who.upperBound && !p.has("的") && !p.hasAskingWord ? p.verb : nil
        case "吗":
            guard p.isAsked, p.ends.isEmpty, p.kind == .isA || p.kind == .at || p.has("为什么") || p.has("怎么") && isDeed, p.hasAskingWord else { return nil }
            return t.count
        case "了":
            guard p.kind == .plain, p.has("没"), p.adverbs.contains(where: { t[$0] == "没" }), p.what != nil, p.after == nil, p.ends.isEmpty, !p.isDeeper, p.can == nil, !p.hasAskingWord,
                  meaning.range(of: "n[’']t\\b|\\b(not|never|no|haven|hasn|didn)\\b", options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
            return p.verb + 1
        case "很":
            if p.kind == .than { return p.has("很") ? nil : p.verb }
            guard isDeed, !["知道", "听", "帮", "看见", "见"].contains(t[p.verb]), p.adverbs.isEmpty, !p.has("很"), p.likes == 0, !p.hasAskingWord else { return nil }
            return p.verb
        case "也", "都", "不", "会", "能":
            // the same word a second time, where it can't stand
            guard places(p, w)?.count == 1, let first = t.firstIndex(of: w), p.kind == .plain || p.kind == .isA, p.what != nil, p.after == nil, !p.isDeeper, !p.hasAskingWord, p.verb + 1 > first + 1 else { return nil }
            return p.verb + 1
        default: return nil
        }
    }

    /// What may stand before the time: 我也明天去. 我很今天高兴 is just wrong.
    private static let beforeTime: Set<String> = ["也", "都", "一起", "总是", "经常", "常常", "已经", "为什么", "还", "只", "就", "才", "先", "再", "又"]

    static func order(_ p: DrillParse, _ x: DrillSentence, seed: UInt64) -> DrillOrder? {
        let t = p.words, mid = p.adverbs + [p.can].compactMap { $0 }
        guard isMeant(p, x.meaning), (4...9).contains(t.count), p.adverbs.count < 2 || p.adverbs.count == 2 && ["也", "都"].contains(t[p.adverbs[0]]) && ["很", "不", "没"].contains(t[p.adverbs[1]]) && !(t[p.adverbs[0]] == "都" && t[p.adverbs[1]] != "很") else { return nil }
        // 我汉字写得很慢 and 汉字我写得很慢; 这件事人人都知道 and 人人都知道这件事
        if p.isTwo, p.kind == .how || p.kind == .plain && p.what == nil { return nil }
        // 在北京住 and 住在北京; 也在家 and 在家也
        if p.place != nil, p.kind != .than, DrillParse.staying.contains(t[p.verb]) || !mid.isEmpty || p.isDeeper { return nil }
        let when = p.time.map(Array.init) ?? [], who = Array(p.who), middle = mid, where_ = p.kind == .than ? [] : p.place.map(Array.init) ?? []
        let than = p.kind == .than ? Array(p.place!) : [], done = [p.verb] + [p.after].compactMap { $0 }, how = p.kind == .how ? [p.verb + 1] + Array(p.what!) : [], what = p.kind == .how ? [] : p.what.map(Array.init) ?? [], end = p.ends
        let rest = than + done + how
        guard (when + who + middle + where_ + rest + what + end).sorted() == Array(t.indices) else { return nil }
        var right = [Array(t.indices)], unsure: [[Int]] = []
        func add(_ o: [Int]) { if !right.contains(o) { right.append(o) } }
        let tail = rest + what + end
        // when it is: before or after who it's about
        add(when + who + middle + where_ + tail); add(who + when + middle + where_ + tail)
        if !when.isEmpty, !middle.isEmpty, middle.allSatisfy({ $0 == p.can || Self.beforeTime.contains(t[$0]) }) { unsure.append(who + middle + when + where_ + tail) }
        // 为什么你不去 as well as 你为什么不去
        if let why = middle.first(where: { t[$0] == "为什么" }) {
            let others = middle.filter { $0 != why }
            add([why] + who + when + others + tail); add([why] + when + who + others + tail); unsure.append(when + [why] + who + others + tail)
        }
        // 大家都玩得很开心, 大家玩得都很开心
        if p.kind == .how, middle.count == 1, let also = middle.first, ["也", "都"].contains(t[also]) {
            let h = done + [p.verb + 1] + [also] + Array(p.what!) + end
            add(when + who + h); add(who + when + h)
        }
        // where: before who it's about too, but never at the end
        if !where_.isEmpty {
            let all = [when + where_ + who + tail, where_ + who + when + tail, where_ + when + who + tail]
            if p.hasAskingWord { unsure += all } else { all.forEach(add) }
        }
        // what it's about first, 这本书我看过: right for some things and odd for others
        if p.kind == .plain, !what.isEmpty, !p.hasAskingWord, !p.isCounted {
            for a in [when + who, who + when] { unsure.append(what + a + middle + where_ + rest + end) }
            unsure.append(when + what + who + middle + where_ + rest + end)
            for a in [when + who, who + when] { unsure.append(a + what + middle + where_ + rest + end) }
        }
        // 我的老师是他: only where both are somebody or something that's known
        if p.kind == .isA, !p.hasAskingWord, middle.isEmpty, !(who.count == 1 && ["这", "那"].contains(t[who[0]])), let f = what.first.map({ t[$0] }), DrillParse.pronouns.contains(f) || DrillParse.these.contains(f) || ["这个", "那个", "这些", "那些"].contains(f) { unsure.append(when + what + middle + rest + who + end) }
        // 了 behind what's done, or at the end
        if p.count("了") == 1, let l = t.firstIndex(of: "了"), let both = places(p, "了"), both.count == 2 {
            for o in right { var a = o.filter { $0 != l }; let v = a.firstIndex(of: p.verb)!; a.insert(l, at: l == p.after ? a.count - end.count : v + 1); add(a) }
        } else if p.count("了") == 1, p.kind == .plain, !what.isEmpty, let l = t.firstIndex(of: "了"), l == p.after || p.after == nil && !p.adverbs.contains(where: { ["不", "没", "没有"].contains(t[$0]) }) {
            // 我买了两本书, 我买两本书了: said of something else
            for o in right { var a = o.filter { $0 != l }; let v = a.firstIndex(of: p.verb)!; a.insert(l, at: l == p.after ? a.count - end.filter { $0 != l }.count : v + 1); if a != o { unsure.append(a) } }
        }
        // 那个漂亮的女孩, 漂亮的那个女孩
        for a in t.indices where a + 3 < t.count && t[a + 2] == "的" && p.liked.contains(a + 1) && (DrillParse.theseOnes.contains(t[a]) || a > 0 && DrillParse.measures.contains(t[a]) && (DrillParse.these.contains(t[a - 1]) || DrillParse.numbers.contains(t[a - 1]))) {
            let from = DrillParse.theseOnes.contains(t[a]) ? a : a - 1, first = Array(from...a)
            unsure += right.compactMap { o in o.firstIndex(of: from).flatMap { i in i + first.count + 1 < o.count && Array(o[i..<(i + first.count + 2)]) == first + [a + 1, a + 2] ? Array(o[..<i]) + [a + 1, a + 2] + first + Array(o[(i + first.count + 2)...]) : nil } }
        }
        var dice = DrillDice(seed), mixed = dice.mix(t)
        for _ in 0..<5 where right.contains(where: { o in o.map { t[$0] } == mixed }) { mixed = dice.mix(t) }
        func words(_ o: [Int]) -> [String] { o.map { t[$0] } }
        return DrillOrder(tiles: mixed, right: right.map(words), unsure: unsure.map(words).reduce(into: []) { if !right.map(words).contains($1), !$0.contains($1) { $0.append($1) } }, sentence: x)
    }
}

public extension LanguageActivity {
    private static func placed(_ w: String) -> Bool { DrillSentences.placed.contains(w) || DrillParse.measures.contains(w) }
    private static func suited(_ a: LanguageActivity, _ suits: @escaping @Sendable (LanguageItem) -> Bool) -> LanguageActivity { var a = a; a.suits = suits; return a }
    /// As a task its choices are the whole sentence with the word in each place.
    static func putIn(_ b: DrillSentences) -> LanguageActivity {
        suited(LanguageActivity(id: "putin", name: "Fill the gap", called: ["put it in", "put in", "fill in", "word order", "where does it go", "grammar", "measure words"], family: "sentences", takes: [.word], side: .use, depth: 0,
            needs: [[.words]], seconds: 12, guess: 0.25, line: { $0.items.count == 1 ? "Fill the gap with \($0.items[0].text)" : "Fill the gaps with \($0.items.count) words" }, task: { item, s in
            b.gap(item.text, s).map { g in
                LanguageTask("putin", item, .use, ask: "\(g.words.joined(separator: " "))\(g.sentence.end) + \(g.word) (\(g.sentence.meaning))", answer: g.text(g.places[0]), also: g.places.dropFirst().map(g.text), choices: (0...g.words.count).map(g.text))
            }
        })) { placed($0.text) }
    }
    static func oneTooMany(_ b: DrillSentences) -> LanguageActivity {
        suited(LanguageActivity(id: "onetoomany", name: "Extra word", called: ["one too many", "find the mistake"], family: "sentences", takes: [.word], side: .use, depth: 0,
            needs: [[.words]], seconds: 12, guess: 0.2, line: { $0.items.count == 1 ? "Find the extra word" : "Find \($0.items.count) extra words" }, task: { item, s in
            b.extra(item.text, s).map { e in
                LanguageTask("onetoomany", item, .use, ask: "\(e.words.joined(separator: " "))\(e.sentence.end) (\(e.sentence.meaning))", answer: e.words[e.extra], choices: e.words.reduce(into: []) { if !$0.contains($1) { $0.append($1) } })
            }
        })) { DrillSentences.tooMany.contains($0.text) }
    }
    static func build(_ b: DrillSentences) -> LanguageActivity {
        LanguageActivity(id: "build", name: "Build a sentence", called: ["build it", "sentence building", "order"], family: "sentences", takes: [.word], side: .use, depth: 1,
            needs: [[.words]], seconds: 20, line: { $0.items.count == 1 ? "Build a sentence" : "Build \($0.items.count) sentences" }, task: { item, s in
            b.order(item.text, s).map { o in LanguageTask("build", item, .use, ask: "\(o.sentence.meaning) (\(o.tiles.joined(separator: " / ")))", answer: o.right[0].joined(), also: o.right.dropFirst().map { $0.joined() }) }
        })
    }
}
