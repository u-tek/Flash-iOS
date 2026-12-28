/*
 * RoutineText.swift — a routine from one sentence: "New papers on batteries, Mondays at 8,
 * only if there's something new". Finds the days, the time or what else starts it ("when I plug
 * in", RoutineStart), how often, and whether it should stay quiet, in English and German. What
 * it can't place stays in what the routine does.
 */

import Foundation

public struct RoutineText: Equatable, Sendable {
    public var task: String
    public var hour = 7
    public var minute = 0
    /// 1 = Sunday … 7 = Saturday
    public var weekdays = Set(1...7)
    /// every N hours from the time on
    public var repeatHours: Int?
    /// only tell me when there's something new, or the condition holds
    public var quiet = false
    /// what starts it, instead of the clock
    public var start: RoutineStart?

    public var name: String { Self.name(task) }

    public static let repeats = [1, 2, 3, 4, 6, 12]

    /// nil when nothing is left to do.
    public init?(_ said: String) {
        var t = said.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "\n", with: " ")
        /// Takes the first match out, and gives its groups.
        func take(_ pattern: String) -> [String?]? {
            guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let r = Range(m.range, in: t) else { return nil }
            let groups = (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: t).map { String(t[$0]) } }
            t.replaceSubrange(r, with: " ")
            return groups
        }

        // quiet: the plain wish goes, a condition stays in the words
        if take(#",?\s*\b(?:and\s+|but\s+)?(?:only\s+)?(?:tell me\s+|let me know\s+)?(?:only\s+)?(?:if|when)\s+(?:there's|there is|there are|it's|something's|something is)\s*(?:something|anything)?\s*new\b"#) != nil
            || take(#",?\s*\b(?:aber\s+|und\s+)?(?:sag mir\s+|melde dich\s+)?nur,?\s*(?:wenn|falls)\s+es\s+(?:etwas|was)?\s*neues\s+gibt\b"#) != nil {
            quiet = true
        }
        // "when I plug in", before "tell me when" is taken for a condition
        let whole = t
        if !Self.isTimed(t) { start = RoutineStart.take(from: &t) }
        if quiet {} else if t.range(of: #"\b(?:only|tell me|let me know)\s+(?:if|when|once)\b|\bnur,?\s+(?:wenn|falls)\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
            quiet = true
        }

        // how often. What starts with something has no hours: they stay in the words
        let clocked = start == nil
        let counts = ["two": 2, "three": 3, "four": 4, "six": 6, "twelve": 12, "zwei": 2, "drei": 3, "vier": 4, "sechs": 6, "zwölf": 12]
        if !clocked {} else if let g = take(#"\b(?:every|alle)\s+(\d{1,2}|[a-zäöü]+)\s+(?:hours|hrs|stunden)\b"#), let w = g[1]?.lowercased() {
            if let n = Int(w) ?? counts[w] { repeatHours = Self.repeats.min { abs($0 - n) < abs($1 - n) } } else { t = said }
        } else if take(#"\b(?:every hour|hourly|jede stunde|stündlich)\b"#) != nil { repeatHours = 1 }

        // which days
        let all: [(String, Int)] = [("sunday", 1), ("monday", 2), ("tuesday", 3), ("wednesday", 4), ("thursday", 5), ("friday", 6), ("saturday", 7),
                                    ("sonntag", 1), ("montag", 2), ("dienstag", 3), ("mittwoch", 4), ("donnerstag", 5), ("freitag", 6), ("samstag", 7), ("sonnabend", 7)]
        let day = "(?:" + all.map(\.0).joined(separator: "|") + ")s?"
        enum Part { case morning, noon, afternoon, evening, night }
        var part: Part?
        if let g = take(#"\b(?:(?:on|every|each|am|an|jeden|jede)\s+)?("# + day + #"(?:\s*(?:,|and|und|&|or|oder)\s*(?:(?:on|every|jeden|am)\s+)?"# + day + #")*)(?:\s+(morning|noon|afternoon|evening|night)s?)?\b"#), let list = g[1]?.lowercased() {
            weekdays = Set(all.filter { list.contains($0.0) }.map(\.1))
            part = ["morning": .morning, "noon": .noon, "afternoon": .afternoon, "evening": .evening, "night": .night][g[2]?.lowercased() ?? ""]
        } else if take(#"\b(?:(?:on|every)\s+)?(?:weekdays?|workdays?|working days?)\b|\b(?:an\s+)?werktag(?:en|s)\b|\bunter der woche\b"#) != nil {
            weekdays = Set(2...6)
        } else if take(#"\b(?:on|at|every)\s+(?:the\s+)?weekends?\b|\bweekends\b|\b(?:am|jedes)\s+wochenende\b"#) != nil {
            weekdays = [1, 7]
        }
        let parts: [(String, Part)] = [
            (#"\b(?:(?:every|each|in the|at)\s+)morning\b|\bjeden\s+morgen\b|\bmorgens\b|\bam\s+morgen\b"#, .morning),
            (#"\bat noon\b|\bmittags\b"#, .noon),
            (#"\b(?:every|each|in the)\s+afternoon\b|\bnachmittags\b|\bjeden\s+nachmittag\b"#, .afternoon),
            (#"\b(?:every|each|in the)\s+evening\b|\bjeden\s+abend\b|\babends\b"#, .evening),
            (#"\b(?:every|each|at)\s+night\b|\bjede\s+nacht\b|\bnachts\b"#, .night),
        ]
        for (p, what) in parts where part == nil && clocked { if take(p) != nil { part = what } }
        _ = take(#"\b(?:every day|each day|daily|jeden tag|täglich)\b"#)

        // the time: "at 7", "7:30", "7 pm", "um 7 Uhr 30", "halb acht"
        var h: Int?, m = 0, isExact = false   // exact: said with am, pm or in 24 hours
        let hours = ["eins": 1, "zwei": 2, "drei": 3, "vier": 4, "fünf": 5, "sechs": 6, "sieben": 7, "acht": 8, "neun": 9, "zehn": 10, "elf": 11, "zwölf": 12]
        if !clocked {} else if let g = take(#"\b(?:um\s+)?halb\s+("# + hours.keys.joined(separator: "|") + #"|\d{1,2})\b"#), let w = g[1]?.lowercased(), let n = Int(w) ?? hours[w] {
            h = (n + 23) % 24; m = 30
        } else if take(#"\b(?:at\s+)?midnight\b|\bum mitternacht\b"#) != nil {
            h = 0; isExact = true
        } else if let g = take(#"\b(?:at\s+|um\s+)?(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm|a\.m\.|p\.m\.)(?![a-z])"#), let n = Int(g[1] ?? ""), n <= 12 {
            h = n % 12 + (g[3]?.lowercased().hasPrefix("p") == true ? 12 : 0); m = Int(g[2] ?? "") ?? 0; isExact = true
        } else if let g = take(#"\b(?:um\s+)?(\d{1,2})(?:[:.](\d{2}))?\s*uhr(?:\s+(\d{2}))?\b"#), let n = Int(g[1] ?? "") {
            h = n; m = Int(g[2] ?? g[3] ?? "") ?? 0
        } else if let g = take(#"\b(?:at\s+|um\s+)?([01]?\d|2[0-3]):([0-5]\d)\b"#), let n = Int(g[1] ?? "") {
            h = n; m = Int(g[2] ?? "") ?? 0
        } else if let g = take(#"\b(?:at|um)\s+(\d{1,2})(?:\s+o'clock)?(?=\s*(?:$|[,.;]|(?:every|on|each|daily|only|if|in|and|tell|let|nur|und|jeden|am)\b))"#), let n = Int(g[1] ?? "") {
            h = n
        }
        if var n = h, n < 24, m < 60 {
            if !isExact, n < 12, n > 0 {
                switch part {
                case .evening, .afternoon: n += 12
                case .noon where n < 6: n += 12
                case .night where n >= 6: n += 12
                default: break
                }
            }
            hour = n; minute = m
        } else if let part {
            hour = switch part { case .morning: 7; case .noon: 12; case .afternoon: 15; case .evening: 20; case .night: 22 }
        } else if repeatHours != nil { hour = 8 }

        // what's left is what it does
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+([,.;:!?])"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"([,;:])[,;:.]+"#, with: "$1", options: .regularExpression)
        let edge = #"^(?:[\s,;:.]+|(?:and|und|then|dann)\b)+|(?:[\s,;:.]+|\b(?:and|und|at|um|on)\s*$)+$"#
        t = t.replacingOccurrences(of: edge, with: "", options: [.regularExpression, .caseInsensitive])
        // "Tell me when a download is done" is all of it
        if start != nil, t.range(of: #"^(?:please\s+)?(?:tell|remind|notify|ping|warn|alert)\s+me$|^(?:please\s+)?let me know$|^(?:bitte\s+)?(?:sag|erinner|erinnere)\s+(?:mir|mich)(?:\s+bescheid)?$|^bescheid$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            t = whole.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let first = t.first else { return nil }
        task = first.uppercased() + t.dropFirst()
    }

    /// It has days and a time, side by side ("weekdays at 5"): "when I leave work" is then only what it's about.
    private static func isTimed(_ t: String) -> Bool {
        let days = #"(?:every\s+(?:single\s+)?(?:day|morning|evening|night|afternoon)|each\s+day|daily|weekdays?|weekends?|(?:mon|tues|wednes|thurs|fri|satur|sun)days?|jeden\s+(?:tag|morgen|abend)|täglich|werktags|(?:mon|diens|donners|frei|sams|sonn)tags?|mittwochs?)"#
        let time = #"(?:(?:at|um)\s+\d{1,2}\b|\d{1,2}:\d{2}\b|\d{1,2}\s*(?:am|pm|uhr)\b)"#
        return t.range(of: "\\b\(days),?\\s+\(time)|\\b\(time)(?:\\s*(?:am|pm|uhr))?,?\\s+(?:on\\s+|am\\s+)?\(days)\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// A short name: the first words, cut between two of them.
    public static func name(_ task: String) -> String {
        let clean = task.split(whereSeparator: \.isNewline).first.map(String.init) ?? task
        guard clean.count > 30 else { return clean }
        var out = ""
        for w in clean.split(separator: " ") {
            guard out.count + w.count < 29 else { break }
            out += (out.isEmpty ? "" : " ") + w
        }
        return (out.isEmpty ? String(clean.prefix(28)) : out).trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:")) + "…"
    }

    /// The time some steps of 15 minutes later, around the clock.
    public static func move(hour: Int, minute: Int, steps: Int) -> (hour: Int, minute: Int) {
        let q = ((hour * 4 + Int((Double(minute) / 15).rounded()) + steps) % 96 + 96) % 96
        return (q / 4, q % 4 * 15)
    }
}
