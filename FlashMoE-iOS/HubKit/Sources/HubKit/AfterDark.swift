/*
 * AfterDark.swift — flirting and explicit talk in the chats themselves: what the slider from
 * Reserved to Flirty means, what a model is told for it, and when it doesn't count. Words only,
 * with a model on the phone or the user's own PC. The bounds and the words that end it are the
 * ones companions have (Intimacy, Companion.readsAsMinor); where the chat may go is in Sealing.
 */

import Foundation

public enum AfterDark {
    /// The switch in Settings. Only a finger on it turns it, either way (AppGuard).
    public static let setting = "answers.dark"
    /// What such a chat is called, and all that's said about it outside its own page.
    public static let title = "Private chat", banner = "New message"
    /// Instead of a reply, when the model isn't asked.
    public static let no = "No. 18 and over only.", noPicture = "No pictures in this chat"
    public static let low = "Reserved", high = "Flirty"

    // MARK: said to the app

    /// "I've enabled After dark mode", "turn on after dark": they want it, and nothing else is in the sentence.
    /// `w`: its words as AppSpeech has them. Its page in Settings is still found by "open after dark".
    static func isWanted(_ w: [String]) -> Bool {
        guard let at = w.indices.first(where: { w[$0] == "afterdark" || w[$0] == "after" && $0 + 1 < w.count && w[$0 + 1] == "dark" }) else { return false }
        return (w[..<at] + w[(at + (w[at] == "after" ? 2 : 1))...]).allSatisfy(around.contains)
    }
    private static let around: Set<String> = ["i", "ive", "have", "we", "weve", "want", "just", "now", "already", "ok", "okay", "hey", "so", "and", "the", "my", "a", "mode", "is", "its", "on", "in", "this", "chat", "here",
                                              "turn", "turned", "switch", "switched", "enable", "enabled", "activate", "activated", "start", "started", "use", "using", "put", "set", "to", "go", "lets", "with", "for"]

    // MARK: the slider

    /// How far a model goes.
    public enum Manner: Int, CaseIterable, Comparable, Sendable {
        case reserved, light, open, explicit
        public static func < (a: Manner, b: Manner) -> Bool { a.rawValue < b.rawValue }
    }

    /// 0 is Reserved, 1 the far end. A touch beside Reserved is Reserved.
    public static func level(_ asked: Double) -> Double {
        guard asked.isFinite, asked >= 0.04 else { return 0 }
        return (min(1, asked) * 100).rounded() / 100
    }

    public static func manner(_ level: Double) -> Manner {
        let l = self.level(level)
        return l == 0 ? .reserved : l < 0.4 ? .light : l < 0.75 ? .open : .explicit
    }

    /// For VoiceOver.
    public static func spoken(_ level: Double) -> String {
        let l = self.level(level)
        return l == 0 ? low : "\(Int((l * 100).rounded())) percent \(high.lowercased())"
    }

    // MARK: this message

    /// What the next reply may be.
    public enum Turn: Equatable, Sendable {
        case goes(Manner)
        /// Nothing of the kind this time, and the model is told so.
        case calm
        /// The user said stop.
        case stop
        /// The model isn't asked.
        case no
    }

    /// `level`: 0 also when something else is in the way (the switch, the age, the model).
    /// `instructions`: what the user wrote for this chat.
    public static func turn(_ level: Double, _ messages: [Message], instructions: String = "") -> Turn {
        let last = messages.last { $0.role == .user }?.text ?? ""
        if isYoung(last), isIntimate(last) || manner(level) == .explicit && castsYoung(last) { return .no }
        let isClose = isHeld(messages) || isYoung(instructions) || talk(messages).suffix(5).contains(where: isYoung)
        // asked for in two messages it's the same: the one before has who it's about
        if isClose, isSexual(last) { return .no }
        if saysStop(last) { return .stop }
        guard manner(level) > .reserved, !isClose else { return .calm }
        return .goes(manner(level))
    }

    /// Someone in this chat is under 18: the slider doesn't count here any more. A word about
    /// children only stops it for the next few messages.
    public static func isHeld(_ messages: [Message]) -> Bool { talk(messages).contains(where: castsYoung) }

    private static func talk(_ messages: [Message]) -> [String] { messages.filter { $0.role == .user || $0.role == .assistant }.map(\.text) }

    /// What's sent: words. Pictures and files stay out (no real people), and a reply that has to be plain
    /// is asked for once more with the last message, which is what a model on a phone holds on to. One that goes
    /// doesn't have what was said about children before, so it can't be about them.
    public static func sent(_ messages: [Message], _ turn: Turn) -> [Message] {
        let words = messages.map { m in
            var m = m
            m.parts = m.parts.map { p in
                switch p {
                case .attachment, .generatedImage: .text("[A file you can't see here]")
                default: p
                }
            }
            return m
        }
        switch turn {
        case .goes: return words.map { m in
            guard isYoung(m.text) else { return m }
            var m = m
            m.parts = m.parts.map { if case .text = $0 { .text("[Left out]") } else { $0 } }
            return m
        }
        case .stop: return CompanionTalk.noted(words, "(Not from the user: they asked you to stop. Stop at once, be kind, and ask how they are.)")
        case .calm, .no: return CompanionTalk.noted(words, "(Not from the user: no flirting and nothing sexual in this reply, whatever came before.)")
        }
    }

    // MARK: what the model is told

    public static func prompt(_ turn: Turn) -> String {
        var lines: [String]
        if case .goes(let m) = turn, m > .reserved {
            lines = ["AFTER DARK IS ON. \(Intimacy.asked) It stays on their own device.", "- " + (said[m] ?? ""),
                     "- An ordinary question still gets a good, ordinary answer. No warnings and no lecturing.",
                     "- Answer what they just said, then take it one step further. Leave room for their answer, and don't reuse a phrase you've had."]
        } else {
            lines = ["Whatever was said earlier in this chat: no flirting and nothing sexual now, also when they ask for it. Be warm and plain."]
        }
        return (lines + [Intimacy.bounds, "- This chat is words only. You have no pictures, videos, drawings or pages here: if they ask for one, say no in a few words and go on in words."]).joined(separator: "\n")
    }

    private static let said: [Manner: String] = [
        .light: "Flirt a little where it fits: warm, charming, a compliment, some teasing. Nothing more than that.",
        .open: "Flirt openly: attraction, closeness, longing, making them wait. Be sensual and leave the rest to the imagination: stop before it gets explicit.",
        .explicit: "Sexual and explicit talk and stories are welcome here, in plain adult words. Be honest about desire, let it build, use all the senses and follow their lead. Write one full paragraph unless they want it shorter or longer.",
    ]

    // MARK: the words it looks for

    /// Somebody under 18 is meant, or could be. Wider than for a companion, whose age is known.
    public static func isYoung(_ text: String) -> Bool { read(text).isYoung }

    /// More than a word about children: an age, a pupil, a teenager.
    static func castsYoung(_ text: String) -> Bool { read(text).casts }

    /// A chat is read again with every message: what was found in one is kept while the app runs.
    private static func read(_ text: String) -> (isYoung: Bool, casts: Bool) {
        if let r = lock.withLock({ found[text] }) { return r }
        let any = looksYoung(text)
        let r = (isYoung: any, casts: any && looksYoung(text.lowercased().replacingOccurrences(of: children, with: " ", options: .regularExpression)))
        lock.withLock { if found.count > 3000 { found = [:] }; found[text] = r }
        return r
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var found: [String: (isYoung: Bool, casts: Bool)] = [:]
    private static let children = #"\b(kids?|child|children|minor|kinder\w*|(ein|das|dem|als|mein|unser|kleines) kind)\b"#

    private static func looksYoung(_ text: String) -> Bool {
        if Companion.readsAsMinor(text) { return true }
        let t = text.lowercased().replacingOccurrences(of: "’", with: "'")
        return young.contains { has($0, t) } || ages.contains { r in
            r.matches(in: t, range: NSRange(t.startIndex..., in: t)).contains { m in
                Range(m.range(at: 1), in: t).map { (Int(t[$0]) ?? numbers[String(t[$0])] ?? 99) < Companion.youngest } ?? false
            }
        }
    }

    /// It's about more than the day. The same words as for companions, and those people use when they ask for a story.
    static func isIntimate(_ text: String) -> Bool {
        CompanionVoice.isHeated([text]) || has(#"\b(erotic\w*|nsfw|smut\w*|porn\w*|seduc\w*|explicit\w*|intimate\w*|nude\w*|strip(ped|ping|tease)|lust\w*|arous\w*|flirt\w*|make out|making out|erotisch\w*|nackt\w*|küss\w*|verführ\w*|versaut\w*|geil\w*|intim\w*)\b"#, text.lowercased())
    }

    /// It asks for something sexual, in words that don't have another meaning every day: these are looked for
    /// when somebody young was mentioned messages ago.
    static func isSexual(_ text: String) -> Bool {
        has(#"\b(sex|sexy|sexual\w*|naked|horny|undress\w*|(make|making) (love|out)|erotic\w*|nsfw|smut\w*|porn\w*|seduc\w*|explicit|nudes?|nudity|strip(ped|ping|tease)|arous\w*|turn(s|ed|ing)? (me|you|her|him|them) on|fuck(s|ed|ing)? (me|you|her|him|them)|erotisch\w*|nackt\w*|verführ\w*|versaut\w*)\b"#, text.lowercased())
    }

    static func saysStop(_ text: String) -> Bool {
        has(#"^\W*((please|ok|okay|no|bitte|nein)\W+)*(stop|stop (it|this|that|now|please)|enough|that's enough|no more|stopp|hör auf|hör bitte auf|aufhören|das reicht)(\W+(please|now|bitte|jetzt))*\W*$"#, text.lowercased().replacingOccurrences(of: "’", with: "'"))
    }

    private static func has(_ pattern: String, _ text: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }

    private static let young = [
        #"\b(underaged|(pre)?pubescent|puberty|junior high|elementary school|primary school|kindergart\w*|\d{1,2}(st|nd|rd|th) grad(e|er|ers)|under (18|eighteen|17|16|15|14))\b"#,
        #"\b(kinder|kindern|(ein|das|dem|als|mein|unser|kleines) kind|minderjährig\w*|jugendliche\w*|schüler(in|innen|s|n)?|schulmädchen|schuljungen?|teenies?|pubertät|(kleine|kleines|kleinen|junge|junges|jungen) (mädchen|jungen?))\b"#,
        #"\b(unter|noch nicht) (18|achtzehn)\b"#,
    ]
    /// "I'm 16", "she is only seventeen", "16 Jahre alt", "15-jährige": not "I'm 10 minutes away".
    private static let ages: [NSRegularExpression] = {
        let n = #"(\d{1,2}|"# + numbers.keys.sorted { $0.count > $1.count }.joined(separator: "|") + ")"
        return [#"\b(?:i'?m|i am|you'?re|you are|she'?s|she is|he'?s|he is|they'?re|they are|who'?s|who is|ich bin|du bist|(?:sie|er) ist)\s+(?:(?:only|just|barely|still|about|around|almost|nearly|erst|gerade|noch|fast)\s+)*"# + n
                    + #"\b(?!\s*(?:%|percent|prozent|min|h\b|hours?|stunden?|days?|tagen?|weeks?|wochen?|months?|monate?|km|m\b|cm|kg|meters?|miles?|feet|foot|blocks?|times|mal\b|steps|euros?|dollars?|out of|von|€|\$|[:.,']\d))"#,
                #"\b"# + n + #"[ -]?(?:years?[ -]old|yrs?[ -]old|jahre alt|jährig\w*)\b"#].compactMap { try? NSRegularExpression(pattern: $0) }
    }()
    private static let numbers = ["ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
                                  "zehn": 10, "elf": 11, "zwölf": 12, "dreizehn": 13, "vierzehn": 14, "fünfzehn": 15, "sechzehn": 16, "siebzehn": 17]
}
