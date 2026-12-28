/*
 * Skills.swift — what the user taught once: "how I want invoices written". A skill has a name,
 * when it applies, and the steps. A model with room is told the names and when they apply, and
 * reads one when it needs it; a small one gets the one that fits best, whole.
 *
 * Also here: whether a message teaches something, and how a model is asked to write that down.
 * ("Watch this" is something else: that plays back what was tapped in the app, without a model.)
 */

import Foundation

public struct Skill: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// What's asked for when it applies: "writing an invoice".
    public var when: String
    public var steps: String
    public var isOn: Bool
    /// Cloud models may read it too. One taught to a model on the phone or the user's computer
    /// stays with those until the user says otherwise.
    public var isOpen: Bool
    public var made: Date
    /// The chat it was taught in.
    public var chat: UUID?

    public init(id: UUID = UUID(), name: String = "", when: String = "", steps: String = "", isOn: Bool = true, isOpen: Bool = true, made: Date = Date(), chat: UUID? = nil) {
        self.id = id; self.name = name; self.when = when; self.steps = steps; self.isOn = isOn; self.isOpen = isOpen; self.made = made; self.chat = chat
    }

    private enum CodingKeys: String, CodingKey { case id, name, when, steps, isOn, isOpen, made, chat }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(UUID.self, forKey: .id), name: try c.decode(String.self, forKey: .name), when: try c.decodeIfPresent(String.self, forKey: .when) ?? "",
                  steps: try c.decodeIfPresent(String.self, forKey: .steps) ?? "", isOn: try c.decodeIfPresent(Bool.self, forKey: .isOn) ?? true,
                  isOpen: try c.decodeIfPresent(Bool.self, forKey: .isOpen) ?? false, made: try c.decodeIfPresent(Date.self, forKey: .made) ?? Date(), chat: try c.decodeIfPresent(UUID.self, forKey: .chat))
    }

    public static let longest = 4000

    /// In one piece and not too long; nil without a name or steps.
    public var tidied: Skill? {
        func flat(_ s: String, _ most: Int) -> String {
            String(s.split(whereSeparator: \.isWhitespace).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " \"“”*#`")).prefix(most))
        }
        var s = self
        s.name = flat(name, 48)
        s.when = flat(when, 160)
        s.steps = Self.cut(steps.trimmingCharacters(in: .whitespacesAndNewlines), to: Self.longest)
        if s.name.first?.isLowercase == true { s.name = s.name.prefix(1).uppercased() + s.name.dropFirst() }
        return s.name.isEmpty || s.steps.isEmpty ? nil : s
    }

    /// Whole lines, as many as fit.
    static func cut(_ t: String, to most: Int) -> String {
        guard t.count > most else { return t }
        let part = t.prefix(most)
        return String(part[..<(part.lastIndex(of: "\n") ?? part.endIndex)])
    }

    /// Without the lines that hold a password, or a number as long as a card's or an account's.
    public static func withoutSecrets(_ steps: String) -> String {
        steps.components(separatedBy: "\n").filter {
            $0.range(of: #"(\d[ .-]?){13,}"#, options: .regularExpression) == nil && $0.range(of: #"(?i)\b(password|passwort|passcode|pin|cvv|cvc)\b\s*(is|ist|:|=)\s*\S"#, options: .regularExpression) == nil
        }.joined(separator: "\n")
    }
}

public enum Skills {
    // MARK: the shelf

    /// Taught: one with the same name is replaced where it is.
    public static func putting(_ s: Skill, into all: [Skill]) -> [Skill] {
        var out = all, s = s
        if let i = out.firstIndex(where: { $0.id == s.id }) ?? out.firstIndex(where: { same($0.name, s.name) }) {
            s.id = out[i].id
            out[i] = s
        } else { out.append(s) }
        return out
    }

    /// Written by hand: only the one that was opened is replaced. A name that's taken gets a number.
    public static func saving(_ s: Skill, into all: [Skill]) -> [Skill] {
        var out = all, s = s, n = 2
        let name = s.name
        while all.contains(where: { $0.id != s.id && same($0.name, s.name) }) { s.name = "\(name) \(n)"; n += 1 }
        if let i = out.firstIndex(where: { $0.id == s.id }) { out[i] = s } else { out.append(s) }
        return out
    }

    public static func same(_ a: String, _ b: String) -> Bool { SettingsIndex.split(a) == SettingsIndex.split(b) }

    /// The one a model asks for by name: exactly, or the only one that has all its words.
    public static func find(_ name: String, in all: [Skill]) -> Skill? {
        if let s = all.first(where: { same($0.name, name) }) { return s }
        let asked = WordForms.telling(name).map(\.low)
        guard !asked.isEmpty else { return nil }
        let fits = all.filter { s in let own = WordForms.words(s.name[...]).map(\.low); return asked.allSatisfy { a in own.contains { WordForms.same($0, a) } } }
        return fits.count == 1 ? fits[0] : nil
    }

    // MARK: which one is meant

    /// The skill the last of these messages that's about one is about. The messages after it go
    /// on with it, so a model on the phone needn't read the start of the chat again.
    public static func best(for messages: [String], in all: [Skill]) -> Skill? {
        guard !all.isEmpty else { return nil }
        for m in messages.suffix(12).reversed() {
            let said = Set(WordForms.words(m.prefix(4000)).map(\.low))
            var best: (skill: Skill, score: Double)?
            for s in all {
                let name = WordForms.telling(s.name).map(\.low), when = WordForms.telling(s.when).map(\.low)
                func hits(_ w: [String]) -> Int { w.filter { x in said.contains { WordForms.same($0, x) } }.count }
                let n = hits(name), w = hits(when)
                guard n > 0 && n * 2 >= name.count || w >= 2 && w * 2 >= when.count || name.isEmpty && w > 0 && w == when.count else { continue }
                let score = 3 * Double(n) / Double(max(1, name.count)) + 2 * Double(w) / Double(max(1, when.count))
                if best == nil || score > best!.score || score == best!.score && s.made > best!.skill.made { best = (s, score) }
            }
            if let best { return best.skill }
        }
        return nil
    }

    // MARK: what a model is told

    /// The names, and when each applies.
    public static func list(_ all: [Skill], reads tool: String) -> String? {
        guard !all.isEmpty else { return nil }
        let most = all.sorted { $0.made > $1.made }.prefix(40).sorted { ($0.made, $0.name) < ($1.made, $1.name) }
        return "The user has taught you how they want these done. When what they ask for is one of them, read it with \(tool) first, then do it that way.\n"
            + most.map { "- \($0.name)" + ($0.when.isEmpty || same($0.when, $0.name) ? "" : ": \($0.when)") }.joined(separator: "\n")
    }

    /// One of them, whole, for a model that can't go and read it.
    public static func whole(_ s: Skill, room: Int) -> String {
        "The user has taught you how they want this done. If it's what they ask for, do it this way.\n" + text(s, room: room)
    }

    public static func text(_ s: Skill, room: Int = Skill.longest) -> String {
        s.name + (s.when.isEmpty ? "" : " (\(s.when))") + ":\n" + Skill.cut(s.steps, to: room)
    }

    // MARK: writing down what was taught

    /// Asks a model to write down what a chat teaches.
    public static func prompt(_ talk: String) -> String {
        """
        In the chat below the user teaches how something is to be done. Write it down for the next time it comes up.
        Use only what's in the chat, in the user's language, and leave out what was only about this one time. No greeting, no comment. In this form:
        NAME: what it's for, 1 to 4 words
        WHEN: what the user would ask for when it applies, 10 words at most
        STEPS:
        - one line for each step or rule

        The chat:
        \(talk)
        """
    }

    /// The part of a chat a skill is made from: the message that teaches it, or, when that points
    /// at what came before, the talk up to there.
    public static func talk(_ messages: [Message], _ t: Teaching, letters: Int) -> String {
        guard let last = messages.last(where: { $0.role == .user }) else { return "" }
        guard t.pointsBack else { return "User: \(last.text.prefix(letters))" }
        var out: [String] = [], room = letters
        for m in messages.reversed() where (m.role == .user || m.role == .assistant) && !m.text.isEmpty {
            if m.role == .assistant, m.createdAt > last.createdAt { continue }   // what was said to the teaching itself
            let line = "\(m.role == .user ? "User" : "Assistant"): \(m.text.prefix(room))"
            out.append(line)
            room -= line.count
            if room < 200 || out.count == 10 { break }
        }
        return out.reversed().joined(separator: "\n\n")
    }

    /// What the model wrote, without lines that have nothing to do with what was said.
    public static func read(_ reply: String, from talk: String) -> Skill? {
        var s = Skill(), steps: [String] = [], inSteps = false
        for raw in reply.components(separatedBy: "\n") {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("```") { continue }
            let bare = l.trimmingCharacters(in: CharacterSet(charactersIn: "*# "))
            func after(_ label: String) -> String? {
                guard bare.lowercased().hasPrefix(label), let c = bare.firstIndex(of: ":"), bare.distance(from: bare.startIndex, to: c) <= label.count + 2 else { return nil }
                return bare[bare.index(after: c)...].trimmingCharacters(in: CharacterSet(charactersIn: "* "))
            }
            if !inSteps, let v = after("name") { s.name = v }
            else if !inSteps, let v = after("when") { s.when = v }
            else if !inSteps, let v = after("steps") { inSteps = true; if !v.isEmpty { steps.append(v) } }
            else if inSteps, !l.isEmpty { steps.append(l) }
        }
        let kept = steps.filter { l in
            let w = WordForms.telling(l)
            return w.isEmpty || w.contains { WordForms.mentions($0.low, in: talk) }
        }
        // mostly made up: not what was taught
        guard kept.count * 2 >= steps.count else { return nil }
        s.steps = kept.joined(separator: "\n")
        return s.tidied
    }

    /// Without a model: the user's own words as they are.
    public static func plain(_ t: Teaching) -> Skill? {
        let said = t.rest
        guard WordForms.telling(said).count >= 3 else { return nil }
        var name = "", steps = said
        if let c = said.firstIndex(where: { $0 == ":" || $0 == "\n" }), said[..<c].split(separator: " ").count <= 6, said.distance(from: c, to: said.endIndex) > 12 {
            name = said[..<c].trimmingCharacters(in: .whitespaces)
            steps = said[said.index(after: c)...].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if name.isEmpty { name = ChatTitle.plain(said, most: 32) }
        return Skill(name: name, when: name, steps: steps).tidied
    }
}

/// A message that teaches how something is done: "remember how to do this: …", "learn this".
public struct Teaching: Equatable, Sendable {
    /// The message without the words that say so.
    public var rest: String
    /// It's about what was done in the chat before it.
    public var pointsBack: Bool

    private static let polite = #"^(?:(?:hey|hi|ok|okay|so|now|and|also|please|bitte|just|then|great|good|perfect|thanks|can you|could you|would you|will you|i want you to|i'd like you to|i need you to)[ ,]+)*"#
    /// What it says, and whether it can point at something said before.
    private static let ways: [(String, Bool)] = [
        (#"(?:remember|memorize|memorise|learn|note|save|keep) how (?:to do (?:this|that|it)|(?:this|that|it)(?:'s| is| was) done|(?:we|you) (?:did|do|made|wrote) (?:this|that|it))\b"#, true),
        (#"(?:learn|memorize|memorise) (?:this|that|it)(?= *(?:$|[:,;–-]))"#, true),
        (#"(?:learn|remember|save|keep|memorize|memorise) (?:this|that|it) (?:skill|way of doing (?:it|this|that)|for next time|for the next time|for later|for the future|from now on|as (?:a|my) (?:new )?skill)\b"#, true),
        (#"(?:make|turn|save) (?:this|that|it) (?:into )?a (?:new )?skill\b"#, true),
        (#"(?:remember|learn|note) how i (?:want|like|do|write|make|format|need|prefer|name|file|structure|word|sign)\b(?: you to)?"#, false),
        (#"(?:here is|here's|this is) how i (?:want|like|do|write|make|format|need|prefer) "#, false),
        (#"(?:make|add|create|save|write|start|new)(?: me)?(?: a| the| my)?(?: new)? skill\b(?! ?(?:tree|test|set|check|list|level|assessment|matrix|game))(?: (?:for|called|named|about|that))?"#, false),
        (#"(?:let me|i'll|i will|i want to|i'm going to|i am going to) teach you\b(?: how to| how i| something| a skill| to)?"#, false),
        (#"(?:merk|merke) dir,? (?:wie (?:man das macht|das geht|ich|wir)|das als|diese)\b"#, true),
        (#"(?:lern|lerne) (?:das|dies|wie (?:man das macht|das geht|ich))\b"#, true),
    ]

    /// One of these is in all of them, and quicker to look for: a whole chat is gone through.
    private static let hints = ["learn", "remember", "memori", "skill", "save ", "keep ", "note how", "how i ", "teach you", "merk", "lern"]

    public init(rest: String, pointsBack: Bool) { self.rest = rest; self.pointsBack = pointsBack }

    /// Nil when the message doesn't teach anything, or only asks.
    public init?(_ message: String) {
        let said = message.replacingOccurrences(of: "’", with: "'")
        var from = said.startIndex, tries = 0
        while from < said.endIndex, tries < 12 {
            let end = said[from...].firstIndex { ".!?\n".contains($0) } ?? said.endIndex
            let next = end < said.endIndex ? said.index(after: end) : end
            defer { from = next; tries += 1 }
            let asks = end < said.endIndex && said[end] == "?"
            var s = String(said[from..<end]).trimmingCharacters(in: .whitespaces)
            guard !s.isEmpty, !asks, case let low = s.lowercased(), Self.hints.contains(where: low.contains) else { continue }
            if let p = s.range(of: Self.polite, options: [.regularExpression, .caseInsensitive]) { s.removeSubrange(p) }
            for (way, back) in Self.ways {
                guard let r = s.range(of: "^(?:" + way + ")", options: [.regularExpression, .caseInsensitive]) else { continue }
                let around = [String(said[..<from]), String(s[r.upperBound...]) + String(said[end...])]
                rest = around.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \n:,;.!–-")) }.filter { !$0.isEmpty }.joined(separator: "\n")
                // with the steps in the message itself, those are what it's about
                pointsBack = back && WordForms.telling(rest).count < 3
                return
            }
        }
        return nil
    }
}
