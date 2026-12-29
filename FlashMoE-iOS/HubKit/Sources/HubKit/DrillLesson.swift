/*
 * DrillLesson.swift — an audio lesson of three to five minutes from today's words and story: one host speaks the learner's
 * own language, the other the language they learn, with the text running along. Code writes the words, their meanings,
 * the examples and the story, all from the dictionary and from sentences people wrote, so it works without a model. With
 * one, the two also talk the story through; every line of that is checked, and what doesn't hold is left out.
 *
 *     var lesson = DrillLesson(words, story: story, study, sentences: book)!
 *     if let r = lesson.request(study) { lesson.talk(answer, study) }     // when there's a model
 *     for line in lesson.lines { for p in line.pieces { say(p.text, in: p.language) }; wait(line.gap) }
 */

import Foundation

public struct DrillLesson: Codable, Hashable, Sendable {
    /// Something said in one language: which voice says it goes by that.
    public struct Piece: Codable, Hashable, Sendable {
        public let text: String
        /// "en", "zh-Hans"
        public let language: String
        public init(_ text: String, _ language: String) { self.text = text; self.language = language }
    }
    public struct Line: Codable, Hashable, Sendable {
        /// 0 speaks the learner's own language, 1 the other.
        public let who: Int
        public let pieces: [Piece]
        /// Silence after it, in seconds: long where the learner is to say it.
        public let gap: Double
        public var text: String { pieces.map(\.text).joined(separator: " ") }
        public init(who: Int, _ pieces: [Piece], gap: Double = 0.4) { self.who = who; self.pieces = pieces; self.gap = gap }
    }
    public private(set) var lines: [Line] = []
    /// Of the example sentences, to be named on the page.
    public private(set) var sources: [Source] = []
    public struct Source: Codable, Hashable, Sendable { public let id: String, by: String }
    public let words: [LanguageItem]
    public let story: String?
    private var opening: [Line] = [], drill: [Line] = [], reading: [Line] = [], talked: [Line] = [], again: [Line] = [], closing: [Line] = []
    private let own: String, language: String

    public static let shortest = 180.0, longest = 300.0

    /// About how long it takes, with a voice that speaks slowly.
    public var seconds: Double { Self.seconds(lines) }
    static func seconds(_ l: [Line]) -> Double { l.reduce(0) { $0 + $1.gap + $1.pieces.reduce(0) { $0 + seconds($1) } } }
    static func seconds(_ p: Piece) -> Double {
        let wide = p.text.unicodeScalars.filter { $0.value >= 0x2E80 && $0.properties.isAlphabetic }.count
        return max(0.6, Double(wide) / 3.4 + Double(p.text.count - wide) / 14)
    }

    /// Nil: there are neither words nor a story. Its own lines are English: with another language of one's own there's no lesson yet.
    public init?(_ items: [LanguageItem], story: String? = nil, _ s: LanguageStudy, sentences: ReadingSentences? = nil, at now: Date = Date()) {
        guard s.own.hasPrefix("en") else { return nil }
        own = s.own; language = s.pack.id
        let text = story.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }, parts = text.map { Self.sentences($0, s) } ?? []
        self.story = parts.isEmpty ? nil : text
        // a word that needs an explanation isn't one for the ear
        let all = items.filter { $0.kind == .word }.compactMap { i in s.word(i) }.filter { DrillMeanings.isShort($0.meaning) }.prefix(8)
        words = all.map(\.item)
        guard !words.isEmpty || !parts.isEmpty else { return nil }
        let own = own, language = language
        func me(_ t: String) -> Piece { Piece(t, own) }
        func it(_ t: String) -> Piece { Piece(t, language) }
        func full(_ t: String) -> String { t.last.map { ".?!".contains($0) } ?? true ? t : t + "." }
        func meaning(_ w: LanguageWord) -> String { Self.forTheEar(w.meaning) }

        opening = [Line(who: 0, [me(words.isEmpty ? "Here is today's story." : parts.isEmpty ? "Here are today's words." : "Here are today's words, and a story with them.")])]
        var blocks: [[Line]] = []
        for w in all {
            var b = [Line(who: 1, [it(w.text)]), Line(who: 0, [me(full(meaning(w)))]), Line(who: 1, [it(w.text)], gap: w.text.count > 2 ? 3 : 2.4)]
            // one they can follow, by somebody who's named
            if let x = sentences?.find(w.text, s, most: 1, at: now).first, !x.meaning.isEmpty, x.text.count <= 18 {
                b += [Line(who: 1, [it(x.text)]), Line(who: 0, [me(x.meaning)]), Line(who: 1, [it(x.text)], gap: 0.8)]
                sources.append(Source(id: x.id, by: x.by))
            }
            blocks.append(b)
        }
        if !parts.isEmpty {
            reading = [Line(who: 0, [me("Now the story.")])] + parts.map { Line(who: 1, [it($0)], gap: 0.5) }
            // a second time, with the words that may be new told before the sentence they're in
            var told = Set(words)
            for p in parts {
                let new = s.seen(p).compactMap { x in x.word }.filter { !s.known($0.item, .meaning, at: now).isKnown && DrillMeanings.isShort($0.meaning) && !s.pack.small.contains($0.text) }.filter { told.insert($0.item).inserted }.prefix(2)
                again += new.map { Line(who: 0, [it($0.text), me(full(meaning($0)))]) } + [Line(who: 1, [it(p)], gap: 0.9)]
            }
            again.insert(Line(who: 0, [me("Once more, sentence by sentence.")]), at: 0)
        }
        // from the meaning to the word: time to say it, then it's heard
        for w in all { closing += [Line(who: 0, [me(meaning(w).prefix(1).uppercased() + meaning(w).dropFirst().trimmingCharacters(in: CharacterSet(charactersIn: ".?!")) + "?")], gap: 2.6), Line(who: 1, [it(w.text)], gap: 0.7)] }
        if !closing.isEmpty { closing.insert(Line(who: 0, [me("How do you say it?")]), at: 0) }
        // too much for five minutes: fewer examples first, from the end, then fewer words
        func total() -> Double { Self.seconds(opening + reading + closing + blocks.flatMap { $0 }) }
        for i in blocks.indices.reversed() where total() > Self.longest && blocks[i].count > 3 { blocks[i] = Array(blocks[i].prefix(3)) }
        while total() > Self.longest, blocks.count > 3 { blocks.removeLast(); closing.removeLast(2) }
        drill = blocks.flatMap { $0 }
        put()
    }

    private mutating func put() {
        let core = opening + drill + reading, long = Self.seconds(core + closing)
        lines = core
        if !talked.isEmpty, long + Self.seconds(talked) <= Self.longest { lines += talked }
        // the second time through is for when nobody talks about it, or when that was short
        if !again.isEmpty, lines.count == core.count || Self.seconds(lines + closing) < Self.shortest, Self.seconds(lines + closing + again) <= Self.longest { lines += again }
        lines += closing
        // still short: the words once more, and with only a few of them asked for once more at the end
        if Self.seconds(lines) < Self.shortest, !drill.isEmpty, Self.seconds(lines + drill) <= Self.longest { lines.insert(contentsOf: [Line(who: 0, [Piece("The words once more.", own)])] + drill, at: lines.count - closing.count) }
        if Self.seconds(lines) < Self.shortest, !closing.isEmpty, words.count > 1, Self.seconds(lines + closing) <= Self.longest {
            // the other way round, so it isn't the order that's remembered
            let pairs = stride(from: 1, to: closing.count - 1, by: 2).map { Array(closing[$0...($0 + 1)]) }
            lines += [Line(who: 0, [Piece("And once more.", own)])] + pairs.reversed().flatMap { $0 }
        }
    }

    /// A meaning as it's said: "to know, a fact" for "to know (a fact)", and nothing of the other language in it.
    static func forTheEar(_ m: String) -> String {
        func has(_ t: String) -> Bool { t.unicodeScalars.contains { $0.value >= 0x2E80 && $0.properties.isAlphabetic } }
        var out = "", rest = DrillPieces.short(m)[...]
        while let a = rest.firstIndex(of: "("), let b = rest[a...].firstIndex(of: ")") {
            out += rest[..<a].trimmingCharacters(in: .whitespaces)
            let inside = rest[rest.index(after: a)..<b]
            if !has(String(inside)) { out += (out.isEmpty ? "" : out.hasSuffix("?") ? " " : ", ") + inside }
            rest = rest[rest.index(after: b)...]
        }
        out += rest
        // "a sleep, as in 睡觉"
        return out.components(separatedBy: ", ").filter { !has($0) }.joined(separator: ", ")
    }

    // MARK: the talk about the story

    /// What a model is asked. Nil: there's no story, or no time for a talk.
    public func request(_ s: LanguageStudy) -> LanguageRequest? {
        guard let story, talked.isEmpty, Self.seconds(opening + drill + reading + closing) < Self.longest - 40 else { return nil }
        let n = s.pack.name
        let system = """
        You write a short conversation between two hosts for someone who is learning \(n). A speaks English. B speaks only \(n).
        - Every line is one turn and starts with "A:" or "B:". A turn is one or two short sentences.
        - A asks B about the story, in the order it happens, and says in English what B said. A never explains grammar and never says how a word is pronounced.
        - B answers with sentences of the story, or with short ones made only of its words.
        - When A uses a word of \(n), it stands between « and ».
        - Use only what's in the story. No greetings, no goodbyes, no names for each other, no \(s.pack.aid?.name ?? "respelling").
        Reply with the lines only.
        """
        return LanguageRequest(.teacher, system: system, "<story>\n\(story)\n</story>\nAbout 10 turns.", maxTokens: 700, temperature: 0.4, sentences: 1...24, source: story)
    }

    /// What it wrote. False: too little of it holds, and the lesson stays as it was.
    @discardableResult
    public mutating func talk(_ raw: String, _ s: LanguageStudy, at now: Date = Date()) -> Bool {
        guard let story else { return false }
        var script = TwoVoices.Script(turns: 14)
        let turns = script.take(LanguageAsking.tidy(raw), final: true)
        let had = Set(s.seen(story).compactMap { $0.piece.isWord ? $0.text : nil } + words.map(\.text))
        var out: [Line] = []
        for t in turns {
            if let l = t.who == 0 ? mine(t.text, s, had, now) : theirs(t.text, s, had, now) { out.append(l) }
            // a question whose answer is gone goes too
            else if t.who == 1, out.last?.who == 0, out.last!.text.hasSuffix("?") { out.removeLast() }
            if Self.seconds(out) > 90 { break }
        }
        while let l = out.last, l.who == 0, l.text.hasSuffix("?") { out.removeLast() }
        guard out.count >= 4, Set(out.map(\.who)).count == 2 else { return false }
        talked = out
        put()
        return lines.contains(out[0])
    }

    /// A line of the one who speaks the learner's language.
    private func mine(_ t: String, _ s: LanguageStudy, _ had: Set<String>, _ now: Date) -> Line? {
        let c = LanguageTeacher.check(t.replacingOccurrences(of: "[«»“”\"]", with: "|", options: .regularExpression).replacingOccurrences(of: "|", with: ""), s, at: now)
        guard c.untrue.isEmpty else { return nil }
        let pieces = Self.pieces(t, own: own, s)
        guard pieces.contains(where: { $0.language == own }) else { return nil }
        for (i, p) in pieces.enumerated() where p.language != own {
            guard isFrom(p.text, s, had) else { return nil }
            // "X means Y": only what the dictionary says too
            guard i + 1 < pieces.count, let r = pieces[i + 1].text.range(of: "^,? ?(means|is|was) ", options: .regularExpression) else { continue }
            let said = Set(LanguageTasks.tokens(String(pieces[i + 1].text[r.upperBound...].prefix { !".,;?!".contains($0) }))), right = Set(s.words.entries(p.text).flatMap(\.meanings).flatMap(LanguageTasks.tokens))
            guard !said.isEmpty, !right.isDisjoint(with: said) else { return nil }
        }
        return Line(who: 0, pieces)
    }
    /// A line of the other one: nothing else in it, and no word the story doesn't have.
    private func theirs(_ t: String, _ s: LanguageStudy, _ had: Set<String>, _ now: Date) -> Line? {
        let t = t.replacingOccurrences(of: "[«»]", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        guard s.isInLanguage(t), !Self.pieces(t, own: own, s).contains(where: { $0.language == own && $0.text.contains(where: \.isLetter) }), isFrom(t, s, had, orKnown: false) else { return nil }
        return Line(who: 1, [Piece(t, language)], gap: 0.6)
    }
    /// `orKnown`: a word they know will do too. Not where the story is told: 他去银行 is easy to follow and wrong when he went to the park.
    private func isFrom(_ t: String, _ s: LanguageStudy, _ had: Set<String>, orKnown: Bool = true) -> Bool {
        s.seen(t).allSatisfy { x in !x.piece.isWord || had.contains(x.text) || s.pack.small.contains(x.text) || orKnown && x.item.map { s.known($0).isKnown } ?? false }
    }

    /// A line in its languages: by «» and, where the scripts differ, by the script.
    static func pieces(_ t: String, own: String, _ s: LanguageStudy) -> [Piece] {
        var out: [Piece] = []
        func add(_ x: String, _ l: String) {
            let x = x.trimmingCharacters(in: .whitespaces)
            guard x.contains(where: { $0.isLetter || $0.isNumber }) else { if let last = out.popLast() { out.append(Piece(last.text + x, last.language)) }; return }
            if let last = out.last, last.language == l { out[out.count - 1] = Piece(last.text + (l == own || s.pack.hasSpaces ? " " : "") + x, l) } else { out.append(Piece(x, l)) }
        }
        var now = "", isIt = false
        func end() {
            defer { now = "" }
            if isIt { add(now, s.pack.id); return }
            let c = Array(now), other = LanguageScript.named(LanguagePack(code: own).script)
            var at = 0
            for r in LanguageText.stretches(now, s.pack, else: other) where s.pack.way.has(c[r.lowerBound]) { add(String(c[at..<r.lowerBound]), own); add(String(c[r]), s.pack.id); at = r.upperBound }
            add(String(c[at...]), own)
        }
        for ch in t { if ch == "«" { end(); isIt = true } else if ch == "»" { end(); isIt = false } else { now.append(ch) } }
        end()
        return out
    }

    static func sentences(_ t: String, _ s: LanguageStudy) -> [String] {
        var out: [String] = [], now = ""
        func end() { let x = now.trimmingCharacters(in: .whitespacesAndNewlines); now = ""; if x.contains(where: \.isLetter), s.isInLanguage(x) { out.append(x) } }
        for c in t {
            if !out.isEmpty || !now.isEmpty, "”’」』\"".contains(c), now.isEmpty { out[out.count - 1].append(c); continue }
            now.append(c)
            if "。！？!?.\n".contains(c) { end() }
        }
        end()
        return out
    }
}
