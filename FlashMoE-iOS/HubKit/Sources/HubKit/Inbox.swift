/*
 * Inbox.swift — the order of the chat list: what's going on now, then by day; what's
 * snoozed and when it comes back; what's done.
 */

import Foundation

/// What a chat is doing, most pressing first.
public enum ChatStanding: Int, Comparable, CaseIterable, Sendable {
    /// it can't go on until you answer
    case asking
    /// it stopped before it was done: a reply that failed, messages that were never sent
    case stopped
    case working
    /// a reply you haven't seen
    case new
    case quiet

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    public var needsYou: Bool { self == .asking || self == .stopped }
}

/// The three lists.
public enum InboxBox: String, CaseIterable, Identifiable, Sendable {
    case chats, snoozed, done
    public var id: Self { self }
}

/// What the list needs to know about a chat.
public struct InboxEntry: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var updated: Date
    public var standing: ChatStanding
    public var pinned: Bool
    /// away until then; once that's past, it's back and counts as new until it's opened
    public var snoozedUntil: Date?
    public var doneAt: Date?

    public init(id: UUID = UUID(), updated: Date, standing: ChatStanding = .quiet, pinned: Bool = false, snoozedUntil: Date? = nil, doneAt: Date? = nil) {
        self.id = id; self.updated = updated; self.standing = standing; self.pinned = pinned
        self.snoozedUntil = snoozedUntil; self.doneAt = doneAt
    }
}

/// A heading and the chats under it.
public struct InboxGroup: Identifiable, Equatable, Sendable {
    public enum Heading: Hashable, Sendable {
        case now, pinned, today, yesterday, thisWeek
        case month(year: Int, month: Int)
        /// Snoozed, Done and search results are one list
        case plain
    }
    public var heading: Heading
    public var entries: [InboxEntry]
    public var id: Heading { heading }
}

public struct SnoozeChoice: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable { case laterToday, tomorrow, nextWeek }
    public var kind: Kind
    public var date: Date
    public var id: Kind { kind }
}

public enum Inbox {
    // MARK: where a chat is

    /// A chat that waits for an answer is always in Chats: nothing else can run until it has one.
    public static func box(_ e: InboxEntry, now: Date = Date()) -> InboxBox {
        if e.standing == .asking { return .chats }
        if e.doneAt != nil { return .done }
        if let until = e.snoozedUntil, until > now { return .snoozed }
        return .chats
    }

    /// The entry with a snooze that has run out counted in: it's new, from the moment it came back.
    public static func settled(_ e: InboxEntry, now: Date) -> InboxEntry {
        guard let until = e.snoozedUntil, until <= now, e.doneAt == nil else { return e }
        var out = e
        out.updated = max(e.updated, until)
        if e.standing == .quiet { out.standing = .new }
        return out
    }

    /// The chats of one list under their headings, with nothing empty.
    public static func groups(_ all: [InboxEntry], in box: InboxBox, now: Date = Date(), calendar: Calendar = .current) -> [InboxGroup] {
        let mine = all.filter { self.box($0, now: now) == box }.map { settled($0, now: now) }
        guard !mine.isEmpty else { return [] }
        switch box {
        case .snoozed:   // the next one to come back first
            return [InboxGroup(heading: .plain, entries: mine.sorted { ($0.snoozedUntil ?? now) < ($1.snoozedUntil ?? now) })]
        case .done:
            return [InboxGroup(heading: .plain, entries: mine.sorted { ($0.doneAt ?? $0.updated) > ($1.doneAt ?? $1.updated) })]
        case .chats:
            var out: [InboxGroup] = []
            let busy = mine.filter { $0.standing != .quiet }
                .sorted { ($0.standing, $1.updated) < ($1.standing, $0.updated) }
            if !busy.isEmpty { out.append(InboxGroup(heading: .now, entries: busy)) }
            let rest = mine.filter { $0.standing == .quiet }.sorted { $0.updated > $1.updated }
            for e in rest.filter(\.pinned) + rest.filter({ !$0.pinned }) {
                let h = e.pinned ? InboxGroup.Heading.pinned : heading(e.updated, now: now, calendar: calendar)
                if out.last?.heading == h { out[out.count - 1].entries.append(e) } else { out.append(InboxGroup(heading: h, entries: [e])) }
            }
            return out
        }
    }

    /// Search looks through all three lists, newest first.
    public static func found(_ all: [InboxEntry], now: Date = Date()) -> [InboxGroup] {
        all.isEmpty ? [] : [InboxGroup(heading: .plain, entries: all.map { settled($0, now: now) }.sorted { $0.updated > $1.updated })]
    }

    static func heading(_ d: Date, now: Date, calendar: Calendar) -> InboxGroup.Heading {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: d), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return .today }
        if days == 1 { return .yesterday }
        if days < 7 { return .thisWeek }
        let c = calendar.dateComponents([.year, .month], from: d)
        return .month(year: c.year ?? 0, month: c.month ?? 0)
    }

    /// When the list changes by itself next: a chat comes back, or the day turns.
    public static func nextChange(_ all: [InboxEntry], now: Date = Date(), calendar: Calendar = .current) -> Date {
        let midnight = calendar.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime) ?? now.addingTimeInterval(86_400)
        return all.filter { $0.doneAt == nil }.compactMap(\.snoozedUntil).filter { $0 > now }.min().map { min($0, midnight) } ?? midnight
    }

    // MARK: snoozing

    /// 6 pm (or 9, late in the day), tomorrow at 8, Monday at 8. What's too close or the same
    /// moment as another is left out.
    public static func snoozeChoices(now: Date = Date(), calendar: Calendar = .current) -> [SnoozeChoice] {
        func at(_ hour: Int, _ day: Date) -> Date? { calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) }
        var out: [SnoozeChoice] = []
        if let d = [18, 21].compactMap({ at($0, now) }).first(where: { $0.timeIntervalSince(now) >= 3600 }) {
            out.append(SnoozeChoice(kind: .laterToday, date: d))
        }
        if let day = calendar.date(byAdding: .day, value: 1, to: now), let d = at(8, day) {
            out.append(SnoozeChoice(kind: .tomorrow, date: d))
        }
        let toMonday = (9 - calendar.component(.weekday, from: now)) % 7   // weekday 2 is Monday
        if toMonday != 1, let day = calendar.date(byAdding: .day, value: toMonday == 0 ? 7 : toMonday, to: now), let d = at(8, day) {
            out.append(SnoozeChoice(kind: .nextWeek, date: d))
        }
        return out
    }

    /// Where "Pick a time" starts: tomorrow at 9.
    public static func firstPick(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let day = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
    }

    /// How a time ahead is named.
    public enum Day: Equatable, Sendable { case today, tomorrow, weekday, date }
    public static func day(of d: Date, now: Date = Date(), calendar: Calendar = .current) -> Day {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: d)).day ?? 0
        switch days {
        case ...0: return .today
        case 1: return .tomorrow
        case 2...7: return .weekday
        default: return .date
        }
    }

    // MARK: pictures

    /// The symbol for a chat's tile, from the words of its title; a speech bubble when nothing fits.
    /// The subject a title says first wins: "Trip to Kyoto, budget" is a plane.
    public static func symbol(for title: String) -> String {
        for w in SettingsIndex.split(title) {
            if let s = symbols[w] { return s }
            // "recipes", "emails"
            if w.count > 3, w.hasSuffix("s"), let s = symbols[String(w.dropLast())] { return s }
        }
        return "bubble.left"
    }
    private static let symbols: [String: String] = {
        var out: [String: String] = [:]
        for (symbol, words) in subjects { for w in words.split(separator: " ") { out[String(w)] = symbol } }
        return out
    }()
    private static let subjects: [(String, String)] = [
        ("envelope", "email mail letter reply inbox newsletter invitation"),
        ("airplane", "trip travel flight flights holiday vacation itinerary hotel airport tokyo kyoto paris rome london visa"),
        ("fork.knife", "recipe cook cooking dinner lunch breakfast bread cake pasta food meal restaurant bake baking sauce soup"),
        ("chevron.left.forwardslash.chevron.right", "code bug python swift javascript typescript html css function script error compile regex sql api git github app"),
        ("macwindow", "website site webpage page landing"),
        ("dollarsign.circle", "money budget tax taxes invoice price cost salary bank mortgage rent finance invest stocks crypto"),
        ("heart", "love dating relationship wedding anniversary"),
        ("figure.run", "workout exercise gym run running training marathon fitness yoga"),
        ("cross.case", "doctor medicine medical symptom headache pain dose health vaccine"),
        ("moon", "sleep dream night insomnia"),
        ("cloud.sun", "weather rain storm climate sky heat temperature"),
        ("leaf", "plant garden tree flower nature soil"),
        ("pawprint", "dog cat puppy kitten pet vet animal bird fish"),
        ("car", "car drive driving tyre tire engine parking bike bicycle ev"),
        ("house", "house home apartment flat kitchen room furniture paint renovation landlord"),
        ("hammer", "fix repair build diy tool"),
        ("book", "book novel read reading chapter author story poem essay"),
        ("graduationcap", "study exam school university homework lesson learn course thesis"),
        ("function", "math maths equation algebra calculus geometry statistics probability"),
        ("atom", "physics chemistry science quantum space planet star moonlight biology"),
        ("music.note", "music song guitar piano playlist lyrics chord album"),
        ("film", "film movie series show episode netflix"),
        ("gamecontroller", "game games gaming chess puzzle quiz"),
        ("gift", "gift present birthday christmas party"),
        ("cart", "buy shopping compare laptop phone headphones deal best"),
        ("briefcase", "job work interview cv resume career meeting boss colleague"),
        ("calendar", "plan schedule calendar agenda week weekend"),
        ("newspaper", "news politics election headline"),
        ("globe", "translate translation spanish french german japanese italian english language country history"),
        ("photo", "picture image photo drawing logo poster portrait wallpaper"),
        ("doc.text", "summary summarise summarize notes document pdf report contract"),
        ("scalemass", "law legal lawyer court rights"),
    ]

    // MARK: words

    /// The part of a message around the words that were searched for: "…the fast train from Tokyo
    /// takes…". nil when they aren't in it.
    public static func snippet(_ text: String, around words: String, before: Int = 18, after: Int = 60) -> String? {
        guard let r = text.range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) else { return nil }
        var from = text.index(r.lowerBound, offsetBy: -before, limitedBy: text.startIndex) ?? text.startIndex
        // from the start of a word
        if from > text.startIndex, let gap = text[from..<r.lowerBound].firstIndex(where: \.isWhitespace) { from = text.index(after: gap) }
        let to = text.index(r.upperBound, offsetBy: after, limitedBy: text.endIndex) ?? text.endIndex
        let part = text[from..<to].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return (from > text.startIndex ? "…" : "") + part
    }

    /// "6 min", "2 h": how long something has been at work; nil in its first minute.
    public static func elapsed(since start: Date, now: Date = Date()) -> String? {
        let m = Int(now.timeIntervalSince(start) / 60)
        guard m >= 1 else { return nil }
        return m < 60 ? "\(m) min" : "\(m / 60) h"
    }

    /// What a tool would be doing, as the question it waits on: "Sending an email…" is
    /// "Send an email?". nil when its first word isn't one of ours.
    public static func question(_ status: String) -> String? {
        var s = status.trimmingCharacters(in: .whitespaces)
        while s.hasSuffix("…") || s.hasSuffix(".") { s.removeLast() }
        guard let verb = s.split(separator: " ").first, let ask = asks[String(verb)] else { return nil }
        return ask + s.dropFirst(verb.count) + "?"
    }
    /// What a tool was asked to do it with, to read before saying yes: "dana@example.com · Friday ·
    /// See you at eight". Everything that's in there, the most telling part first; nil when there's nothing.
    public static func details(_ json: String) -> String? {
        guard let d = json.data(using: .utf8), let all = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else {
            let s = json.trimmingCharacters(in: .whitespacesAndNewlines)
            return s.isEmpty || s == "{}" ? nil : s
        }
        func words(_ v: Any) -> String {
            if let s = v as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let a = v as? [Any] { return a.map(words).filter { !$0.isEmpty }.joined(separator: ", ") }
            if let o = v as? [String: Any] { return o.sorted { $0.key < $1.key }.map { "\($0.key): \(words($0.value))" }.joined(separator: ", ") }
            return v is NSNull ? "" : "\(v)"
        }
        let first = ["to", "recipient", "recipients", "command", "url", "name", "title", "subject", "path"]
        let keys = first.filter { all[$0] != nil } + all.keys.filter { !first.contains($0) }.sorted()
        let parts = keys.map { k in (k, words(all[k]!)) }.filter { !$0.1.isEmpty }
            // a number or a yes says nothing without its name
            .map { k, v in v.contains(where: \.isLetter) && v != "true" && v != "false" ? v : "\(k.replacingOccurrences(of: "_", with: " ")): \(v)" }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static let asks = [
        "Running": "Run", "Creating": "Create", "Opening": "Open", "Clicking": "Click", "Typing": "Type", "Going": "Go", "Writing": "Write",
        "Editing": "Edit", "Deleting": "Delete", "Downloading": "Download", "Pushing": "Push", "Sending": "Send", "Fetching": "Fetch",
        "Starting": "Start", "Adding": "Add", "Setting": "Set", "Cancelling": "Cancel", "Using": "Use", "Saving": "Save", "Drafting": "Draft",
        "Reading": "Read", "Searching": "Search", "Checking": "Check", "Translating": "Translate", "Scrolling": "Scroll", "Taking": "Take",
        "Looking": "Look", "Naming": "Name", "Pinning": "Pin", "Unpinning": "Unpin", "Archiving": "Archive", "Moving": "Move", "Forgetting": "Forget", "Learning": "Learn", "Putting": "Put", "Changing": "Change", "Making": "Make",
    ]
}

extension Research {
    /// `status`, with how far the reading is instead of which page it's on: "Reading 5 of 12 pages".
    public static func progressLine(_ job: ResearchJob, _ budget: ResearchBudget) -> String {
        switch next(job, budget) {
        case .open, .take:
            guard job.kind != .document, job.pages.count > 1 else { return status(job, budget) }
            // the page being read counts
            let begun = job.pages.filter(\.opened).count + (job.pages.contains { $0.opened && !$0.parts.isEmpty } ? 0 : 1)
            return "Reading \(min(begun, job.pages.count)) of \(job.pages.count) pages"
        default: return status(job, budget)
        }
    }
}
