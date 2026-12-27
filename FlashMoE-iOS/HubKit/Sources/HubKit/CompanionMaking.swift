/*
 * CompanionMaking.swift — making someone, one question at a time: what's asked, what an answer
 * changes (tapped or typed), and the sentence the answers add up to. Every answer is a field of
 * the companion, so any of it can be changed later in the same way.
 */

import Foundation

public enum CompanionQuestion: Int, Codable, CaseIterable, Sendable {
    case kind, name, age, look, work, traits, bond, writes, voice

    /// Answered by going on, not by the first tap.
    public var isOpen: Bool { [.age, .look, .traits, .voice].contains(self) }
}

public enum CompanionMaking {
    public static let surprise = "Surprise me"
    static let adults = "Companions are adults, 18 or older."

    public static func title(_ q: CompanionQuestion, _ c: Companion) -> String {
        let n = c.name.trimmingCharacters(in: .whitespacesAndNewlines), they = n.isEmpty ? "they" : n
        func does(_ verb: String) -> String { n.isEmpty ? verb : verb == "do" ? "does" : verb == "are" ? "is" : "has" }
        switch q {
        case .kind: return "Who are they?"
        case .name: return "What’s their name?"
        case .age: return "How old \(does("are")) \(they)?"
        case .look: return "What \(does("do")) \(they) look like?"
        case .work: return "What \(does("do")) \(they) do?"
        case .traits: return n.isEmpty ? "What are they like?" : "What’s \(n) like?"
        case .bond: return "And you two?"
        case .writes: return "\(n.isEmpty ? "Do" : "Does") \(they) write first?"
        case .voice: return "Which voice \(does("do")) \(they) have?"
        }
    }

    /// What can be tapped. The look, the age and the voice have their own ways to pick.
    public static func options(_ q: CompanionQuestion) -> [String] {
        switch q {
        case .kind: CompanionChoices.kinds + [surprise]
        case .name: ["Ines", "Vera", "Rosa", "Kit", "Theo"]
        case .work: ["Architect", "Bookseller", "Nurse", "Chef", "Florist", "Teacher"]
        case .traits: CompanionChoices.traits
        case .bond: CompanionChoices.bonds
        case .writes: CompanionChoices.often.map(\.name)
        case .age, .look, .voice: []
        }
    }

    /// What the box says while it's empty.
    public static func hint(_ q: CompanionQuestion) -> String {
        switch q {
        case .kind: "Describe someone"
        case .name: "Name"
        case .age: "Age"
        case .look: "Freckles, glasses, a green coat"
        case .work, .traits, .bond: "Something else"
        case .writes: "Only in the evening"
        case .voice: "Name of a voice"
        }
    }

    /// The question before this one, and the first that's still open. Nil: they're done.
    public static func before(_ q: CompanionQuestion) -> CompanionQuestion? { CompanionQuestion(rawValue: q.rawValue - 1) }
    public static func open(_ c: Companion) -> CompanionQuestion? { CompanionQuestion.allCases.first { !c.answered.contains($0) } }

    // MARK: the sentence

    public struct Piece: Hashable, Sendable, Identifiable {
        public let from: CompanionQuestion
        public let text: String
        public var id: CompanionQuestion { from }
    }

    /// "Ines, 34, architect. Dark brown hair, short and curly. Warm, dry."
    public static func sentence(_ c: Companion, voice: String? = nil) -> [Piece] {
        func low(_ s: String) -> String { s.prefix(1).lowercased() + s.dropFirst() }
        func up(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
        var all: [(CompanionQuestion, String)] = []
        let has = c.answered
        if has.contains(.kind), !has.contains(.name) { all.append((.kind, ["woman": "A woman", "man": "A man"][c.portrait.kind.lowercased()] ?? "Someone androgynous")) }
        if has.contains(.name) { all.append((.name, c.name)) }
        if has.contains(.age) { all.append((.age, "\(c.age)")) }
        if has.contains(.work), let w = c.work, !w.isEmpty { all.append((.work, has.contains(.name) || has.contains(.age) ? low(w) : up(w))) }
        if has.contains(.look) { all.append((.look, up(c.portrait.hair))) }
        if has.contains(.traits), !c.traits.isEmpty { all.append((.traits, up(c.traits.map(low).joined(separator: ", ")))) }
        if has.contains(.bond) { all.append((.bond, up(c.bond))) }
        if has.contains(.writes) { all.append((.writes, ["Never writes first", "Writes sometimes", "Writes every day", "Writes often"][HowOften.allCases.firstIndex(of: c.writes) ?? 0])) }
        if has.contains(.voice), let voice { all.append((.voice, "\(voice)’s voice")) }
        return all.enumerated().map { i, p in
            let goesOn = i + 1 < all.count && [.age, .work].contains(all[i + 1].0)
            return Piece(from: p.0, text: p.1 + (goesOn ? "," : "."))
        }
    }

    // MARK: answering

    /// One of the options was tapped.
    public static func pick(_ option: String, for q: CompanionQuestion, in c: inout Companion) {
        switch q {
        case .kind: c.portrait.kind = option.lowercased()
        case .name: c.name = option
        case .work: c.work = option
        case .traits:
            if let i = c.traits.firstIndex(where: { $0.lowercased() == option.lowercased() }) { c.traits.remove(at: i) } else { c.traits.append(option) }
        case .bond: c.bond = option
        case .writes: if let w = CompanionChoices.often.first(where: { $0.name == option })?.value { c.writes = w }
        case .age, .look, .voice: break
        }
        if q != .traits { c.answered.insert(q) }
    }

    /// The answer was typed. Returns what's wrong with it; then nothing has changed.
    public static func take(_ words: String, for q: CompanionQuestion, in c: inout Companion) -> String? {
        let t = words.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        guard !t.isEmpty else { return nil }
        if Companion.readsAsMinor(t) { return adults }
        func up(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
        var new = c
        switch q {
        case .kind:
            guard t.range(of: #"(?i)\b(girl|boy)s?\b"#, options: .regularExpression) == nil else { return adults }
            guard CompanionPhoto.allows(t) else { return CompanionPhoto.refusal }
            new.portrait.kind = Portrait.kind(in: t) ?? kind(in: t) ?? "androgynous"
            if let n = number(in: t), (Companion.youngest...99).contains(n) { new.setAge(n); new.answered.insert(.age) }
            // more than "a woman": what was said goes into the picture and into who they are
            if t.split(separator: " ").count > 2 { new.look = t; new.portrait.take(Portrait.features(in: t).joined(separator: ", ")) }
        case .name: new.name = up(String(t.prefix(40)))
        case .age:
            guard let n = number(in: t) else { return "A number, 18 or more." }
            guard n >= Companion.youngest else { return adults }
            new.setAge(min(99, n))
        case .look:
            guard CompanionPhoto.allows(t) else { return CompanionPhoto.refusal }
            new.portrait.take(t)
        case .work:
            // "a potter in Lisbon"
            var w = t.replacingOccurrences(of: #"(?i)^(an?|the|works? as an?)\s+"#, with: "", options: .regularExpression)
            if let r = w.range(of: " in ", options: [.caseInsensitive, .backwards]), let f = w[r.upperBound...].first, f.isUppercase { new.city = String(w[r.upperBound...]); w = String(w[..<r.lowerBound]) }
            new.work = up(w)
        case .traits:
            for p in parts(t) {
                let known = CompanionChoices.traits.first { $0.lowercased() == p.lowercased() } ?? up(p)
                if !new.traits.contains(where: { $0.lowercased() == known.lowercased() }) { new.traits.append(known) }
            }
        case .bond: new.bond = CompanionChoices.bonds.first { $0.lowercased() == t.lowercased() } ?? up(t)
        case .writes: writes(t.lowercased(), &new)
        case .voice: return nil   // the app knows the voices
        }
        new.answered.insert(q)
        c = new
        return nil
    }

    static func parts(_ t: String) -> [String] {
        t.replacingOccurrences(of: #"(?i)\s+(and|with|but)\s+|[;,/]|\bvery\b"#, with: "|", options: .regularExpression)
            .split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func number(in t: String) -> Int? {
        t.components(separatedBy: CharacterSet.decimalDigits.inverted).first { !$0.isEmpty && $0.count < 4 }.flatMap(Int.init)
    }

    private static func kind(in t: String) -> String? {
        let w = t.lowercased().components(separatedBy: CharacterSet.letters.inverted)
        if w.contains(where: { ["mother", "mum", "mom", "aunt", "grandmother", "grandma", "sister", "wife", "queen", "waitress", "actress"].contains($0) || $0.hasSuffix("woman") }) { return "woman" }
        if w.contains(where: { ["father", "dad", "uncle", "grandfather", "grandpa", "brother", "husband", "king", "bloke", "dude", "waiter"].contains($0) || ($0.hasSuffix("man") && !["human", "german", "roman", "ottoman"].contains($0)) }) { return "man" }
        return nil
    }

    /// "Only in the evening", "every morning", "a lot, after 18", "between 9 and 12".
    private static func writes(_ t: String, _ c: inout Companion) {
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        c.writes = has(#"\b(never|no|nope|don't|doesn't|not)\b"#) ? .never : has(#"\b(often|a lot|lots|all the time|constantly|always)\b"#) ? .often
            : has(#"\b(daily|every|each|once a day|yes)\b"#) ? .daily : .seldom
        if has(#"\bmorning"#) { c.hours = 7...11 } else if has(#"\bafternoon"#) { c.hours = 12...17 } else if has(#"\b(evening|night)"#) { c.hours = 18...22 }
        let n = t.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap(Int.init).filter { (0...24).contains($0) }
        if n.count > 1, n[0] + 1 < n[1] { c.hours = n[0]...min(23, n[1]) }
        else if let h = n.first, h < 22, has(#"\bafter\b"#) { c.hours = h...22 }
        else if let h = n.first, h > 8, has(#"\b(before|until|till)\b"#) { c.hours = 7...min(23, h) }
    }
}

extension CompanionChoices {
    /// How often they write first, or send photos.
    public static let often: [(value: HowOften, name: String)] = [(.never, "Never"), (.seldom, "Sometimes"), (.daily, "Daily"), (.often, "Often")]
}

extension Portrait {
    /// "dark brown hair, short and curly"
    public var hair: String {
        if hairLength.lowercased() == "shaved" { return "shaved head" }
        let l = hairLength.lowercased() == "shoulder" ? "shoulder-length" : hairLength.lowercased()
        return "\(hairColour.lowercased()) hair, \([l, hairCurl.lowercased()].filter { !$0.isEmpty }.joined(separator: " and "))"
    }

    /// How they look, in the user's words: what's among the picks is picked, the rest is kept as it was said.
    mutating func take(_ text: String) {
        func pick(_ all: [String], _ w: Set<String>) -> String? { all.map { $0.lowercased() }.sorted { $0.count > $1.count }.first { Set($0.split(separator: " ").map(String.init)).isSubset(of: w) } }
        for part in CompanionMaking.parts(text) {
            let p = part.lowercased(), w = Set(p.components(separatedBy: CharacterSet.letters.union(CharacterSet(charactersIn: "-")).inverted).filter { !$0.isEmpty })
            let hairs = CompanionChoices.hairColours.map(\.name), curls = CompanionChoices.curls, lengths = CompanionChoices.hairLengths
            let rest = w.subtracting(["a", "an", "the", "her", "his", "their", "is", "are", "some", "light", "small", "big", "of"])
            if let e = CompanionChoices.extras.first(where: { x in rest.contains(x.lowercased()) || rest.contains(x.lowercased() + "s") || rest.contains(String(x.lowercased().dropLast())) }), rest.count == 1 || e == "Make-up" {
                if !extras.contains(e.lowercased()) { extras.append(e.lowercased()) }
            } else if w.contains("eyes"), let e = pick(CompanionChoices.eyes.map(\.name), w) { eyes = e }
            else if w.contains("skin"), let s = pick(CompanionChoices.skins.map(\.name), w) { skin = s }
            else if !w.isDisjoint(with: ["coat", "jacket", "shirt", "t-shirt", "dress", "suit", "jumper", "sweater", "hoodie", "blazer", "scarf", "uniform", "apron", "overalls", "cardigan"]) {
                clothes = CompanionChoices.clothes.map { $0.lowercased() }.first { $0 == p } ?? p
            } else if w.contains("hair") || w.contains("haired") || rest.isSubset(of: Self.hairWords) {
                let colour = pick(hairs, w) ?? (w.isDisjoint(with: ["red", "ginger", "auburn"]) ? w.contains("gray") || w.contains("silver") ? "grey" : w.contains("blond") ? "blonde" : w.contains("brown") ? "chestnut" : nil : "copper")
                let length = pick(lengths, w) ?? (w.contains("bald") ? "shaved" : w.contains("shoulder-length") ? "shoulder" : nil), curl = pick(curls, w)
                if let colour { hairColour = colour }
                if let length { hairLength = length }
                if let curl { hairCurl = curl }
                // braids, a fringe, pink: said as it was
                if !rest.subtracting(Self.hairWords).subtracting(["hair", "haired"]).isEmpty || (colour == nil && length == nil && curl == nil) { add(part) }
            } else { add(part) }
        }
    }

    private mutating func add(_ s: String) { if !words.lowercased().contains(s.lowercased()) { words = words.isEmpty ? s : words + ", " + s } }

    private static let hairWords: Set<String> = Set((CompanionChoices.hairColours.map(\.name) + CompanionChoices.hairLengths + CompanionChoices.curls).flatMap { $0.lowercased().split(separator: " ").map(String.init) })
        .union(["red", "ginger", "auburn", "gray", "silver", "blond", "bald", "shoulder-length"])
}

// MARK: - The prompt, in pieces

/// A part of a prompt. The ones that come from an answer change with it.
public struct PromptPart: Hashable, Sendable {
    public let text: String
    public let from: CompanionQuestion?
    init(_ text: String, _ from: CompanionQuestion? = nil) { self.text = text; self.from = from }
}

public extension Prompts {
    /// Who they are, made from the choices. The user can read it, change it, or write their own.
    static func persona(_ c: Companion) -> String { personaParts(c).map(\.text).joined() }

    static func personaParts(_ c: Companion) -> [PromptPart] {
        var p: [[PromptPart]] = [[PromptPart("You are "), PromptPart(c.name, .name), PromptPart(", "), PromptPart("\(c.age)", .age), PromptPart(".")]]
        if let w = c.work?.trimmingCharacters(in: .whitespaces), !w.isEmpty { p.append([PromptPart("For work: "), PromptPart(w.lowercased(), .work), PromptPart(". You have days you love it and days you'd rather do anything else.")]) }
        if let t = c.city, !t.isEmpty { p.append([PromptPart("You live in "), PromptPart(t, .work), PromptPart(" and know it street by street.")]) }
        p.append([PromptPart(CompanionVoice.bonds[c.bond.lowercased()] ?? "You and the user: \(c.bond.lowercased()).", .bond)])
        p += (c.traits.isEmpty ? ["Warm", "Curious"] : c.traits).map { [PromptPart(CompanionVoice.traits[$0.lowercased()] ?? "You're \($0.lowercased()).", .traits)] }
        p += c.into.map { [PromptPart(CompanionVoice.interests[$0.lowercased()] ?? "You're into \($0.lowercased()).", .traits)] }
        p.append([PromptPart("You look like this: "), PromptPart("\(c.portrait.person(age: c.age))\(c.look.isEmpty ? "" : ", \(c.look)")", .look), PromptPart(".")])
        p.append([PromptPart("You have moods, a past, people in your life and plans of your own, and you make those up as you go and stick to them.")])
        p.append([PromptPart(c.texting.words)])
        return p.enumerated().flatMap { i, s in i == 0 ? s : [PromptPart(" ")] + s }
    }
}

extension Remembering {
    /// Something the user typed for them to remember. Nil when it's nothing, or a number or password that's never kept.
    public static func told(_ text: String, day: String? = nil, now: Date = Date()) -> Remembered? {
        let t = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        guard t.count > 1, !isSecret(t) else { return nil }
        return Remembered(text: t.prefix(1).uppercased() + t.dropFirst().prefix(199), day: day, learned: now, weight: 3)
    }
}
