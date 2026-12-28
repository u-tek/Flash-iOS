/*
 * RoutineStart.swift — what makes a routine start, other than the clock: "when I plug in",
 * "when my PC is on", "10 minutes before every meeting". Some of it the app sees itself while
 * iOS lets it run. The rest (a place, a Focus, a message…) only the Shortcuts app is told
 * about, so an automation made there runs the routine. English and German.
 */

import Foundation

public struct RoutineStart: Codable, Hashable, Sendable {
    public enum When: String, Codable, CaseIterable, Sendable {
        // seen by the app
        case opens, pc, charging, battery, begins, ends, file, download, picture, song, report, night
        // told to Shortcuts only
        case arriving, leaving, focus, alarm, car, message, mail, shortcut

        /// The app finds out by itself, while it's open or iOS wakes it.
        public var isSeen: Bool { Self.seen.contains(self) }
        /// Something the app or the PC makes: a routine that makes one mustn't start itself.
        public var isMade: Bool { [.download, .picture, .song, .report, .night].contains(self) }

        public static let seen: [When] = [.opens, .pc, .charging, .battery, .begins, .ends, .file, .download, .picture, .song, .report, .night]
        public static let told: [When] = [.arriving, .leaving, .alarm, .focus, .car, .message, .mail, .shortcut]

        /// In a menu, after "When".
        public var name: String {
            switch self {
            case .opens: "I first open the app"
            case .pc: "My PC is on"
            case .charging: "I plug in the phone"
            case .battery: "The battery is low"
            case .begins: "An event is coming up"
            case .ends: "An event is over"
            case .file: "A file arrives"
            case .download: "A download is done"
            case .picture: "A picture is ready"
            case .song: "A song is ready"
            case .report: "A report is ready"
            case .night: "The night’s work is done"
            case .arriving: "I arrive somewhere"
            case .leaving: "I leave somewhere"
            case .focus: "A Focus turns on"
            case .alarm: "My alarm stops"
            case .car: "I get in the car"
            case .message: "A message comes"
            case .mail: "A mail comes"
            case .shortcut: "A shortcut runs it"
            }
        }

        public var symbol: String {
            switch self {
            case .opens: "sun.max"
            case .pc: "desktopcomputer"
            case .charging: "bolt"
            case .battery: "battery.25percent"
            case .begins: "calendar"
            case .ends: "calendar.badge.checkmark"
            case .file: "doc"
            case .download: "arrow.down.circle"
            case .picture: "photo"
            case .song: "music.note"
            case .report: "doc.text.magnifyingglass"
            case .night: "moon"
            case .arriving: "mappin.and.ellipse"
            case .leaving: "figure.walk"
            case .focus: "moon.circle"
            case .alarm: "alarm"
            case .car: "car"
            case .message: "message"
            case .mail: "envelope"
            case .shortcut: "square.stack.3d.up"
            }
        }
    }

    public var when: When
    /// How long before an event.
    public var minutes: Int?
    /// The place, the Focus or the person, in the user's words.
    public var about: String?

    public init(_ when: When, minutes: Int? = nil, about: String? = nil) {
        self.when = when
        self.minutes = when == .begins ? minutes : nil
        self.about = about
    }

    private enum Key: String, CodingKey { case when, minutes, about }

    /// One that a newer app knows and this one doesn't is left to Shortcuts: a routine is never lost over it.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Key.self)
        when = When(rawValue: (try? c.decode(String.self, forKey: .when)) ?? "") ?? .shortcut
        minutes = (try? c.decodeIfPresent(Int.self, forKey: .minutes)) ?? nil
        about = (try? c.decodeIfPresent(String.self, forKey: .about)) ?? nil
    }

    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: Key.self)
        try c.encode(when.rawValue, forKey: .when)
        try c.encodeIfPresent(minutes, forKey: .minutes)
        try c.encodeIfPresent(about, forKey: .about)
    }

    public static let leads = [0, 5, 10, 15, 30, 60]
    public static let lead = 10
    public var lead: Int { min(24 * 60, max(0, minutes ?? Self.lead)) }

    /// The start of its sentence: "When I plug in the phone".
    public var words: String {
        switch when {
        case .begins:
            lead == 0 ? "When an event begins" : lead == 60 ? "An hour before an event" : lead == 1 ? "A minute before an event" : "\(lead) minutes before an event"
        case .ends: "After an event"
        case .opens: "When I first open the app"
        case .arriving: about.map { $0.lowercased() == "home" ? "When I get home" : "When I get to \($0)" } ?? "When I arrive"
        case .leaving: about.map { "When I leave \($0)" } ?? "When I leave"
        case .focus: about.map { "When \($0) turns on" } ?? "When a Focus turns on"
        case .message: about.map { "When \($0) writes" } ?? "When a message comes"
        case .mail: about.map { "When \($0) mails" } ?? "When a mail comes"
        case .alarm: "After my alarm"
        default: "When " + (when.name.hasPrefix("I ") ? when.name : when.name.prefix(1).lowercased() + String(when.name.dropFirst()))
        }
    }

    /// Beside its name, where others have their time.
    public var short: String {
        switch when {
        case .opens: "First open"
        case .pc: "PC on"
        case .charging: "Plugged in"
        case .battery: "Low battery"
        case .begins: lead == 0 ? "Events" : "\(lead) min before"
        case .ends: "After events"
        case .file: "File"
        case .download: "Download"
        case .picture: "Picture"
        case .song: "Song"
        case .report: "Report"
        case .night: "After the night"
        case .arriving: "Arriving"
        case .leaving: "Leaving"
        case .focus: "Focus"
        case .alarm: "Alarm"
        case .car: "Car"
        case .message: "Message"
        case .mail: "Mail"
        case .shortcut: "Shortcut"
        }
    }

    /// What the automation is called in the Shortcuts app. Those the app sees itself have one too when
    /// iOS does: with it the routine also runs while the app is closed.
    public var automation: String? {
        switch when {
        case .arriving: "Arrive"
        case .leaving: "Leave"
        case .focus: about ?? "Focus"
        case .alarm: "Alarm"
        case .car: "CarPlay"
        case .message: "Message"
        case .mail: "Email"
        case .charging: "Charger"
        case .battery: "Battery Level"
        case .shortcut: nil
        default: nil
        }
    }

    /// The one line that says what to make: "Arrive → Run Immediately → Run Routine: Shopping list".
    public func recipe(_ routine: String) -> String {
        let steps = [automation, automation == nil ? nil : "Run Immediately", "Run Routine: \(routine)"].compactMap { $0 }.joined(separator: " → ")
        // the message comes along as what the shortcut was started with
        let hands = when == .message || when == .mail ? ", With: Shortcut Input" : ""
        return (when.isSeen ? "With the app closed: " : "") + steps + hands
    }
}

// MARK: - in words

extension RoutineStart {
    private static func number(_ w: String?) -> Int? {
        guard let w = w?.lowercased() else { return nil }
        return Int(w) ?? ["a": 1, "an": 1, "one": 1, "two": 2, "five": 5, "ten": 10, "fifteen": 15, "twenty": 20, "thirty": 30,
                          "einer": 1, "eine": 1, "zwei": 2, "fünf": 5, "zehn": 10, "fünfzehn": 15, "zwanzig": 20, "dreißig": 30][w]
    }

    private static let once = #"(?:when(?:ever)?|once|as soon as|every time|each time|wenn|sobald|immer wenn|jedes mal,? wenn)"#
    private static let made = #"(?:\s*(?:is|are|'s|has|have)(?:\s+been)?)?\s+(?:ready|done|finished|finishes|complete|completed|completes|made|through|over|downloaded)"#
    private static let fertig = #"\s+(?:fertig|da|durch)\s+(?:ist|sind)"#
    private static let days = #"(?:\s+(?:that|each|every|in the|am)\s+(?:day|morning|tag|morgen))?"#
    private static let meeting = #"(?:calendar\s+)?(?:events?|meetings?|appointments?|calls?|lessons?|classes|class)"#
    private static let termin = #"(?:terminen?|termins?|meetings?|besprechung(?:en)?)"#

    private struct Phrase { let when: When; let pattern: String; var minutes: ((String?) -> Int?)?; var about = false }

    /// Group 1 is a number of minutes or what it's about.
    private static let phrases: [Phrase] = {
        let each = #"(?:every|each|any|an?|all(?:\s+my)?|my)"#, jede = #"(?:jede[mnr]?|eine[mnr]?|alle[nm]?|meine[nm]?)"#
        return [
            Phrase(when: .begins, pattern: #"\b(\d{1,3}|an?|one|two|five|ten|fifteen|twenty|thirty)\s+(?:minutes?|mins?|min)\s+before\s+\#(each)\s+\#(meeting)(?:\s+(?:starts?|begins?))?\b"#, minutes: { number($0) }),
            Phrase(when: .begins, pattern: #"\bhalf an hour\s+before\s+\#(each)\s+\#(meeting)\b"#, minutes: { _ in 30 }),
            Phrase(when: .begins, pattern: #"\b(an?|one|two|\d)\s+(?:hours?)\s+before\s+\#(each)\s+\#(meeting)\b"#, minutes: { number($0).map { $0 * 60 } }),
            Phrase(when: .begins, pattern: #"\b(?:right\s+|shortly\s+|just\s+)?before\s+(?:every|each|any|an?|all(?:\s+my)?|my(?=\s+(?:events|meetings|appointments|calls|lessons|classes)))\s+\#(meeting)(?:\s+(?:starts?|begins?))?\b"#),
            Phrase(when: .begins, pattern: #"\b\#(once)\s+\#(each)\s+\#(meeting)\s+(?:is\s+about\s+to\s+(?:start|begin)|is\s+coming\s+up)\b"#),
            Phrase(when: .begins, pattern: #"\b\#(once)\s+\#(each)\s+\#(meeting)\s+(?:starts?|begins?)\b"#, minutes: { _ in 0 }),
            Phrase(when: .begins, pattern: #"\b(\d{1,3}|eine|zwei|fünf|zehn|fünfzehn|zwanzig|dreißig)\s+minuten?\s+vor\s+\#(jede)\s+\#(termin)\b"#, minutes: { number($0) }),
            Phrase(when: .begins, pattern: #"\beine\s+(halbe\s+)?stunde\s+vor\s+\#(jede)\s+\#(termin)\b"#, minutes: { $0 == nil ? 60 : 30 }),
            Phrase(when: .begins, pattern: #"\b(?:kurz\s+)?vor\s+\#(jede)\s+\#(termin)\b"#),
            Phrase(when: .ends, pattern: #"\bafter\s+(?:every|each|any|an?|all(?:\s+my)?|my(?=\s+(?:events|meetings|appointments|calls|lessons|classes)))\s+\#(meeting)(?:\s+(?:ends?|is over))?\b"#),
            Phrase(when: .ends, pattern: #"\b\#(once)\s+\#(each)\s+\#(meeting)\s+(?:ends?|has\s+ended|is\s+(?:over|done|finished))\b"#),
            Phrase(when: .ends, pattern: #"\bnach\s+\#(jede)\s+\#(termin)\b"#),
            Phrase(when: .ends, pattern: #"\b\#(once)\s+\#(jede)?\s*ein\s+\#(termin)\s+(?:vorbei|zu ende)\s+ist\b"#),

            Phrase(when: .opens, pattern: #"\bthe first time\s+i\s+(?:open|start|launch)\s+(?:the|this)\s+app\#(days)\b"#),
            Phrase(when: .opens, pattern: #"\b\#(once)\s+i\s+(?:first\s+)?(?:open|start|launch)\s+(?:(?:the|this)\s+app|you|flash-?moe)(?:\s+(?:for\s+the\s+)?first(?:\s+time)?)?\#(days)\b"#),
            Phrase(when: .opens, pattern: #"\b\#(once)\s+ich\s+(?:die|diese)\s+app\s+(?:zum\s+ersten\s+mal\s+|morgens\s+)?(?:öffne|aufmache|starte)\b"#),

            Phrase(when: .pc, pattern: #"\b\#(once)\s+(?:my|the)\s+(?:pc|computer|laptop|desktop)(?:'s|\s+(?:is|comes|goes|turns|gets|becomes))\s+(?:back\s+)?(?:on|online|reachable|back|up|there|awake|switched on|turned on)\b"#),
            Phrase(when: .pc, pattern: #"\b\#(once)\s+i\s+(?:turn|switch|start|boot)(?:\s+(?:on|up))?\s+(?:my|the)\s+(?:pc|computer|laptop|desktop)(?:\s+(?:on|up))?\b"#),
            Phrase(when: .pc, pattern: #"\b\#(once)\s+(?:mein|der)\s+(?:pc|computer|rechner|laptop)\s+(?:an\s+ist|angeht|läuft|da\s+ist|online\s+ist|erreichbar\s+ist|hochgefahren\s+ist)\b"#),
            Phrase(when: .pc, pattern: #"\b\#(once)\s+ich\s+(?:meinen|den)\s+(?:pc|computer|rechner|laptop)\s+(?:anmache|einschalte|anschalte|starte|hochfahre)\b"#),

            Phrase(when: .charging, pattern: #"\b\#(once)\s+(?:i\s+(?:plug\s+(?:(?:the|my)\s+(?:i?phone|charger)\s+in|it\s+in|in(?:\s+(?:the|my)\s+(?:i?phone|charger))?)|(?:start\s+)?charg(?:e|ing)(?:\s+(?:the|my)\s+i?phone|\s+it)?)|(?:the|my)\s+i?phone\s+(?:is\s+(?:plugged\s+in|charging)|(?:starts\s+)?charg(?:es|ing))|it(?:'s|\s+is)\s+(?:plugged\s+in|charging)|charging\s+(?:starts|begins))\b"#),
            Phrase(when: .charging, pattern: #"\b\#(once)\s+(?:ich\s+)?(?:(?:das|mein)\s+(?:handy|telefon|iphone)\s+|es\s+)?(?:anstecke|einstecke|auflade|lade|am\s+ladekabel\s+(?:ist|hängt)|ans\s+ladekabel\s+(?:hänge|kommt)|geladen\s+wird|lädt)\b"#),

            Phrase(when: .battery, pattern: #"\b(?:\#(once)\s+)(?:the|my)\s+(?:phone's\s+)?(?:battery|i?phone)(?:'s|\s+(?:is|gets|runs|goes|falls))\s+(?:low|nearly\s+empty|almost\s+empty|nearly\s+dead|almost\s+dead|empty)\b"#),
            Phrase(when: .battery, pattern: #"\b(?:at|on)\s+(?:a\s+)?low battery\b|\bbei\s+(?:niedrigem|schwachem|fast\s+leerem)\s+akku\b"#),
            Phrase(when: .battery, pattern: #"\b\#(once)\s+(?:der|mein)\s+akku\s+(?:fast\s+leer|leer|schwach|niedrig)\s+(?:ist|wird)\b"#),

            Phrase(when: .file, pattern: #"\b\#(once)\s+(?:i\s+(?:share|send|give|open|get|receive)\s+(?:you\s+)?(?:an?|any)\s+(?:new\s+)?(?:file|document|pdf)|(?:an?|any)\s+(?:new\s+)?(?:file|document|pdf|share)\s+(?:arrives|comes(?:\s+in)?|is\s+shared|lands))(?:\s+with\s+(?:you|the\s+app))?\b"#),
            Phrase(when: .file, pattern: #"\b\#(once)\s+(?:eine?\s+(?:neue\s+)?(?:datei|dokument|pdf)\s+(?:ankommt|kommt|da\s+ist)|ich\s+eine?\s+(?:datei|dokument|pdf)\s+(?:teile|schicke))\b"#),

            Phrase(when: .download, pattern: #"\b(?:\#(once)|after)\s+(?:an?|any|the|my|every|each)\s+(?:model\s+)?downloads?\#(made)\b|\b\#(once)\s+(?:an?|any|the|every)\s+model\s+(?:is\s+|has\s+)?downloaded\b|\bafter\s+(?:an?|every|each)\s+download\b"#),
            Phrase(when: .download, pattern: #"\b\#(once)\s+(?:ein|der|jeder)\s+download\#(fertig)\b|\bnach\s+(?:jedem|einem)\s+download\b"#),
            Phrase(when: .song, pattern: #"\b\#(once)\s+(?:an?|any|the|my|every)\s+(?:new\s+)?songs?\#(made)\b"#),
            Phrase(when: .song, pattern: #"\b\#(once)\s+(?:ein|das)\s+(?:lied|song)\#(fertig)\b"#),
            Phrase(when: .picture, pattern: #"\b\#(once)\s+(?:an?|any|the|my|every)\s+(?:new\s+)?(?:pictures?|images?)\#(made)\b"#),
            Phrase(when: .picture, pattern: #"\b\#(once)\s+(?:ein|das)\s+bild\#(fertig)\b"#),
            Phrase(when: .report, pattern: #"\b\#(once)\s+(?:(?:an?|any|the|my|every)\s+(?:new\s+)?(?:research\s+)?reports?|(?:the|my)?\s*(?:deep\s+)?research)\#(made)\b"#),
            Phrase(when: .report, pattern: #"\b\#(once)\s+(?:ein|der)\s+bericht\#(fertig)\b"#),
            Phrase(when: .night, pattern: #"\b\#(once)\s+(?:the|my)\s+(?:night's\s+work|night\s+jobs?|overnight\s+(?:work|jobs?|tasks?))\#(made)\b"#),
            Phrase(when: .night, pattern: #"\b\#(once)\s+die\s+(?:nachtarbeit|arbeit\s+der\s+nacht)\#(fertig)\b"#),

            Phrase(when: .alarm, pattern: #"\b(?:\#(once)\s+(?:my|the)\s+alarm\s+(?:goes\s+off|rings|stops|is\s+off|is\s+stopped)|\#(once)\s+i\s+(?:wake\s+up|(?:stop|turn\s+off)\s+my\s+alarm)|after\s+my\s+alarm)\b"#),
            Phrase(when: .alarm, pattern: #"\b(?:\#(once)\s+(?:mein|der)\s+wecker\s+(?:klingelt|aus\s+ist|ausgeht)|\#(once)\s+ich\s+aufwache|nach\s+(?:dem|meinem)\s+wecker)\b"#),
            Phrase(when: .car, pattern: #"\b\#(once)\s+(?:i(?:'m|\s+am|\s+get|\s+sit|\s+sit\s+down)\s+in(?:to)?\s+(?:the|my)\s+car|i\s+start\s+driving|carplay\s+(?:connects|starts|is\s+on|turns\s+on))\b"#),
            Phrase(when: .car, pattern: #"\b\#(once)\s+ich\s+(?:im\s+auto\s+(?:bin|sitze)|ins\s+auto\s+(?:steige|einsteige)|losfahre)\b"#),
            Phrase(when: .focus, pattern: #"\b\#(once)\s+(?:(?:a|my|the)\s+)?(do not disturb|sleep(?:\s+focus)?|work\s+focus|personal\s+focus|reading\s+focus|driving\s+focus)\s+(?:turns\s+on|goes\s+on|comes\s+on|is\s+on|starts|begins)\b"#, about: true),
            Phrase(when: .focus, pattern: #"\b\#(once)\s+(?:(?:an?|my|the)\s+focus(?:\s+mode)?\s+(?:turns\s+on|goes\s+on|comes\s+on|is\s+on|starts|begins)|i\s+(?:turn|switch)\s+on\s+(?:an?|my|the)\s+focus)\b|\b\#(once)\s+ein\s+fokus\s+(?:angeht|startet|an\s+ist)\b"#),
            Phrase(when: .leaving, pattern: #"\b\#(once)\s+i\s+leave(?:\s+(home|work|school|(?:the|my)\s+(?:house|flat|apartment|office|gym|city)))\b"#, about: true),
            Phrase(when: .leaving, pattern: #"\b\#(once)\s+ich\s+(?:losgehe|(?:das|mein)\s+haus\s+verlasse|(?:von\s+)?zu\s*hause\s+(?:weggehe|losgehe)|die\s+arbeit\s+verlasse|das\s+büro\s+verlasse)\b"#),
            Phrase(when: .arriving, pattern: #"\b\#(once)\s+i(?:'m|\s+am|\s+get|\s+come|\s+arrive)\s+(?:back\s+)?(?:at\s+)?(home)\b"#, about: true),
            Phrase(when: .arriving, pattern: #"\b\#(once)\s+i\s+(?:get\s+to|arrive\s+(?:at|in))\s+(?!it\b|know\b|see\b|the\s+(?:point|end)\b)((?:the\s+|my\s+)?[\p{L}-]+)\b"#, about: true),
            Phrase(when: .arriving, pattern: #"\b\#(once)\s+i\s+arrive\b"#),
            Phrase(when: .arriving, pattern: #"\b\#(once)\s+ich\s+(?:nach\s*hause|zu\s*hause|daheim|heim|im\s+büro|auf\s+der\s+arbeit|ins\s+büro)\s+(?:komme|ankomme|bin)\b"#),
            Phrase(when: .message, pattern: #"\b\#(once)\s+(?:i\s+get\s+an?(?:\s+new)?\s+(?:message|text|imessage|sms)|an?(?:\s+new)?\s+(?:message|text|imessage|sms)\s+(?:comes(?:\s+in)?|arrives))(?:\s+from\s+([\p{L}-]+))?\b|\b\#(once)\s+(?:eine\s+(?:neue\s+)?nachricht\s+(?:kommt|ankommt)|ich\s+eine\s+(?:neue\s+)?nachricht\s+(?:bekomme|kriege))\b"#, about: true),
            Phrase(when: .mail, pattern: #"\b\#(once)\s+(?:i\s+get\s+an?(?:\s+new)?\s+e?-?mail|an?(?:\s+new)?\s+e?-?mail\s+(?:comes(?:\s+in)?|arrives))(?:\s+from\s+([\p{L}-]+))?\b|\b\#(once)\s+(?:eine\s+(?:neue\s+)?(?:e-?)?mail\s+(?:kommt|ankommt)|ich\s+eine\s+(?:neue\s+)?(?:e-?)?mail\s+(?:bekomme|kriege))\b"#, about: true),
            Phrase(when: .shortcut, pattern: #"\b(?:\#(once)\s+(?:a|my)\s+shortcut\s+(?:runs|starts|calls)(?:\s+(?:it|this|you))?|\#(once)\s+ein\s+kurzbefehl\s+(?:es\s+|das\s+)?(?:startet|läuft))\b"#),
        ]
    }()

    private static let compiled: [(phrase: Phrase, re: NSRegularExpression)] =
        phrases.compactMap { p in (try? NSRegularExpression(pattern: p.pattern, options: .caseInsensitive)).map { (p, $0) } }
    /// Every phrase is a pattern that works. For the tests.
    static var allCompile: Bool { compiled.count == phrases.count }

    /// Takes "when I plug in" out of what was said.
    static func take(from t: inout String) -> RoutineStart? {
        for (p, re) in compiled {
            guard let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let r = Range(m.range, in: t) else { continue }
            let g = m.numberOfRanges > 1 ? Range(m.range(at: 1), in: t).map { String(t[$0]) } : nil
            t.replaceSubrange(r, with: " ")
            var s = RoutineStart(p.when)
            if let f = p.minutes { s.minutes = f(g) }
            if p.about, let g { s.about = p.when == .focus ? focus(g) : g }
            return s
        }
        return nil
    }

    private static func focus(_ s: String) -> String {
        let w = s.lowercased().replacingOccurrences(of: " focus", with: "")
        return w == "do not disturb" ? "Do Not Disturb" : w.prefix(1).uppercased() + w.dropFirst()
    }

    /// From a few words alone, for a model that sets one up: "when my PC is on".
    public init?(said: String) {
        var t = said.replacingOccurrences(of: "’", with: "'")
        guard let s = Self.take(from: &t) else { return nil }
        self = s
    }
}
