/*
 * AlarmTools.swift — alarms and timers that ring like the Clock app's, through silent mode
 * and Focus (AlarmKit). An app sees only the ones it set itself: the Clock app's own can't
 * be listed or changed. The countdown on the Lock Screen is StatusWidget/AlarmActivity.swift.
 *
 * AlarmKit keeps times and states but not names, so those are saved here (AlarmBook).
 */

import ActivityKit
import AlarmKit
import Foundation
import HubKit
import SwiftUI

/// The names of the alarms and timers this app set.
@MainActor
enum AlarmBook {
    struct Note: Codable {
        var label: String
        var isTimer: Bool
        /// when a timer that isn't paused runs out
        var ends: Date?
    }
    private static let key = "hub.alarms"

    static var notes: [String: Note] {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Note].self, from: $0) } ?? [:] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    /// One alarm or timer that's set, in words.
    struct Item {
        var alarm: Alarm
        var entry: AlarmTimes.Entry
        var line: String
    }

    /// Everything that's set, timers first; names of the ones that are gone are dropped.
    static func items() throws -> [Item] {
        let alarms = try AlarmManager.shared.alarms
        let kept = notes.filter { id, _ in alarms.contains { $0.id.uuidString == id } }
        if kept.count != notes.count { notes = kept }
        return alarms.map { item($0, kept[$0.id.uuidString]) }
            .sorted { ($0.entry.isTimer ? 0 : 1, $0.line) < ($1.entry.isTimer ? 0 : 1, $1.line) }
    }

    /// From the countdown on the Lock Screen, which knows about pauses.
    private static func runsOut(_ id: UUID) -> Date? {
        for a in Activity<AlarmAttributes<HubAlarmMetadata>>.activities where a.content.state.alarmID == id {
            if case .countdown(let c) = a.content.state.mode { return c.fireDate }
        }
        return nil
    }

    private static func item(_ a: Alarm, _ note: Note?) -> Item {
        let isTimer = note?.isTimer ?? (a.schedule == nil)
        let label = note?.label ?? (isTimer ? "Timer" : "Alarm")
        var clock: AlarmTimes.Clock?, when = ""
        if let schedule = a.schedule {
            switch schedule {
            case .fixed(let d):
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                clock = AlarmTimes.Clock(c.hour ?? 0, c.minute ?? 0)
                when = AlarmTools.describe(d)
            case .relative(let r):
                let time = AlarmTimes.Clock(r.time.hour, r.time.minute)
                var days: [Int] = []
                if case .weekly(let w) = r.repeats { days = w.compactMap { d in AlarmTools.week.firstIndex(of: d).map { $0 + 1 } } }
                clock = time
                when = "\(time.text) \(AlarmTimes.words(days: days))"
            @unknown default: break
            }
        }
        switch a.state {
        case .countdown where isTimer:
            let left = (runsOut(a.id) ?? note?.ends)?.timeIntervalSinceNow ?? 0
            when = left > 0 ? "\(AlarmTimes.words(left)) left" : "running"
        case .countdown: when += ", snoozing"
        case .paused: when += isTimer ? "paused" : ", paused"
        case .alerting: when += isTimer ? "ringing now" : ", ringing now"
        case .scheduled: break
        @unknown default: break
        }
        let entry = AlarmTimes.Entry(id: a.id.uuidString, label: label, isTimer: isTimer, clock: clock)
        return Item(alarm: a, entry: entry, line: "\(isTimer ? "Timer" : "Alarm") “\(label)”: \(when) (id \(a.id.uuidString.prefix(8)))")
    }
}

@MainActor
enum AlarmTools {
    /// 1 = Sunday … 7 = Saturday, as AlarmTimes counts them
    nonisolated static let week: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]

    nonisolated static func describe(_ d: Date) -> String {
        d.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute())
    }

    /// Asks the first time an alarm is set.
    static func allow() async throws {
        var state = AlarmManager.shared.authorizationState
        if state == .notDetermined { state = try await AlarmManager.shared.requestAuthorization() }
        guard state == .authorized else {
            throw ProviderError("Alarms are off for this app. Turn them on in the Settings app → Flash-MoE.")
        }
    }

    /// Sets it and remembers its name.
    static func set(label: String, isTimer: Bool, schedule: Alarm.Schedule?, countdown: Alarm.CountdownDuration, ends: Date?) async throws -> Alarm {
        try await allow()
        let title: LocalizedStringResource = "\(label)"
        // Snooze counts down again and rings; a timer just stops
        let snooze = isTimer ? nil : AlarmButton(text: "Snooze", textColor: .white, systemImageName: "zzz")
        let after: AlarmPresentation.Alert.SecondaryButtonBehavior? = isTimer ? nil : .countdown
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = AlarmPresentation.Alert(title: title, secondaryButton: snooze, secondaryButtonBehavior: after)
        } else {
            alert = AlarmPresentation.Alert(title: title, stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill"),
                                            secondaryButton: snooze, secondaryButtonBehavior: after)
        }
        let presentation = AlarmPresentation(
            alert: alert,
            countdown: AlarmPresentation.Countdown(title: title, pauseButton: AlarmButton(text: "Pause", textColor: .white, systemImageName: "pause.fill")),
            paused: AlarmPresentation.Paused(title: title, resumeButton: AlarmButton(text: "Resume", textColor: .white, systemImageName: "play.fill")))
        let attributes = AlarmAttributes<HubAlarmMetadata>(presentation: presentation, metadata: HubAlarmMetadata(label: label, isTimer: isTimer),
                                                           tintColor: Color(hex: 0xFF8A3D))
        let id = UUID()
        let alarm: Alarm
        do {
            alarm = try await AlarmManager.shared.schedule(id: id, configuration: AlarmManager.AlarmConfiguration<HubAlarmMetadata>(
                countdownDuration: countdown, schedule: schedule, attributes: attributes))
        } catch AlarmManager.AlarmError.maximumLimitReached {
            throw ProviderError("This phone has as many alarms set as it allows. Cancel one first.")
        }
        AlarmBook.notes[id.uuidString] = AlarmBook.Note(label: label, isTimer: isTimer, ends: ends)
        return alarm
    }

    static func cancel(_ alarm: Alarm) throws {
        do { try AlarmManager.shared.cancel(id: alarm.id) } catch { try AlarmManager.shared.stop(id: alarm.id) }   // one that's ringing
        AlarmBook.notes[alarm.id.uuidString] = nil
    }

    nonisolated static func label(_ v: JSONValue?, or other: String) -> String {
        let s = (v?.stringValue ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return s.isEmpty ? other : String(s.prefix(60))
    }

    /// A number (minutes) or words, however the model wrote it.
    nonisolated static func words(_ v: JSONValue?) -> String {
        v?.stringValue ?? v?.doubleValue.map { String($0) } ?? ""
    }
}

struct AlarmSetTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "alarm_set",
                 description: "Set an alarm on this iPhone that rings at a time of day, once or on chosen days, even in silent mode. For a countdown use timer_start.",
                 parameters: ["type": "object", "required": ["time"], "properties": [
                    "time": ["type": "string", "description": "Local time: 07:30 (the next one), tomorrow 06:45, friday 18:00 or 2026-12-24 07:30"],
                    "repeat": ["type": "string", "description": "daily, weekdays, weekends or days such as Mon, Wed. Leave out to ring once"],
                    "label": ["type": "string", "description": "A short name, e.g. Wake up"],
                 ]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let time = arguments["time"]?.stringValue ?? "", repeats = arguments["repeat"]?.stringValue ?? ""
        guard let days = AlarmTimes.days(repeats) else { return .error("Couldn't read the days “\(repeats)”. Use daily, weekdays, weekends or days such as Mon, Wed.") }
        let label = AlarmTools.label(arguments["label"], or: "Alarm")
        let snooze = Alarm.CountdownDuration(preAlert: nil, postAlert: 9 * 60)
        let calendar = Calendar.current
        if !days.isEmpty {
            let moment = AlarmTimes.date(time).map { calendar.dateComponents([.hour, .minute], from: $0) }
            guard let c = AlarmTimes.clock(time) ?? moment.map({ AlarmTimes.Clock($0.hour ?? 0, $0.minute ?? 0) }) else {
                return .error("Couldn't read the time “\(time)”. Use a time such as 07:30.")
            }
            let schedule = Alarm.Schedule.relative(.init(time: .init(hour: c.hour, minute: c.minute), repeats: .weekly(days.map { AlarmTools.week[$0 - 1] })))
            let alarm = try await AlarmTools.set(label: label, isTimer: false, schedule: schedule, countdown: snooze, ends: nil)
            return ToolOutput("Alarm “\(label)” is set for \(c.text), \(AlarmTimes.words(days: days)) (id \(alarm.id.uuidString.prefix(8))).")
        }
        guard let date = AlarmTimes.date(time) else {
            return .error("Couldn't read the time “\(time)”, or it has passed. Use a time such as 07:30, tomorrow 06:45 or 2026-12-24 07:30.")
        }
        // within a day it's a time on the clock, so it still rings at 7:00 after a flight
        let at = calendar.dateComponents([.hour, .minute, .second], from: date)
        let schedule: Alarm.Schedule = date.timeIntervalSinceNow < 24 * 3600 && at.second == 0
            ? .relative(.init(time: .init(hour: at.hour ?? 0, minute: at.minute ?? 0), repeats: .never)) : .fixed(date)
        let alarm = try await AlarmTools.set(label: label, isTimer: false, schedule: schedule, countdown: snooze, ends: nil)
        return ToolOutput("Alarm “\(label)” is set for \(AlarmTools.describe(date)), \(AlarmTimes.words((date.timeIntervalSinceNow / 60).rounded(.up) * 60)) from now (id \(alarm.id.uuidString.prefix(8))).")
    }
}

struct TimerStartTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "timer_start", description: "Start a countdown timer on this iPhone. It rings when it ends, even in silent mode.",
                 parameters: ["type": "object", "required": ["duration"], "properties": [
                    "duration": ["type": "string", "description": "How long: 10 minutes, 1h 30m, 45 seconds"],
                    "label": ["type": "string", "description": "A short name, e.g. Pasta"],
                 ]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let raw = AlarmTools.words(arguments["duration"])
        guard let length = AlarmTimes.duration(raw) else { return .error("Couldn't read the length “\(raw)”. Use one such as 10 minutes or 1h 30m.") }
        guard length <= 24 * 3600 else { return .error("Timers go up to 24 hours. Set an alarm for a later time.") }
        let label = AlarmTools.label(arguments["label"], or: "Timer")
        let ends = Date().addingTimeInterval(length)
        let alarm = try await AlarmTools.set(label: label, isTimer: true, schedule: nil, countdown: .init(preAlert: length, postAlert: nil), ends: ends)
        return ToolOutput("Timer “\(label)” is running: \(AlarmTimes.words(length)), until \(ends.formatted(date: .omitted, time: .shortened)) (id \(alarm.id.uuidString.prefix(8))).")
    }
}

struct AlarmListTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "alarm_list", description: "List the alarms and timers this app has set. The Clock app's own can't be seen.",
                 parameters: ["type": "object", "properties": [:]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let lines = try await AlarmBook.items().map(\.line)
        return ToolOutput(lines.isEmpty ? "This app has no alarms or timers set." : lines.joined(separator: "\n"))
    }
}

struct AlarmCancelTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "alarm_cancel", description: "Cancel an alarm or timer this app set (asks the user first).",
                 parameters: ["type": "object", "required": ["which"], "properties": [
                    "which": ["type": "string", "description": "Its label, time or id; or all, all timers, all alarms"],
                 ]])
    }
    var needsApproval: Bool { true }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        try await Self.cancel(arguments["which"]?.stringValue ?? "")
    }

    @MainActor
    private static func cancel(_ which: String) throws -> ToolOutput {
        let items = try AlarmBook.items()
        guard !items.isEmpty else { return .error("This app has no alarms or timers set. The Clock app's own can only be changed there.") }
        let picked = AlarmTimes.pick(which, from: items.map(\.entry))
        let hits = items.filter { i in picked.found.contains { $0.id == i.entry.id } }
        guard !hits.isEmpty else { return .error("Nothing set matches “\(which)”. These are set:\n" + items.map(\.line).joined(separator: "\n")) }
        guard hits.count == 1 || picked.all else { return .error("Several match “\(which)”. Pass an id:\n" + hits.map(\.line).joined(separator: "\n")) }
        for h in hits { try AlarmTools.cancel(h.alarm) }
        return ToolOutput("Cancelled:\n" + hits.map(\.line).joined(separator: "\n"))
    }
}
