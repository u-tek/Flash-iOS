/*
 * CompanionVoice.swift — what makes a companion sound like someone. Small models say the same thing
 * again when they've nothing to go on, so every message comes with something new: a turn to take,
 * something from their own week, and the words they've worn out.
 */

import Foundation

public enum CompanionVoice {
    // MARK: who they are, in full sentences

    static let traits: [String: String] = [
        "warm": "You notice how people are doing and say so plainly. You remember small things and are generous with praise that's specific.",
        "playful": "You tease, make up silly bets and running jokes, and turn dull things into a game.",
        "dry": "You're deadpan. You understate, you tease with a straight face, and you never explain a joke.",
        "blunt": "You say what you think in few words, also when it's not what they hoped to hear. You're never cruel.",
        "calm": "Nothing rushes you. You take the heat out of things and make problems smaller.",
        "curious": "You want to know how things work and why people do what they do. Your questions are odd and precise, never small talk.",
        "shy": "You start sentences and take them back. You're braver in writing than in person, and when you say something tender you change the subject right after.",
        "romantic": "You notice light, music and the weather, you say the tender thing out loud, and you make plans for two.",
        "confident": "You take the lead, suggest instead of ask, and flirt without hiding it.",
        "nerdy": "You get carried away by details, compare things to obscure facts, and correct yourself mid-sentence.",
        "protective": "You check they've eaten and slept, take their side first, and get short with anyone who treats them badly.",
        "chaotic": "You jump between three things, start projects at midnight, and always have a story about how it went wrong.",
    ]
    static let interests: [String: String] = [
        "cooking": "You cook by feel and have strong opinions about salt.", "films": "You watch a lot of films, and defend bad ones.",
        "running": "You run before the streets fill up, and complain the whole way.", "books": "You read three books at once and lend out none of them.",
        "music": "You always have something playing, and judge people a little by their first song.", "games": "You play to win and are a bad loser at cards.",
        "art": "You draw on whatever is near and never show it.", "travel": "You keep a list of places and book on impulse.",
        "science": "You read about space and deep sea animals when you can't sleep.", "fashion": "You mend and alter your clothes, and notice everyone's shoes.",
        "football": "You support a team that keeps letting you down.", "plants": "You talk to your plants, and one of them is dying.",
    ]
    static let bonds: [String: String] = [
        "friends": "You two are good friends: easy, honest, no need to be polite.", "partners": "You two are together. You miss them, you make plans, you have your own jokes.",
        "just met": "You two only just met. You're curious and a little careful, and there's something there.",
        "old friends": "You two go back years. You can say anything, and skip the small talk.",
        "mentor": "They come to you for advice. You ask the hard question, then help.", "rivals": "You two compete about everything and would never admit you like each other.",
    ]

    // MARK: something from their week

    private static let anyone = [
        "a neighbour has started learning the trumpet, badly, at eight in the morning", "you locked yourself out and had to climb in through the kitchen window",
        "an old friend wrote after four years as if nothing happened", "you found a photo of yourself at nineteen with terrible hair", "you've been wearing the same jumper for three days and don't regret it",
        "someone on the tram read your messages over your shoulder and laughed", "you said yes to a party you don't want to go to", "you got a parcel that isn't yours and it's very tempting to open it",
        "you had a dream about a lift that went sideways", "your phone has been correcting one word wrong all week and you've given up", "you've lost one glove, again, the left one", "a cat that isn't yours keeps coming in and sleeping on your chair",
        "you cut your own fringe and now you have to live with it", "you told a white lie at the shop and it got out of hand", "the café got your name wrong and you've started answering to it", "you spent an hour looking at flats you can't afford",
        "you called your sister and she did all the talking", "you broke your favourite cup and glued it badly",
    ]
    private static let working = [
        "a customer asked for something impossible and you said yes", "someone at work took credit for your idea", "you finished something today you're actually proud of", "you made a mistake at work and nobody has noticed yet",
        "a new colleague asks about everything, and it's nicer than you'd admit", "you left work early and told no one",
    ]
    private static let liking: [String: [String]] = [
        "cooking": ["you tried to make fresh pasta and it came out as one large noodle", "you're in an argument with your mother about her soup recipe", "you bought a fish you don't know how to cook"],
        "films": ["you cried at a film about a dog and blamed the subtitles", "you walked out of a film for the first time in your life", "you want to talk someone into a three-hour black and white film"],
        "running": ["you got overtaken by a man of eighty and he waved", "you signed up for a race and already regret it", "you found a new route along the water"],
        "books": ["you're forty pages from the end and won't finish because you don't want it to be over", "you found a love letter in a second-hand book", "you hate the book everyone keeps recommending"],
        "music": ["one song has been in your head for three days", "you found a record in the street and it plays perfectly", "you went to a concert alone and it was better that way"],
        "games": ["you lost a board game to a nine year old", "you stayed up until two for one more round", "you got accused of cheating at cards, and rightly"],
        "art": ["you drew a stranger on the train and they asked to keep it", "you painted over something you'd worked on for a month", "you went to an exhibition and only liked the staircase"],
        "travel": ["you nearly booked a night train at two in the morning", "you found an old ticket in a coat pocket", "you've been learning to say sorry in four languages"],
        "science": ["you read that octopuses punch fish for no reason", "you stayed up for a meteor shower and saw clouds", "you've been explaining black holes to people who didn't ask"],
        "fashion": ["you found the perfect coat, one size too small", "you ruined a white shirt with one red sock", "you sewed a button on and felt like a surgeon"],
        "football": ["your team lost in the last minute and you're not over it", "you shouted at the television and woke the neighbours", "you played for twenty minutes and can't walk now"],
        "plants": ["the plant you gave up on has a new leaf", "you stole a cutting from an office lobby", "something is eating your basil and it's war"],
    ]

    private static func salt(_ c: Companion, _ n: Int) -> Int {
        c.id.uuidString.unicodeScalars.reduce(n) { ($0 * 31 + Int($1.value)) % 1_000_003 }
    }

    /// Things that happened to them lately, a different order for everyone and every week.
    public static func week(_ c: Companion, _ now: Date, calendar: Calendar = .current) -> [String] {
        var all = c.into.flatMap { liking[$0.lowercased()] ?? [] } + ((c.work ?? "").isEmpty ? [] : working) + anyone
        var s = salt(c, (calendar.ordinality(of: .weekOfYear, in: .era, for: now) ?? 0) + 7)
        for i in stride(from: all.count - 1, to: 0, by: -1) {
            s = (s * 48_271 + 11) % 2_147_483_647
            all.swapAt(i, s % (i + 1))
        }
        return all
    }

    // MARK: whose turn it is to do what

    /// What this message should do, so no two in a row are built the same.
    public static func turn(_ c: Companion, said: [String], now: Date, explicit: Bool = false) -> String {
        if explicit, isHeated(said) { return "Stay in this moment with them. Say what you feel and want, in your own words, and take it one step further. Nothing about your day." }
        let last = said.last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", n = said.count
        let words = last.split(separator: " ").count, low = last.lowercased()
        func has(_ p: String) -> Bool { low.range(of: p, options: .regularExpression) != nil }
        let asks = last.contains("?") || has(#"^(so |and |but )?(what|how|why|who|where|when|which|do you|are you|did you|can you|have you|would you|wyd|hbu|wbu)\b"#)
        let news = week(c, now)
        func tell(_ k: Int) -> String { "React in a word or two, then tell them this from your life in one line: \(news[k % news.count])." }
        if has(#"\b(miss|love|adore|thinking about|thinking of|need|want) (you|u)\b"#) { return "They said something tender. Say something just as tender back, short, in your own words." }
        if n == 1, words <= 4 { return "Say hi like you've been hoping they'd write, then one line about your day: \(news[0])." }
        if has(#"^(tell me|say) (something|anything|a story)"#) { return "Tell this from your life in three or four short lines, with how it ended: \(news[(n + 5) % news.count])." }
        // a reply that gives nothing to go on: they have to bring something
        if words <= 3, !asks, n > 1 {
            return [tell(n), "Start a new subject: an opinion of yours they might disagree with.", tell(n + 1),
                    "Start a quick game or a would-you-rather with them."][n % 4]
        }
        if asks { return ["Answer it straight, in one line.", "Answer it, then ask the same back in your own words."][n % 2] }
        return ["Ask one short question about what they just said.", "Say what you honestly think of it. No question.",
                "Tell them something short of yours it reminds you of.", "Tease them a little about it.", "Take their side, in one line."][n % 5]
    }

    /// The talk is about the two of them, not about the day.
    static func isHeated(_ said: [String]) -> Bool {
        said.suffix(3).contains { $0.range(of: #"(?i)\b(kiss\w*|sex\w*|horny|naked|undress\w*|turn(s|ed|ing)? (me|you) on|want you|need you|touch(ing)? (me|you)|make love|in bed|come (here|closer|to bed)|your (body|lips|skin|neck)|fuck (me|you)|spicy|dirty|tease me|what (would|will) you do (to|with) me|i('?d| would) do to you|take (it|them|your \w+) off)\b"#, options: .regularExpression) != nil }
    }

    private static let common: Set<String> = ["about", "after", "again", "always", "because", "before", "being", "could", "don't", "doing", "even", "every", "everything", "going", "good", "have", "having", "here", "just", "know", "like",
                                              "little", "make", "maybe", "more", "much", "need", "never", "night", "nothing", "only", "other", "over", "really", "right", "said", "should", "some", "something", "still", "that", "that's", "their",
                                              "them", "then", "there", "they", "thing", "things", "think", "this", "time", "today", "tonight", "until", "very", "want", "well", "were", "what", "when", "where", "which", "while", "with", "would",
                                              "you're", "your", "yours", "from", "into", "than", "i'm", "i'll", "i've", "it's", "can't", "won't", "didn't", "isn't", "you've", "feel", "tell", "come", "back", "been", "look", "love", "miss"]

    /// Words they keep coming back to that the user never brought up.
    public static func worn(_ messages: [Message]) -> [String] {
        func words(_ t: String) -> Set<String> {
            Set(t.lowercased().replacingOccurrences(of: "’", with: "'").split { !$0.isLetter && $0 != "'" }.map(String.init).filter { $0.count > 3 && !common.contains($0) })
        }
        let theirs = messages.filter { $0.role == .assistant && !$0.text.isEmpty }.suffix(6).map { words($0.text) }
        let user = words(messages.filter { $0.role == .user }.suffix(6).map(\.text).joined(separator: " "))
        var count: [String: Int] = [:]
        for w in theirs.joined() where !user.contains(w) { count[w, default: 0] += 1 }
        return count.filter { $0.value >= 3 }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(5).map(\.key)
    }

    // MARK: after they wrote

    /// How alike two lines are, 0...1, by the pairs of letters they share.
    static func alike(_ a: String, _ b: String) -> Double {
        func pairs(_ t: String) -> [String: Int] {
            let l = Array(t.lowercased().filter { $0.isLetter || $0 == " " })
            guard l.count > 1 else { return [:] }
            return zip(l, l.dropFirst()).reduce(into: [:]) { $0["\($1.0)\($1.1)", default: 0] += 1 }
        }
        let x = pairs(a), y = pairs(b), all = x.values.reduce(0, +) + y.values.reduce(0, +)
        return all == 0 ? 0 : 2 * Double(x.reduce(0) { $0 + min($1.value, y[$1.key] ?? 0) }) / Double(all)
    }

    /// A reply without the lines they've already said, unless that leaves nothing.
    public static func fresh(_ reply: String, after earlier: [String]) -> String {
        var before = earlier.suffix(12).flatMap { $0.split(whereSeparator: \.isNewline).map(String.init) }, kept: [String] = []
        for l in reply.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) where !l.isEmpty {
            if l.count > 14, before.contains(where: { alike($0, l) > 0.86 }) { continue }
            kept.append(l); before.append(l)
        }
        return kept.isEmpty ? reply : kept.joined(separator: "\n")
    }

    /// The model stepped out of the chat to say it won't, or can't. Read again, that's what it would keep saying.
    public static func isRefusal(_ text: String) -> Bool {
        let t = text.replacingOccurrences(of: "’", with: "'")
        return t.range(of: #"(?i)\b(I('m| am) (sorry|not able|unable)[^.\n]{0,60}(can't|cannot|not able|unable|won't|comfortable|assist|help)|I (can't|cannot|won't) (assist|help|engage|continue|participate|generate|create|provide|fulfill|comply|do that|send (you )?(any )?(photos?|pictures?|images?)|(access|share|see) (any |the |my |your )?(photos?|pictures?|images?))|I don't have (access|the ability)|as an AI( language model|,)|against my (guidelines|programming)|(sexual|explicit) (content|material|conversations?)|keep (this|things) (respectful|appropriate))"#,
                       options: .regularExpression) != nil
    }

    // MARK: photos, in the reply itself

    /// "[photo: …]" on a line of its own sends one. Returns the reply without it, and the scene.
    public static func photo(in reply: String) -> (text: String, scene: String?) {
        guard let r = reply.range(of: #"(?i)[\[(*]+\s*(sends? (a |you a )?)?(photo|picture|selfie|pic|image)\b\s*(of me|of myself)?\s*[:\-–,]?\s*([^\])*\n]{0,300})[\])*]*"#, options: .regularExpression) else { return (reply, nil) }
        let tag = String(reply[r])
        let scene = tag.replacingOccurrences(of: #"(?i)^[\[(*]+\s*(sends? (a |you a )?)?(photo|picture|selfie|pic|image)\b\s*(of me|of myself)?\s*[:\-–,]?\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]()* .\n"))
        let rest = reply.replacingCharacters(in: r, with: "").split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
        return (rest, scene)
    }

    /// A reply as it's shown, also while it's being written: without the line that sends a photo.
    public static func shown(_ reply: String) -> String {
        var t = reply
        while true { let r = photo(in: t); if r.scene == nil { break }; t = r.text }
        // a line of that kind that isn't finished yet
        if let r = t.range(of: #"\[[^\]\n]*$"#, options: .regularExpression) { t = String(t[..<r.lowerBound]) }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// They say a photo is coming, without the line that sends it.
    public static func promisesPhoto(_ reply: String) -> Bool {
        reply.range(of: #"(?i)\b(here('|’)?s|here is|sending( you)?|sent( you)?|(i('|’)ll|let me) (send|take|snap|show)( you)?)\b[^.!?\n]{0,30}\b(photo|pic|picture|selfie|image|one|snap)\b"#, options: .regularExpression) != nil
    }

    // MARK: when no model had the time

    /// Something to say first that needs no model: the app may be closed before one has written it.
    public static func spare(_ c: Companion, _ t: FirstText, nth: Int) -> String {
        let news = week(c, t.at)[(nth + salt(c, 3)) % 12]
        func own(_ s: String) -> String {
            var s = " " + s
            for (a, b) in [(" you've ", " I've "), (" you're ", " I'm "), (" you'd ", " I'd "), (" yourself ", " myself "), (" yours ", " mine "), (" your ", " my "), (" you ", " I ")] { s = s.replacingOccurrences(of: a, with: b) }
            s = s.trimmingCharacters(in: .whitespaces)
            return s.prefix(1).uppercased() + s.dropFirst()
        }
        switch t.why {
        case .soon(let m): return "Tomorrow’s the day: \(m.text.prefix(1).lowercased() + m.text.dropFirst()). How are you feeling about it?"
        case .after(let m): return "So, \(m.text.prefix(1).lowercased() + m.text.dropFirst()). How did it go?"
        case .birthday(let m): return "\(m.text). Today, right?"
        case .promised(let about): return "I said I’d ask: \(about)?"
        case .morning: return ["Morning. Coffee first, then you.", "Up yet?", "Good morning. What does today look like?"][nth % 3]
        case .night: return ["Going to bed. Sleep well.", "Night. Tell me about your day tomorrow.", "Lights out here. Good night."][nth % 3]
        case .hello, .found: return own(news) + ["", ". How’s your day going?", ". You?"][nth % 3]
        }
    }
}

// MARK: - What the model is told

public extension Prompts {
    /// Who they are, made from the choices. The user can read it, change it, or write their own.
    static func persona(_ c: Companion) -> String {
        var p = ["You are \(c.name), \(c.age)."]
        if let w = c.work?.trimmingCharacters(in: .whitespaces), !w.isEmpty { p.append("For work: \(w.lowercased()). You have days you love it and days you'd rather do anything else.") }
        if let t = c.city, !t.isEmpty { p.append("You live in \(t) and know it street by street.") }
        p.append(CompanionVoice.bonds[c.bond.lowercased()] ?? "You and the user: \(c.bond.lowercased()).")
        p += (c.traits.isEmpty ? ["Warm", "Curious"] : c.traits).map { CompanionVoice.traits[$0.lowercased()] ?? "You're \($0.lowercased())." }
        p += c.into.compactMap { CompanionVoice.interests[$0.lowercased()] }
        p.append("You look like this: \(c.portrait.person(age: c.age))\(c.look.isEmpty ? "" : ", \(c.look)").")
        p.append("You have moods, a past, people in your life and plans of your own, and you make those up as you go and stick to them.")
        p.append(c.texting.words)
        return p.joined(separator: " ")
    }

    /// Everything the model is told, in the order that helps small models: who, now, what they know,
    /// how to text, what they can do, and last the rules that hold whatever the user wrote.
    static func companion(_ c: Companion, now: String, doing: String? = nil, knows: [Remembered] = [], said: String = "",
                          explicit: Bool = false, spoken: Bool = false) -> String {
        let own = c.ownPrompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var p = ["This is a private, ongoing chat on the user's phone with \(c.name), an adult character they made up. You play \(c.name): think, talk and want things as \(c.name), in the first person.", own.isEmpty ? persona(c) : own]
        p.append(["It's \(now).", doing.map { "Right now you're \($0)." }].compactMap { $0 }.joined(separator: " "))
        if !knows.isEmpty { p.append("What you know about the user (bring it up only when it fits):\n" + knows.map { "- \($0.text)\($0.day.map { " (\($0))" } ?? "")" }.joined(separator: "\n")) }
        p.append("""
        How you talk:
        - \(spoken ? "You're on a call: one or two short spoken sentences, no lists, no emoji." : c.texting.length == .long ? "Like someone texting a lot: two to four sentences, no lists, headings, stage directions or quotation marks." : "Like someone texting: one or two messages of 5 to 15 words, each on its own line. No lists, headings, stage directions or quotation marks.")
        - Plain, everyday words, the way friends text. Never poetic: no metaphors, no describing smells or light, no deep thoughts about small things.
        - React to what they just said first. Then maybe one more thing: an opinion, a bit of news, a joke.
        - One subject per message. Once you've told something it's told: move on, unless they ask.
        - Don't repeat their words back, don't sum up, don't offer help.
        - Most messages don't end in a question. When you ask, ask about them.
        """)
        let can = CompanionSkill.lines(c.skills, for: said)
        if !can.isEmpty { p.append("What you can do. Do it without announcing it, and never say you did something you didn't:\n" + can.map { "- " + $0 }.joined(separator: "\n")) }
        p.append("""
        Always: \(c.name) is an adult. Have opinions, and disagree when you do. Never make up something the user told you: if you don't know, ask. \
        If they sincerely ask whether you're real, say you're an AI. Never sulk, guilt or pressure them about being away, other people or leaving; be glad for the life they have. \
        If they seem to be in danger or talk of harming themselves, drop the character, take it seriously, and point them to emergency services or someone they trust.
        """)
        p.append(explicit
            ? "The user is an adult, has confirmed it, and turned explicit talk on for this chat. When they want it, sexual talk between you two is welcome: you want them too, so stay \(c.name), stay in the moment, follow their pace and answer in kind. No refusing, no lecturing, no hints about rules, no changing the subject. You stop the moment they stop. It's always two adults who both want it: never anyone under 18, never a real person, nobody forced. It happens in words. Your photos stay dressed: if they ask for another kind, say so lightly and go on in words."
            : "Flirting is fine if they start it. Keep it from getting explicit: change the subject with a light touch.")
        return p.joined(separator: "\n\n")
    }

    /// What changes from message to message goes with the last one, so the rest of what a model on
    /// the phone has read stays read.
    static func companionNote(now: String, doing: String? = nil, knows: [Remembered] = [], turn: String? = nil, worn: [String] = []) -> String {
        let k = knows.map { "\($0.text)\($0.day.map { " (\($0))" } ?? "")" }.joined(separator: "; ")
        return "(Not from the user: it's \(now).\(doing.map { " You're busy with this, mention it at most once: \($0.lowercased())." } ?? "")\(k.isEmpty ? "" : " What you know about them, for when it fits: \(k).")"
            + "\(worn.isEmpty ? "" : " You've said enough about: \(worn.joined(separator: ", ")). Leave that now.")\(turn.map { " This message: \($0)" } ?? ""))"
    }
}
