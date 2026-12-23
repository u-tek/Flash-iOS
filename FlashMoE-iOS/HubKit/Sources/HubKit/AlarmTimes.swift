/*
 * AlarmTimes.swift — reads the times, lengths and repeats a model writes for alarms and
 * timers ("7:30 am", "tomorrow 06:45", "in 20 minutes", "1h 30m", "weekdays"), the way
 * people say them, into dates and numbers. No clock or permission needed, so it's tested
 * on its own; the alarms themselves are in the app (AlarmTools).
 */

import Foundation

public enum AlarmTimes {
    public struct Clock: Equatable, Sendable {
        public var hour: Int
        public var minute: Int
        public init(_ hour: Int, _ minute: Int = 0) { self.hour = hour; self.minute = minute }
        /// "07:30"
        public var text: String { String(format: "%02d:%02d", hour, minute) }
    }

    // MARK: Lengths

    /// "10 minutes", "1h 30m", "an hour and a half", "90 seconds", "1:30:00", "05:00" (mm:ss);
    /// a bare number is minutes. Nil when it isn't a length, or isn't above zero.
    public static func duration(_ raw: String) -> TimeInterval? {
        var s = clean(raw)
        for lead in ["in ", "for ", "after "] where s.hasPrefix(lead) { s = String(s.dropFirst(lead.count)) }
        for tail in [" from now", " long", " timer"] where s.hasSuffix(tail) { s = String(s.dropLast(tail.count)) }
        if let n = Double(s) { return n > 0 && n.isFinite ? n * 60 : nil }
        if s.contains(":") {
            let parts = s.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
            guard parts.count == 2 || parts.count == 3, !parts.contains(where: { $0 == nil || $0! < 0 }) else { return nil }
            let v = parts.compactMap { $0 }
            guard v.dropFirst().allSatisfy({ $0 < 60 }) else { return nil }
            let secs = v.reduce(0) { $0 * 60 + $1 }
            return secs > 0 ? TimeInterval(secs) : nil
        }
        // "1h30m" → "1 h 30 m"
        s = s.replacingOccurrences(of: "([0-9])([a-z])", with: "$1 $2", options: .regularExpression)
            .replacingOccurrences(of: "([a-z])([0-9])", with: "$1 $2", options: .regularExpression)
        for (phrase, length) in [("half an? hour", "30 minutes"), ("half hour", "30 minutes"), ("half a minute", "30 seconds"),
                                 ("quarter of an hour", "15 minutes"), ("quarter hour", "15 minutes")] {
            s = s.replacingOccurrences(of: "\\b\(phrase)\\b", with: length, options: .regularExpression)
        }
        var total = 0.0, number: Double?, last = 0.0, sawUnit = false
        for w in s.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "-" }).map(String.init) {
            if w == "and" || w == "a" || w == "an" {
                if w != "and", number == nil { number = 1 }
            } else if w == "half" {
                // "an hour and a half", "two and a half hours"
                if sawUnit { total += last / 2; number = nil } else { number = (number ?? 0) + 0.5 }
            } else if let v = Double(w) ?? word(w) {
                number = (number.map { $0 >= 20 && v < 10 ? $0 + v : v }) ?? v
            } else if let unit = seconds(w) {
                guard let n = number else { return nil }
                total += n * unit
                last = unit; sawUnit = true; number = nil
            } else {
                return nil
            }
        }
        if number != nil, !(sawUnit && number == 1) { return nil }   // "ten" of what?
        return total > 0 && total.isFinite ? total : nil
    }

    /// "1 hour 30 minutes", "45 seconds"
    public static func words(_ seconds: TimeInterval) -> String {
        let t = Int(seconds.rounded())
        let parts = [(t / 3600, "hour"), (t % 3600 / 60, "minute"), (t % 60, "second")].filter { $0.0 > 0 }
        return parts.isEmpty ? "0 seconds" : parts.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }.joined(separator: " ")
    }

    // MARK: Times of day

    /// "7", "7am", "7:30 pm", "7.30", "19:05", "noon", "half past 7", "quarter to 8".
    public static func clock(_ raw: String) -> Clock? {
        var s = clean(raw)
        for lead in ["at ", "by "] where s.hasPrefix(lead) { s = String(s.dropFirst(lead.count)) }
        s = s.replacingOccurrences(of: " o'clock", with: "").replacingOccurrences(of: " oclock", with: "")
        switch s {
        case "noon", "midday": return Clock(12)
        case "midnight": return Clock(0)
        default: break
        }
        for (phrase, shift) in [("half past ", 30), ("quarter past ", 15), ("a quarter past ", 15), ("quarter to ", -15), ("a quarter to ", -15)]
            where s.hasPrefix(phrase) {
            guard let c = clock(String(s.dropFirst(phrase.count))) else { return nil }
            let t = (c.hour * 60 + c.minute + shift + 1440) % 1440
            return Clock(t / 60, t % 60)
        }
        var afternoon: Bool?
        for (words, pm) in [([" in the morning", "am"], false), ([" in the afternoon", " in the evening", " at night", "pm"], true)] {
            for w in words where s.hasSuffix(w) {
                afternoon = pm
                s = String(s.dropLast(w.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        let parts = s.split(whereSeparator: { $0 == ":" || $0 == "." || $0 == "h" }).map(String.init)
        guard (1...3).contains(parts.count), let first = parts.first else { return nil }
        let hour: Int, minute: Int
        if parts.count == 1, first.count == 4, let n = Int(first) {   // "0730"
            (hour, minute) = (n / 100, n % 100)
        } else {
            guard let h = Int(first) ?? word(first).map({ Int($0) }) else { return nil }
            guard let m = parts.count > 1 ? (parts[1].count == 2 ? Int(parts[1]) : nil) : 0 else { return nil }
            (hour, minute) = (h, m)
        }
        guard (0..<60).contains(minute), (0...24).contains(hour) else { return nil }
        guard let pm = afternoon else { return hour == 24 ? (minute == 0 ? Clock(0) : nil) : Clock(hour, minute) }
        if hour > 12 { return pm && hour < 24 ? Clock(hour, minute) : nil }   // "19:30 pm"
        guard hour > 0 else { return pm ? nil : Clock(0, minute) }
        return Clock(hour % 12 + (pm ? 12 : 0), minute)
    }

    // MARK: Days

    /// The days an alarm repeats on, 1 = Sunday … 7 = Saturday, Monday first.
    /// Empty: it doesn't repeat ("never", "once", ""). Nil: not days at all.
    public static func days(_ raw: String) -> [Int]? {
        var s = clean(raw)
        for lead in ["every ", "each ", "on "] where s.hasPrefix(lead) { s = String(s.dropFirst(lead.count)) }
        switch s {
        case "", "never", "no", "none", "once", "false", "one time", "one-time": return []
        case "day", "daily", "everyday", "every day", "all", "true", "week", "all week": return [2, 3, 4, 5, 6, 7, 1]
        case "weekday", "weekdays", "workday", "workdays", "work day", "work days", "mon-fri", "monday-friday", "monday to friday", "mon to fri":
            return [2, 3, 4, 5, 6]
        case "weekend", "weekends": return [7, 1]
        default: break
        }
        var found: Set<Int> = []
        for w in s.split(whereSeparator: { " ,;/&+".contains($0) }).map(String.init) where w != "and" {
            if let d = day(w) { found.insert(d); continue }
            let ends = w.split(separator: "-").compactMap { day(String($0)) }   // "mon-wed"
            guard ends.count == 2 else { return nil }
            var d = ends[0]
            while d != ends[1] { found.insert(d); d = d % 7 + 1 }
            found.insert(ends[1])
        }
        return found.isEmpty ? nil : [2, 3, 4, 5, 6, 7, 1].filter(found.contains)
    }

    /// "every day", "weekdays", "Mon, Wed"
    public static func words(days: [Int]) -> String {
        let set = Set(days)
        if set.isEmpty { return "once" }
        if set.count == 7 { return "every day" }
        if set == [2, 3, 4, 5, 6] { return "weekdays" }
        if set == [7, 1] { return "weekends" }
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        return [2, 3, 4, 5, 6, 7, 1].filter(set.contains).map { names[$0 - 1] }.joined(separator: ", ")
    }

    // MARK: Moments

    /// The next moment `raw` means: "07:30" (today, or tomorrow once it's past), "tomorrow 7am",
    /// "friday 18:00", "2026-12-24 07:30", "in 20 minutes". Nil when it can't be read or has passed.
    public static func date(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        let s = clean(raw)
        guard !s.isEmpty else { return nil }
        if s.hasPrefix("in ") || s.hasSuffix(" from now"), let d = duration(s) { return now.addingTimeInterval(d) }
        func at(_ c: Clock, _ day: Date) -> Date? { calendar.date(bySettingHour: c.hour, minute: c.minute, second: 0, of: day) }

        // a written date first: "2026-12-24", then a time or nothing
        if let r = s.range(of: #"^\d{4}-\d{2}-\d{2}"#, options: .regularExpression) {
            let n = s[r].split(separator: "-").compactMap { Int($0) }
            var rest = String(s[r.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " t,"))
            if let z = rest.range(of: #"(z|[+-]\d{2}:?\d{2})$"#, options: .regularExpression) {   // models add zones they don't mean
                rest = String(rest[..<z.lowerBound])
            }
            guard let c = clock(rest), let day = calendar.date(from: DateComponents(year: n[0], month: n[1], day: n[2])),
                  calendar.component(.day, from: day) == n[2], let d = at(c, day), d > now else { return nil }
            return d
        }
        let today = calendar.startOfDay(for: now)
        var words = s.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
        words.removeAll { $0 == "on" || $0 == "at" || $0 == "next" || $0 == "this" }
        var day: Date?, wanted: Int?
        if let i = words.firstIndex(where: { ["today", "tonight", "tomorrow"].contains($0) }) {
            day = calendar.date(byAdding: .day, value: words[i] == "tomorrow" ? 1 : 0, to: today)
            let night = words.remove(at: i) == "tonight"
            guard let c = clock(words.joined(separator: " ")), let day else { return nil }
            // "tonight at 9" is the evening
            let hour = night && c.hour < 12 && c.hour >= 5 ? c.hour + 12 : c.hour
            guard let d = at(Clock(hour, c.minute), day) else { return nil }
            return d > now ? d : nil
        }
        if let i = words.firstIndex(where: { Self.day($0) != nil }) { wanted = Self.day(words.remove(at: i)) }
        guard let c = clock(words.joined(separator: " ")) else { return nil }
        for ahead in 0...7 {
            guard let d = calendar.date(byAdding: .day, value: ahead, to: today).flatMap({ at(c, $0) }), d > now else { continue }
            if wanted == nil || calendar.component(.weekday, from: d) == wanted { return d }
        }
        return nil
    }

    // MARK: Which one

    /// An alarm or timer that's set, as much of it as is needed to find it again.
    public struct Entry: Equatable, Sendable {
        public var id: String
        public var label: String
        public var isTimer: Bool
        public var clock: Clock?
        public init(id: String, label: String, isTimer: Bool, clock: Clock? = nil) {
            self.id = id; self.label = label; self.isTimer = isTimer; self.clock = clock
        }
    }

    /// The ones `raw` means: an id (or its start), "all", "all timers", a label, a time, or
    /// "the timer" when there's just one. More than one that isn't "all" means: ask which.
    public static func pick(_ raw: String, from all: [Entry]) -> (found: [Entry], all: Bool) {
        var s = clean(raw)
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if id.count >= 4 {
            let hit = all.filter { $0.id.lowercased().hasPrefix(id) }
            if !hit.isEmpty { return (hit, false) }
        }
        for lead in ["the ", "my "] where s.hasPrefix(lead) { s = String(s.dropFirst(lead.count)) }
        let timers = all.filter(\.isTimer), alarms = all.filter { !$0.isTimer }
        switch s {
        case "all", "everything", "every one", "all of them", "all alarms and timers": return (all, true)
        case "all timers", "all my timers", "timers", "every timer": return (timers, true)
        case "all alarms", "all my alarms", "alarms", "every alarm": return (alarms, true)
        case "timer": return (timers, false)
        case "alarm": return (alarms, false)
        case "": return (all, false)
        default: break
        }
        let named = all.filter { clean($0.label) == s }
        if !named.isEmpty { return (named, false) }
        for tail in [" timer", " alarm"] where s.hasSuffix(tail) { s = String(s.dropLast(tail.count)) }
        if let c = clock(s) {
            let at = all.filter { $0.clock == c }
            if !at.isEmpty { return (at, false) }
        }
        return (all.filter { clean($0.label).contains(s) }, false)
    }

    // MARK: Words

    private static func clean(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "a.m.", with: "am").replacingOccurrences(of: "p.m.", with: "pm")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ."))
    }

    private static func seconds(_ unit: String) -> Double? {
        switch unit {
        case "s", "sec", "secs", "second", "seconds": return 1
        case "m", "min", "mins", "minute", "minutes": return 60
        case "h", "hr", "hrs", "hour", "hours": return 3600
        case "d", "day", "days": return 86_400
        default: return nil
        }
    }

    private static let small = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
                                "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
    private static let tens = ["twenty": 20.0, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "ninety": 90]
    private static func word(_ w: String) -> Double? { small.firstIndex(of: w).map(Double.init) ?? tens[w] }

    private static func day(_ w: String) -> Int? {
        let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        var w = w
        if w.count > 4, w.hasSuffix("s") { w.removeLast() }   // "mondays"; "tues", "thurs" stay
        guard w.count >= 3, let i = names.firstIndex(where: { $0.hasPrefix(w) }) else { return nil }
        return i + 1
    }
}
