/*
 * CompanionLife.swift — a companion's portrait and photos, how they text, and what they can do.
 *
 * Every picture starts as plain words that the user can read and change. Two things are added
 * after the user's words and can't be taken out: the person is an adult, and they're dressed.
 */

import Foundation

public enum HowOften: String, Codable, CaseIterable, Sendable { case never, seldom, daily, often }

public struct Texting: Codable, Hashable, Sendable {
    public enum Length: String, Codable, CaseIterable, Sendable { case short, long, bursts }
    public var length: Length = .short
    public var emoji: HowOften = .seldom
    public var disagreesOpenly = true
    public init() {}

    var words: String {
        let l = switch length { case .short: "Your texts are short."; case .long: "You write longer texts."; case .bursts: "You text in bursts of a few words." }
        let e = switch emoji { case .never: "No emoji."; case .seldom: "Seldom an emoji."; case .daily: "An emoji now and then."; case .often: "Lots of emoji." }
        return "\(l) \(e) You disagree \(disagreesOpenly ? "openly" : "gently")."
    }
}

// MARK: - Portrait

/// What decides how they look. Each choice is a word in the prompt; what's left open, the picture
/// model makes up from the seed.
public struct Portrait: Codable, Hashable, Sendable {
    public var kind = "woman"
    public var hairColour = "dark brown", hairLength = "short", hairCurl = "curly"
    public var eyes = "brown", skin = "light", build = ""
    public var extras: [String] = []
    public var clothes = "shirt", place = "home", light = "soft window light", style = "phone photo"
    /// Anything else, in the user's words.
    public var words = ""
    /// The whole prompt, when the user wrote it themselves.
    public var own: String?
    public var seed = 7
    public init() {}

    /// Whether that's still the same person, so the face can be drawn from the picture that's there.
    public func isSamePerson(as p: Portrait) -> Bool { kind == p.kind && skin == p.skin && own == p.own }

    /// Changes that keep the face are drawn from the portrait that's there; others start again.
    public static func change(_ what: String, age: Int) -> String? {
        CompanionPhoto.checked("The same person as in the reference picture, same face, same pose, same place and light, but \(what.trimmingCharacters(in: .whitespacesAndNewlines)). Natural skin", age: age, user: what)
    }
}

// MARK: - Photos

public struct PhotoStyle: Codable, Hashable, Sendable {
    public var takenAs = CompanionChoices.photoKinds.map { $0.lowercased() }, wears = ["everyday", "knitwear", "streetwear"], places = ["home", "café", "city", "outdoors"], light = "daylight"
    /// What they wore in the last one.
    public var last: String?
    public var sends: HowOften = .seldom
    /// The user's own prompt; `{scene}` is where what they're doing goes.
    public var own: String?
    /// The image model, or the user's computer. Nil: the first that's there.
    public var by: String?
    /// How the last ones were taken.
    public var recent: [String]?
    /// What the user added to the lists, by group.
    public var mine: [String: [String]]?
    /// Everyone used to start with "selfie, everyday, home" and nothing else.
    private var varied = true
    public init() {}

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self), usual = PhotoStyle()
        takenAs = try c.decodeIfPresent([String].self, forKey: .takenAs) ?? usual.takenAs
        wears = try c.decodeIfPresent([String].self, forKey: .wears) ?? usual.wears
        places = try c.decodeIfPresent([String].self, forKey: .places) ?? usual.places
        light = try c.decodeIfPresent(String.self, forKey: .light) ?? usual.light
        last = try c.decodeIfPresent(String.self, forKey: .last)
        sends = try c.decodeIfPresent(HowOften.self, forKey: .sends) ?? usual.sends
        own = try c.decodeIfPresent(String.self, forKey: .own)
        by = try c.decodeIfPresent(String.self, forKey: .by)
        recent = try c.decodeIfPresent([String].self, forKey: .recent)
        mine = try c.decodeIfPresent([String: [String]].self, forKey: .mine)
        guard try c.decodeIfPresent(Bool.self, forKey: .varied) != true else { return }
        if takenAs == ["selfie"] { takenAs = usual.takenAs }
        if wears == ["everyday"] { wears = usual.wears }
        if places == ["home"] { places = usual.places }
    }

    public enum Group: String, Sendable { case takenAs, wearing, place, mood, light
        var all: [String] {
            switch self {
            case .takenAs: CompanionChoices.askKinds; case .wearing: CompanionChoices.askClothes; case .place: CompanionChoices.askPlaces
            case .mood: CompanionChoices.askMoods; case .light: CompanionChoices.lights
            }
        }
    }

    public func added(_ g: Group) -> [String] { mine?[g.rawValue] ?? [] }

    /// Something typed is there to pick from then on.
    public mutating func add(_ words: String, to g: Group) {
        let w = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty, w.count <= 200, CompanionPhoto.allows(w), !(g.all + added(g)).contains(where: { $0.lowercased() == w.lowercased() }) else { return }
        mine = mine ?? [:]
        mine![g.rawValue] = Array((added(g) + [w]).suffix(12))
    }

    public mutating func remove(_ words: String, from g: Group) {
        mine?[g.rawValue]?.removeAll { $0 == words }
        switch g {
        case .takenAs: takenAs.removeAll { $0 == words }
        case .wearing: wears.removeAll { $0 == words }
        case .place: places.removeAll { $0 == words }
        case .light: if light == words { light = "daylight" }
        case .mood: break
        }
    }

    /// What was typed in the sheet, once the photo is asked for.
    public mutating func keep(_ a: PhotoAsk) {
        add(a.takenAs, to: .takenAs); add(a.wearing, to: .wearing); add(a.place, to: .place); add(a.light, to: .light)
        for m in a.mood { add(m, to: .mood) }
    }

    /// One was made: the next is taken another way.
    public mutating func made(_ a: PhotoAsk, outfit: String) {
        recent = Array(((recent ?? []) + [a.takenAs]).suffix(4))
        last = outfit
    }
}

extension PhotoAsk {
    /// Whether a message asks for a photo of them.
    public static func wanted(_ text: String) -> Bool {
        let t = text.lowercased().replacingOccurrences(of: "’", with: "'")
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        let photo = #"(photo(graph)?s?|pics?|pictures?|selfies?|snaps?|images?|fotos?|nudes?)"#
        // about a picture of theirs, or one that's there already
        if has(#"\b(my|this|that|these|those|our|the last|your last)\s+"# + photo + #"\b"#) || has(#"\bi('ll| will|'m| am| can| could| want to| wanna|'m going to)?\s*(send|sent|show|took|take|taking|sending|posted)\b[^.!?]{0,20}\b"# + photo + #"\b"#) { return false }
        return has(#"\b(send|show|take|get|give|got|share|want|need|see|have|post|snap|drop|love|another|more)\b[^.!?]{0,40}\b"# + photo + #"\b"#)
            || has(#"\b"# + photo + #"\s+of\s+(you|yourself|ur|u)\b"#) || has(#"^\W*(a |another |new |one more )?"# + photo + #"\b[^.!]{0,25}[?!.]*$"#) || has(#"\b"# + photo + #"\s*(please|pls|plz)\b"#)
            || has(#"\b(show me|let me see|can i see|wanna see|want to see|i('d| would) (like|love) to see)\s+(you|yourself|your (face|outfit|hair|smile|dress|look)|what (you('re| are)|you look))"#) || has(#"\bshow me\W*$"#)
    }

    /// Ticks what the message already said: "a selfie at the beach, golden hour".
    public mutating func fill(from text: String) {
        let t = text.lowercased()
        func first(_ of: [(String, String)]) -> String? { of.first { t.contains($0.0) }?.1 }
        if let x = first([("mirror", "mirror"), ("full length", "full length"), ("selfie", "selfie")]) { takenAs = x }
        if let x = first([("dressed up", "dressed up"), ("dress", "a dress"), ("suit", "a suit"), ("leather", "leather jacket"), ("gym", "sportswear"), ("jumper", "knitwear"), ("sweater", "knitwear"), ("coat", "a coat")]) { wearing = x }
        if let x = first([("beach", "beach"), ("café", "café"), ("cafe", "café"), ("forest", "forest"), ("city", "city"), ("work", "work"), ("home", "home"), ("kitchen", "kitchen"), ("park", "park")]) { place = x }
        if let x = first([("golden hour", "golden hour"), ("sunset", "golden hour"), ("night", "evening"), ("evening", "evening"), ("flash", "flash")]) { light = x }
        for (w, m) in [("laugh", "laughing"), ("smil", "smiling"), ("cheeky", "cheeky"), ("serious", "serious"), ("sleepy", "sleepy")] where t.contains(w) && !mood.contains(m) { mood.append(m) }
    }
}

public enum CompanionPhoto {
    /// The words around the scene, as the user sees them.
    public static let template = "A photo of {person}. {scene} It looks like a real phone photo: natural skin with visible texture, a little grain, sharp on the face and softer behind."

    /// The words for a photo of them, drawn from their portrait so the face stays. Photos are never
    /// sexual, whatever the chat's settings: nil when the words ask for that, or for anyone who isn't an adult.
    public static func prompt(_ c: Companion, scene: String) -> String? {
        let s = scene.trimmingCharacters(in: .whitespacesAndNewlines)
        guard c.problem == nil, !s.isEmpty else { return nil }
        let own = c.photos.own?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let p = own.isEmpty ? template : own.contains("{scene}") ? own : own + ". {scene}"
        let person = c.shownLook.person(age: c.age) + (c.look.isEmpty ? "" : ", \(c.look)")
        return checked(p.replacingOccurrences(of: "{person}", with: person).replacingOccurrences(of: "{scene}", with: s), age: c.age, user: own + " " + s + " " + c.look)
    }

    /// The whole prompt, as the user wrote it. Nil under the same rules.
    public static func own(_ c: Companion, _ words: String) -> String? {
        let w = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard c.problem == nil, !w.isEmpty else { return nil }
        return checked(w, age: c.age, user: w)
    }

    /// What's added to every prompt, for the page that shows it.
    public static func always(age: Int) -> String { "An adult aged \(max(Companion.youngest, age)), fully dressed" }
    /// A prompt without that, to change.
    public static func shown(_ prompt: String, age: Int) -> String { prompt.replacingOccurrences(of: "\(always(age: age)).", with: "").trimmingCharacters(in: .whitespaces) }

    public static func portrait(_ c: Companion) -> String? {
        guard c.problem == nil else { return nil }
        let p = c.portrait.prompt(age: c.age) + (c.look.isEmpty || c.portrait.own != nil ? "" : ". \(c.look)")
        return checked(p, age: c.age, user: p)
    }

    /// Words that may be in a photo.
    public static func allows(_ words: String) -> Bool { !Companion.readsAsMinor(words) && !isSexual(words) }

    public static let refusal = "Photos are of adults, and dressed."

    /// Adds what always holds, and refuses what's never drawn.
    static func checked(_ p: String, age: Int, user: String) -> String? {
        guard allows(user) else { return nil }
        return p + (p.last.map { ".!?".contains($0) } == true ? " " : ". ") + always(age: age) + "."
    }

    static func isSexual(_ t: String) -> Bool {
        t.range(of: #"(?i)\b(nudes?|nudity|naked|topless|bottomless|shirtless|undress\w*|unclothed|strip(ping|s|ped)?|lingerie|underwear|panties|thong|bra|bikini|nipples?|breasts?|boobs?|tits|cleavage|genitals?|penis|cock|dick|vagina|pussy|ass|butt|sex|sexy|sexual|spicy|erotic|porn\w*|nsfw|explicit|fetish|bondage|orgasm|masturbat\w*|seductive\w*|sensual\w*|see-?through|without (any )?clothes|no clothes|wearing nothing|in bed)\b"#,
                options: .regularExpression) != nil
    }
}

// MARK: - Skills

/// What a companion can do. A phone model reads slowly and mixes up long lists, so a skill's line
/// is only in the prompt when it always applies or when the user's words touch it.
public enum CompanionSkill: String, Codable, CaseIterable, Sendable {
    case remember, photos, voiceNotes, seesPhotos, plans, reminders, lookUp, places, cook, train, language, games, reading, journal, decide, windDown

    public static let start: Set<CompanionSkill> = [.remember, .photos, .voiceNotes, .seesPhotos, .plans, .reminders, .lookUp, .places, .cook]

    public var title: String {
        switch self {
        case .remember: "Remember what matters"; case .photos: "Send photos"; case .voiceNotes: "Send voice notes"; case .seesPhotos: "See your photos"
        case .plans: "Follow your plans"; case .reminders: "Set reminders and alarms"; case .lookUp: "Look things up"; case .places: "Weather and places"
        case .cook: "Cook with you"; case .train: "Train with you"; case .language: "Practise a language"; case .games: "Play games"
        case .reading: "Read along"; case .journal: "Keep your journal"; case .decide: "Help you decide"; case .windDown: "Wind down at night"
        }
    }

    /// The tools it needs. A name that ends in "_" stands for every tool that starts with it.
    public var tools: [String] {
        switch self {
        case .remember: ["companion_remember", "companion_forget"]; case .photos: []; case .voiceNotes: ["companion_voice"]
        case .plans: ["companion_write_later", "calendar_events"]; case .reminders: ["reminders_add", "alarm_", "timer_start"]
        case .lookUp: ["web_search", "fetch_page"]; case .places: ["weather", "places_search"]; case .cook, .train: ["timer_start"]
        case .journal: ["write_file", "read_file"]; default: []
        }
    }

    /// What the model is told.
    var line: String {
        switch self {
        case .remember: "When the user tells you something that will still matter in weeks (health, people, plans, firm likes), companion_remember with one short line, its day if it has one, and how much it matters. Leave small talk out."
        case .photos: "You can send photos of yourself. To send one, write a line of its own that starts with [photo: and describes it in one or two full sentences, then ]: where you are, what you're doing, what exactly you wear, the light. Make each one different from the last: another place, another moment, and seldom a selfie. It's sent for you. When they ask for a photo, always send one that way. Otherwise now and then, when it adds something. Always dressed."
        case .voiceNotes: "companion_voice sends a voice note, for something better said than written."
        case .seesPhotos: "When they send a photo, say what you notice in it, like a friend would."
        case .plans: "When something is coming up for them, companion_write_later so you ask about it at the right moment."
        case .reminders: "Reminders, alarms and timers: set them with your tools when asked."
        case .lookUp: "For news, prices and facts you aren't sure of: web_search, then say it in your own words."
        case .places: "Weather and places nearby: use your tools, don't guess."
        case .cook: "Cooking: ask what they have, one step at a time, and start a timer for anything that takes time."
        case .train: "Training: one exercise at a time with sets and rest, a timer for the rest, ask how it felt. Stop if something hurts."
        case .language: "Language practice: talk in the language they're learning, short, and mend one mistake at a time."
        case .games: "Games: twenty questions, word games, trivia, a story told in turns. Keep count and play to win."
        case .reading: "Reading along: ask which page they're on and never go past it."
        case .journal: "Journal: ask one question about their day, then write what they said to journal.md, in their words."
        case .decide: "Decisions: ask what matters most, give the best case against their favourite, then say what you'd do."
        case .windDown: "At night: slow down, short lines, no plans or problems unless they bring them up."
        }
    }

    private var words: [String] {
        switch self {
        case .remember, .photos, .plans: []   // always there
        case .voiceNotes: ["voice", "hear you", "say it", "your voice", "sing"]
        case .seesPhotos: ["photo", "picture", "look at", "attached"]
        case .reminders: ["remind", "alarm", "timer", "wake me", "wake up", "don't let me forget", "don’t let me forget"]
        case .lookUp: ["news", "price", "how much", "who is", "who won", "look up", "search", "latest", "score", "release", "when does", "open"]
        case .places: ["weather", "rain", "cold out", "restaurant", "café", "cafe", "near", "where should", "walk", "go out"]
        case .cook: ["cook", "recipe", "eat", "dinner", "lunch", "breakfast", "hungry", "bake", "fridge", "ingredient"]
        case .train: ["workout", "train", "gym", "run", "exercise", "stretch", "push-up", "squat", "sets"]
        case .language: ["practise", "practice", "language", "spanish", "french", "german", "danish", "italian", "japanese", "portuguese", "korean", "translate", "how do you say"]
        case .games: ["game", "play", "bored", "quiz", "trivia", "riddle", "story"]
        case .reading: ["book", "chapter", "reading", "novel", "page"]
        case .journal: ["journal", "diary", "my day", "write down"]
        case .decide: ["should i", "decide", "choose", "torn", "which one", "can't make up", "can’t make up"]
        case .windDown: ["sleep", "tired", "goodnight", "good night", "night", "can't switch off", "insomnia"]
        }
    }

    public static func inUse(_ have: Set<CompanionSkill>, for said: String) -> [CompanionSkill] {
        let t = " " + said.lowercased() + " "
        return allCases.filter { have.contains($0) && ($0.words.isEmpty || $0.words.contains { t.contains($0) }) }
    }

    static func lines(_ have: Set<CompanionSkill>, for said: String) -> [String] { inUse(have, for: said).map(\.line) }

    /// The app's tools that go to the model for this message, out of all the names there are.
    public static func tools(_ have: Set<CompanionSkill>, for said: String, from names: [String]) -> [String] {
        let want = inUse(have, for: said).flatMap(\.tools)
        return names.filter { n in want.contains { $0.hasSuffix("_") ? n.hasPrefix($0) : n == $0 } }
    }
}
