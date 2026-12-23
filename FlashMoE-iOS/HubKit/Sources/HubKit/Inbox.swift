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
        case now, pinned, today, thisWeek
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

    // MARK: words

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
        guard let verb = s.split(separator: " ").first, let ask = plain[String(verb)] else { return nil }
        return ask + s.dropFirst(verb.count) + "?"
    }
    private static let plain = [
        "Running": "Run", "Creating": "Create", "Opening": "Open", "Clicking": "Click", "Typing": "Type", "Going": "Go", "Writing": "Write",
        "Editing": "Edit", "Deleting": "Delete", "Downloading": "Download", "Pushing": "Push", "Sending": "Send", "Fetching": "Fetch",
        "Starting": "Start", "Adding": "Add", "Setting": "Set", "Cancelling": "Cancel", "Using": "Use", "Saving": "Save", "Drafting": "Draft",
        "Reading": "Read", "Searching": "Search", "Checking": "Check", "Translating": "Translate", "Scrolling": "Scroll", "Taking": "Take",
        "Looking": "Look",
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
