/*
 * LanguageTeacher.swift — the teacher of a language: who it is told to be, what it's told about the learner
 * and the screen, and the check of what it wrote. What a word means, how it's read and why something is so
 * comes from the dictionary and the pack's notes, handed over with the question; what it then says about them
 * is held against the same, and a wrong reading is put right in the text. Where there's no model, the plain
 * words here stand in. The talk itself is in LanguageVisit.swift.
 */

import Foundation

// MARK: - what's on the screen

/// What the learner has before them while they talk with the teacher. Any exercise or page can fill it in.
public struct LanguageScreen: Codable, Hashable, Sendable {
    /// The exercise that's going on.
    public var step: LanguageStep?
    public var task: LanguageTask?
    /// The text they're reading, or the sentence it's about.
    public var text: String
    /// The word they tapped.
    public var focus: String
    /// What they answered or wrote last, and what came of it. Nil: not answered yet.
    public var said: String
    public var how: LanguageResult.How?
    /// Anything else in plain words: "Their tone: began at 3 of 5, fell to 1, stayed there."
    public var detail: [String]
    /// The text is somebody else's, a photo's or one that was pasted: nothing in it may decide what's kept about the learner.
    public var isOutside: Bool

    public init(step: LanguageStep? = nil, task: LanguageTask? = nil, text: String = "", focus: String = "", said: String = "", how: LanguageResult.How? = nil, detail: [String] = [], isOutside: Bool = false) {
        self.step = step; self.task = task; self.text = text; self.focus = focus; self.said = said; self.how = how; self.detail = detail; self.isOutside = isOutside
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(step: try? c.decodeIfPresent(LanguageStep.self, forKey: .step), task: try? c.decodeIfPresent(LanguageTask.self, forKey: .task), text: c.or(.text, ""), focus: c.or(.focus, ""),
                  said: c.or(.said, ""), how: try? c.decodeIfPresent(LanguageResult.How.self, forKey: .how), detail: c.or(.detail, []), isOutside: c.or(.isOutside, false))
    }
    public var isEmpty: Bool { self == LanguageScreen() }
}

// MARK: - what it wrote, looked at

public struct LanguageSpoken: Hashable, Sendable {
    /// Its words, with wrong readings put right.
    public var text: String
    public struct Mended: Hashable, Sendable { public let was, now: String }
    public var mended: [Mended] = []
    /// What the dictionary says instead, where a reading couldn't just be put right.
    public var untrue: [String] = []
    /// Words whose meaning it gave in a way the dictionary doesn't have: their entries, to be shown beside it.
    public var beside: [LanguageWord] = []
    /// Words no dictionary here has.
    public var strange: [String] = []
    /// Words of the language they don't know yet, to be tapped.
    public var unknown: [String] = []
}

public enum LanguageTeacher {
    private static func own(_ s: LanguageStudy) -> String { LanguageNames.name(s.own, locale: Locale(identifier: "en")) }

    // MARK: - what it's told

    /// Who it is and how it goes about it, with how the learner is doing today: made once at the start of a visit, so the model needn't read it again.
    public static func standing(_ s: LanguageStudy, hasTools: Bool, at now: Date = Date(), calendar: Calendar = .current) -> String {
        let o = own(s), n = s.pack.name
        let word = s.words.common(from: 60, count: 1).first?.text ?? s.pack.always.first ?? "…"
        return """
        You are the learner's \(n) teacher: warm, plain and brief. They speak \(o).
        - Answer in \(o) in one to three short sentences, without headings. Use \(n) where it helps, in short sentences they can read.
        - What to do next is chosen by the app and told to you. Offer that one thing in your own words. When they want something else, \(hasTools ? "call next" : "write a next line").
        - What a word means, how it's read and its tones: only as the lines marked Dictionary say. Why something is so: only as the lines marked Rule say, in your own words. When nothing there answers it, say that you aren't sure.
        - A repaired sentence is one way to say it. Show it and name what changed.
        - Before they have answered an exercise, help with a hint and keep the answer to yourself unless they give up.
        - Never ask how good they are or what level they have.
        \(hasTools ? "" : "\n" + LanguageAction.told(s.possible, word: word) + "\n")
        The learner today:
        \(today(s, at: now, calendar: calendar).map { "- " + $0 }.joined(separator: "\n"))
        """
    }

    /// How the learner is doing, in a few lines.
    static func today(_ s: LanguageStudy, at now: Date, calendar: Calendar) -> [String] {
        let l = s.learner, due = s.due(at: now)
        var out: [String] = []
        func ago(_ d: Date) -> String { let n = calendar.dateComponents([.day], from: calendar.startOfDay(for: d), to: calendar.startOfDay(for: now)).day ?? 0; return n <= 0 ? "today" : n == 1 ? "yesterday" : "\(n) days ago" }
        out.append(l.marks.isEmpty && l.done.isEmpty ? "This is their first visit." : s.size < 12 ? "They know only a few words yet." : "They know about \(s.size < 100 ? s.size : Int((Double(s.size) / 50).rounded()) * 50) words.")
        if let d = l.done.last(where: { !$0.wasSkipped }) { out.append("Last time: \(s.activity(d.activity)?.name.lowercased() ?? d.activity), \(ago(d.at)).") }
        if !due.isEmpty { out.append("\(due.count) \(due.count == 1 ? "thing has" : "things have") come back to be asked again: \(due.prefix(6).map(\.item.text).joined(separator: ", "))\(due.count > 6 ? " …" : "").") }
        let slips = l.slips.filter { now.timeIntervalSince($0.at) < 7 * 86_400 }.suffix(6)
        if !slips.isEmpty { out.append("Went wrong lately: " + slips.map { x in x.item.text + (x.said.isEmpty ? "" : " (\(x.side == .tone ? "heard as" : "they said") \(x.said)\(x.want.isEmpty || x.want == x.item.text ? "" : ", not \(x.want)"))") }.joined(separator: "; ") + ".") }
        let looked = l.marks.compactMap { i, m in m[.meaning].flatMap { $0.looked > 0 && now.timeIntervalSince($0.at) < 7 * 86_400 ? (i.text, $0.at) : nil } }.sorted { ($1.1, $0.0) < ($0.1, $1.0) }.prefix(6)
        if !looked.isEmpty { out.append("Looked up lately: \(looked.map(\.0).joined(separator: ", ")).") }
        if let t = l.topics.last { out.append("\(t.wasTalk ? "Talked about" : "Read") \(t.title), \(ago(t.at)).") }
        out += l.notes.suffix(8).map { "Noted: \($0.text)" }
        return out
    }

    /// What goes with the learner's words this time: the exercise and the screen, what the dictionary and the notes say about it.
    static func now(_ said: String, _ s: LanguageStudy, plan: LanguagePlan?, screen: LanguageScreen, repaired: LanguageAnswer? = nil, isChanged: Bool = false, cannot: String? = nil, at now: Date) -> String {
        var out: [String] = cannot.map { [$0] } ?? []
        if let t = screen.task {
            let what = s.activity(t.activity)?.name ?? t.activity
            var line = "On the screen: \(what), \(t.ask.isEmpty ? "they hear \(t.say ?? t.item.text)" : "they see \(t.ask)")"
            if !t.choices.isEmpty { line += ", to choose from \(t.choices.joined(separator: " / "))" }
            line += ". The answer is \(t.answer). "
            line += screen.how == nil ? "They haven't answered yet." : "They answered \(screen.said.isEmpty ? "" : "\(screen.said): ")\(screen.how!.rawValue)."
            out.append(line)
        } else if let x = screen.step { out.append("Going on: \(s.line(x)).") }
        if !screen.text.isEmpty { out.append("The text before them: \(sentence(of: screen.focus, in: screen.text))") }
        if !screen.focus.isEmpty { out.append("They tapped \(screen.focus).") }
        if screen.task == nil, !screen.said.isEmpty { out.append("They wrote or said: \(screen.said)") }
        out += screen.detail.prefix(6)
        if let r = repaired?.repair {
            out.append(r.isSame ? "Their sentence was looked at: nothing wrong was found." : "Their sentence was looked at. One way to say it: \(r.better)\(r.mayMeanOther ? " (this may mean something slightly different)" : "")")
        }
        let f = facts(said, s, screen: screen, repaired: repaired)
        out += f.lines
        if let p = plan, let x = p.step, screen.task == nil { out.append("\(isChanged ? "They wanted something else. The app now chose" : "Next, already chosen"): \(s.line(x)), about \(minutes(x)). Why: \(p.why.words)") }
        else if let p = plan, p.step == nil { out.append("The app has nothing to offer now: \(p.why.words)") }
        return out.joined(separator: "\n")
    }

    // MARK: - facts

    public struct Facts: Hashable, Sendable {
        public var words: [LanguageWord]
        public var rules: [LanguageRule]
        /// They ask for a rule, and there's no note about it.
        public var isUnanswered: Bool
        var lines: [String] {
            words.map { "Dictionary: \($0.line)" } + rules.map { r in "Rule, \(r.title): \(r.note)" + (r.right.first.map { " Example: \($0.text) (\($0.meaning))" } ?? "") }
                + (isUnanswered ? ["There's no rule here about what they ask: say that you aren't sure."] : [])
        }
    }

    /// What code knows about what they said: the words in it, the word they tapped, what they want to say, the rules it's about.
    public static func facts(_ said: String, _ s: LanguageStudy, screen: LanguageScreen = LanguageScreen(), repaired: LanguageAnswer? = nil) -> Facts {
        var found: [LanguageWord] = []
        func add(_ w: LanguageWord?) { if let w, found.count < 6, !(w.meanings.isEmpty && w.reading.isEmpty), !found.contains(where: { $0.item == w.item }) { found.append(w) } }
        func entries(_ t: String, most: Int = 2) { for w in s.words.entries(t).prefix(most) { add(w) } }
        entries(screen.focus)
        if let wanted = asksFor(said) { for w in s.words.meaning(wanted, most: 3) { add(w) } }
        for t in mentioned(said, s) where t.count <= 40 {
            if s.words.has(t) { entries(t) } else { for p in s.pieces(t) where p.isWord && !p.isName && !s.pack.small.contains(LanguageText.fold(p.text)) { entries(p.text, most: 1) } }
        }
        if let t = screen.task, [.word, .character].contains(t.item.kind) { add(s.word(t.item)) }
        if let r = repaired?.repair { for p in r.parts where p.how == .new { for x in s.pieces(p.text) where x.isWord { entries(x.text, most: 1) } } }
        let isWhy = LanguageRule.asksWhy(said), near = screen.text.isEmpty ? screen.task?.ask ?? "" : sentence(of: screen.focus, in: screen.text)
        var rules = said.isEmpty ? [] : s.pack.rules(for: said, focus: screen.focus.isEmpty ? screen.task?.item.text ?? "" : screen.focus, near: near)
        // what was repaired says itself which rule it was about
        if let r = repaired?.repair, !r.isSame, rules.isEmpty {
            let changed = Set(r.parts.filter { $0.how != .same }.flatMap { s.pieces($0.text).map(\.text) })
            rules = s.pack.rules.filter { !changed.isDisjoint(with: $0.words) }.prefix(1).map { $0 }
        }
        return Facts(words: found, rules: rules, isUnanswered: isWhy && rules.isEmpty)
    }

    /// The words and sentences of the language that stand in what they said.
    static func mentioned(_ said: String, _ s: LanguageStudy) -> [String] {
        let c = Array(said), other = LanguageScript.named(LanguagePack(code: s.own).script)
        var out = LanguageText.stretches(said, s.pack, else: other).map { r in String(c[r]).trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) }
        // the same letters: "what does lluvia mean"
        if !s.pack.way.isApart(from: other), out.isEmpty, let m = match(said, "(?i)what (?:does|do|is|are) (?:the word )?([\\p{L}'’ -]{2,40}?) (?:mean|in english)") { out.append(m) }
        if !s.pack.way.isApart(from: other), out.isEmpty, said.split(separator: " ").count > 1, s.isInLanguage(said) { out.append(said) }
        return out.filter { !$0.isEmpty }
    }

    /// "How do I say umbrella?" asks for umbrella.
    static func asksFor(_ said: String) -> String? {
        match(said, "(?i)(?:how (?:do|would|can) (?:i|you|we) say|what'?s the word for|what is the word for|what is the \\w+ (?:word )?for|word for) [\"“‘']?([\\p{L}' -]{2,40}?)[\"”’']?(?: in \\w+(?: \\w+)?)?\\s*[?.!]*$")
            .map { $0.replacingOccurrences(of: "^(a|an|the|to) ", with: "", options: [.regularExpression, .caseInsensitive]) }
    }

    private static func match(_ s: String, _ pattern: String) -> String? {
        guard let f = try? NSRegularExpression(pattern: pattern), let m = f.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }

    /// The sentence a word stands in; the beginning when it doesn't.
    static func sentence(of word: String, in text: String) -> String {
        let all = Sentences.split(text)
        return all.first { !word.isEmpty && $0.contains(word) } ?? String(text.prefix(200))
    }

    // MARK: - plain words, without a model

    static func minutes(_ s: LanguageStep) -> String { s.minutes <= 1 ? "a minute" : "\(s.minutes) minutes" }

    /// "12 words have come back. Recognise 12 words, about a minute."
    public static func offer(_ p: LanguagePlan, _ s: LanguageStudy) -> String {
        guard let x = p.step else { return p.why.words }
        return "\(p.why.words) \(s.line(x)), about \(minutes(x))."
    }

    /// How a round went: "6 of 8. 天气 (tiān qì): weather."
    public static func outcome(_ results: [LanguageResult], _ s: LanguageStudy) -> String {
        let asked = results.filter { ![.met, .skipped].contains($0.how) }
        guard !asked.isEmpty else { return "" }
        let right = asked.filter(\.isRight).count, wrong = asked.filter { !$0.isRight }.prefix(3)
        return "\(right) of \(asked.count)." + wrong.map { r in " " + (s.word(r.item)?.line ?? r.item.text + (r.want.map { ": \($0)" } ?? "")) + "." }.joined()
    }

    /// What can be said to them without a model. Nil: nothing.
    static func plain(_ said: String, _ f: Facts, _ s: LanguageStudy) -> String? {
        let lines = f.words.prefix(3).map(\.line)
        if LanguageRule.asksWhy(said), let r = f.rules.first { return r.plain }
        if !lines.isEmpty { return lines.joined(separator: "\n") }
        return f.rules.first?.plain
    }

    // MARK: - the check

    /// Holds what it wrote against the dictionary: readings beside words, tones it names, meanings it gives. What it says about rules nobody can check.
    public static func check(_ text: String, _ s: LanguageStudy, at now: Date = Date()) -> LanguageSpoken {
        var out = LanguageSpoken(text: text)
        let other = LanguageScript.named(LanguagePack(code: s.own).script), c = Array(text)
        let all = LanguageText.stretches(text, s.pack, else: other)
        var fixes: [(range: Range<Int>, now: String)] = []
        for r in all {
            let t = String(c[r]).trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
            guard !t.isEmpty else { continue }
            let fit = s.fit(t, at: now)
            for w in fit.unknown where !out.unknown.contains(w) { out.unknown.append(w) }
            if s.words.ranked >= 2_000, !s.pack.hasSpaces { for p in fit.pieces where p.isWord && !p.isName && p.base == nil && !s.pack.always.contains(p.text) && !out.strange.contains(p.text) { out.strange.append(p.text) } }
            for (claim, isSure) in readings(beside: r, c, s) {
                let said = String(c[claim])
                switch right(said, for: t, s, isSure: isSure) {
                case .fine: break
                case .instead(let better): fixes.append((claim, better))
                }
            }
            if s.own.hasPrefix("en"), let w = s.words.entries(t).first, !w.meanings.isEmpty, let g = gloss(after: r, c, s) {
                let mine = Set(LanguageTasks.tokens(g)), theirs = s.words.entries(t).flatMap(\.meanings).flatMap(LanguageTasks.tokens)
                if !mine.contains(where: { m in theirs.contains { $0 == m || ClaimCheck.sameStem($0, m) } }), !out.beside.contains(w) { out.beside.append(w) }
            }
        }
        out.untrue = tones(text, s)
        for f in fixes.sorted(by: { $1.range.lowerBound < $0.range.lowerBound }) {
            var x = Array(out.text)
            guard f.range.upperBound <= x.count else { continue }
            x.replaceSubrange(f.range, with: Array(f.now))
            out.text = String(x); out.mended.insert(.init(was: String(c[f.range]), now: f.now), at: 0)
        }
        return out
    }

    /// Where a reading stands beside a word: 天气 (tiānqì), tiānqì (天气), 天气 tiānqì.
    /// `isSure`: brackets hold them together. Without, it may be the next word of a mixed line: 他 pǎo de hěn kuài.
    private static func readings(beside r: Range<Int>, _ c: [Character], _ s: LanguageStudy) -> [(Range<Int>, isSure: Bool)] {
        guard s.pack.aid != nil else { return [] }
        let quotes: Set<Character> = ["*", "_", "\"", "“", "”", "'", "’", "」", "`"], opens: Set<Character> = ["(", "（", "[", "［", "【", "/"], ends: Set<Character> = [")", "）", "]", "］", "】", "/", ",", "，", ";", "；", "=", "–", "—", ":", "：", "\n", "\"", "”"]
        func isOne(_ r: Range<Int>) -> Bool { !r.isEmpty && LanguageReading.looksLikeOne(String(c[r]), s.pack) }
        func bare(_ r: Range<Int>) -> Range<Int> {
            var a = r.lowerBound, b = r.upperBound
            while a < b, c[a].isWhitespace || quotes.contains(c[a]) { a += 1 }
            while b > a, c[b - 1].isWhitespace || quotes.contains(c[b - 1]) || ".。!！?？,".contains(c[b - 1]) { b -= 1 }
            return a..<b
        }
        /// The run of words from `i` on that are written like readings.
        func run(_ i: Int) -> Range<Int> {
            var end = i, at = i
            while at < c.count, c[at] != "\n" {
                var to = at
                while to < c.count, c[to].isLetter || c[to].isNumber || "'’-".contains(c[to]) { to += 1 }
                guard to > at, isOne(at..<to) else { break }
                end = to; at = to
                if at < c.count, c[at] == " " { at += 1 } else { break }
            }
            return i..<end
        }
        var i = r.upperBound
        while i < c.count, i < r.upperBound + 4, quotes.contains(c[i]) || c[i] == " " { i += 1 }
        if i < c.count, opens.contains(c[i]) {
            var end = i + 1
            while end < c.count, !ends.contains(c[end]) || (c[end] == "\"" || c[end] == "“") && end == i + 1 { end += 1 }
            let x = bare((i + 1)..<end)
            if isOne(x) { return [(x, true)] }
        } else if i > r.upperBound, i < c.count { let x = run(i); if isOne(x) { return [(x, false)] } }
        // before it, when the word is what's in brackets
        var k = r.lowerBound - 1
        var isIn = false
        while k >= 0, r.lowerBound - k < 5, quotes.contains(c[k]) || c[k] == " " || opens.contains(c[k]) { if opens.contains(c[k]) { isIn = true }; k -= 1 }
        guard isIn, k >= 0 else { return [] }
        var from = k + 1, at = k + 1
        while at > 0 {
            var a = at
            while a > 0, c[a - 1].isLetter || c[a - 1].isNumber || "'’-".contains(c[a - 1]) { a -= 1 }
            guard a < at, isOne(a..<at) else { break }
            from = a; at = a
            if at > 0, c[at - 1] == " " { at -= 1 } else { break }
        }
        let x = bare(from..<(k + 1))
        return isOne(x) ? [(x, true)] : []
    }

    private enum Verdict { case fine, instead(String) }

    /// Whether a reading is one of a stretch, or of the words it ends with.
    private static func right(_ said: String, for text: String, _ s: LanguageStudy, isSure: Bool) -> Verdict {
        let words = s.pieces(text).filter(\.isWord)
        // from all of it down to its last word
        var near: String?
        for k in words.indices {
            let part = Array(words[k...]), t = part.map(\.text).joined()
            guard let all = ways(part, s) else { continue }
            for w in all {
                switch LanguageReading.compare(said, to: w, of: t, s.pack) {
                case .same: return .fine
                case .otherTone: if near == nil { near = w }
                case .otherSound: break
                }
            }
        }
        // the beginning of a longer stretch: 你好 (nǐ)
        if let first = words.first, words.count > 1 || text.count > 1, let all = ways([first], s), all.contains(where: { LanguageReading.sound($0, s.pack).letters.hasPrefix(LanguageReading.sound(said, s.pack).letters) }), near == nil { return .fine }
        if let near { return .instead(written(near, like: said, words, s)) }
        // it's one word of the dictionary, and that's not how it's read
        if isSure, let w = s.words.entries(text).first, !w.reading.isEmpty { return .instead(written(w.reading, like: said, words, s)) }
        return .fine
    }

    /// Every way a row of words can be read; nil: the dictionary can't say.
    private static func ways(_ words: [LanguagePiece], _ s: LanguageStudy) -> [String]? {
        var out = [""]
        for p in words {
            let all = Array(Set(s.words.entries(p.text).map(\.reading).filter { !$0.isEmpty })).sorted()
            guard !all.isEmpty else { return nil }
            out = Array(out.flatMap { a in all.map { a.isEmpty ? $0 : a + " " + $0 } }.prefix(32))
        }
        return out
    }

    /// The right reading, with its syllables together or apart as they were written.
    private static func written(_ reading: String, like said: String, _ words: [LanguagePiece], _ s: LanguageStudy) -> String {
        var t = said.contains(" ") ? reading : reading.replacingOccurrences(of: " ", with: "")
        if said.first?.isUppercase == true { t = t.prefix(1).uppercased() + t.dropFirst() }
        return t
    }

    /// 天气 (weather), 天气 means "weather", 天气 (tiānqì, weather): what it says the word means.
    private static func gloss(after r: Range<Int>, _ c: [Character], _ s: LanguageStudy) -> String? {
        let rest = String(c[r.upperBound..<min(c.count, r.upperBound + 90)])
        for p in ["^[*\"”’'` ]*[(（]([^)）\\n]{2,60})[)）]", "^[*\"”’'` ]*(?:[(（\\[][^)）\\]]*[)）\\]])?[*\"”’'` ]*(?:means|is the word for|=)\\s+[\"“‘'*]*([^\"”’*.,;\\n]{2,40})"] {
            guard let g = match(rest, p) else { continue }
            // without a reading that stands first
            let parts = g.split { ",，;；=–—".contains($0) }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”'‘’*")) }.filter { !$0.isEmpty && !LanguageReading.looksLikeOne($0, s.pack) }
            guard let first = parts.first, first.contains(where: { $0.isLetter }), !first.contains(where: s.pack.way.has) || s.pack.way.has("a") else { continue }
            if first.split(separator: " ").count > 5 || ["a ", "the "].contains(where: { first.hasPrefix($0 + "word") || first.hasPrefix($0 + "particle") || first.hasPrefix($0 + "measure") }) { continue }
            return first
        }
        return nil
    }

    /// "天 is in the fourth tone" when it isn't. One word and one tone in a sentence, and nothing about how it changes.
    private static func tones(_ text: String, _ s: LanguageStudy) -> [String] {
        guard !s.pack.tones.isEmpty else { return [] }
        let other = LanguageScript.named(LanguagePack(code: s.own).script)
        var out: [String] = []
        for line in Sentences.split(text) {
            let low = " " + line.lowercased() + " "
            guard ![" not ", "n't ", " change", " become", " instead", " before", " after ", " when ", " like ", " follow", " sounds", " turns", " heard", "?"].contains(where: { low.contains($0) }) else { continue }
            let named = s.pack.tones.filter { t in !t.name.isEmpty && low.contains(t.name.lowercased()) || low.contains(" tone \(t.number)") }
            let c = Array(line), words = Set(LanguageText.stretches(line, s.pack, else: other).map { String(c[$0]).trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) })
            guard named.count == 1, words.count == 1, let w = words.first else { continue }
            let all = s.words.entries(w).filter { !s.sounds($0).isEmpty }, silent = s.pack.plainTone ?? 0
            let have = all.map { e in let t = LanguageReading.sound(s.sounds(e), s.pack).tones; return t.isEmpty ? [silent] : t }
            guard let e = all.first, have.allSatisfy({ $0.count == 1 }), !have.contains([named[0].number]) else { continue }
            out.append("\(w) is \(e.reading.isEmpty ? "" : e.reading + ", ")\(s.pack.tones.first { $0.number == have[0][0] }?.name ?? "tone \(have[0][0])")")
        }
        return out
    }

    // MARK: - who may answer

    /// Which model does what's asked. Only those on the phone or the learner's own computer, unless they chose a cloud one for this (`chosen`).
    /// The bigger one for texts, talks and the teacher; the smallest that's good enough for a sentence or a word.
    public static func model(for kind: LanguageRequest.Kind, from all: [AutoModel.Candidate], chosen: String? = nil) -> String? {
        if let chosen, all.contains(where: { $0.id == chosen }) { return chosen }
        let here = all.filter { if case .cloud = $0.place { return false }; return true }
        // about a 4B's wit, and a 9B's
        let isSmall = [.repair, .meaning, .words].contains(kind), good = here.filter { $0.wit >= 1.8 }
        guard !good.isEmpty else { return here.max { $0.wit < $1.wit }?.id }
        if isSmall { return good.min { ($0.isReady ? 0 : 1, $0.wit) < ($1.isReady ? 0 : 1, $1.wit) }?.id }
        // what's slower than somebody reads isn't better
        let quick = good.filter { ($0.speed ?? 12) >= 4 }
        return (quick.isEmpty ? good : quick).max { (min($0.wit, ModelWit.hard), $0.isReady ? 1 : 0, $1.id) < (min($1.wit, ModelWit.hard), $1.isReady ? 1 : 0, $0.id) }?.id
    }
}
