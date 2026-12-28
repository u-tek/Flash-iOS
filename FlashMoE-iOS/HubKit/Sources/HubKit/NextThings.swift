/*
 * NextThings.swift — what Home offers to do next, from what the phone has right now: a
 * screenshot that was just taken, an event that's about to start, a link that was copied, a
 * picture left half edited, today's journal, quiz questions that are back, tonight's jobs.
 * Never a made-up question. The app says what there is; this picks and orders, and leaves out
 * what was put away until its thing is another one.
 */

import Foundation

/// What the phone has now. Anything it can't know without asking is nil.
public struct PhoneNow: Equatable, Sendable {
    public struct Shot: Equatable, Sendable {
        public var id: String, taken: Date
        public init(id: String, taken: Date) { self.id = id; self.taken = taken }
    }
    public struct Event: Equatable, Sendable {
        public var id: String, title: String, starts: Date
        public init(id: String, title: String, starts: Date) { self.id = id; self.title = title; self.starts = starts }
    }
    public struct Picture: Equatable, Sendable {
        public var id: UUID, versions: Int, changed: Date
        public init(id: UUID, versions: Int, changed: Date) { self.id = id; self.versions = versions; self.changed = changed }
    }
    public struct Loose: Equatable, Sendable {
        public var id: UUID, text: String
        public init(id: UUID, text: String) { self.id = id; self.text = text }
    }
    public struct Journal: Equatable, Sendable {
        /// how many days have something written
        public var days: Int
        public var wroteToday: Bool
        /// a page that was left halfway
        public var halfway: Bool
        public init(days: Int, wroteToday: Bool, halfway: Bool) { self.days = days; self.wroteToday = wroteToday; self.halfway = halfway }
    }

    public var shot: Shot?
    public var event: Event?
    /// goes up each time something else is copied; nil when it isn't a link
    public var link: Int?
    public var picture: Picture?
    public var journal: Journal?
    /// something they said they'd do that's due; never one from the journal
    public var loose: Loose?
    /// jobs planned for tonight
    public var tonight = 0
    /// quiz questions that have come back
    public var quiz = 0
    /// nothing has been asked yet
    public var isNew = false
    public init() {}
}

/// One tile: what tapping it does, and what it's about.
public struct NextThing: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case shot(String), event(title: String, starts: Date), link, picture(UUID), journal, loose(UUID), tonight, quiz
        /// what there is to do while there's nothing here yet
        case askPhoto, makePicture, companion, importChats
    }
    /// The same as long as it's about the same thing.
    public var id: String
    public var kind: Kind
    public var name: String
    public var detail: String
}

public enum NextThings {
    public static func all(_ phone: PhoneNow, putAway: Set<String> = [], now: Date = Date(), calendar: Calendar = .current,
                           time: (Date) -> String = { $0.formatted(date: .omitted, time: .shortened) }) -> [NextThing] {
        let hour = calendar.component(.hour, from: now), day = Int(calendar.startOfDay(for: now).timeIntervalSince1970)
        var out: [(at: Int, NextThing)] = []
        func add(_ at: Int, _ id: String, _ kind: NextThing.Kind, _ name: String, _ detail: String) {
            if !putAway.contains(id) { out.append((at, NextThing(id: id, kind: kind, name: name, detail: detail))) }
        }
        if let e = phone.event, !e.title.isEmpty {
            let away = e.starts.timeIntervalSince(now)
            // within the hour it comes first
            if away > -5 * 60, away < 4 * 3600 { add(away < 3600 ? 0 : 3, "event \(e.id)", .event(title: e.title, starts: e.starts), "Get ready", "\(e.title), \(time(e.starts))") }
        }
        if let s = phone.shot {
            let ago = now.timeIntervalSince(s.taken)
            if ago > -60, ago < 3600 { add(1, "shot \(s.id)", .shot(s.id), "Explain", "Screenshot, \(time(s.taken))") }
        }
        if let l = phone.link { add(2, "link \(l)", .link, "Sum up", "Copied link") }
        if let l = phone.loose { add(4, "loose \(l.id) \(day)", .loose(l.id), "Loose end", l.text) }
        if let p = phone.picture, now.timeIntervalSince(p.changed) < 3 * 86400 {
            add(4, "picture \(p.id) \(p.versions)", .picture(p.id), "Keep editing", p.versions == 2 ? "1 change" : "\(p.versions - 1) changes")
        }
        if let j = phone.journal {
            if j.halfway { add(5, "page \(day)", .journal, "Finish writing", "Journal") }
            // from the evening on, for who keeps one; a night owl's day isn't over at midnight
            else if j.days > 0, !j.wroteToday, hour >= 17 || hour < 4 { add(hour >= 20 || hour < 4 ? 3 : 5, "write \(day)", .journal, "Write today", j.days == 1 ? "1 day so far" : "\(j.days) days so far") }
        }
        if phone.quiz > 0 { add(4, "quiz \(day)", .quiz, "Quiz", "\(phone.quiz) to go over") }
        if phone.tonight > 0, hour >= 18 || hour < 4 {
            add(6, "tonight \(day) \(phone.tonight)", .tonight, "Tonight", phone.tonight == 1 ? "1 job" : "\(phone.tonight) jobs")
        }
        if phone.isNew {
            add(7, "first photo", .askPhoto, "Ask about a photo", "")
            add(8, "first picture", .makePicture, "Make a picture", "")
            if !out.contains(where: { $0.1.kind == .journal }) { add(9, "first page", .journal, "Write today", "") }
            add(10, "first companion", .companion, "New companion", "")
            add(11, "first import", .importChats, "Import chats", "")
        }
        return out.sorted { $0.at < $1.at }.map(\.1)
    }

    public static func greeting(_ now: Date = Date(), calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: now) {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
    }

    /// Typed words short enough to be the name of something, not yet a question.
    public static func maybeAName(_ typed: String) -> String? {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 2, t.count <= 32, !t.contains("\n"), !t.hasSuffix("?"), t.split(separator: " ").count <= 3 else { return nil }
        return t
    }
}
