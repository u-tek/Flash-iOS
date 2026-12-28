/*
 * Exam.swift — an exam for models, made of questions its owner really asked. This chooses the
 * questions, puts two models' answers to them side by side without saying whose is whose, and
 * counts who won.
 *
 * A question from a chat with a model on the phone stays: it's never asked of a cloud model.
 */

import Foundation

public struct ExamQuestion: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var text: String
    /// Only for a model on the phone or the owner's computer.
    public var stays: Bool
    /// The chat it was asked in; nil: written by hand.
    public var chat: UUID?

    public init(id: UUID = UUID(), text: String, stays: Bool, chat: UUID? = nil) { self.id = id; self.text = text; self.stays = stays; self.chat = chat }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        stays = (try? c.decodeIfPresent(Bool.self, forKey: .stays)) ?? true
        chat = try? c.decodeIfPresent(UUID.self, forKey: .chat)
    }
}

public enum Exam {
    /// How many questions one has.
    public static let count = 12
    /// Fewer than this say nothing.
    public static let least = 4

    /// The first thing asked in a chat, as far as choosing cares.
    public struct Asked: Sendable {
        public var chat: UUID, text: String, at: Date
        /// It came with a picture or a file.
        public var hasFiles: Bool
        /// The reply searched, made something or used another tool.
        public var usedTools: Bool
        public var wasAnswered: Bool
        /// A name, an address or a number of someone's is in it (the app looks with ShieldDetector).
        public var isPersonal: Bool
        public var stays: Bool
        public init(chat: UUID, text: String, at: Date, hasFiles: Bool = false, usedTools: Bool = false, wasAnswered: Bool = true, isPersonal: Bool = false, stays: Bool = false) {
            self.chat = chat; self.text = text; self.at = at; self.hasFiles = hasFiles; self.usedTools = usedTools
            self.wasAnswered = wasAnswered; self.isPersonal = isPersonal; self.stays = stays
        }
    }

    // MARK: choosing

    /// About `count` of them, as unlike each other as they come, the newest first among equals.
    /// Half may be asked of a cloud model, when there are that many. `having` is kept and not
    /// asked twice; `without`: chats whose question was taken out.
    public static func choose(_ all: [Asked], count: Int = Exam.count, having: [ExamQuestion] = [], without: Set<UUID> = []) -> [ExamQuestion] {
        let had = Set(having.compactMap(\.chat)).union(without)
        var left = all.filter { fits($0) && !had.contains($0.chat) }.sorted { $0.at > $1.at }.prefix(600).map { (asked: $0, words: words($0.text)) }
        var taken = having.map { words($0.text) }, out: [ExamQuestion] = []
        func take(_ most: Int, _ may: (Asked) -> Bool) {
            for _ in 0..<max(0, most) {
                var best: (at: Int, like: Double)?
                for (i, c) in left.enumerated() where may(c.asked) {
                    let like = taken.map { likeness($0, c.words) }.max() ?? 0
                    if like < 0.6, like < (best?.like ?? 2) { best = (i, like) }
                    if best?.like == 0 { break }   // nothing comes closer to new than this
                }
                guard let b = best else { return }
                let c = left.remove(at: b.at)
                taken.append(c.words)
                out.append(ExamQuestion(text: c.asked.text.trimmingCharacters(in: .whitespacesAndNewlines), stays: c.asked.stays, chat: c.asked.chat))
            }
        }
        let open = having.filter { !$0.stays }.count
        take(min(count - having.count, (count + 1) / 2 - open)) { !$0.stays }
        take(count - having.count - out.count) { _ in true }
        return out
    }

    /// Any model can answer it from what it knows, and nothing in it is about someone.
    public static func fits(_ a: Asked) -> Bool {
        let t = a.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard a.wasAnswered, !a.hasFiles, !a.usedTools, !a.isPersonal, (12...700).contains(t.count) else { return false }
        let l = " " + ClaimCheck.tokens(t).joined(separator: " ") + " "
        guard l.split(separator: " ").count >= 3 || !t.allSatisfy(\.isASCII) else { return false }
        return !t.contains("://") && !t.contains("www.") && !needs.contains { l.contains(" \($0) ") }
    }

    /// What asks for more than a model knows (today, a file, the phone), or for who it is.
    private static let needs = [
        "today", "tonight", "tomorrow", "yesterday", "right now", "currently", "latest", "news", "weather", "forecast", "this week", "this weekend",
        "near me", "nearby", "around here", "stock price", "search the web", "look up", "search for", "google",
        "attached", "this file", "this pdf", "this document", "this photo", "this picture", "this image", "this screenshot", "this page", "this link", "this video", "this recording",
        "remind me", "my calendar", "my reminders", "my contacts", "my email", "my files", "my journal", "my notes", "set a timer", "set an alarm", "wake me", "text my", "call my",
        "draw", "generate an image", "make a picture", "make an image", "make me a picture", "create an image",
        "password", "my address", "my doctor", "my salary", "my bank",
        "who are you", "what are you", "are you chatgpt", "which model", "what model", "your name", "quiz me",
    ]

    private static func words(_ s: String) -> Set<String> { Set(ClaimCheck.tokens(s)).subtracting(ClaimCheck.stopWords).subtracting(asking) }
    /// Words any question may start with: they don't make two alike.
    private static let asking: Set<String> = ["explain", "tell", "write", "make", "give", "show", "help", "please", "why", "does", "do", "did", "should", "me", "my", "i", "you", "we", "if", "so"]
    /// How much two questions share, 0...1.
    private static func likeness(_ a: Set<String>, _ b: Set<String>) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return a == b ? 1 : 0 }
        return Double(a.intersection(b).count) / Double(min(a.count, b.count))
    }

    // MARK: asking

    /// The same for both, so that only the model makes the difference.
    public static let system = "Answer the question, in its language. Be right and clear, and no longer than it needs. Don't say who or what you are."

    /// Seconds an exam takes a model on the phone, about.
    public static func seconds(_ questions: Int, writes: Double) -> Double { writes > 0 ? Double(questions) * (4 + 450 / writes) : .infinity }
}

// MARK: - one exam

public struct ExamAnswer: Codable, Equatable, Hashable, Sendable {
    /// Empty: nothing came.
    public var text: String
    /// Tokens a second.
    public var speed: Double?
    public init(text: String, speed: Double? = nil) { self.text = text; self.speed = speed }
    public var isNothing: Bool { text.allSatisfy(\.isWhitespace) }
}

/// A new model against the one in use, one question after another.
public struct ExamRound: Codable, Identifiable, Equatable, Sendable {
    public enum Who: String, Codable, Sendable { case new, old, same }
    public enum Side: Sendable { case left, right, same }

    public struct Pair: Codable, Identifiable, Equatable, Sendable {
        public var question: ExamQuestion
        public var new: ExamAnswer?
        public var old: ExamAnswer?
        /// The new model's answer stands on the left.
        public var newIsLeft: Bool
        public var won: Who?
        public var id: UUID { question.id }

        public var isAnswered: Bool { new != nil && old != nil }
        public var left: ExamAnswer? { newIsLeft ? new : old }
        public var right: ExamAnswer? { newIsLeft ? old : new }
    }

    public var id: UUID
    /// What the app knows the two by, and their names.
    public var new: String
    public var newName: String
    public var old: String
    public var oldName: String
    public var began: Date
    public private(set) var ended: Date?
    public private(set) var pairs: [Pair]

    /// `known`: answers the model in use gave these questions before.
    public init<R: RandomNumberGenerator>(id: UUID = UUID(), new: String, newName: String, old: String, oldName: String, questions: [ExamQuestion],
                                          known: (ExamQuestion) -> ExamAnswer? = { _ in nil }, began: Date = Date(), using r: inout R) {
        self.id = id; self.new = new; self.newName = newName; self.old = old; self.oldName = oldName; self.began = began
        // as often on one side as on the other, so a favourite side doesn't help either
        let sides = questions.indices.map { $0 % 2 == 0 }.shuffled(using: &r)
        pairs = zip(questions, sides).map { q, left in Pair(question: q, new: nil, old: known(q), newIsLeft: left, won: nil) }
    }

    // MARK: answering

    /// The questions a model still has to answer. One model is done before the other starts:
    /// changing models takes a phone longer than answering.
    public func open(_ w: Who) -> [ExamQuestion] { pairs.filter { w == .new ? $0.new == nil : w == .old ? $0.old == nil : false }.map(\.question) }
    public var isAnswered: Bool { pairs.allSatisfy(\.isAnswered) }
    /// How many of both models' answers there are.
    public var answers: Int { pairs.reduce(0) { $0 + ($1.new == nil ? 0 : 1) + ($1.old == nil ? 0 : 1) } }

    public mutating func put(_ a: ExamAnswer, _ w: Who, to question: UUID) {
        guard let i = pairs.firstIndex(where: { $0.id == question }) else { return }
        if w == .new { pairs[i].new = a } else if w == .old { pairs[i].old = a }
        // no answer loses without being looked at
        if let n = pairs[i].new, let o = pairs[i].old, n.isNothing || o.isNothing { pairs[i].won = n.isNothing && o.isNothing ? .same : n.isNothing ? .old : .new }
        close()
    }

    // MARK: judging

    /// The next pair to look at: both answers are there, and it's undecided.
    public var next: Int? { pairs.firstIndex { $0.isAnswered && $0.won == nil } }
    public var judged: Int { pairs.filter { $0.won != nil }.count }
    public var isDone: Bool { ended != nil }

    public mutating func judge(_ question: UUID, _ side: Side) {
        guard let i = pairs.firstIndex(where: { $0.id == question }), pairs[i].isAnswered else { return }
        pairs[i].won = side == .same ? .same : (side == .left) == pairs[i].newIsLeft ? .new : .old
        close()
    }

    /// Takes the last word on one back.
    public mutating func reopen(_ question: UUID) {
        guard !isDone, let i = pairs.firstIndex(where: { $0.id == question }), pairs[i].new?.isNothing == false, pairs[i].old?.isNothing == false else { return }
        pairs[i].won = nil
    }

    /// Goes on without the questions one of the two didn't answer.
    public mutating func leaveOut() {
        guard !isDone else { return }
        pairs.removeAll { !$0.isAnswered }
        close()
    }

    /// Its chat was sealed. What still had to go to a cloud model isn't asked. `new`, `old`: whether that one may read it.
    mutating func keepHere(from chat: UUID, new: Bool, old: Bool) {
        for i in pairs.indices where pairs[i].question.chat == chat { pairs[i].question.stays = true }
        guard !isDone else { return }
        pairs.removeAll { $0.question.chat == chat && ($0.new == nil && !new || $0.old == nil && !old) }
        close()
    }

    private mutating func close() { if ended == nil, !pairs.isEmpty, pairs.allSatisfy({ $0.won != nil }) { ended = Date() } }

    // MARK: how it went

    public func count(_ w: Who) -> Int { pairs.filter { $0.won == w }.count }

    /// The new model's usual speed: the middle one, so a slow first answer doesn't count.
    public var speed: Double? {
        let all = pairs.compactMap { $0.new?.speed }.filter { $0 > 0 }.sorted()
        return all.isEmpty ? nil : all[all.count / 2]
    }

    /// "7 of 12", once it's done.
    public var result: String? { isDone ? "\(count(.new)) of \(pairs.count)" : nil }
    /// "7 of 12, 23 tok/s"
    public var resultWithSpeed: String? { result.map { r in speed.map { "\(r), \(ModelFit.formatSpeed($0)) tok/s" } ?? r } }

    /// Where it is: "Answering, 9 of 24", "Judge 5 of 12", "7 of 12, 23 tok/s".
    public var line: String {
        if let r = resultWithSpeed { return r }
        if !isAnswered { return answers == 0 ? "Not started" : "\(answers) of \(pairs.count * 2) answers" }
        return judged == 0 ? "Ready to judge" : "\(judged) of \(pairs.count) judged"
    }
}

// MARK: - everything kept

public struct ExamBook: Codable, Equatable, Sendable {
    public var questions: [ExamQuestion] = []
    /// Chats whose question was taken out: they aren't chosen again.
    public var without: Set<UUID> = []
    /// The newest first, one for each model.
    public private(set) var rounds: [ExamRound] = []

    public init() {}
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        // one that can't be read is left out, not all of them
        questions = try c.decodeIfPresent([Kept<ExamQuestion>].self, forKey: .questions)?.compactMap(\.value) ?? []
        without = (try? c.decodeIfPresent(Set<UUID>.self, forKey: .without)) ?? []
        rounds = try c.decodeIfPresent([Kept<ExamRound>].self, forKey: .rounds)?.compactMap(\.value) ?? []
    }

    // MARK: the questions

    /// Changed words make it another question: answers to the old one don't count for it.
    /// `stays`: the new words name someone. One that stayed before still does.
    public mutating func change(_ id: UUID, to text: String, stays: Bool = false) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let i = questions.firstIndex(where: { $0.id == id }), questions[i].text != t else { return }
        if t.isEmpty { remove(id) } else { questions[i] = ExamQuestion(text: t, stays: questions[i].stays || stays, chat: questions[i].chat) }
    }
    public mutating func add(_ text: String, stays: Bool) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty, !questions.contains(where: { $0.text == t }) { questions.append(ExamQuestion(text: t, stays: stays)) }
    }
    public mutating func remove(_ id: UUID) {
        if let c = questions.first(where: { $0.id == id })?.chat { without.insert(c) }
        questions.removeAll { $0.id == id }
    }
    /// Chosen ones for the places that are free.
    public mutating func fill(from all: [Exam.Asked], count: Int = Exam.count) {
        questions += Exam.choose(all, count: count, having: questions, without: without)
    }

    /// The chat was sealed: its question stays from now on, and an exam doesn't ask it of a cloud
    /// model any more (`isCloud`, for what the app knows a model by).
    public mutating func keepHere(from chat: UUID, isCloud: (String) -> Bool) {
        for i in questions.indices where questions[i].chat == chat { questions[i].stays = true }
        for i in rounds.indices { rounds[i].keepHere(from: chat, new: !isCloud(rounds[i].new), old: !isCloud(rounds[i].old)) }
        rounds.removeAll { $0.pairs.isEmpty }
    }

    /// What may be asked: `leaves`: one of the two models is in the cloud.
    public func asks(leaves: Bool) -> [ExamQuestion] { leaves ? questions.filter { !$0.stays } : questions }

    // MARK: the exams

    /// What a model answered to a question, in any exam.
    public func answer(of model: String, to question: UUID) -> ExamAnswer? {
        for r in rounds {
            guard let p = r.pairs.first(where: { $0.id == question }) else { continue }
            if r.new == model, let a = p.new, !a.isNothing { return a }
            if r.old == model, let a = p.old, !a.isNothing { return a }
        }
        return nil
    }

    /// Starts one; the model's last exam goes. What the model in use answered before is used again.
    @discardableResult public mutating func begin<R: RandomNumberGenerator>(new: String, newName: String, old: String, oldName: String, leaves: Bool, at: Date = Date(),
                                                                            using r: inout R) -> ExamRound? {
        let asks = asks(leaves: leaves)
        guard new != old, !asks.isEmpty else { return nil }
        let round = ExamRound(new: new, newName: newName, old: old, oldName: oldName, questions: asks, known: { answer(of: old, to: $0.id) }, began: at, using: &r)
        rounds.removeAll { $0.new == new }
        rounds.insert(round, at: 0)
        return round
    }

    public func round(_ id: UUID) -> ExamRound? { rounds.first { $0.id == id } }
    public func round(of model: String) -> ExamRound? { rounds.first { $0.new == model } }
    public mutating func change(_ id: UUID, _ f: (inout ExamRound) -> Void) { if let i = rounds.firstIndex(where: { $0.id == id }) { f(&rounds[i]) } }
    public mutating func forget(_ id: UUID) { rounds.removeAll { $0.id == id } }
}
