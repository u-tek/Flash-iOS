/*
 * LanguageAsking.swift — everything a model is asked for in a language: a story, a partner's line in a talk,
 * a sentence repaired, a rule put into words, example sentences, what a word means where there's no dictionary.
 * One place builds the request from the pack and the learner, says what must come back, and looks at it in
 * code: is it in the language, are the new words in it, which words don't they know yet. What isn't good
 * enough is asked for once more with the words named, and the better one is kept. Made for small models on
 * the phone: short instructions, short answers, and what stays the same comes first.
 */

import Foundation

// MARK: - what's asked

public struct LanguageTurn: Codable, Hashable, Sendable {
    public var isLearner: Bool
    public var text: String
    public init(isLearner: Bool, _ text: String) { self.isLearner = isLearner; self.text = text }
}

public struct LanguageRequest: Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case story, reply, repair, explain, examples, meaning, words, opening, teacher, question }
    public let kind: Kind
    /// The same from one request to the next, as far as it can be.
    public var system: String
    /// The last one is the learner's or the app's.
    public var turns: [LanguageTurn]
    public var maxTokens: Int
    public var temperature: Double
    /// Words that count as known whatever the learner knows.
    public var allowed: [String]
    /// Words that have to be in it.
    public var wanted: [LanguageItem]
    public var sentences: ClosedRange<Int>
    /// The sentence to repair, or the word it's about.
    public var source: String
    /// What stands there when no model is there or nothing usable came back. Empty: nothing does.
    public var plain: String

    init(_ kind: Kind, system: String, _ prompt: String, maxTokens: Int, temperature: Double, allowed: [String] = [], wanted: [LanguageItem] = [], sentences: ClosedRange<Int> = 1...3, source: String = "", plain: String = "") {
        self.kind = kind; self.system = system; turns = prompt.isEmpty ? [] : [LanguageTurn(isLearner: true, prompt)]; self.maxTokens = maxTokens; self.temperature = temperature
        self.allowed = allowed; self.wanted = wanted; self.sentences = sentences; self.source = source; self.plain = plain
    }

    /// As a chat provider takes it.
    public func chat(model: String, tools: [ToolSpec] = []) -> ChatRequest {
        var r = ChatRequest(model: model, system: system.isEmpty ? nil : system, messages: turns.map { $0.isLearner ? .user($0.text) : Message(role: .assistant, parts: [.text($0.text)]) }, tools: tools,
                            maxTokens: maxTokens, temperature: temperature, reasoning: .off)
        r.lively = temperature >= 0.6
        return r
    }
}

// MARK: - what came back

public struct LanguageAnswer: Hashable, Sendable {
    public enum Trouble: Hashable, Sendable {
        case empty, otherLanguage, unreadable
        case tooLong(Int)
        /// Of the words that had to be in it.
        case missing([String])
        /// They don't know these yet. Not a fault by itself: they're there to be tapped.
        case unknown([String])
        /// Said something about the language the dictionary doesn't agree with.
        case untrue([String])
    }
    public var text: String
    public var troubles: [Trouble]
    /// For a text in the language: its words, and which of them aren't known yet.
    public var fit: LanguageFit?
    public var repair: LanguageRepair?
    /// Example sentences with their meaning.
    public var examples: [LanguageRule.Example] = []
    /// What a word means, by the model alone.
    public var words: [LanguageWord] = []

    public var isUsable: Bool { !troubles.contains { [.empty, .otherLanguage, .unreadable].contains($0) } }

    /// To tell the better of two.
    var cost: Double {
        troubles.reduce(0) { sum, t in
            switch t {
            case .empty: sum + 1000
            case .otherLanguage, .unreadable: sum + 500
            case .tooLong(let n): sum + 2 + Double(n) * 0.3
            case .missing(let w): sum + 6 * Double(w.count)
            case .unknown(let w): sum + Double(w.count)
            case .untrue(let w): sum + 4 * Double(w.count)
            }
        }
    }
}

/// A learner's sentence beside the way a model wrote it. Whether anything was wrong is seen by comparing the two; the model isn't asked.
/// It's one way to say it, not the only one.
public struct LanguageRepair: Hashable, Sendable {
    public struct Part: Hashable, Sendable {
        public enum How: String, Sendable { case same, gone, new }
        public let text: String
        public let how: How
    }
    public let said: String
    public let better: String
    /// Both in one line: what stayed, what went, what's new.
    public let parts: [Part]
    /// A word that carries meaning went or was changed for another, so it may say something else now.
    public let mayMeanOther: Bool
    public var isSame: Bool { LanguageText.bare(said) == LanguageText.bare(better) }
}

// MARK: -

public enum LanguageAsking {
    /// How many of the learner's words a model is told: more than that takes long to read, and the check finds the rest.
    static let mostWords = 600

    /// "Mandarin Chinese", for a prompt.
    private static func name(_ s: LanguageStudy) -> String { s.pack.name }
    private static func own(_ s: LanguageStudy) -> String { LanguageNames.name(s.own, locale: Locale(identifier: "en")) }
    /// "no pinyin, "
    private static func noAid(_ s: LanguageStudy) -> String { s.pack.aid.map { "no \($0.name), " } ?? "" }

    /// The words they know, or how much that is where nobody has a list.
    static func knows(_ s: LanguageStudy, at now: Date) -> (line: String, isList: Bool) {
        let words = s.knownWords(most: mostWords, at: now)
        if words.count >= 30 {
            let more = s.hasList && s.size > mostWords + mostWords / 4 ? "The learner knows these words and others about as common:" : "The learner knows only these words:"
            return (more + "\n" + words.joined(separator: s.pack.hasSpaces ? ", " : " "), true)
        }
        let far = s.size
        return (far < 60 ? "The learner is just beginning: use the very first words one learns, in very short sentences." : far < 800 ? "The learner knows only a few hundred common words: use short, simple sentences." : "The learner reads simple texts: use everyday words.", false)
    }

    // MARK: a story

    /// A short text to read, with `new` words in it. `ease` below 0: shorter.
    public static func story(_ s: LanguageStudy, new: [LanguageItem] = [], about: String? = nil, ease: Int = 0, at now: Date = Date()) -> LanguageRequest {
        let k = knows(s, at: now), far = s.size, new = Array(new.filter { $0.kind == .word }.prefix(4))
        let steps = [4...6, 6...10, 8...12, 10...16], at = (far < 100 ? 0 : far < 1_000 ? 1 : far < 2_500 ? 2 : 3) + (ease < 0 ? -1 : ease > 0 ? 1 : 0)
        let long = steps[max(0, min(3, at))]
        var ask = "Write a little story of \(long.lowerBound) to \(long.upperBound) short sentences in \(name(s))\(about.map { " about \($0)" } ?? "")."
        if !new.isEmpty {
            let list = new.map { i in i.text + (s.word(i).map { $0.meaning.isEmpty ? "" : " (\($0.meaning))" } ?? "") }.joined(separator: ", ")
            ask += k.isList ? " Use only the words above and \(new.count == 1 ? "this new word" : "these \(new.count) new words"), \(new.count == 1 ? "" : "each ")at least once: \(list)." : " These words have to be in it: \(list)."
        } else if k.isList { ask += " Use only the words above." }
        if !s.pack.names.isEmpty { ask += " The people may be called \(s.pack.names.prefix(4).joined(separator: ", "))." }
        ask += " The story must make sense from start to end. Answer with the story only: no title, \(noAid(s))no translation."
        return LanguageRequest(.story, system: "You write reading practice for someone who is learning \(name(s)). \(k.line)", ask, maxTokens: long.upperBound * 28 + 80, temperature: 0.7,
                               allowed: new.map(\.text), wanted: new, sentences: long)
    }

    // MARK: a talk

    /// The partner's next line in a talk. `turns`: what was said so far; empty: the partner begins. `isLast`: it says goodbye.
    public static func reply(_ s: LanguageStudy, scene: LanguageScene, turns: [LanguageTurn], new: [LanguageItem] = [], about: String? = nil, isLast: Bool = false, at now: Date = Date()) -> LanguageRequest {
        let k = knows(s, at: now)
        let system = """
        \(k.line)

        You are \(scene.partner). The user is \(scene.learner), and is learning \(name(s)). Stay this person the whole time.\(about.map { " You talk about \($0)." } ?? "") \
        Answer in \(name(s)) with one or two short sentences\(k.isList ? ", using only words from the list where you can" : ""), and end with a simple question unless you are saying goodbye. \
        If the user makes a mistake, use the right form naturally in your answer and don't mention it. \
        If the user asks in \(own(s)) what a word means, say it in one short \(own(s)) sentence and go on in \(name(s)). \(noAid(s).isEmpty ? "No translation." : "No \(s.pack.aid!.name), no translation.")\
        \(new.isEmpty ? "" : " Try to use \(new.prefix(3).map(\.text).joined(separator: ", ")) at some point.")
        """
        var r = LanguageRequest(.reply, system: system, "Begin: say hello and ask one short question.", maxTokens: 120, temperature: 0.7,
                                allowed: scene.phrases + new.map(\.text) + turns.filter(\.isLearner).map(\.text).flatMap { t in s.pieces(t).filter(\.isWord).map(\.text) }, sentences: 1...3)
        r.turns += turns.suffix(16)
        if isLast, let last = r.turns.indices.last { r.turns[last].text += "\n(Answer, and then say goodbye.)" }
        return r
    }

    // MARK: a sentence repaired

    /// The learner's sentence, copied or repaired: nothing is asked about what was wrong, that's where small models go astray.
    public static func repair(_ sentence: String, _ s: LanguageStudy) -> LanguageRequest {
        let t = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        return LanguageRequest(.repair, system: "", "Copy this \(name(s)) sentence written by a learner. If it has a grammar mistake, repair it with as few changes as possible; if it has none, copy it exactly. Reply with the sentence only.\n\(t)",
                               maxTokens: max(40, (t.unicodeScalars.contains { $0.value >= 0x2E80 } ? t.count : t.count / 2) * 2 + 30), temperature: 0, source: t)
    }

    // MARK: a rule put into words

    /// Why something is so, from the pack's notes. Nil: there's no note about it, and nobody makes one up.
    public static func explain(_ question: String, focus: String = "", near: String = "", _ s: LanguageStudy) -> LanguageRequest? {
        let notes = s.pack.rules(for: question, focus: focus, near: near, most: 2)
        guard let first = notes.first else { return nil }
        let note = notes.map { "\($0.title): \($0.note)" + ($0.right.first.map { " Example: \($0.text) (\($0.meaning))" } ?? "") }.joined(separator: "\n")
        let ask = question.trimmingCharacters(in: .whitespacesAndNewlines) + (near.isEmpty ? "" : "\nThe sentence: \(near)")
        return LanguageRequest(.explain, system: "You are a kind \(name(s)) teacher. The learner speaks \(own(s)). Answer in \(own(s)) in at most three short sentences, then give one \(name(s)) example with its meaning. "
                                + "The answer is in this note, which is right; say it in your own words and add no other rule.\n\nNote: \(note)", ask, maxTokens: 200, temperature: 0.3, sentences: 1...5, source: focus, plain: first.plain)
    }

    // MARK: sentences and words where nothing else has them

    /// `count` short sentences with a word, each with its meaning.
    public static func examples(_ word: LanguageItem, count: Int = 2, _ s: LanguageStudy, at now: Date = Date()) -> LanguageRequest {
        let k = knows(s, at: now), meaning = s.word(word).map(\.meaning) ?? ""
        return LanguageRequest(.examples, system: "You write practice for someone who is learning \(name(s)). \(k.line)",
                               "Write \(count) short sentences in \(name(s)) with \(word.text)\(meaning.isEmpty ? "" : " (\(meaning))"), one per line, like this: the sentence | its meaning in \(own(s)). Nothing else, \(noAid(s))no numbers.",
                               maxTokens: count * 60 + 40, temperature: 0.3, allowed: [word.text], wanted: [word], sentences: 1...count, source: word.text)
    }

    /// What a word in a sentence means, for a language nobody has a dictionary of here and no translator either.
    public static func meaning(_ word: String, in sentence: String, _ s: LanguageStudy) -> LanguageRequest {
        LanguageRequest(.meaning, system: "", "In this \(name(s)) sentence: \(sentence)\nWhat does \"\(word)\" mean there? Answer on one line and nothing else: the form a dictionary has | its meaning in \(own(s)), one to three words | noun, verb, adjective or other",
                        maxTokens: 40, temperature: 0, source: word)
    }

    /// Words to begin with, for a language without a list.
    public static func firstWords(_ count: Int = 8, _ s: LanguageStudy, at now: Date = Date()) -> LanguageRequest {
        let had = s.learner.found.map(\.text).suffix(60)
        return LanguageRequest(.words, system: "", "Write the \(count) most useful \(name(s)) words for someone who \(had.isEmpty ? "knows nothing of it yet" : "knows a few already"). One per line, nothing else, no numbers: the \(name(s)) word | its meaning in \(own(s))"
                                + (had.isEmpty ? "" : "\nNot these: \(had.joined(separator: ", "))"), maxTokens: count * 20 + 40, temperature: 0.3, sentences: 1...count)
    }

    // MARK: - looking at it

    /// What came back, tidied, with everything code can say about it.
    public static func check(_ raw: String, _ r: LanguageRequest, _ s: LanguageStudy, at now: Date = Date()) -> LanguageAnswer {
        let text = tidy(raw)
        func only(_ t: LanguageAnswer.Trouble, _ x: String = "") -> LanguageAnswer { LanguageAnswer(text: x, troubles: [t]) }
        guard !text.isEmpty else { return only(.empty) }
        switch r.kind {
        case .story, .reply:
            var body = withoutReadings(text, s)
            if r.kind == .story { body = own(body, s) }
            // a partner may say in the learner's own language what a word means; a story may not
            guard s.isInLanguage(body) || r.kind == .reply && body.contains(where: s.pack.way.has) else { return only(.otherLanguage, body) }
            var lines = Sentences.split(body), troubles: [LanguageAnswer.Trouble] = []
            // the last one was cut off when there was no room left
            if r.kind == .story, lines.count > r.sentences.lowerBound, let last = body.last(where: { !$0.isWhitespace }), !last.isPunctuation { lines.removeLast(); body = join(lines, s) }
            if lines.count > r.sentences.upperBound + (r.kind == .story ? 2 : 0) {
                if r.kind == .reply { body = join(Array(lines.prefix(r.sentences.upperBound)), s) } else { troubles.append(.tooLong(lines.count)) }
            }
            let fit = s.fit(body, with: r.allowed, at: now), there = Set(fit.pieces.filter(\.isWord).flatMap { [LanguageText.fold($0.text), $0.base.map(LanguageText.fold) ?? ""] })
            let missing = r.wanted.map(\.text).filter { w in !there.contains(LanguageText.fold(w)) && !(w.contains(" ") && LanguageText.fold(body).contains(LanguageText.fold(w))) }
            if !missing.isEmpty { troubles.append(.missing(missing)) }
            if fit.isMeasured, !fit.unknown.isEmpty, fit.share < 0.92 { troubles.append(.unknown(fit.unknown)) }
            return LanguageAnswer(text: body, troubles: troubles, fit: fit)
        case .repair:
            let line = unquoted(own(withoutReadings(text, s), s).split(whereSeparator: \.isNewline).first.map(String.init) ?? "")
            guard !line.isEmpty, s.pack.way.has("a") || s.isInLanguage(line) else { return only(.otherLanguage, line) }
            let x = compare(r.source, line, s)
            // hardly a word of theirs is left: it answered the sentence, or said something about it
            let kept = x.parts.filter { $0.how == .same }.reduce(0) { $0 + LanguageText.bare($1.text).count }
            guard kept * 10 >= LanguageText.bare(r.source).count * 3 else { return only(.unreadable, line) }
            return LanguageAnswer(text: line, troubles: [], fit: s.fit(line, at: now), repair: x)
        case .explain, .opening, .teacher:
            let spoken = LanguageTeacher.check(text, s, at: now)
            var a = LanguageAnswer(text: spoken.text, troubles: spoken.untrue.isEmpty ? [] : [.untrue(spoken.untrue)])
            let n = Sentences.split(spoken.text).count
            if n > r.sentences.upperBound + 2 { a.troubles.append(.tooLong(n)) }
            return a
        case .question:
            // read by LearnStory.told, which holds it against the story
            return LanguageAnswer(text: text, troubles: LearnStory.told(text, of: r.source, s) == nil ? [.unreadable] : [])
        case .examples:
            let all = rows(withoutReadings(text, s)).compactMap { p -> LanguageRule.Example? in
                guard p.count > 1, s.isInLanguage(p[0]) else { return nil }
                return .init(p[0], p.last!)
            }.filter { x in s.pieces(x.text).contains { $0.isWord && (LanguageText.fold($0.text) == LanguageText.fold(r.source) || $0.base.map(LanguageText.fold) == LanguageText.fold(r.source)) } || LanguageText.fold(x.text).contains(LanguageText.fold(r.source)) }
            guard !all.isEmpty else { return only(.unreadable, text) }
            let kept = Array(all.prefix(r.sentences.upperBound))
            var a = LanguageAnswer(text: kept.map(\.text).joined(separator: "\n"), troubles: [])
            a.examples = kept; a.fit = s.fit(a.text, with: r.allowed, at: now)
            return a
        case .meaning:
            guard let p = rows(text).first(where: { $0.count > 1 }), !p[1].isEmpty, p[1].count <= 60, s.pack.way.has(p[0].first ?? "1") else { return only(.unreadable, text) }
            // the dictionary's form has something in common with the word that was tapped
            let form = p[0].count <= max(12, r.source.count * 2) && (p[0].first.map { LanguageTasks.plain(String($0)).lowercased() } == r.source.first.map { LanguageTasks.plain(String($0)).lowercased() } || p[0].contains(r.source)) ? p[0] : r.source
            var a = LanguageAnswer(text: p[1], troubles: [])
            a.words = [LanguageWord(LanguageText.fold(form), meanings: meanings(p[1]), also: LanguageText.fold(form) == LanguageText.fold(r.source) ? [] : [LanguageText.fold(r.source)], kind: p.count > 2 && p[2].lowercased() != "other" ? p[2].lowercased() : "", source: .model)]
            return a
        case .words:
            var had = Set(s.learner.found.map { LanguageText.fold($0.text) })
            let all = rows(text).filter { $0.count > 1 && $0[0].count <= 30 && $0[1].count <= 60 && !$0[1].isEmpty && s.pack.way.has($0[0].first ?? "1") && had.insert(LanguageText.fold($0[0])).inserted }
            guard !all.isEmpty else { return only(.unreadable, text) }
            var a = LanguageAnswer(text: text, troubles: [])
            a.words = all.prefix(r.sentences.upperBound).map { LanguageWord($0[0], meanings: meanings($0[1]), source: .model) }
            return a
        }
    }

    /// The same once more with what was wrong named. Nil: it's good enough, or another try wouldn't help.
    public static func again(_ r: LanguageRequest, _ a: LanguageAnswer, _ s: LanguageStudy) -> LanguageRequest? {
        guard !a.troubles.isEmpty else { return nil }
        var n = r
        if !a.isUsable {
            // an empty answer or something else altogether: from the start, not from there
            n.temperature = r.temperature < 0.3 ? 0.3 : max(0.3, r.temperature - 0.2)
            return n
        }
        guard r.kind != .reply else { return nil }
        var ask: [String] = []
        for t in a.troubles {
            switch t {
            case .unknown(let w): ask.append("These words are not in the list: \(named(Array(w.prefix(12)), s)). Write the story again without them: say it with words from the list, or leave it out.")
            case .missing(let w): ask.append("These new words are missing: \(w.joined(separator: ", ")). Use them.")
            case .tooLong: ask.append(r.kind == .story ? "It's too long." : "Say it in fewer sentences.")
            case .untrue(let w): ask.append("The dictionary says otherwise: \(w.joined(separator: "; ")). Write your answer again with that put right, and nothing about this message.")
            case .empty, .otherLanguage, .unreadable: break
            }
        }
        if r.kind == .story { ask.append("Keep the rest as it is, \(r.sentences.lowerBound) to \(r.sentences.upperBound) sentences. Answer with the story only.") }
        n.turns += [LanguageTurn(isLearner: false, a.text), LanguageTurn(isLearner: true, ask.joined(separator: " "))]
        return n
    }

    /// Asks, looks at it, asks once more where that helps, and gives back the better of the two.
    /// `ask` sends a request to whatever model there is and gives back its whole text.
    public static func run(_ r: LanguageRequest, _ s: LanguageStudy, at now: Date = Date(), ask: @Sendable (LanguageRequest) async throws -> String) async throws -> LanguageAnswer {
        var best = check(try await ask(r), r, s, at: now)
        guard let more = again(r, best, s) else { return best }
        do {
            let second = check(try await ask(more), r, s, at: now)
            if second.cost < best.cost { best = second }
        } catch {
            // the first one is still something, unless they stopped it
            try Task.checkCancellation()
            if !best.isUsable { throw error }
        }
        return best
    }

    // MARK: - two sentences beside each other

    public static func compare(_ said: String, _ better: String, _ s: LanguageStudy) -> LanguageRepair {
        let a = s.pieces(said).filter { !LanguageText.bare($0.text).isEmpty }, b = s.pieces(better)
        // spaces and stops go with the word before them
        var words: [(text: String, word: String)] = []
        for p in b { if LanguageText.bare(p.text).isEmpty { if words.isEmpty { words.append((p.text, "")) } else { words[words.count - 1].text += p.text } } else { words.append((p.text, LanguageText.bare(p.text))) } }
        let x = a.map { LanguageText.bare($0.text) }, y = words.map(\.word)
        var long = Array(repeating: Array(repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in x.indices.reversed() { for j in y.indices.reversed() { long[i][j] = x[i] == y[j] ? long[i + 1][j + 1] + 1 : max(long[i + 1][j], long[i][j + 1]) } }
        var parts: [LanguageRepair.Part] = [], gone: [String] = [], new: [String] = [], i = 0, j = 0
        func add(_ t: String, _ how: LanguageRepair.Part.How) {
            if let l = parts.last, l.how == how { parts[parts.count - 1] = .init(text: l.text + (how == .gone && s.pack.hasSpaces ? " " : "") + t, how: how) } else { parts.append(.init(text: t, how: how)) }
        }
        while i < x.count || j < y.count {
            if i < x.count, j < y.count, x[i] == y[j] { add(words[j].text, .same); i += 1; j += 1 }
            else if j < y.count, y[j].isEmpty { add(words[j].text, .same); j += 1 }
            else if i < x.count, j == y.count || long[i + 1][j] >= long[i][j + 1] { add(a[i].text, .gone); gone.append(x[i]); i += 1 }
            else { add(words[j].text, .new); new.append(y[j]); j += 1 }
        }
        // what only moved is still there
        for w in gone { if let k = new.firstIndex(of: w), let g = gone.firstIndex(of: w) { new.remove(at: k); gone.remove(at: g) } }
        let small = Set(s.pack.small.map(LanguageText.bare))
        func isAlike(_ g: String, _ n: String) -> Bool {
            if let e = s.words.entries(g).first, let f = s.words.entries(n).first, e.text == f.text { return true }
            if s.pack.rules.contains(where: { r in let w = Set(r.words.map(LanguageText.bare)); return w.contains(g) && w.contains(n) }) { return true }
            // just what a rule is about: soy hambre, tengo hambre
            if s.pack.rules.contains(where: { r in
                func all(_ t: [String]) -> Set<String> { Set(t.flatMap { s.pieces($0) }.map { LanguageText.bare($0.text) }) }
                let wrong = all(r.wrong), right = all(r.right.map(\.text))
                return wrong.subtracting(right).contains(g) && right.subtracting(wrong).contains(n)
            }) { return true }
            if !s.pack.hasSpaces { return g.contains(where: { n.contains($0) }) }
            // another form of the same word: vienes, vengas
            let u = LanguageTasks.plain(g), v = LanguageTasks.plain(n), most = max(u.count, v.count)
            return u.first == v.first && (most - LanguageTasks.distance(u, v)) * 10 >= most * 5 || u.first == v.first && most >= 4 && shared(Array(u), Array(v)) * 10 >= most * 6
        }
        let lost = gone.contains { g in !small.contains(g) && !new.contains { isAlike(g, $0) } }
        return LanguageRepair(said: said, better: better, parts: parts, mayMeanOther: lost && LanguageText.bare(said) != LanguageText.bare(better))
    }

    /// How many letters two words have in common, in order.
    private static func shared(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(repeating: 0, count: b.count + 1)
        for x in a { var last = 0; for j in b.indices { let up = row[j + 1]; row[j + 1] = x == b[j] ? last + 1 : max(up, row[j]); last = up } }
        return row[b.count]
    }

    // MARK: - tidying

    /// Without its thoughts, its fences and what it says before the answer.
    static func tidy(_ raw: String) -> String {
        var t = raw
        if let end = t.range(of: "</think>", options: .backwards) { t = String(t[end.upperBound...]) } else if t.contains("<think>") { return "" }
        t = t.replacingOccurrences(of: "```[a-z]*\\n?", with: "", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func unquoted(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        for (a, b) in [("\"", "\""), ("“", "”"), ("「", "」"), ("**", "**"), ("*", "*"), ("`", "`")] where t.hasPrefix(a) && t.hasSuffix(b) && t.count > a.count + b.count { t = String(t.dropFirst(a.count).dropLast(b.count)) }
        return t
    }

    /// The lines that are in the language: without "Here is your story:", a title in stars or a translation below.
    private static func own(_ text: String, _ s: LanguageStudy) -> String {
        let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let isApart = !s.pack.way.has("a"), last = lines.lastIndex { !$0.isEmpty }
        var out: [String] = []
        for (i, l) in lines.enumerated() where !l.isEmpty {
            let low = l.lowercased()
            if ["translation", "english:", "here is", "here's", "note:", "sure"].contains(where: { low.hasPrefix($0) || low.hasPrefix("**\($0)") }) { if out.isEmpty { continue } else { break } }
            // a title
            if l.hasPrefix("#") || out.isEmpty && i != last && [("**", "**"), ("《", "》")].contains(where: { l.hasPrefix($0.0) && l.hasSuffix($0.1) }) { continue }
            var x = unquoted(l)
            // "Story: …"
            if let c = x.firstIndex(where: { ":：".contains($0) }), x.distance(from: x.startIndex, to: c) < 16, ["story", "sentence", "answer", "corrected", "repaired", "故事"].contains(where: { x[..<c].lowercased().contains($0) }) { x = unquoted(String(x[x.index(after: c)...])) }
            if isApart {
                let letters = x.filter(\.isLetter)
                guard letters.filter(s.pack.way.has).count * 2 > letters.count else { continue }
            }
            out.append(x)
        }
        return out.joined(separator: "\n")
    }

    /// Readings in brackets go: they come from the dictionary, over the word that's tapped.
    private static func withoutReadings(_ text: String, _ s: LanguageStudy) -> String {
        guard s.pack.aid != nil, let find = try? NSRegularExpression(pattern: "\\s?[(（\\[]([^()（）\\[\\]]{1,80})[)）\\]]") else { return text }
        var out = text
        for m in find.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let all = Range(m.range, in: text), let inside = Range(m.range(at: 1), in: text), LanguageReading.looksLikeOne(String(text[inside]), s.pack) else { continue }
            out.replaceSubrange(all, with: "")
        }
        return out
    }

    private static func join(_ lines: [String], _ s: LanguageStudy) -> String { lines.joined(separator: s.pack.hasSpaces ? " " : "") }

    /// "word | meaning | kind", one row a line, however it's numbered.
    static func rows(_ text: String) -> [[String]] {
        text.components(separatedBy: "\n").map { l in
            let bare = l.replacingOccurrences(of: "^\\s*([-•*]|\\d+[.)])\\s+", with: "", options: .regularExpression)
            let by: (String) -> [String] = { x in bare.components(separatedBy: x) }
            let p = bare.contains("|") ? by("|") : bare.contains("｜") ? by("｜") : bare.contains(" – ") ? by(" – ") : bare.contains(" — ") ? by(" — ") : bare.contains(" - ") ? by(" - ") : by("\t")
            return p.map { unquoted($0) }.filter { !$0.isEmpty }
        }.filter { !$0.isEmpty }
    }

    private static func meanings(_ s: String) -> [String] { s.split(whereSeparator: { ",;/".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(3).map { $0 } }
}
