/*
 * PCAsk.swift — what a program on the PC (Claude Code, mostly) asks this phone for: a photo, the
 * calendar, a contact, the clipboard, or an answer.
 *
 * Nothing goes there before the user says yes. All the words in a request come from the program
 * that asks: they're shown, and nothing else is done with them.
 */

import Foundation

public struct PCAsk: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case photo, calendar, add, contact, clipboard, question, unknown }

    /// The request's name on the PC. It isn't part of the request itself.
    public var id = ""
    public var kind: Kind
    /// "Claude Code"
    public var from: String
    /// The folder it works in there.
    public var folder: String
    public var why: String, what: String
    public var choices: [String]
    /// today, tomorrow or 2026-12-28
    public var day: String
    public var days: Int
    public var title: String, start: String, minutes: Int, place: String, notes: String
    /// Nobody waits for it after this.
    public var until: Date

    private enum CodingKeys: String, CodingKey {
        case kind, from, why, what, choices, day, days, title, start, minutes, place, notes, until
        case folder = "in"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ k: CodingKeys, _ most: Int) -> String { ((try? c.decodeIfPresent(String.self, forKey: k)) ?? nil).map { String($0.prefix(most)) } ?? "" }
        func number(_ k: CodingKeys) -> Int { ((try? c.decodeIfPresent(Int.self, forKey: k)) ?? nil) ?? 0 }
        kind = Kind(rawValue: text(.kind, 20)) ?? .unknown
        let who = text(.from, 41).trimmingCharacters(in: .whitespaces)
        from = who.isEmpty ? "A program" : who
        folder = text(.folder, 61); why = text(.why, 161); what = text(.what, 401)
        choices = Array((((try? c.decodeIfPresent([String].self, forKey: .choices)) ?? nil) ?? []).prefix(6))
        day = text(.day, 10); days = min(31, max(1, number(.days)))
        title = text(.title, 121); start = text(.start, 16); minutes = number(.minutes); place = text(.place, 121); notes = text(.notes, 401)
        until = Date(timeIntervalSince1970: TimeInterval(number(.until)))
    }

    public init(_ kind: Kind, from: String = "Claude Code", folder: String = "", why: String = "", what: String = "", choices: [String] = [], day: String = "", days: Int = 1,
                title: String = "", start: String = "", minutes: Int = 0, place: String = "", notes: String = "", until: Date = Date().addingTimeInterval(300), id: String = "") {
        self.kind = kind; self.from = from; self.folder = folder; self.why = why; self.what = what; self.choices = choices; self.day = day; self.days = days
        self.title = title; self.start = start; self.minutes = minutes; self.place = place; self.notes = notes; self.until = until; self.id = id
    }

    /// As the PC writes it, with the time in seconds: a notification carries the request too.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind); try c.encode(from, forKey: .from); try c.encode(folder, forKey: .folder)
        try c.encode(why, forKey: .why); try c.encode(what, forKey: .what); try c.encode(choices, forKey: .choices)
        try c.encode(day, forKey: .day); try c.encode(days, forKey: .days)
        try c.encode(title, forKey: .title); try c.encode(start, forKey: .start); try c.encode(minutes, forKey: .minutes)
        try c.encode(place, forKey: .place); try c.encode(notes, forKey: .notes)
        try c.encode(Int(until.timeIntervalSince1970), forKey: .until)
    }

    public func isOver(_ now: Date = Date()) -> Bool { until <= now }

    /// "Claude Code wants a photo"
    public var headline: String {
        switch kind {
        case .photo: "\(from) wants a photo"
        case .calendar: "\(from) wants to read your calendar"
        case .add: "\(from) wants to add to your calendar"
        case .contact: "\(from) wants a contact"
        case .clipboard: "\(from) wants your clipboard"
        case .question: "\(from) asks"
        case .unknown: "\(from) wants something this app can't do"
        }
    }

    /// What exactly: every word of it, before a yes.
    public func lines(_ now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> [String] {
        var out: [String] = []
        switch kind {
        case .photo, .contact, .question: out = [what]
        case .calendar: out = [span(now, calendar: calendar, locale: locale)]
        case .add: out = [title, when(calendar: calendar, locale: locale), place, notes]
        case .clipboard, .unknown: break
        }
        return (out + [why]).filter { !$0.isEmpty }
    }

    /// "flash-ios on DESKTOP"
    public func whereFrom(_ pc: String) -> String { folder.isEmpty ? pc : "\(folder) on \(pc)" }

    // MARK: days

    /// The first of the days, at midnight.
    public func firstDay(_ now: Date = Date(), calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: now)
        switch day {
        case "", "today": return today
        case "tomorrow": return calendar.date(byAdding: .day, value: 1, to: today)
        default: return Self.moment(day, calendar: calendar)
        }
    }
    public func lastDay(_ now: Date = Date(), calendar: Calendar = .current) -> Date? {
        firstDay(now, calendar: calendar).flatMap { calendar.date(byAdding: .day, value: days - 1, to: $0) }
    }
    private func span(_ now: Date, calendar: Calendar, locale: Locale) -> String {
        guard let a = firstDay(now, calendar: calendar), let b = lastDay(now, calendar: calendar) else { return day }
        var f = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated).day().month(.abbreviated)
        if calendar.component(.year, from: a) != calendar.component(.year, from: now) { f = f.year() }
        return days == 1 ? a.formatted(f) : "\(a.formatted(f)) – \(b.formatted(f))"
    }

    /// The new entry: when it starts, and whether it takes the whole day.
    public func entry(calendar: Calendar = .current) -> (start: Date, allDay: Bool)? {
        Self.moment(start, calendar: calendar).map { ($0, start.count <= 10) }
    }
    private func when(calendar: Calendar, locale: Locale) -> String {
        guard let e = entry(calendar: calendar) else { return start }
        let day = e.start.formatted(Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated).day().month(.abbreviated).year())
        if e.allDay { return day }
        let time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        return "\(day), \(e.start.formatted(time)) – \(e.start.addingTimeInterval(TimeInterval(max(5, minutes) * 60)).formatted(time))"
    }

    /// "2026-12-28" or "2026-12-28 09:30", and nothing that isn't a day.
    private static func moment(_ s: String, calendar: Calendar) -> Date? {
        let n = s.split(whereSeparator: { "- :".contains($0) }).map { Int($0) ?? -1 }
        guard n.count == 3 || n.count == 5, !n.contains(-1) else { return nil }
        var c = DateComponents(year: n[0], month: n[1], day: n[2])
        if n.count == 5 { c.hour = n[3]; c.minute = n[4] }
        c.calendar = calendar
        c.timeZone = calendar.timeZone
        guard (1...12).contains(n[1]), (1...31).contains(n[2]), n.count == 3 || ((0...23).contains(n[3]) && (0...59).contains(n[4])),
              let d = calendar.date(from: c), calendar.component(.day, from: d) == n[2] else { return nil }
        return d
    }

    /// One entry as it's sent: "2026-12-28 09:30–10:15 Dentist @ Main Street". Notes stay on the phone.
    public static func line(_ title: String, from: Date, to: Date, allDay: Bool, place: String?, calendar: Calendar = .current) -> String {
        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        func day(_ d: Date) -> String { let c = calendar.dateComponents([.year, .month, .day], from: d); return "\(c.year ?? 0)-\(two(c.month ?? 0))-\(two(c.day ?? 0))" }
        func time(_ d: Date) -> String { let c = calendar.dateComponents([.hour, .minute], from: d); return "\(two(c.hour ?? 0)):\(two(c.minute ?? 0))" }
        let isOneDay = calendar.isDate(from, inSameDayAs: to)
        let when = allDay ? day(from) + (isOneDay ? "" : " – \(day(to))") + " all day" : "\(day(from)) \(time(from))–" + (isOneDay ? "" : day(to) + " ") + time(to)
        let where_ = (place ?? "").split(whereSeparator: \.isNewline).joined(separator: ", ")
        return "\(when) \(title.isEmpty ? "(no title)" : title)" + (where_.isEmpty ? "" : " @ \(where_)")
    }

    // MARK: always

    /// The calendar without asking, for one program and only as far ahead as the user said yes to.
    public struct Always: Codable, Equatable, Sendable {
        public var from: String
        /// Days after today: 0 is today alone.
        public var ahead: Int
        public init(from: String, ahead: Int) { self.from = from; self.ahead = ahead }

        /// "Today" or "The next 7 days"
        public var word: String { ahead == 0 ? "Today" : "The next \(ahead + 1) days" }
    }

    /// What "always" would mean for this request; nil where it isn't offered: anything but reading
    /// the calendar, and days that are gone.
    public func always(_ now: Date = Date(), calendar: Calendar = .current) -> Always? {
        guard kind == .calendar, let a = firstDay(now, calendar: calendar), let b = lastDay(now, calendar: calendar) else { return nil }
        let today = calendar.startOfDay(for: now)
        guard a >= today, let n = calendar.dateComponents([.day], from: today, to: b).day, n <= 60 else { return nil }
        return Always(from: from, ahead: n)
    }
    public func isAllowed(by all: [Always], _ now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let mine = always(now, calendar: calendar) else { return false }
        return all.contains { $0.from == mine.from && $0.ahead >= mine.ahead }
    }
    /// With one more: the wider one stays.
    public static func adding(_ new: Always, to all: [Always]) -> [Always] {
        if let old = all.first(where: { $0.from == new.from }), old.ahead >= new.ahead { return all }
        return all.filter { $0.from != new.from } + [new]
    }

    // MARK: the answer

    /// What goes back. A picture comes with a photo and with nothing else.
    public struct Answer: Encodable, Equatable, Sendable {
        public var yes: Bool
        public var text: String?
        public var picture: Data?
        public var why: String?
        public static func yes(_ text: String) -> Answer { Answer(yes: true, text: text) }
        public static func photo(_ jpeg: Data) -> Answer { Answer(yes: true, picture: jpeg) }
        public static func no(_ why: String? = nil) -> Answer { Answer(yes: false, why: why) }
    }
}
