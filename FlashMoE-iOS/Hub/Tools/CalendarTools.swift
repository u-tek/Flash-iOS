/*
 * CalendarTools.swift — the agent reads your calendar and reminders (and adds to
 * them after asking), so a routine like the morning brief can cover your own day.
 * iOS asks for access the first time a tool is used.
 */

import Foundation
import EventKit
import HubKit

enum PersonalData {
    static let store = EKEventStore()

    static func calendarAccess() async throws {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return
        case .denied, .restricted, .writeOnly:
            throw ProviderError("Calendar access is off. Turn it on in the Settings app → Flash-MoE → Calendars.")
        default:
            guard try await store.requestFullAccessToEvents() else { throw ProviderError("Calendar access wasn't allowed.") }
        }
    }

    static func remindersAccess() async throws {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: return
        case .denied, .restricted, .writeOnly:
            throw ProviderError("Reminders access is off. Turn it on in the Settings app → Flash-MoE → Reminders.")
        default:
            guard try await store.requestFullAccessToReminders() else { throw ProviderError("Reminders access wasn't allowed.") }
        }
    }

    /// "today", "tomorrow", "2026-12-17", "2026-12-17 09:30", "2026-12-17T09:30:00".
    static func date(_ s: String?) -> Date? {
        guard let raw = s?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        let cal = Calendar.current
        switch raw.lowercased() {
        case "now": return Date()
        case "today": return cal.startOfDay(for: Date())
        case "tomorrow": return cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date()))
        case "yesterday": return cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: Date()))
        default: break
        }
        if let d = try? Date(raw, strategy: .iso8601) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        for fmt in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
            f.dateFormat = fmt
            if let d = f.date(from: raw) { return d }
        }
        return nil
    }

    static func describe(_ d: Date, allDay: Bool = false) -> String {
        allDay ? d.formatted(date: .abbreviated, time: .omitted) : d.formatted(date: .abbreviated, time: .shortened)
    }
}

struct CalendarEventsTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "calendar_events",
                 description: "List events from the user's calendars. Dates are local: 'today', 'tomorrow' or YYYY-MM-DD.",
                 parameters: ["type": "object",
                              "properties": ["from": ["type": "string", "description": "First day (default today)"],
                                             "days": ["type": "integer", "description": "How many days (1-31, default 1)"],
                                             "query": ["type": "string", "description": "Only events whose title contains this"]]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        try await PersonalData.calendarAccess()
        let cal = Calendar.current
        let start = cal.startOfDay(for: PersonalData.date(arguments["from"]?.stringValue) ?? Date())
        let days = max(1, min(31, arguments["days"]?.intValue ?? 1))
        guard let end = cal.date(byAdding: .day, value: days, to: start) else { return .error("Bad date range") }
        let s = PersonalData.store
        var events = s.events(matching: s.predicateForEvents(withStart: start, end: end, calendars: nil))
        if let q = arguments["query"]?.stringValue, !q.isEmpty {
            events = events.filter { ($0.title ?? "").localizedCaseInsensitiveContains(q) }
        }
        events.sort { $0.startDate < $1.startDate }
        if events.isEmpty { return ToolOutput("No events from \(PersonalData.describe(start, allDay: true)) for \(days) day(s).") }
        let lines = events.prefix(80).map { e -> String in
            var l = "- \(e.title ?? "(no title)"): "
            l += e.isAllDay ? "all day \(PersonalData.describe(e.startDate, allDay: true))"
                            : "\(PersonalData.describe(e.startDate)) – \(e.endDate.formatted(date: .omitted, time: .shortened))"
            if let loc = e.location, !loc.isEmpty { l += " @ \(loc)" }
            l += " [\(e.calendar.title)]"
            if let n = e.notes, !n.isEmpty { l += "\n  notes: \(n.prefix(200))" }
            return l
        }
        return ToolOutput(lines.joined(separator: "\n"))
    }
}

struct CalendarAddTool: AgentTool {
    var needsApproval: Bool { true }
    var spec: ToolSpec {
        ToolSpec(name: "calendar_add",
                 description: "Add an event to the user's default calendar (asks the user first). Times are local, e.g. 2026-12-17 09:30.",
                 parameters: ["type": "object",
                              "properties": ["title": ["type": "string"],
                                             "start": ["type": "string", "description": "YYYY-MM-DD HH:mm, or YYYY-MM-DD for all day"],
                                             "minutes": ["type": "integer", "description": "Length in minutes (default 60)"],
                                             "location": ["type": "string"],
                                             "notes": ["type": "string"]],
                              "required": ["title", "start"]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let title = arguments["title"]?.stringValue, !title.isEmpty else { return .error("Missing title") }
        let raw = arguments["start"]?.stringValue ?? ""
        guard let start = PersonalData.date(raw) else { return .error("Couldn't read the start time “\(raw)”. Use YYYY-MM-DD HH:mm.") }
        try await PersonalData.calendarAccess()
        let s = PersonalData.store
        let e = EKEvent(eventStore: s)
        e.title = title
        e.isAllDay = raw.count <= 10 && raw.contains("-")
        e.startDate = start
        e.endDate = start.addingTimeInterval(TimeInterval(max(5, arguments["minutes"]?.intValue ?? 60) * 60))
        e.location = arguments["location"]?.stringValue
        e.notes = arguments["notes"]?.stringValue
        e.calendar = s.defaultCalendarForNewEvents
        try s.save(e, span: .thisEvent)
        return ToolOutput("Added “\(title)” on \(PersonalData.describe(start, allDay: e.isAllDay)) to \(e.calendar.title).")
    }
}

struct RemindersListTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "reminders_list",
                 description: "List the user's open reminders (not completed), soonest due first.",
                 parameters: ["type": "object",
                              "properties": ["list": ["type": "string", "description": "Only this list (by name)"],
                                             "due_before": ["type": "string", "description": "Only reminders due before this day (YYYY-MM-DD, 'tomorrow')"]]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        try await PersonalData.remindersAccess()
        let s = PersonalData.store
        var lists: [EKCalendar]?
        if let name = arguments["list"]?.stringValue, !name.isEmpty {
            lists = s.calendars(for: .reminder).filter { $0.title.localizedCaseInsensitiveCompare(name) == .orderedSame }
            if lists?.isEmpty == true { return .error("No reminders list called “\(name)”.") }
        }
        let before = PersonalData.date(arguments["due_before"]?.stringValue)
        let predicate = s.predicateForIncompleteReminders(withDueDateStarting: nil, ending: before, calendars: lists)
        let items: [(String, Date?, String, String?)] = await withCheckedContinuation { cont in
            _ = s.fetchReminders(matching: predicate) { rs in
                let mapped = (rs ?? []).map { r in
                    (r.title ?? "(no title)", r.dueDateComponents.flatMap { Calendar.current.date(from: $0) }, r.calendar.title, r.notes)
                }
                cont.resume(returning: mapped)
            }
        }
        if items.isEmpty { return ToolOutput("No open reminders.") }
        let sorted = items.sorted { ($0.1 ?? .distantFuture) < ($1.1 ?? .distantFuture) }
        return ToolOutput(sorted.prefix(100).map { t, due, list, notes in
            var l = "- \(t)"
            if let due { l += " (due \(PersonalData.describe(due)))" }
            l += " [\(list)]"
            if let notes, !notes.isEmpty { l += " — \(notes.prefix(120))" }
            return l
        }.joined(separator: "\n"))
    }
}

struct RemindersAddTool: AgentTool {
    var needsApproval: Bool { true }
    var spec: ToolSpec {
        ToolSpec(name: "reminders_add",
                 description: "Add a reminder (asks the user first).",
                 parameters: ["type": "object",
                              "properties": ["title": ["type": "string"],
                                             "due": ["type": "string", "description": "YYYY-MM-DD HH:mm (optional)"],
                                             "list": ["type": "string", "description": "List name (default list if omitted)"],
                                             "notes": ["type": "string"]],
                              "required": ["title"]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let title = arguments["title"]?.stringValue, !title.isEmpty else { return .error("Missing title") }
        try await PersonalData.remindersAccess()
        let s = PersonalData.store
        let r = EKReminder(eventStore: s)
        r.title = title
        r.notes = arguments["notes"]?.stringValue
        if let name = arguments["list"]?.stringValue,
           let list = s.calendars(for: .reminder).first(where: { $0.title.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            r.calendar = list
        } else {
            r.calendar = s.defaultCalendarForNewReminders()
        }
        var dueText = ""
        if let raw = arguments["due"]?.stringValue, let due = PersonalData.date(raw) {
            r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            r.addAlarm(EKAlarm(absoluteDate: due))
            dueText = ", due \(PersonalData.describe(due))"
        }
        try s.save(r, commit: true)
        return ToolOutput("Added reminder “\(title)”\(dueText) to \(r.calendar.title).")
    }
}
