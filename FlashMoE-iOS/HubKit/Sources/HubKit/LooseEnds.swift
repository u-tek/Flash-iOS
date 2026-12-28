/*
 * LooseEnds.swift — what the user said they would do and hasn't done yet: the list, what's due,
 * and the one message a day about it with its reason. LooseReading.swift finds them.
 */

import Foundation

/// Something the user said they'd do.
public struct LooseEnd: Codable, Hashable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable { case open, done, notMine }

    /// Where it was said.
    public struct Place: Codable, Hashable, Sendable {
        public enum Kind: String, Codable, Sendable { case chat, recording, journal }
        public var kind: Kind
        public var id: UUID
        public var title: String
        /// Where in a recording, in seconds.
        public var start: Double?

        public init(_ kind: Kind, _ id: UUID, title: String, start: Double? = nil) { self.kind = kind; self.id = id; self.title = title; self.start = start }
    }

    public var id: UUID
    /// "Send Anna the lease"
    public var text: String
    /// Their own words: "I'll send Anna the lease tomorrow."
    public var sentence: String
    public var place: Place
    public var said: Date
    /// The day they named, "2026-12-29".
    public var due: String?
    public var state: State
    public var closed: Date?
    /// Put off until this day.
    public var later: String?
    /// The days there was a message about it.
    public var told: [String]

    public init(id: UUID = UUID(), text: String, sentence: String, place: Place, said: Date, due: String? = nil, state: State = .open, closed: Date? = nil, later: String? = nil, told: [String] = []) {
        self.id = id; self.text = text; self.sentence = sentence; self.place = place; self.said = said; self.due = due
        self.state = state; self.closed = closed; self.later = later; self.told = told
    }

    private enum CodingKeys: String, CodingKey { case id, text, sentence, place, said, due, state, closed, later, told }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        sentence = try c.decode(String.self, forKey: .sentence)
        place = try c.decode(Place.self, forKey: .place)
        said = try c.decode(Date.self, forKey: .said)
        due = try c.decodeIfPresent(String.self, forKey: .due)
        state = (try? c.decodeIfPresent(State.self, forKey: .state)) ?? .open
        closed = try c.decodeIfPresent(Date.self, forKey: .closed)
        later = try c.decodeIfPresent(String.self, forKey: .later)
        told = try c.decodeIfPresent([String].self, forKey: .told) ?? []
    }

    /// The first day it's worth a message: the day it was put off to, the day they named, or two days after they said it.
    public func comes(_ c: Calendar = .current) -> String {
        if let later { return max(later, due ?? later) }
        return due ?? NamedDay.written(c.date(byAdding: .day, value: 2, to: said) ?? said, c)
    }

    /// "You said on Tuesday: “I'll send Anna the lease tomorrow.”"
    public func reason(on day: Date, calendar c: Calendar = .current) -> String {
        "You said \(Self.when(said, from: day, calendar: c)): “\(quote)”"
    }

    /// The sentence without its own quotation marks, cut where it gets long.
    public var quote: String {
        let t = sentence.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”„ \n"))
        return t.count > 200 ? t.prefix(199).trimmingCharacters(in: .whitespaces) + "…" : t
    }

    /// "today", "yesterday", "on Tuesday", "on 12 December"
    public static func when(_ said: Date, from day: Date, calendar c: Calendar = .current) -> String {
        let n = c.dateComponents([.day], from: c.startOfDay(for: said), to: c.startOfDay(for: day)).day ?? 0
        if n <= 0 { return "today" }
        if n == 1 { return "yesterday" }
        return "on " + spoken(said, n < 7 ? "EEEE" : "d MMMM", c)
    }

    /// The day it's for: "Today", "Tomorrow", "Friday", "12 January"; a day that has passed is "Since Friday".
    public func dueName(on day: Date, calendar c: Calendar = .current) -> String? {
        guard let due, let d = NamedDay.date(due, c) else { return nil }
        let n = c.dateComponents([.day], from: c.startOfDay(for: day), to: d).day ?? 0
        switch n {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case 2..<7: return Self.spoken(d, "EEEE", c)
        case -1: return "Since yesterday"
        case -6 ..< -1: return "Since " + Self.spoken(d, "EEEE", c)
        default: return (n < 0 ? "Since " : "") + Self.spoken(d, "d MMMM", c)
        }
    }

    private static func spoken(_ d: Date, _ form: String, _ c: Calendar) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = c; f.timeZone = c.timeZone
        f.dateFormat = form
        return f.string(from: d)
    }
}

/// All of them, and the messages that are planned.
public struct LooseEnds: Codable, Equatable, Sendable {
    /// A message that's set to come: one a day at most.
    public struct Telling: Codable, Hashable, Sendable {
        public var end: UUID
        public var at: Date
    }

    public private(set) var all: [LooseEnd]
    public private(set) var planned: [Telling]
    /// The last day there was a message.
    public private(set) var lastTold: String?
    /// The same one never comes more than this often.
    public static let mostTold = 2

    public init(_ all: [LooseEnd] = []) { self.all = all; planned = [] }

    private enum CodingKeys: String, CodingKey { case all, planned, lastTold }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        all = try c.decodeIfPresent([LooseEnd].self, forKey: .all) ?? []
        planned = try c.decodeIfPresent([Telling].self, forKey: .planned) ?? []
        lastTold = try c.decodeIfPresent(String.self, forKey: .lastTold)
    }

    public subscript(_ id: UUID) -> LooseEnd? { all.first { $0.id == id } }
    public var open: [LooseEnd] { all.filter { $0.state == .open } }

    // MARK: what was found

    /// Adds what's new. The same thing said again isn't a second one: it takes the new words and day.
    /// One that was done comes back only if it was said again after that; one that wasn't theirs stays away.
    public mutating func add(_ new: [LooseEnd]) {
        for n in new.sorted(by: { $0.said < $1.said }) {
            guard let i = all.lastIndex(where: { Remembering.alike($0.text, n.text) }) else { all.append(n); continue }
            switch all[i].state {
            case .notMine: continue
            case .done: if let c = all[i].closed, n.said > c { all.append(n) }
            case .open:
                guard n.said > all[i].said else { continue }
                all[i].sentence = n.sentence; all[i].place = n.place; all[i].said = n.said
                if let d = n.due, d != all[i].due { all[i].due = d; all[i].later = nil }
            }
        }
    }

    /// Done, or taken back, or not theirs.
    public mutating func close(_ id: UUID, as state: LooseEnd.State = .done, at now: Date = Date()) {
        change(id) { $0.state = state; $0.closed = state == .open ? nil : now; if state == .open { $0.later = nil } }
        if state != .open { planned.removeAll { $0.end == id && $0.at > now } }
    }

    public mutating func put(_ id: UUID, off day: String) {
        change(id) { $0.later = day }
    }

    /// Puts one back as it was.
    public mutating func restore(_ e: LooseEnd) {
        if let i = all.firstIndex(where: { $0.id == e.id }) { all[i] = e } else { all.append(e) }
    }

    private mutating func change(_ id: UUID, _ how: (inout LooseEnd) -> Void) {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        how(&all[i])
    }

    /// Whose place is gone goes too, and what's more than three months old.
    public mutating func tidy(now: Date = Date(), calendar c: Calendar = .current, stays: (LooseEnd.Place) -> Bool = { _ in true }) {
        let old = now.addingTimeInterval(-90 * 86_400), day = NamedDay.written(old, c)
        all.removeAll { e in
            if !stays(e.place) { return true }
            return e.state == .open ? e.said < old && (e.due ?? day) <= day && (e.later ?? day) <= day : (e.closed ?? e.said) < old
        }
        let ids = Set(all.map(\.id))
        planned.removeAll { !ids.contains($0.end) && $0.at > now }
    }

    // MARK: the page

    /// What's due by that day, what isn't yet, and what was put off, each with the next one first.
    public func groups(on now: Date = Date(), calendar c: Calendar = .current) -> (due: [LooseEnd], open: [LooseEnd], later: [LooseEnd]) {
        let day = NamedDay.written(now, c)
        let mine = open.sorted { a, b in
            switch (a.due, b.due) {
            case let (x?, y?) where x != y: return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.said > b.said
            }
        }
        let later = mine.filter { ($0.later ?? "") > day }.sorted { ($0.later ?? "") < ($1.later ?? "") }
        let rest = mine.filter { ($0.later ?? "") <= day }
        func isDue(_ e: LooseEnd) -> Bool { (e.due.map { $0 <= day } ?? false) || e.later != nil }
        return (rest.filter(isDue), rest.filter { !isDue($0) }, later)
    }

    // MARK: one message a day

    /// The one to bring up on a day: never told before what was, then the one that's been waiting longest.
    /// A second message comes three days after the first at the earliest, or on the day it was put off to
    /// since; there's never a third.
    private func pick(on day: Date, told: [UUID: [String]], _ c: Calendar) -> LooseEnd? {
        let name = NamedDay.written(day, c), oldest = NamedDay.written(c.date(byAdding: .day, value: -30, to: day) ?? day, c)
        let again = NamedDay.written(c.date(byAdding: .day, value: -3, to: day) ?? day, c)
        return open.filter { e in
            // what's in the journal stays behind its lock
            guard e.place.kind != .journal else { return false }
            let t = told[e.id] ?? e.told, last = t.last ?? "", comes = e.comes(c)
            guard comes <= name, comes >= oldest, t.count < Self.mostTold else { return false }
            return last <= again || (e.later ?? "") > last
        }.min { a, b in
            let x = (told[a.id] ?? a.told).count, y = (told[b.id] ?? b.told).count
            return x != y ? x < y : (a.comes(c), a.said, a.id.uuidString) < (b.comes(c), b.said, b.id.uuidString)
        }
    }

    /// Plans the messages of the next days, one a day at most and none on a day with nothing due.
    /// `minutes`: the time of day; nil plans none. What was planned and has passed counts as told.
    public mutating func plan(from now: Date = Date(), minutes: Int?, days: Int = 14, calendar c: Calendar = .current) {
        for p in planned where p.at <= now {
            let day = NamedDay.written(p.at, c)
            change(p.end) { if !$0.told.contains(day) { $0.told.append(day) } }
            lastTold = max(lastTold ?? day, day)
        }
        planned = []
        guard let minutes else { return }
        var told: [UUID: [String]] = [:]
        for n in 0..<days {
            guard let day = c.date(byAdding: .day, value: n, to: c.startOfDay(for: now)),
                  let at = c.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day), at > now else { continue }
            let name = NamedDay.written(day, c)
            guard name != lastTold, let e = pick(on: day, told: told, c) else { continue }
            told[e.id] = (told[e.id] ?? e.told) + [name]
            planned.append(Telling(end: e.id, at: at))
        }
    }
}
