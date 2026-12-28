/*
 * Quiz.swift — questions about something you read, and when the ones you missed come back.
 *
 * A model writes the questions; the code here checks them. Every question stands on one
 * sentence of the text, and one whose sentence isn't in the text, or whose answer isn't in that
 * sentence, is thrown out. A question you get right is done. One you miss comes back the next
 * day, then after three days, a week and three weeks, one step for each time it's right, and
 * starts over when it's missed again.
 */

import Foundation

// MARK: - when it comes back

public struct Recall: Codable, Equatable, Hashable, Sendable {
    /// Days until it's asked again: the first after it was missed, the next each time it was right.
    public static let steps = [1, 3, 7, 21]

    /// Which of the steps it's on; nil: it isn't coming back.
    public private(set) var step: Int?
    public private(set) var due: Date?
    /// When it was last asked, and how that went.
    public private(set) var asked: Date?
    public private(set) var wasRight: Bool?

    public init() {}

    public func isDue(_ now: Date = Date()) -> Bool { due.map { $0 <= now } ?? false }

    /// After an answer. Going over it before it's due is only practice: right changes nothing,
    /// wrong still starts it over.
    public func answered(_ right: Bool, at now: Date = Date(), calendar: Calendar = .current) -> Recall {
        var r = self
        r.asked = now
        r.wasRight = right
        if !right { r.step = 0 }
        else if let s = step {
            guard isDue(now) else { return r }
            r.step = s + 1 < Self.steps.count ? s + 1 : nil
        }
        r.due = r.step.flatMap { calendar.date(byAdding: .day, value: Self.steps[$0], to: calendar.startOfDay(for: now)) }
        return r
    }
}

// MARK: - a quiz

public struct QuizQuestion: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var ask: String
    public var answer: String
    /// Wrong answers to choose between; empty: it's answered in words.
    public var others: [String]
    /// The sentence of the text the answer is in, as it stands there.
    public var source: String
    public var recall: Recall

    public init(id: UUID = UUID(), ask: String, answer: String, others: [String] = [], source: String, recall: Recall = Recall()) {
        self.id = id; self.ask = ask; self.answer = answer; self.others = others; self.source = source; self.recall = recall
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        ask = try c.decode(String.self, forKey: .ask)
        answer = try c.decode(String.self, forKey: .answer)
        others = (try? c.decodeIfPresent([String].self, forKey: .others)) ?? []
        source = (try? c.decodeIfPresent(String.self, forKey: .source)) ?? ""
        recall = (try? c.decodeIfPresent(Recall.self, forKey: .recall)) ?? Recall()
    }

    /// The right one among the wrong ones, in any order.
    public func choices<R: RandomNumberGenerator>(using r: inout R) -> [String] { others.isEmpty ? [] : (others + [answer]).shuffled(using: &r) }
}

public struct Quiz: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var made: Date
    public var questions: [QuizQuestion]
    /// What it's about is only for a model on the phone or the owner's computer, and so are the answers.
    public var stays: Bool
    /// The chat it's from; nil: a file or a recording outside of one.
    public var chat: UUID?

    public init(id: UUID = UUID(), title: String, made: Date = Date(), questions: [QuizQuestion], stays: Bool = false, chat: UUID? = nil) {
        self.id = id; self.title = title; self.made = made; self.questions = questions; self.stays = stays; self.chat = chat
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "Quiz"
        made = (try? c.decodeIfPresent(Date.self, forKey: .made)) ?? Date()
        // one that can't be read is left out, not the whole quiz
        questions = try c.decodeIfPresent([Kept<QuizQuestion>].self, forKey: .questions)?.compactMap(\.value) ?? []
        // not known: it stays
        stays = (try? c.decodeIfPresent(Bool.self, forKey: .stays)) ?? true
        chat = try? c.decodeIfPresent(UUID.self, forKey: .chat)
    }

    public func due(_ now: Date = Date()) -> [QuizQuestion] { questions.filter { $0.recall.isDue(now) } }

    /// What to ask when it's opened: what's come back and what was never asked; when there's
    /// neither, all of it once more.
    public func next(_ now: Date = Date()) -> [QuizQuestion] {
        let open = questions.filter { $0.recall.isDue(now) || $0.recall.asked == nil }
        return open.isEmpty ? questions : open
    }

    /// "8 questions", "2 to go over", "3 of 8 left".
    public func line(_ now: Date = Date()) -> String {
        let back = due(now).count, new = questions.filter { $0.recall.asked == nil }.count
        if back > 0 { return "\(back) to go over" }
        if new > 0, new < questions.count { return "\(new) of \(questions.count) left" }
        return questions.count == 1 ? "1 question" : "\(questions.count) questions"
    }
}

/// One question of one quiz.
public struct QuizSpot: Hashable, Sendable {
    public var quiz: UUID, question: UUID
    public init(quiz: UUID, question: UUID) { self.quiz = quiz; self.question = question }
}

/// One of a list on disk. What can't be read is nil, so the others still come back.
struct Kept<T: Decodable>: Decodable {
    let value: T?
    init(from d: Decoder) throws { value = try? T(from: d) }
}

public enum Quizzes {
    /// What was saved, without the ones that can't be read.
    public static func read(_ d: Data) throws -> [Quiz] { try JSONDecoder().decode([Kept<Quiz>].self, from: d).compactMap(\.value) }

    /// The chat they're from was sealed: from now on only a model on the phone or the owner's computer reads them.
    public static func keepHere(_ all: [Quiz], from chat: UUID) -> [Quiz] {
        all.map { z in
            var z = z
            if z.chat == chat { z.stays = true }
            return z
        }
    }

    /// Everything that's come back, the longest waiting first.
    public static func due(_ all: [Quiz], now: Date = Date(), most: Int = 20) -> [QuizSpot] {
        let found = all.flatMap { z in z.questions.filter { $0.recall.isDue(now) }.map { (spot: QuizSpot(quiz: z.id, question: $0.id), due: $0.recall.due ?? now) } }
        return found.enumerated().sorted { ($0.element.due, $0.offset) < ($1.element.due, $1.offset) }.prefix(most).map(\.element.spot)
    }

    public struct Reminder: Equatable, Sendable {
        public var at: Date
        public var count: Int
    }

    /// When to say that questions are back: at most once a day, and only on a day some come back.
    /// `minutes`: after midnight.
    public static func reminders(_ all: [Quiz], from now: Date = Date(), at minutes: Int = 18 * 60, days: Int = 30, calendar: Calendar = .current) -> [Reminder] {
        let dues = all.flatMap(\.questions).compactMap(\.recall.due), today = calendar.startOfDay(for: now)
        return (0..<days).compactMap { n in
            guard let day = calendar.date(byAdding: .day, value: n, to: today), let next = calendar.date(byAdding: .day, value: 1, to: day),
                  let at = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day), at > now,
                  dues.contains(where: { $0 >= day && $0 < next }) else { return nil }
            return Reminder(at: at, count: dues.filter { $0 < next }.count)
        }
    }
}

// MARK: - the text it's about

public enum QuizText {
    /// A reply without its marks: no code, tables' lines, stars, link addresses or list of sources.
    public static func plain(_ markdown: String) -> String {
        var out: [String] = [], isCode = false
        for raw in InReply.apart(markdown).words.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") { isCode.toggle(); continue }
            if isCode || line.isEmpty { continue }
            var s = line
            if s.allSatisfy({ "|-: =*_".contains($0) }) { continue }   // a rule, or the line under a table's head
            if s.hasPrefix("|") { s = s.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ") }
            if s.hasPrefix("#"), s.drop(while: { "# ".contains($0) }).lowercased() == "sources" { break }
            s = s.replacingOccurrences(of: "^(#{1,6}|>|[-*+•]|\\d{1,3}[.)])\\s+", with: "", options: .regularExpression)
            s = s.replacingOccurrences(of: "\\s*\\[\\d+\\]\\([^)]*\\)", with: "", options: .regularExpression)   // a source's number
            s = s.replacingOccurrences(of: "!?\\[([^\\]]*)\\]\\([^)]*\\)", with: "$1", options: .regularExpression)
            s = s.replacingOccurrences(of: "\\[\\d+(, ?\\d+)*\\]", with: "", options: .regularExpression)
            s = s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "").replacingOccurrences(of: "`", with: "")
            s = s.replacingOccurrences(of: "(?<![\\w*])\\*(?=\\S)([^*]+)(?<=\\S)\\*(?![\\w*])", with: "$1", options: .regularExpression)
            s = s.trimmingCharacters(in: .whitespaces)
            if !s.isEmpty { out.append(s) }
        }
        return out.joined(separator: "\n")
    }

    /// A page's lines put back together: they were broken because the paper was that wide.
    public static func unwrapped(_ text: String) -> String {
        var out: [String] = [], goesOn = false
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { goesOn = false; continue }
            let isItem = line.range(of: "^([-*+•]|\\d{1,3}[.)])\\s", options: .regularExpression) != nil
            if goesOn, !isItem, let before = out.last {
                let splits = before.hasSuffix("-") && before.dropLast().last?.isLetter == true && line.first?.isLowercase == true
                out[out.count - 1] = splits ? String(before.dropLast()) + line : before + " " + line
            } else { out.append(line) }
            goesOn = line.count >= 40 && !(line.last.map { ".!?:;。！？".contains($0) } ?? true)
        }
        return out.joined(separator: "\n")
    }

    /// The sentences a model is shown: all of them, or stretches from the whole length of a text
    /// that's longer than `limit` characters. Only ones that say something.
    public static func sentences(_ text: String, limit: Int) -> [String] {
        let all = Sentences.split(text).filter(says)
        let size = all.reduce(0) { $0 + $1.count + 6 }
        guard size > limit, limit > 0 else { return all }
        let run = 8, runs = (all.count + run - 1) / run
        let each = max(1, size / runs), fit = max(1, limit / each)
        var out: [String] = [], used = 0, last = -1
        for n in 0..<min(fit, runs) {
            let at = min(fit, runs) == 1 ? 0 : n * (runs - 1) / (min(fit, runs) - 1)
            guard at > last else { continue }
            last = at
            for s in all[(at * run)..<min(all.count, (at + 1) * run)] {
                guard used + s.count + 6 <= limit else { return out }
                out.append(s); used += s.count + 6
            }
        }
        return out
    }

    /// Long enough to ask something about, and not a question itself.
    private static func says(_ s: String) -> Bool {
        let words = s.split(separator: " ").count
        return (words >= 4 || (words == 1 && s.count >= 8 && !s.allSatisfy(\.isASCII))) && !s.hasSuffix("?") && !s.hasSuffix("？") && s.contains(where: \.isLetter)
    }

    /// How many questions a text is good for.
    public static func count(_ sentences: Int) -> Int { max(1, min(8, (sentences + 1) / 2)) }
}

// MARK: - writing the questions

public enum QuizWriting {
    public static let system = """
    You write quiz questions that check whether someone understood and remembers a text. Its sentences are numbered.
    Ask about what matters in it, each question about something else. A question must make sense to someone who doesn't have the text in front of them, and must not give its answer away. No yes-or-no questions.
    Write each question as these lines and nothing else, in the language of the text:
    Q: the question
    A: the right answer in a few words, as the sentence says it
    N: a wrong answer that sounds possible
    N: another one
    N: another one
    S: the number of the sentence the answer is in
    """

    public static func prompt(title: String, sentences: [String], count: Int) -> String {
        "Text: \(title)\n\n\(Sentences.numbered(sentences))\n\nWrite \(count) question\(count == 1 ? "" : "s")."
    }

    /// What came back, checked against the text. `sentences`: the ones the model was shown;
    /// `text`: all of it, for a sentence it copied instead of numbering.
    public static func read(_ reply: String, sentences: [String], text: String = "", most: Int = 8) -> [QuizQuestion] {
        var found: [QuizQuestion] = []
        for d in drafts(reply) {
            guard found.count < most, let q = check(d, sentences, text) else { continue }
            guard !found.contains(where: { fold($0.ask) == fold(q.ask) || $0.source == q.source && fold($0.answer) == fold(q.answer) }) else { continue }
            found.append(q)
        }
        return found
    }

    struct Draft { var ask = "", answer = "", others: [String] = [], source = "" }

    static func drafts(_ reply: String) -> [Draft] {
        var out: [Draft] = [], now = Draft()
        func done() { if !now.ask.isEmpty { out.append(now) }; now = Draft() }
        for raw in reply.split(whereSeparator: \.isNewline) {
            let line = raw.drop { $0.isWhitespace || "-*•#`>".contains($0) }
            guard let colon = line.firstIndex(where: { $0 == ":" || $0 == "：" }) else { continue }
            let head = line[..<colon].uppercased().filter(\.isLetter)
            let rest = line[line.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: " *`").union(.whitespaces))
            switch head {
            case "Q", "QUESTION": done(); now.ask = rest
            case "A", "ANSWER": now.answer = rest
            case "N", "NO", "WRONG": if !rest.isEmpty { now.others.append(rest) }
            case "S", "SENTENCE", "SOURCE": now.source = rest
            default: continue
            }
        }
        done()
        return out
    }

    /// The question with its sentence, or nil when the text doesn't bear it out.
    private static func check(_ d: Draft, _ sentences: [String], _ text: String) -> QuizQuestion? {
        guard (6...300).contains(d.ask.count), (1...200).contains(d.answer.count), let source = source(d, sentences, text) else { return nil }
        let ask = fold(d.ask), answer = fold(d.answer)
        guard !answer.isEmpty, answer.count < 3 || !" \(ask) ".contains(" \(answer) ") else { return nil }
        var others: [String] = []
        for o in d.others where !fold(o).isEmpty && fold(o) != answer && !others.contains(where: { fold($0) == fold(o) }) { others.append(o) }
        return QuizQuestion(ask: d.ask, answer: d.answer, others: others.count < 2 ? [] : Array(others.prefix(3)), source: source)
    }

    /// The sentence it names, if the answer is in it; a model that counts badly often means the
    /// one before or after.
    private static func source(_ d: Draft, _ sentences: [String], _ text: String) -> String? {
        let digits = d.source.drop { !$0.isNumber }.prefix { $0.isNumber }, isNumber = d.source.count <= 16
        if isNumber, let n = Int(digits) {
            return [n - 1, n - 2, n].first { sentences.indices.contains($0) && isIn(d.answer, sentences[$0]) }.map { sentences[$0] }
        }
        let quote = d.source.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”„«» ")).replacingOccurrences(of: "^\\[\\d+\\]\\s*", with: "", options: .regularExpression)
        let whole = QuoteCheck.find(quote, in: sentences.joined(separator: "\n")) ?? QuoteCheck.find(quote, in: text)
        return whole.flatMap { q in
            // the whole sentence, when what was copied is a part of one
            let s = sentences.first { $0.contains(q) } ?? q
            return isIn(d.answer, s) ? s : nil
        }
    }

    /// The sentence says this: its numbers are all there, and most of its words.
    static func isIn(_ answer: String, _ sentence: String) -> Bool {
        let a = fold(answer), s = fold(sentence)
        guard !a.isEmpty else { return false }
        if " \(s) ".contains(" \(a) ") || (!answer.allSatisfy(\.isASCII) && s.contains(a)) { return true }
        let there = ClaimCheck.numbers(in: sentence)
        guard ClaimCheck.numbers(in: answer).allSatisfy({ n in there.contains { ClaimCheck.same($0, n) } }) else { return false }
        let words = Set(ClaimCheck.tokens(sentence)), mine = Set(ClaimCheck.tokens(answer)).subtracting(ClaimCheck.stopWords)
        guard !mine.isEmpty else { return false }
        let shared = mine.filter { w in words.contains(w) || words.contains { ClaimCheck.sameStem($0, w) } }
        return shared.count * 2 >= mine.count
    }

    static func fold(_ s: String) -> String { ClaimCheck.tokens(s).joined(separator: " ") }
}

// MARK: - judging an answer in words

public enum QuizJudge {
    /// What's plain without a model: the same words, or none. Nil: one has to say.
    public static func plainly(_ said: String, _ q: QuizQuestion) -> Bool? {
        let mine = QuizWriting.fold(said), right = QuizWriting.fold(q.answer)
        if mine.isEmpty || none.contains(mine) { return false }
        if mine == right { return true }
        let words = ClaimCheck.tokens(said), want = Set(ClaimCheck.tokens(q.answer)).subtracting(ClaimCheck.stopWords)
        // all of it is there, with a word or two around it, and nothing that turns it around
        if !want.isEmpty, want.isSubset(of: Set(words)), words.count <= want.count + 4, !words.contains(where: turns.contains) { return true }
        return nil
    }

    private static let none: Set<String> = ["i don t know", "i dont know", "dont know", "don t know", "no idea", "idk", "pass", "skip"]
    private static let turns: Set<String> = ["not", "no", "never", "isn", "wasn", "aren", "weren", "don", "doesn", "didn", "or", "without", "except"]

    public static let system = """
    You mark one answer to a quiz question. You are given the question, the sentence it comes from and the right answer.
    The answer is right when it says the same thing, in any words, spelling or language, and with nothing wrong in what matters. Leaving out a detail the question didn't ask for is fine.
    Write one word: RIGHT or WRONG.
    """

    public static func prompt(_ said: String, _ q: QuizQuestion) -> String {
        "Question: \(q.ask)\nSentence: \(q.source)\nRight answer: \(q.answer)\nTheir answer: \(said.prefix(600))\n\nRIGHT or WRONG?"
    }

    public static func read(_ reply: String) -> Bool? {
        for w in reply.uppercased().split(whereSeparator: { !$0.isLetter }) {
            switch w {
            case "RIGHT", "CORRECT": return true
            case "WRONG", "INCORRECT": return false
            default: continue
            }
        }
        return nil
    }
}
