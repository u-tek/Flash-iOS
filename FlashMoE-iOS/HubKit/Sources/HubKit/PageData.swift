/*
 * PageData.swift — what a page that was made for a profile can be given of the user's own: one
 * kind at a time, each asked for by name and for that page alone, as small plain JSON. The app
 * looks it up (ProfileData); what's asked for, its limits and what the page gets are here.
 *
 * Some of it is private: a page that has had any of that only asks a model on the phone or on
 * the user's PC from then on. Nothing a page has can leave the phone by itself (PageWall).
 */

import Foundation

public enum PageData {
    public enum Kind: String, CaseIterable, Sendable {
        case calendar, reminders, chats, files, recordings, pictures, songs, spending, journal

        /// Its switch on the profile's page.
        public var name: String {
            switch self {
            case .calendar: "Calendar"
            case .reminders: "Reminders"
            case .chats: "Chat titles"
            case .files: "Files"
            case .recordings: "Recordings"
            case .pictures: "Pictures"
            case .songs: "Songs"
            case .spending: "Spending"
            case .journal: "Journal numbers"
            }
        }

        /// In "Let “My week” see your calendar?"
        public var asked: String {
            switch self {
            case .calendar: "your calendar"
            case .reminders: "your reminders"
            case .chats: "the titles of your chats"
            case .files: "your files"
            case .recordings: "your recordings"
            case .pictures: "the pictures you made"
            case .songs: "your songs"
            case .spending: "what you’ve spent"
            case .journal: "your journal’s numbers"
            }
        }

        /// What of it, under the question.
        public var what: String {
            switch self {
            case .calendar: "What’s on, when and where."
            case .reminders: "What’s open and when it’s due."
            case .chats: "Titles and times, not what’s in them."
            case .files: "Names, sizes and dates. What’s in one only when you pick it."
            case .recordings: "Titles, times and what was said."
            case .pictures: "The ones made in this app."
            case .songs: "The ones made in this app."
            case .spending: "What your cloud accounts cost, by day."
            case .journal: "Which days you wrote, your mood and what’s counted. Not what you wrote."
            }
        }

        /// Only for a model on the phone or the PC, once a page has it. (A chat's title is too
        /// when the chat is: the app says so.)
        public var isPrivate: Bool {
            switch self {
            case .calendar, .reminders, .files, .recordings, .journal: true
            case .chats, .pictures, .songs, .spending: false
            }
        }

        /// How a page may call it.
        public init?(called s: String) {
            let k = s.lowercased().filter { $0.isLetter }
            if let x = Kind(rawValue: k) ?? Kind(rawValue: k + "s") ?? Kind(rawValue: String(k.dropLast())) { self = x; return }
            switch k {
            case "events", "event", "agenda", "schedule": self = .calendar
            case "todo", "todos", "tasks": self = .reminders
            case "conversations", "chattitles", "titles": self = .chats
            case "documents", "workspace": self = .files
            case "images", "photos": self = .pictures
            case "music": self = .songs
            case "costs", "cost", "money", "spend": self = .spending
            case "mood", "moods", "journalnumbers", "journaldays", "diary": self = .journal
            default: return nil
            }
        }

        fileprivate var limits: (days: Int, mostDays: Int, items: Int, mostItems: Int) {
            switch self {
            case .calendar: (7, 62, 200, 300)
            case .reminders: (0, 0, 100, 200)
            case .chats, .recordings, .songs: (0, 0, 50, 200)
            case .files: (0, 0, 100, 300)
            case .pictures: (0, 0, 12, 24)
            case .spending: (30, 365, 0, 0)
            case .journal: (30, 400, 0, 0)
            }
        }
    }

    // MARK: what's asked for

    /// What a page asked for, within its limits.
    public struct Wish: Equatable, Sendable {
        public var kind: Kind
        /// the first day, where that counts
        public var from: Date?
        public var days: Int
        public var most: Int
        /// one of them, for what's in it
        public var id: String?

        public init(_ kind: Kind, _ options: JSONValue? = nil, now: Date = Date(), calendar: Calendar = .current) throws {
            let l = kind.limits, o = options ?? .null
            self.kind = kind
            if let f = o["from"], f != .null {
                guard let d = PageData.date(f, now: now, calendar: calendar) else { throw ProviderError("from is “today”, “week” (its first day) or a date like 2026-12-28.") }
                from = calendar.startOfDay(for: d.at)
            }
            days = min(l.mostDays, max(min(1, l.mostDays), Self.number(o["days"]) ?? l.days))
            most = min(l.mostItems, max(min(1, l.mostItems), Self.number(o["most"]) ?? Self.number(o["limit"]) ?? l.items))
            id = o["id"]?.stringValue
        }

        private static func number(_ v: JSONValue?) -> Int? {
            guard let n = v?.doubleValue ?? v?.stringValue.flatMap(Double.init), n.isFinite else { return nil }
            return Int(min(1_000_000, max(-1_000_000, n)))
        }
    }

    /// "today", "week", "2026-12-28", "2026-12-28T09:30", what JavaScript makes of a date, or
    /// its milliseconds. `hasTime`: a time of day was said.
    static func date(_ v: JSONValue, now: Date = Date(), calendar c: Calendar = .current) -> (at: Date, hasTime: Bool)? {
        if let ms = v.doubleValue { return ms > 100_000_000_000 && ms < 10_000_000_000_000 ? (Date(timeIntervalSince1970: ms / 1000), true) : nil }
        guard let s = v.stringValue?.trimmingCharacters(in: .whitespaces).lowercased(), !s.isEmpty else { return nil }
        let today = c.startOfDay(for: now)
        func day(_ n: Int) -> (at: Date, hasTime: Bool)? { c.date(byAdding: .day, value: n, to: today).map { ($0, false) } }
        switch s {
        case "now": return (now, true)
        case "today": return day(0)
        case "tomorrow": return day(1)
        case "yesterday": return day(-1)
        case "week", "this week": return c.dateInterval(of: .weekOfYear, for: now).map { ($0.start, false) }
        case "month", "this month": return c.dateInterval(of: .month, for: now).map { ($0.start, false) }
        default: break
        }
        let n = s.split { !$0.isNumber }.map { Int($0) ?? -1 }
        guard n.count >= 3, n[0] >= 1970, n[0] < 3000, (1...12).contains(n[1]), (1...31).contains(n[2]), s.prefix(4).allSatisfy(\.isNumber) else { return nil }
        guard s.count > 10 else { return c.date(from: DateComponents(year: n[0], month: n[1], day: n[2])).map { ($0, false) } }
        guard n.count >= 5, (0..<24).contains(n[3]), (0..<60).contains(n[4]) else { return nil }
        var at = DateComponents(year: n[0], month: n[1], day: n[2], hour: n[3], minute: n[4])
        if s.hasSuffix("z") {
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(identifier: "UTC") ?? .current
            at.second = n.count > 5 ? n[5] : 0
            return utc.date(from: at).map { ($0, true) }
        }
        return c.date(from: at).map { ($0, true) }
    }

    /// "2026-12-28T09:30", local: `new Date()` in a page reads it as it's meant, a day alone it doesn't.
    public static func stamp(_ d: Date, _ c: Calendar = .current) -> String {
        let p = c.dateComponents([.year, .month, .day, .hour, .minute], from: d)
        func two(_ n: Int?) -> String { let n = n ?? 0; return n < 10 ? "0\(n)" : "\(n)" }
        return "\(p.year ?? 0)-\(two(p.month))-\(two(p.day))T\(two(p.hour)):\(two(p.minute))"
    }

    private static func words(_ s: String?, _ most: Int = 200) -> JSONValue {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return .null }
        return .string(String(t.prefix(most)))
    }
    private static func round(_ x: Double, _ places: Double = 100) -> JSONValue { .number(x.isFinite ? (x * places).rounded() / places : 0) }

    // MARK: what the page gets

    public struct Event: Sendable {
        public var title: String?, start: Date, end: Date, isAllDay: Bool, place: String?, calendar: String?
        public init(title: String?, start: Date, end: Date, isAllDay: Bool, place: String?, calendar: String?) {
            self.title = title; self.start = start; self.end = end; self.isAllDay = isAllDay; self.place = place; self.calendar = calendar
        }
    }
    public static func calendar(_ all: [Event], _ w: Wish, calendar c: Calendar = .current) -> JSONValue {
        .array(all.sorted { $0.start < $1.start }.prefix(w.most).map { e in
            ["title": words(e.title), "start": .string(stamp(e.start, c)), "end": .string(stamp(e.end, c)), "allDay": .bool(e.isAllDay), "place": words(e.place), "calendar": words(e.calendar)]
        })
    }

    public struct Reminder: Sendable {
        public var title: String?, due: Date?, hasTime: Bool, list: String?
        public init(title: String?, due: Date?, hasTime: Bool, list: String?) { self.title = title; self.due = due; self.hasTime = hasTime; self.list = list }
    }
    public static func reminders(_ all: [Reminder], _ w: Wish, calendar c: Calendar = .current) -> JSONValue {
        .array(all.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }.prefix(w.most).map { r in
            ["title": words(r.title), "due": r.due.map { .string(stamp($0, c)) } ?? .null, "allDay": .bool(r.due != nil && !r.hasTime), "list": words(r.list)]
        })
    }

    /// The two tools pages had for these before `hub.data`: a page made then still gets lines of text.
    public static func lines(_ found: JSONValue) -> String {
        let all = (found.arrayValue ?? []).map { o -> String in
            func said(_ k: String) -> String? { o[k]?.stringValue.map { o["allDay"]?.boolValue == true && $0.contains("T") ? String($0.prefix(10)) : $0.replacingOccurrences(of: "T", with: " ") } }
            var l = "- \(o["title"]?.stringValue ?? "(no title)")"
            if let a = said("start") { l += ": \(a)" + (o["allDay"]?.boolValue == true ? ", all day" : " – \(said("end")?.suffix(5) ?? "")") } else if let d = said("due") { l += " (due \(d))" }
            if let p = o["place"]?.stringValue { l += " @ \(p)" }
            if let c = o["calendar"]?.stringValue ?? o["list"]?.stringValue { l += " [\(c)]" }
            return l
        }
        return all.isEmpty ? "Nothing." : all.joined(separator: "\n")
    }

    public struct Chat: Sendable {
        public var title: String, started: Date, at: Date
        public init(title: String, started: Date, at: Date) { self.title = title; self.started = started; self.at = at }
    }
    public static func chats(_ all: [Chat], _ w: Wish, calendar c: Calendar = .current) -> JSONValue {
        .array(all.sorted { $0.at > $1.at }.prefix(w.most).map { ["title": words($0.title), "started": .string(stamp($0.started, c)), "at": .string(stamp($0.at, c))] })
    }

    public struct File: Sendable {
        public var name: String, folder: String, bytes: Int, at: Date
        public init(name: String, folder: String, bytes: Int, at: Date) { self.name = name; self.folder = folder; self.bytes = bytes; self.at = at }
    }
    public static func files(_ all: [File], _ w: Wish, calendar c: Calendar = .current) -> JSONValue {
        .array(all.sorted { $0.at > $1.at }.prefix(w.most).map { ["name": words($0.name), "folder": words($0.folder), "bytes": .number(Double($0.bytes)), "at": .string(stamp($0.at, c))] })
    }
    /// A file the user picked for the page.
    public static func picked(_ name: String, _ text: String) -> JSONValue { ["name": words(name), "text": .string(String(text.prefix(mostText))), "isCut": .bool(text.count > mostText)] }
    static let mostText = 100_000

    public struct Recording: Sendable {
        public var id: String, title: String, at: Date, seconds: Double, text: String?, notes: String?
        public init(id: String, title: String, at: Date, seconds: Double, text: String?, notes: String?) {
            self.id = id; self.title = title; self.at = at; self.seconds = seconds; self.text = text; self.notes = notes
        }
    }
    /// All of them by name, or one with what was said in it.
    public static func recordings(_ all: [Recording], _ w: Wish, calendar c: Calendar = .current) throws -> JSONValue {
        func short(_ r: Recording) -> [String: JSONValue] {
            ["id": .string(r.id), "title": words(r.title), "at": .string(stamp(r.at, c)), "seconds": round(r.seconds, 1), "hasText": .bool(r.text?.isEmpty == false)]
        }
        guard let id = w.id else { return .array(all.sorted { $0.at > $1.at }.prefix(w.most).map { .object(short($0)) }) }
        guard let r = all.first(where: { $0.id == id }) else { throw ProviderError("There’s no recording with that id.") }
        var o = short(r)
        o["text"] = words(r.text, mostText)
        o["notes"] = words(r.notes, 20_000)
        return .object(o)
    }

    /// `jpeg`: small, a few hundred points across.
    public struct Picture: Sendable {
        public var about: String?, at: Date, jpeg: Data
        public init(about: String?, at: Date, jpeg: Data) { self.about = about; self.at = at; self.jpeg = jpeg }
    }
    public static func pictures(_ all: [Picture], calendar c: Calendar = .current) -> JSONValue {
        .array(all.map { ["about": words($0.about), "at": .string(stamp($0.at, c)), "src": .string("data:image/jpeg;base64," + $0.jpeg.base64EncodedString())] })
    }

    public static func songs(_ all: [Song], _ w: Wish, calendar c: Calendar = .current) -> JSONValue {
        .array(all.sorted { $0.date > $1.date }.prefix(w.most).map { ["title": words($0.title), "style": words($0.style, 300), "seconds": round($0.seconds, 1), "at": .string(stamp($0.date, c))] })
    }

    public struct Cost: Sendable {
        public var at: Date, account: String, usd: Double
        public init(at: Date, account: String, usd: Double) { self.at = at; self.account = account; self.usd = usd }
    }
    /// The last days up to today: all of it, by day, by account.
    public static func spending(_ all: [Cost], budget: Double?, _ w: Wish, now: Date = Date(), calendar c: Calendar = .current) -> JSONValue {
        let days = lastDays(w.days, c.startOfDay(for: now), c)
        guard let first = days.first else { return [:] }
        var byDay: [Date: Double] = [:], byName: [String: Double] = [:], total = 0.0
        for e in all where e.at >= first && e.at <= now { byDay[c.startOfDay(for: e.at), default: 0] += e.usd; byName[e.account, default: 0] += e.usd; total += e.usd }
        return ["currency": "USD", "total": round(total, 10_000), "monthlyBudget": budget.map { round($0) } ?? .null,
                "days": .array(days.map { ["day": .string(stamp($0, c)), "usd": round(byDay[$0] ?? 0, 10_000)] }),
                "accounts": .array(byName.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { ["name": words($0.key), "usd": round($0.value, 10_000)] })]
    }

    /// The days that were written on, with the marks and numbers of the journal's own charts (so
    /// only what came back often enough to be one). Nothing of what was written, asked or read.
    public static func journal(_ all: [JournalEntry], _ w: Wish, now: Date = Date(), calendar c: Calendar = .current) -> JSONValue {
        let days = lastDays(w.days, JournalCounts.day(now, c), c)
        guard let first = days.first else { return [] }
        let words = all.reduce(into: [Date: Int]()) { $0[JournalCounts.day($1.at, c), default: 0] += $1.words }
        var found: [Date: (mood: Double?, numbers: [JSONValue], did: [JSONValue])] = [:]
        for s in JournalSeries.all(all, calendar: c) {
            for d in s.days where d.day >= first {
                var it = found[d.day] ?? (nil, [], [])
                if s.name == JournalSeries.mood { it.mood = d.value }
                else if s.chart == .dots { if d.value > 0 { it.did.append(.string(s.name)) } }
                else { it.numbers.append(["name": .string(s.name), "value": round(d.value), "unit": .string(s.unit)]) }
                found[d.day] = it
            }
        }
        return .array(days.filter { words[$0] != nil }.map { d in
            let it = found[d]
            return ["day": .string(stamp(d, c)), "words": .number(Double(words[d] ?? 0)), "mood": it?.mood.map { round($0, 10) } ?? .null, "numbers": .array(it?.numbers ?? []), "did": .array(it?.did ?? [])]
        })
    }

    private static func lastDays(_ n: Int, _ today: Date, _ c: Calendar) -> [Date] { (0..<n).reversed().compactMap { c.date(byAdding: .day, value: -$0, to: today) } }

    // MARK: adding a reminder

    /// What a page wants to add: shown and asked every time.
    public struct NewReminder: Equatable, Sendable {
        public var title: String, notes: String?, list: String?, due: Date?, hasTime: Bool

        public init(_ o: JSONValue, now: Date = Date(), calendar c: Calendar = .current) throws {
            func line(_ v: JSONValue?, _ most: Int) -> String? {
                guard let s = v?.stringValue?.split(whereSeparator: \.isWhitespace).joined(separator: " "), !s.isEmpty else { return nil }
                return String(s.prefix(most))
            }
            guard let t = line(o["title"], 200) else { throw ProviderError("A reminder needs a title.") }
            title = t; notes = line(o["notes"], 400); list = line(o["list"], 80)
            if let d = o["due"], d != .null, d.stringValue?.isEmpty != true {
                guard let at = PageData.date(d, now: now, calendar: c) else { throw ProviderError("due is a date like 2026-12-28 or 2026-12-28T09:30.") }
                due = at.at; hasTime = at.hasTime
            } else { due = nil; hasTime = false }
        }

        /// For the app's own tool.
        public func arguments(_ c: Calendar = .current) -> JSONValue {
            var a: [String: JSONValue] = ["title": .string(title)]
            if let notes { a["notes"] = .string(notes) }
            if let list { a["list"] = .string(list) }
            if let due { a["due"] = .string(hasTime ? PageData.stamp(due, c).replacingOccurrences(of: "T", with: " ") : String(PageData.stamp(due, c).prefix(10))) }
            return .object(a)
        }
    }

    // MARK: the app's tools

    /// The tools of the app a page may use: what happens on the phone and stays there. The weather
    /// is asked for by the app, for where the phone is.
    public static let tools: Set<String> = ["weather", "alarm_set", "alarm_list", "alarm_cancel", "timer_start", "translate_text", "offline_lookup"]
    /// Those that change something: asked every time, with what they're about to do.
    public static let changes: Set<String> = ["alarm_set", "alarm_cancel", "timer_start"]

    /// What the tools that read something of the user's read: they're asked for as that.
    public static func kind(ofTool name: String) -> Kind? {
        switch name {
        case "calendar_events": .calendar
        case "reminders_list", "reminders_add": .reminders
        default: nil
        }
    }

    /// What a tool is run with. A place a page names would be sent to the weather service, and so
    /// could anything else: it gets the same days for where the phone is, whatever it asks. And the
    /// translator would read a file of the user's by its name.
    public static func arguments(_ tool: String, _ a: JSONValue) throws -> JSONValue {
        switch tool {
        case "weather":
            let place = (a["place"]?.stringValue ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            guard ["", "here", "me", "near me", "my location", "current location"].contains(place) else { throw ProviderError("A page can only have the weather where the phone is.") }
            return ["days": 7]
        case "translate_text": return .object((a.objectValue ?? [:]).filter { ["text", "to", "from"].contains($0.key) })
        default: return a
        }
    }

    // MARK: in the page

    /// What a page finds as `hub`, after the app's own part of it (ask, storage).
    public static func script(isCard: Bool) -> String {
        """
        (() => { const call = window.__hubCall, hub = window.hub; delete window.__hubCall;
          const read = v => { try { return JSON.parse(v) } catch { return v } };
          hub.fetch = () => Promise.reject(new Error('\(PageWall.no)'));
          hub.data = (kind, options) => call('data', { kind: String(kind), args: JSON.stringify(options || {}) }).then(read);
          hub.remind = r => call('remind', { args: JSON.stringify(typeof r === 'string' ? { title: r } : r || {}) });
          hub.file = () => call('file').then(read);
          hub.tool = (name, args) => call('tool', { name: String(name), args: JSON.stringify(args || {}) }).then(read);
          hub.say = text => call('say', { text: String(text) }); hub.chat = text => call('chat', { text: String(text) }); hub.toast = text => call('toast', { text: String(text) });
          hub.isCard = \(isCard); })();
        """
    }

    /// While a page is tried where nobody sees it: made-up things in the same shape, and no way
    /// to get what it won't have later.
    public static func trial(now: Date = Date(), calendar c: Calendar = .current) -> String {
        let all = JSONValue.object(Dictionary(uniqueKeysWithValues: Kind.allCases.map { ($0.rawValue, sample($0, now: now, calendar: c)) }))
        return """
        (() => { const hub = window.hub || (window.hub = {}), all = \(all.jsonString.replacingOccurrences(of: "</", with: "<\\/"));
          const copy = v => JSON.parse(JSON.stringify(v === undefined ? null : v));
          hub.fetch = () => Promise.reject(new Error('\(PageWall.no)'));
          hub.data = async (kind, options) => { const v = all[String(kind).toLowerCase()]; if (v === undefined) throw new Error('hub.data has no “' + kind + '”: it has ' + Object.keys(all).join(', ')); return copy(kind === 'recordings' && options && options.id ? Object.assign({ text: 'Good morning. Let’s start.', notes: null }, v[0]) : v); };
          hub.remind = async r => 'Added'; hub.file = async () => ({ name: 'Notes.txt', text: 'First line\\nSecond line', isCut: false }); })();
        """
    }

    static func sample(_ k: Kind, now: Date = Date(), calendar c: Calendar = .current) -> JSONValue {
        guard let w = try? Wish(k, now: now, calendar: c) else { return .null }
        let today = c.startOfDay(for: now)
        func at(_ day: Int, _ hour: Double = 0) -> Date { today.addingTimeInterval(Double(day) * 86_400 + hour * 3600) }
        switch k {
        case .calendar:
            return calendar([Event(title: "Dentist", start: at(0, 9.5), end: at(0, 10), isAllDay: false, place: "Main Street 4", calendar: "Home"),
                             Event(title: "Team lunch", start: at(1, 12), end: at(1, 13), isAllDay: false, place: nil, calendar: "Work"),
                             Event(title: "Holiday", start: at(3), end: at(4), isAllDay: true, place: nil, calendar: "Home")], w, calendar: c)
        case .reminders: return reminders([Reminder(title: "Water the plants", due: at(0, 18), hasTime: true, list: "Home"), Reminder(title: "Buy milk", due: nil, hasTime: false, list: "Shopping")], w, calendar: c)
        case .chats: return chats([Chat(title: "Trip to Lisbon", started: at(-2, 9), at: at(0, 8)), Chat(title: "Bread without yeast", started: at(-3, 9), at: at(-3, 10))], w, calendar: c)
        case .files: return files([File(name: "Notes.txt", folder: "", bytes: 1200, at: at(-1)), File(name: "budget.csv", folder: "Money", bytes: 48_000, at: at(-9))], w, calendar: c)
        case .recordings: return (try? recordings([Recording(id: "a", title: "Standup", at: at(-1, 9), seconds: 640, text: "Good morning. Let’s start.", notes: nil)], w, calendar: c)) ?? []
        case .pictures: return [["about": "A lighthouse at dusk", "at": .string(stamp(at(-1), c)), "src": "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"]]
        case .songs: return songs([Song(date: at(-4), title: "Slow morning", style: "soft piano", lyrics: "", seconds: 95, seed: 1, bars: [])], w, calendar: c)
        case .spending: return spending([Cost(at: at(-1, 9), account: "Work key", usd: 0.42), Cost(at: at(-5, 9), account: "Home key", usd: 0.08)], budget: 10, w, now: now, calendar: c)
        case .journal:
            let all = (0..<5).map { n -> JournalEntry in
                var e = JournalEntry(at: at(-n, 20), text: "a b c", mood: 3 + n % 3)
                e.numbers = [.init("Sleep", 6.5 + Double(n % 3), "h")]
                e.did = n % 2 == 0 ? ["Run"] : []
                return e
            }
            return journal(all, w, now: now, calendar: c)
        }
    }

    /// What a page or a script asks for, by its code: for the profile's page, before it has. Adding
    /// a reminder isn't among it: that's asked every time.
    public static func kinds(in code: String) -> Set<Kind> {
        var out: Set<Kind> = []
        func all(_ pattern: String) -> [String] {
            guard let r = try? NSRegularExpression(pattern: pattern) else { return [] }
            return r.matches(in: code, range: NSRange(code.startIndex..., in: code)).compactMap { Range($0.range(at: 1), in: code).map { String(code[$0]) } }
        }
        for s in all(#"\bdata\s*\(\s*["'`]([A-Za-z ]+)["'`]"#) { if let k = Kind(called: s) { out.insert(k) } }
        for s in all(#"\btool\s*\(\s*["'`]([a-z_]+)["'`]"#) where s != "reminders_add" { if let k = kind(ofTool: s) { out.insert(k) } }
        if code.range(of: #"\bhub\s*\.\s*file\s*\("#, options: .regularExpression) != nil { out.insert(.files) }
        return out
    }
}

/// A page, tool, button or rule of a profile, and what of the user's it asks for.
public struct PageUser: Identifiable, Equatable, Sendable {
    /// what its permissions are kept under: a page's own id, or "tool.x" and "does.x"
    public var id: String
    public var title: String
    public var kinds: [PageData.Kind]

    public static func tool(_ t: AppProfile.Tool) -> (id: String, title: String) {
        let words = t.id.replacingOccurrences(of: "_", with: " ")
        return ("tool.\(t.id)", words.prefix(1).uppercased() + words.dropFirst())
    }
    /// A button's or a rule's script, by what it's called.
    public static func deed(_ title: String) -> String { "does.\(title.lowercased())" }
}

extension AppProfile.Rule {
    public var title: String { id.replacingOccurrences(of: "-", with: " ").capitalized }
}

extension AppProfile {
    /// Everything in it that asks for something of the user's, or was allowed it. `html`: a page by its id.
    public func users(_ html: (String) -> String?, allowed: (String) -> [PageData.Kind]) -> [PageUser] {
        var out: [PageUser] = []
        func add(_ id: String, _ title: String, _ code: String) {
            let k = PageData.kinds(in: code).union(allowed(id))
            if !k.isEmpty, !out.contains(where: { $0.id == id }) { out.append(PageUser(id: id, title: title, kinds: PageData.Kind.allCases.filter(k.contains))) }
        }
        for p in pages { add(p.id, p.title, html(p.id) ?? "") }
        for t in tools { let u = PageUser.tool(t); add(u.id, u.title, t.run) }
        for b in buttons { if case .run(let code, _) = b.does { add(PageUser.deed(b.title), b.title, code) } }
        for r in rules { if case .run(let code, _) = r.does { add(PageUser.deed(r.title), r.title, code) } }
        return out
    }

    /// What it's called where it asks for something.
    public func title(ofUser user: String) -> String {
        pages.first { $0.id == user }?.title ?? tools.map(PageUser.tool).first { $0.id == user }?.title ?? (buttons.map(\.title) + rules.map(\.title)).first { PageUser.deed($0) == user } ?? name
    }

    /// What permissions can still be kept under: the rest belongs to pages that are gone.
    public var userIds: Set<String> {
        Set(pages.map(\.id) + tools.map { PageUser.tool($0).id } + buttons.map { PageUser.deed($0.title) } + rules.map { PageUser.deed($0.title) })
    }
}
