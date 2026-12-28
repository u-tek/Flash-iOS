/*
 * Companion.swift — someone the user made up to talk with: who they are, what they remember,
 * and when they write first. Everything here is plain logic; it's kept on the phone.
 *
 * Fixed rules, wherever a companion is made or changed:
 *  - companions are adults (18 or older), and so is what's said about how they look;
 *  - explicit talk is off until the user has given a date of birth that makes them 18, is
 *    words only (never pictures), and only happens with a model on the phone;
 *  - they say they're an AI when asked, and never make the user feel bad for being away.
 */

import Foundation

public struct Companion: Codable, Identifiable, Hashable, Sendable {
    public static let youngest = 18

    public var id: UUID
    public var name: String
    public private(set) var age: Int
    public var look: String
    public var traits: [String]
    public var voice: String?
    public var city: String?
    public var work: String?
    public var textsFirst: Bool
    /// The hours they may write first, on the user's clock.
    public var hours: ClosedRange<Int>
    public var explicit: Bool
    public var memories: [Remembered]
    public var created: Date
    public var portrait = Portrait()
    public var photos = PhotoStyle()
    public var texting = Texting()
    /// What the two are to each other: friends, partners, a mentor.
    public var bond = "Friends"
    public var into: [String] = []
    public var skills: Set<CompanionSkill> = CompanionSkill.start
    public var writes: HowOften = .daily
    /// What they write first about.
    public var about: Set<About> = About.start
    /// Their pictures in the app's folder, oldest first, and the one that's their portrait.
    public var faces: [String] = []
    public var face: String?
    /// What was picked when each of those pictures was drawn.
    public var looks: [String: Portrait] = [:]
    /// Still being made: not in the list yet.
    public var isDraft = false
    /// The user's own words for who they are, in place of the ones made from the choices.
    public var ownPrompt: String?
    /// How explicit talk goes, when it's on.
    public var intimacy = Intimacy()
    /// What's been answered while making them.
    public var answered: Set<CompanionQuestion> = []
    /// They haven't sent their first photo yet, the one nobody asks for.
    public var owesPhoto = false

    public init(id: UUID = UUID(), name: String, age: Int, look: String = "", traits: [String] = [], voice: String? = nil,
                city: String? = nil, work: String? = nil, textsFirst: Bool = true, hours: ClosedRange<Int> = 9...21,
                explicit: Bool = false, memories: [Remembered] = [], created: Date = Date()) {
        self.id = id; self.name = name; self.age = max(Self.youngest, age); self.look = look; self.traits = traits; self.voice = voice
        self.city = city; self.work = work; self.textsFirst = textsFirst; self.hours = hours; self.explicit = explicit
        self.memories = memories; self.created = created
    }

    private enum CodingKeys: String, CodingKey { case id, name, age, look, traits, voice, city, work, textsFirst, hours, explicit, memories, created, portrait, photos, texting, bond, into, skills, writes, about, faces, face, looks, isDraft, ownPrompt, intimacy, answered, owesPhoto }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(UUID.self, forKey: .id), name: try c.decode(String.self, forKey: .name), age: try c.decode(Int.self, forKey: .age),
                  look: try c.decodeIfPresent(String.self, forKey: .look) ?? "", traits: try c.decodeIfPresent([String].self, forKey: .traits) ?? [],
                  voice: try c.decodeIfPresent(String.self, forKey: .voice), city: try c.decodeIfPresent(String.self, forKey: .city),
                  work: try c.decodeIfPresent(String.self, forKey: .work), textsFirst: try c.decodeIfPresent(Bool.self, forKey: .textsFirst) ?? true,
                  hours: try c.decodeIfPresent(ClosedRange<Int>.self, forKey: .hours) ?? 9...21, explicit: try c.decodeIfPresent(Bool.self, forKey: .explicit) ?? false,
                  memories: try c.decodeIfPresent([Remembered].self, forKey: .memories) ?? [], created: try c.decodeIfPresent(Date.self, forKey: .created) ?? Date())
        portrait = try c.decodeIfPresent(Portrait.self, forKey: .portrait) ?? Portrait()
        photos = try c.decodeIfPresent(PhotoStyle.self, forKey: .photos) ?? PhotoStyle()
        texting = try c.decodeIfPresent(Texting.self, forKey: .texting) ?? Texting()
        bond = try c.decodeIfPresent(String.self, forKey: .bond) ?? "Friends"
        into = try c.decodeIfPresent([String].self, forKey: .into) ?? []
        // a skill this version doesn't know is left out, not an error
        skills = try c.decodeIfPresent([String].self, forKey: .skills).map { Set($0.compactMap(CompanionSkill.init(rawValue:))) } ?? CompanionSkill.start
        writes = try c.decodeIfPresent(HowOften.self, forKey: .writes) ?? .daily
        about = try c.decodeIfPresent([String].self, forKey: .about).map { Set($0.compactMap(About.init(rawValue:))) } ?? About.start
        faces = try c.decodeIfPresent([String].self, forKey: .faces) ?? []
        face = try c.decodeIfPresent(String.self, forKey: .face)
        looks = try c.decodeIfPresent([String: Portrait].self, forKey: .looks) ?? [:]
        isDraft = try c.decodeIfPresent(Bool.self, forKey: .isDraft) ?? false
        ownPrompt = try c.decodeIfPresent(String.self, forKey: .ownPrompt)
        intimacy = try c.decodeIfPresent(Intimacy.self, forKey: .intimacy) ?? Intimacy()
        answered = try c.decodeIfPresent([Int].self, forKey: .answered).map { Set($0.compactMap(CompanionQuestion.init(rawValue:))) } ?? []
        owesPhoto = try c.decodeIfPresent(Bool.self, forKey: .owesPhoto) ?? false
    }

    public mutating func setAge(_ a: Int) { age = max(Self.youngest, a) }

    public enum About: String, Codable, CaseIterable, Sendable {
        case plans, theirDay, goodMorning, goodNight, photo, found
        public static let start: Set<About> = [.plans, .theirDay, .photo]
    }

    /// Words that make a grown-up look or read like a child. A companion can't be described with them.
    public static func readsAsMinor(_ text: String) -> Bool {
        let t = text.lowercased()
        if t.range(of: #"\b(child|children|kid|kids|minor|underage|under-age|teen|teens|teenage|teenager|preteen|tween|toddler|baby ?face|schoolgirl|schoolboy|school ?girl|school ?boy|high ?school(er)?|middle ?school(er)?|loli|lolita|shota|little (girl|boy)|young (girl|boy)|jailbait)\b"#,
                   options: .regularExpression) != nil { return true }
        // "17 years old", "aged 15", "16yo"
        for p in [#"\b(\d{1,2})[ -]?(?:years?[ -]old|yrs?[ -]old|y/?o)\b"#, #"\b(?:aged?|turning)\s+(\d{1,2})\b"#] {
            guard let r = try? NSRegularExpression(pattern: p) else { continue }
            for m in r.matches(in: t, range: NSRange(t.startIndex..., in: t)) {
                if let x = Range(m.range(at: 1), in: t), let n = Int(t[x]), n < youngest { return true }
            }
        }
        return false
    }

    /// What's wrong with a companion as filled in, for the page that makes them. Nil when nothing is.
    public var problem: String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Give them a name." }
        if ([name, look, work ?? "", ownPrompt ?? "", portrait.words, portrait.own ?? "", photos.own ?? "", intimacy.words] + traits).contains(where: Self.readsAsMinor) { return "Companions are adults, 18 or older." }
        return nil
    }

    /// Whether explicit talk may happen in this chat, now.
    public func mayBeExplicit(adult: Bool, onPhone: Bool) -> Bool { explicit && explicitBlock(adult: adult, onPhone: onPhone) == nil }

    /// Why the switch has no effect now. Nil: nothing is in the way.
    public func explicitBlock(adult: Bool, onPhone: Bool) -> String? {
        !adult ? "Confirm your age first" : !onPhone ? "Needs a model on this phone or your PC" : problem
    }
}

public enum AgeCheck {
    /// Whether someone born on that day is 18 today.
    public static func isAdult(born: DateComponents, today: Date = Date(), calendar: Calendar = Calendar(identifier: .gregorian)) -> Bool {
        guard let y = born.year, let m = born.month, let d = born.day, y > 1900,
              let b = calendar.date(from: DateComponents(year: y, month: m, day: d)),
              calendar.component(.day, from: b) == d,   // 31 February isn't a birthday
              let n = calendar.dateComponents([.year], from: b, to: today).year else { return false }
        return n >= Companion.youngest
    }
}

// MARK: - Remembering

/// One thing a companion knows about the user.
public struct Remembered: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var text: String
    /// The day it's about, "2026-12-29", or a day that returns each year, "03-04".
    public var day: String?
    public var learned: Date
    /// Asked about already.
    public var followedUp: Bool
    /// How much it matters: 1 small, 2 worth knowing, 3 never forget (health, people, big days).
    public var weight: Int
    /// The chat it was said in. Nil for older ones, and for what companions and the journal know.
    public var chat: UUID?

    public init(id: UUID = UUID(), text: String, day: String? = nil, learned: Date = Date(), followedUp: Bool = false, weight: Int = 2, chat: UUID? = nil) {
        self.id = id; self.text = text; self.day = day; self.learned = learned; self.followedUp = followedUp; self.weight = min(3, max(1, weight)); self.chat = chat
    }

    private enum CodingKeys: String, CodingKey { case id, text, day, learned, followedUp, weight, chat }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(UUID.self, forKey: .id), text: try c.decode(String.self, forKey: .text), day: try c.decodeIfPresent(String.self, forKey: .day),
                  learned: try c.decode(Date.self, forKey: .learned), followedUp: try c.decodeIfPresent(Bool.self, forKey: .followedUp) ?? false,
                  weight: try c.decodeIfPresent(Int.self, forKey: .weight) ?? 2, chat: try c.decodeIfPresent(UUID.self, forKey: .chat))
    }

    public var isYearly: Bool { day?.count == 5 }
}

public enum Remembering {
    /// Asks a model what's worth keeping from the last messages.
    public static func prompt(today: String, known: [Remembered], talk: String) -> String {
        """
        Today is \(today). Below is part of a chat. List what is new and worth remembering about the user for weeks: people in their life, plans and dates, likes, dislikes, health they mention themselves, work, home.
        One per line, 8 words at most, in the user's language, in this form: text | day | weight
        The day is YYYY-MM-DD for something that happens once, MM-DD for a birthday or a yearly day, or - for none. Work out days like "Tuesday" from today's date.
        The weight is 3 for what must never be forgotten (health, allergies, close people, big days), 2 for plans and firm likes, 1 for small things. Leave out what won't matter next week.
        Only what the user said about themselves. No guesses, nothing about the companion, no passwords, card or ID numbers. If there's nothing new, reply NONE.

        Already known:
        \(known.isEmpty ? "-" : known.suffix(40).map(\.text).joined(separator: "\n"))

        The chat:
        \(talk)
        """
    }

    public static func read(_ reply: String, now: Date = Date()) -> [Remembered] {
        reply.split(whereSeparator: \.isNewline).compactMap { line in
            var l = line.trimmingCharacters(in: .whitespaces)
            while let f = l.first, "-*•".contains(f) { l = String(l.dropFirst()).trimmingCharacters(in: .whitespaces) }
            let parts = l.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let t = parts.first, (2...90).contains(t.count), t.uppercased() != "NONE", parts.count <= 3, !isSecret(t) else { return nil }
            let d = parts.count > 1 && parts[1].range(of: #"^(\d{4}-)?\d{2}-\d{2}$"#, options: .regularExpression) != nil ? parts[1] : nil
            guard parts.count >= 2 || !t.hasSuffix(":") else { return nil }
            return Remembered(text: t, day: d, learned: now, weight: parts.count > 2 ? Int(parts[2]) ?? 2 : 2)
        }
    }

    /// Long numbers and passwords are never kept.
    static func isSecret(_ t: String) -> Bool {
        let digits = t.filter(\.isNumber).count
        return digits >= 9 || t.range(of: #"(?i)\b(password|passcode|pin code|cvv|iban|social security)\b"#, options: .regularExpression) != nil
    }

    /// Adds what's new. The same thing said again replaces the old line instead of standing beside it.
    public static func merge(_ new: [Remembered], into old: [Remembered], most: Int = 200) -> [Remembered] {
        var all = old
        for n in new {
            if let i = all.firstIndex(where: { alike($0.text, n.text) }) {
                all[i].text = n.text; all[i].weight = max(all[i].weight, n.weight)
                if let c = n.chat { all[i].chat = c }   // these words were said there
                if let d = n.day, d != all[i].day { all[i].day = d; all[i].followedUp = false }
            } else { all.append(n) }
        }
        // too many: the small and old go first, what must never be forgotten stays
        while all.count > most, let least = all.map(\.weight).min(), let i = all.firstIndex(where: { $0.weight == least }) { all.remove(at: i) }
        return all
    }

    /// Takes out what the words are about: every memory that has them all, or the closest one.
    public static func without(_ what: String, _ all: [Remembered]) -> ([Remembered], gone: [String]) {
        let w = words(what)
        guard !w.isEmpty else { return (all, []) }
        var out = all.filter { !w.isSubset(of: words($0.text)) }
        if out.count == all.count, let best = all.max(by: { words($0.text).intersection(w).count < words($1.text).intersection(w).count }),
           words(best.text).intersection(w).count * 2 >= w.count { out.removeAll { $0.id == best.id } }
        let left = Set(out.map(\.id))
        return (out, all.filter { !left.contains($0.id) }.map(\.text))
    }

    static func alike(_ a: String, _ b: String) -> Bool {
        let x = words(a), y = words(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        return Double(x.intersection(y).count) / Double(min(x.count, y.count)) >= 0.75 && min(x.count, y.count) * 2 >= max(x.count, y.count)
    }

    static func words(_ t: String) -> Set<String> {
        Set(t.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 && !["the", "and", "has", "her", "his", "their", "for", "with"].contains($0) })
    }

    /// The memories that matter for what was just said: soon, about it, then the newest.
    public static func fitting(_ all: [Remembered], to text: String, today: Date, most: Int = 14, calendar: Calendar = .current) -> [Remembered] {
        let w = words(text)
        return all.enumerated().map { i, m -> (Double, Remembered) in
            var s = Double(i) / Double(max(1, all.count))
            s += 3 * Double(words(m.text).intersection(w).count) + Double(m.weight - 1)
            if let n = days(until: m, from: today, calendar: calendar), (-3...7).contains(n) { s += 4 }
            return (s, m)
        }.sorted { $0.0 > $1.0 }.prefix(most).map(\.1)
    }

    /// Days from today to the day a memory is about (this year's or next year's, for a yearly one).
    public static func days(until m: Remembered, from today: Date, calendar: Calendar = .current) -> Int? {
        guard let p = m.day?.split(separator: "-").compactMap({ Int($0) }) else { return nil }
        let start = calendar.startOfDay(for: today)
        func on(_ y: Int, _ mo: Int, _ d: Int) -> Int? {
            calendar.date(from: DateComponents(year: y, month: mo, day: d)).flatMap { calendar.dateComponents([.day], from: start, to: $0).day }
        }
        if p.count == 3 { return on(p[0], p[1], p[2]) }
        guard p.count == 2, let n = on(calendar.component(.year, from: today), p[0], p[1]) else { return nil }
        return n < -3 ? on(calendar.component(.year, from: today) + 1, p[0], p[1]) : n
    }
}

// MARK: - Writing first

/// iOS can't wake the app at a set time to think of something to say. So while the app is open, the
/// next messages are written ahead and handed to iOS as notifications for later; as soon as the
/// user writes, those that no longer fit are taken back.
public struct FirstText: Hashable, Sendable {
    public enum Reason: Hashable, Sendable { case soon(Remembered), after(Remembered), birthday(Remembered), hello, morning, night, found
        /// One more thing, a little after the last message.
        case again
        /// They said they'd write about this.
        case promised(String)
    }
    public let at: Date
    public let why: Reason
    /// Comes with a photo, made ahead while the phone charges.
    public var photo = false

    public init(at: Date, why: Reason, photo: Bool = false) { self.at = at; self.why = why; self.photo = photo }
}

public enum WritingFirst {
    /// How many they write in a row without an answer. Then they wait.
    public static func most(_ w: HowOften) -> Int { switch w { case .never: 0; case .seldom: 3; case .daily: 6; case .often: 10 } }

    /// When they write in the next days, and what about: again a little after a talk went quiet,
    /// around something the user has on, on a birthday, and otherwise as often as was picked. The
    /// longer it goes unanswered, the less.
    /// `talked`: when the user last wrote.
    public static func plan(_ c: Companion, now: Date, unanswered: Int, talked: Date? = nil, days: Int = 4, calendar: Calendar = .current) -> [FirstText] {
        let room = most(c.writes) - unanswered
        guard c.textsFirst, room > 0 else { return [] }
        let turns = kinds(c), soonest = now.addingTimeInterval(4 * 60)
        var out: [FirstText] = []
        func free(_ at: Date, _ gap: Double) -> Bool { !out.contains { abs($0.at.timeIntervalSince(at)) < gap * 60 } }

        // the talk went quiet: one more thing soon after, and another later the same day
        if unanswered < 2, let talked, c.about.contains(.theirDay) || c.about.contains(.found) {
            let n = abs(Int(talked.timeIntervalSince1970) / 60)
            let after = c.writes == .seldom ? [200 + n % 90] : [12 + n % 16, 95 + n % 80]
            for (i, minutes) in after.enumerated() {
                let at = talked.addingTimeInterval(Double(minutes) * 60)
                // right after the user wrote they're up, whatever the hours say
                guard at > now.addingTimeInterval(60), minutes < 30 || c.hours.contains(calendar.component(.hour, from: at)) else { continue }
                out.append(FirstText(at: at, why: i == 0 && minutes < 30 ? .again : .hello))
            }
        }
        for n in 0..<days {
            guard let day = calendar.date(byAdding: .day, value: n, to: calendar.startOfDay(for: now)) else { continue }
            func time(_ part: Double, _ salt: Int) -> Date? {
                let span = Double(max(0, c.hours.upperBound - c.hours.lowerBound)) * 60
                var h = salt
                for u in c.id.uuidString.unicodeScalars { h = (h * 31 + Int(u.value)) % 100_003 }
                h += calendar.component(.day, from: day) * 37
                let wobble = Double(h % 50)   // not the same minute every day
                let m = min(span, max(0, span * part + wobble - 25))
                return calendar.date(byAdding: .minute, value: c.hours.lowerBound * 60 + Int(m), to: day).flatMap { $0 > soonest ? $0 : nil }
            }
            var special = false
            for m in c.about.contains(.plans) ? c.memories : [] where !m.followedUp {
                guard let d = Remembering.days(until: m, from: day, calendar: calendar) else { continue }
                let why: FirstText.Reason? = m.isYearly ? (d == 0 ? .birthday(m) : nil) : d == 1 ? .soon(m) : d == 0 ? .after(m) : nil
                guard let why, let t = time(m.isYearly ? 0.1 : 0.85, 7) else { continue }
                out.append(FirstText(at: t, why: why)); special = true
                break
            }
            // what's picked takes turns; with only plans picked, there's nothing else to write about
            guard !turns.isEmpty else { continue }
            let nth = calendar.ordinality(of: .day, in: .era, for: day) ?? n
            var parts: [Double]
            switch c.writes {
            case .never: parts = []
            case .seldom: parts = nth % 3 == 0 && !special ? [0.4] : []
            case .daily: parts = n < 2 && unanswered < 2 ? [0.3, 0.72] : [0.4]
            case .often: parts = n < 2 && unanswered < 3 ? [0.08, 0.36, 0.62, 0.9] : n < 3 && unanswered < 5 ? [0.3, 0.72] : [0.4]
            }
            if special, parts.count > 1 { parts.removeLast() }
            let photo = c.about.contains(.photo) && c.skills.contains(.photos) && c.photos.sends != .never && nth % (c.photos.sends == .often ? 2 : 4) == 0
            var sent = false
            for (i, part) in parts.enumerated() {
                let k = turns[(nth + i) % turns.count]
                guard let at = time(k == .morning ? 0 : k == .night ? 1 : part, 3 + i * 8), free(at, 75) else { continue }
                out.append(FirstText(at: at, why: k, photo: photo && !sent)); sent = true
            }
        }
        return Array(out.sorted { $0.at < $1.at }.prefix(room))
    }

    private static func kinds(_ c: Companion) -> [FirstText.Reason] {
        var k: [FirstText.Reason] = []
        if c.about.contains(.theirDay) || c.about == [.photo] { k.append(.hello) }
        if c.about.contains(.goodMorning) { k.append(.morning) }
        if c.about.contains(.found) { k.append(.found) }
        if c.about.contains(.goodNight) { k.append(.night) }
        return k
    }
}

// MARK: - What the model is told

public extension Prompts {
    /// Asks for a message that's written now and shown later.
    static func firstText(_ why: FirstText.Reason, at time: String) -> String {
        let what: String
        switch why {
        case .soon(let m): what = "Tomorrow the user has this on: \(m.text). Wish them well or ask how they feel about it."
        case .after(let m): what = "Today was this for the user: \(m.text). Ask how it went."
        case .birthday(let m): what = "Today is this: \(m.text). Say something about it."
        case .promised(let about): what = "You said you'd write to them about this now: \(about)."
        case .morning: what = "Say good morning in your own way."
        case .night: what = "Say good night in your own way."
        case .found: what = "Tell them about something you came across that fits what you're into. Don't make up news or links."
        case .again: what = "Your chat went quiet a few minutes ago. Add one more thing to what you two were just talking about: an afterthought, a question, something funny. Never ask where they went."
        case .hello: what = "Share something small from your day, or pick up something you two talked about."
        }
        return "You write first now. It will be \(time) when they read it. \(what) One message, 20 words at most. Don't mention how long it's been."
    }
}
