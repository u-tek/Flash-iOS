/*
 * LanguageActivity.swift — something one can do in a language: recall a word, hear it, read a text, talk,
 * write a character. An activity says what it needs of the language and of the phone, so it isn't there where
 * it can't work; it turns an item into a task and gives back what happened. Another one is another value in
 * the list, in any file: neither the planner nor the teacher knows any of them by name.
 */

import Foundation

// MARK: - what happened

/// What came of one item in an activity.
public struct LanguageResult: Codable, Hashable, Sendable {
    public enum How: String, Codable, Sendable {
        /// Shown for the first time.
        case met
        /// "I know this one."
        case known
        case right, almost, helped, wrong, skipped
    }
    public var activity: String
    public var item: LanguageItem
    public var side: LanguageSide
    public var how: How
    /// What they answered, and what was right.
    public var said: String?
    public var want: String?
    public var seconds: Double?
    public var at: Date

    public init(_ activity: String, _ item: LanguageItem, _ side: LanguageSide = .meaning, _ how: How, said: String? = nil, want: String? = nil, seconds: Double? = nil, at: Date = Date()) {
        self.activity = activity; self.item = item; self.side = side; self.how = how; self.said = said; self.want = want; self.seconds = seconds; self.at = at
    }
    public var isRight: Bool { how == .right || how == .known }
}

/// One item as it's put to the learner.
public struct LanguageTask: Codable, Hashable, Sendable {
    public var activity: String
    public var item: LanguageItem
    public var side: LanguageSide
    /// What's shown: a word, or what one means.
    public var ask: String
    /// What the voice says; nil: nothing.
    public var say: String?
    public var answer: String
    /// Other answers that are right too.
    public var also: [String]
    /// To choose from, the right one among them; empty: it's answered in words, by voice or with a finger.
    public var choices: [String]

    public init(_ activity: String, _ item: LanguageItem, _ side: LanguageSide = .meaning, ask: String, say: String? = nil, answer: String, also: [String] = [], choices: [String] = []) {
        self.activity = activity; self.item = item; self.side = side; self.ask = ask; self.say = say; self.answer = answer; self.also = also; self.choices = choices
    }
}

// MARK: - an activity

public struct LanguageActivity: Identifiable, Sendable {
    public let id: String
    /// "Recall", for a button or a heading.
    public var name: String
    /// Other words a model or a person may call it by.
    public var called: [String]
    /// What counts as the same kind of thing when it's time for something else: "words", "listening".
    public var family: String
    public var takes: Set<LanguageItem.Kind>
    /// The side of an item it asks for; nil: it's about whole texts or talks.
    public var side: LanguageSide?
    /// How far one has to have come with that side: 0 to pick it out, 1 to come up with it.
    public var depth: Int
    /// What has to be there. Of each group one is enough.
    public var needs: [Set<LanguageNeed>]
    /// How long one item usually takes, and how long the whole thing takes at least.
    public var seconds: Double
    public var least: Double
    /// How likely an answer is right without knowing.
    public var guess: Double
    /// Shows items for the first time instead of asking for them.
    public var isMeeting: Bool
    /// Words one should know before it makes sense.
    public var from: Int
    /// Fine to leave out: it's hardly offered to somebody who never did it.
    public var isExtra: Bool
    /// Whether an item can be asked this way at all, told without looking for a task.
    public var suits: @Sendable (LanguageItem) -> Bool = { _ in true }
    /// "Recall 8 words", without a full stop.
    public var line: @Sendable (LanguageStep) -> String
    /// One item as a task. Nil: this item can't be asked this way.
    public var task: @Sendable (LanguageItem, LanguageStudy) -> LanguageTask?

    public init(id: String, name: String, called: [String] = [], family: String, takes: Set<LanguageItem.Kind> = [.word], side: LanguageSide? = nil, depth: Int = 0,
                needs: [Set<LanguageNeed>] = [], seconds: Double, least: Double = 30, guess: Double = 0.05, isMeeting: Bool = false, from: Int = 0, isExtra: Bool = false,
                line: (@Sendable (LanguageStep) -> String)? = nil, task: @escaping @Sendable (LanguageItem, LanguageStudy) -> LanguageTask? = { _, _ in nil }) {
        self.id = id; self.name = name; self.called = called; self.family = family; self.takes = takes; self.side = side; self.depth = depth; self.needs = needs
        self.seconds = seconds; self.least = least; self.guess = guess; self.isMeeting = isMeeting; self.from = from; self.isExtra = isExtra
        self.line = line ?? { s in name + (s.items.isEmpty ? "" : " \(LanguageActivity.count(s.items))") }
        self.task = task
    }

    /// What's missing for it to work; empty: nothing. Of a group the first is named.
    public func missing(_ there: Set<LanguageNeed>) -> [Set<LanguageNeed>] { needs.filter { $0.isDisjoint(with: there) } }

    /// It asks for texts or talks, not for single items.
    public var isWhole: Bool { side == nil && !isMeeting }

    /// "8 words", "1 character", "3 things"
    public static func count(_ items: [LanguageItem]) -> String {
        let kinds = Set(items.map(\.kind)), one = kinds.count == 1 ? kinds.first!.rawValue : "thing"
        return "\(items.count) \(one)\(items.count == 1 ? "" : "s")"
    }

    // MARK: the ones there are

    /// Those that come with the app. A list with more is just as good.
    public static let all: [LanguageActivity] = [meet, recognise, recall, hear, say, tone, write, read, talk]

    /// A word for the first time: how it sounds, what it means. "I know this one" is an answer too.
    public static let meet = LanguageActivity(id: "meet", name: "New words", called: ["new", "new word", "learn"], family: "words", needs: [[.words]], seconds: 15, isMeeting: true,
        line: { "Meet \($0.items.count) new \($0.items.count == 1 ? "word" : "words")" }, task: { item, s in
        s.word(item).flatMap { w in w.meanings.isEmpty ? nil : LanguageTask("meet", item, ask: item.text, say: item.text, answer: w.meaning, also: Array(w.meanings.dropFirst())) }
    })
    public static let recognise = LanguageActivity(id: "recognise", name: "Recognise", called: ["recognize", "card", "cards", "flashcards", "choose", "multiple choice"], family: "words",
        side: .meaning, needs: [[.words]], seconds: 6, guess: 0.25, task: { LanguageTasks.meaning("recognise", $0, $1, isHeard: false) })
    /// From the meaning to the word.
    public static let recall = LanguageActivity(id: "recall", name: "Recall", called: ["remember", "translate"], family: "words", side: .meaning, depth: 1, needs: [[.words]], seconds: 10, task: { item, s in
        s.word(item).flatMap { w in w.meanings.isEmpty ? nil : LanguageTask("recall", item, ask: w.meanings.prefix(2).joined(separator: "; "), answer: item.text, also: w.also + (w.reading.isEmpty ? [] : [w.reading])) }
    })
    public static let hear = LanguageActivity(id: "hear", name: "Listen", called: ["listening", "listen"], family: "listening", side: .sound, needs: [[.words], [.voice]], seconds: 8, guess: 0.25,
        task: { LanguageTasks.meaning("hear", $0, $1, isHeard: true) })
    public static let say = LanguageActivity(id: "say", name: "Say", called: ["speak", "pronounce", "pronunciation"], family: "speaking", side: .sound, depth: 1,
        needs: [[.words], [.microphone], [.listener]], seconds: 10, line: { "Say \(count($0.items))" }, task: { item, s in
        s.word(item).map { w in LanguageTask("say", item, .sound, ask: item.text, answer: item.text, also: w.also + (w.reading.isEmpty ? [] : [w.reading])) }
    })
    /// Which tone it was. Its page may draw more than this.
    public static let tone = LanguageActivity(id: "tone", name: "Tones", called: ["tones", "hear tones"], family: "listening", takes: [.tone, .word], side: .tone, needs: [[.tones], [.voice]],
        seconds: 6, guess: 0.25, line: { "Tell the tones of \(count($0.items)) apart" }, task: { LanguageTasks.tones($0, $1) })
    public static let write = LanguageActivity(id: "write", name: "Write", called: ["draw", "strokes", "handwriting"], family: "writing", takes: [.character], side: .writing, depth: 1,
        needs: [[.characters], [.finger], [.strokes]], seconds: 25, isExtra: true, task: { item, s in
        LanguageTask("write", item, .writing, ask: s.word(.word(item.text)).map { $0.meaning.isEmpty ? $0.reading : $0.meaning } ?? item.text, answer: item.text)
    })
    public static let read = LanguageActivity(id: "read", name: "Read", called: ["story", "text", "reading"], family: "reading", takes: [.word, .text], needs: [[.model, .texts]], seconds: 20, least: 150, from: 25,
        line: { ($0.about.map { "Read something about \($0)" } ?? "Read a short text") })
    public static let talk = LanguageActivity(id: "talk", name: "Talk", called: ["conversation", "chat", "dialogue", "speak with"], family: "talking", takes: [.word, .scene], needs: [[.model]], seconds: 30, least: 180, from: 40,
        line: { ($0.about.map { "Talk about \($0)" } ?? "Have a short talk") })
}

// MARK: - tasks and their answers

public enum LanguageTasks {
    /// The word is shown or said, four meanings are there to choose from. The wrong ones are words about as common.
    static func meaning(_ id: String, _ item: LanguageItem, _ s: LanguageStudy, isHeard: Bool) -> LanguageTask? {
        guard let w = s.word(item), !w.meanings.isEmpty else { return nil }
        let right = w.meaning, mine = Set(w.meanings.flatMap(tokens))
        var others: [String] = [], seed = number(item.id + "\(s.learner.mark(item)?.asked ?? 0)")
        let near = s.words.common(from: max(1, (w.rank ?? 200) - 60), count: 160) + s.learner.found
        for _ in 0..<60 where !near.isEmpty && others.count < 3 {
            seed = next(seed)
            let o = near[Int(seed % UInt64(near.count))]
            // nothing that could be right as well
            guard o.text != w.text, !o.meaning.isEmpty, !others.contains(o.meaning), Set(o.meanings.flatMap(tokens)).isDisjoint(with: mine) else { continue }
            others.append(o.meaning)
        }
        let all = others.count < 2 ? [] : place(right, among: others, next(seed))
        return LanguageTask(id, item, isHeard ? .sound : .meaning, ask: isHeard ? "" : item.text, say: isHeard ? item.text : nil, answer: right, also: Array(w.meanings.dropFirst()), choices: all)
    }

    static func tones(_ item: LanguageItem, _ s: LanguageStudy) -> LanguageTask? {
        let reading = item.kind == .tone ? item.text : s.word(item).map(s.sounds) ?? "", plain = s.pack.plainTone
        // syllable by syllable: one without a mark counts as well
        let all = reading.split(whereSeparator: \.isWhitespace).flatMap { p -> [Int] in
            let t = LanguageReading.sound(String(p), s.pack).tones
            return t.isEmpty ? [plain].compactMap { $0 } : t
        }
        guard let last = all.last, all.count == 1 || item.kind == .tone else { return nil }
        guard all.count == 1 else { return LanguageTask("tone", item, .tone, ask: "", say: item.text, answer: all.map(String.init).joined(separator: " ")) }
        let asked = s.pack.askedTones
        guard let right = asked.first(where: { $0.number == last }) else { return nil }
        return LanguageTask("tone", item, .tone, ask: "", say: item.text, answer: right.name, choices: asked.map(\.name))
    }

    /// Whether an answer is right, by code. Nil: somebody has to say, the learner or a model.
    public static func judge(_ said: String, _ t: LanguageTask, _ pack: LanguagePack) -> LanguageResult.How? {
        let mine = LanguageText.bare(said)
        if !said.isEmpty, said == t.answer { return .right }   // also one that's all signs: ½
        if mine.isEmpty { return .wrong }
        let right = [t.answer] + t.also
        if !t.choices.isEmpty { return right.contains { LanguageText.bare($0) == mine } ? .right : .wrong }
        if right.contains(where: { LanguageText.bare($0) == mine }) { return .right }
        // the right sounds, maybe with a wrong tone
        if pack.aid != nil {
            for r in right where LanguageReading.sound(r, pack).letters == LanguageReading.sound(said, pack).letters && !LanguageReading.sound(said, pack).letters.isEmpty {
                return !pack.tones.isEmpty && LanguageReading.sound(said, pack).tones.isEmpty || LanguageReading.compare(said, to: r, of: t.item.text, pack) != .same ? .almost : .right
            }
        }
        // what it means, in the learner's own words. When the word itself is asked for, code can tell
        if t.side == .meaning, LanguageText.bare(t.answer) != LanguageText.bare(t.item.text) {
            let a = Set(tokens(said)), b = right.map { Set(tokens($0)) }
            if b.contains(where: { !$0.isEmpty && ($0 == a || $0.isSubset(of: a) && a.count <= $0.count + 2) }) { return .right }
            return nil
        }
        // a letter off, or an accent that's missing
        if right.contains(where: { r in let b = LanguageText.bare(r); return b.count >= 4 && distance(plain(b), plain(mine)) <= (b.count >= 8 ? 2 : 1) || plain(b) == plain(mine) }) { return .almost }
        return .wrong
    }

    /// The words of a meaning that carry it: "to eat (a meal)" is eat.
    static func tokens(_ s: String) -> [String] {
        let bare = s.replacingOccurrences(of: "\\([^)]*\\)", with: "", options: .regularExpression).lowercased()
        let all = bare.split { !$0.isLetter && !$0.isNumber }.map(String.init), kept = all.filter { !["to", "a", "an", "the", "be", "of", "sth", "sb", "someone", "something", "somebody", "one", "s"].contains($0) }
        return kept.isEmpty ? all : kept
    }
    static func plain(_ s: String) -> String { s.folding(options: .diacriticInsensitive, locale: nil) }

    static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        var row = Array(0...y.count)
        for i in x.indices {
            var last = row[0]; row[0] = i + 1
            for j in y.indices { let up = row[j + 1]; row[j + 1] = min(up + 1, row[j] + 1, last + (x[i] == y[j] ? 0 : 1)); last = up }
        }
        return row[y.count]
    }

    // the same item gives the same choices every time
    static func number(_ s: String) -> UInt64 { s.utf8.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 } | 1 }
    static func next(_ s: UInt64) -> UInt64 { var s = s; s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s }
    private static func place(_ right: String, among others: [String], _ seed: UInt64) -> [String] {
        var out = others
        out.insert(right, at: Int((seed >> 8) % UInt64(others.count + 1)))
        return out
    }
}
