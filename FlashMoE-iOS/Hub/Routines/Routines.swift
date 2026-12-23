/*
 * Routines.swift — the AI checks in first: saved prompts that run on a schedule
 * (a morning brief, a news digest on your topics, "anything new on my GitHub?"),
 * use tools like a normal chat, and send a notification with the result.
 *
 * iOS doesn't let apps wake at exact times, so a routine runs:
 *  - exactly on time from a Shortcuts automation (Time of Day → Run Routine), the
 *    reliable way, set up once per routine;
 *  - when iOS grants a background refresh after its time (best effort, cloud models);
 *  - when you open the app, if it was missed in the last 12 hours.
 * Each routine keeps one chat with its last two results, so it can say what changed.
 *
 * Watchers are routines that repeat every few hours and stay quiet unless
 * something changed or a condition is met (a price drop, a page change, a job
 * finishing on your computer).
 */

import Foundation
import Observation
import BackgroundTasks
import UserNotifications
import UIKit
import HubKit

struct Routine: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var prompt: String
    var hour = 8
    var minute = 0
    /// Calendar weekdays, 1 = Sunday … 7 = Saturday.
    var weekdays: Set<Int> = Set(1...7)
    var enabled = true
    var useTools = true
    /// nil: the app's default model.
    var model: ModelRef?
    var created = Date()
    var conversationId: UUID?
    var lastRun: Date?
    var lastResult: String?
    var lastError: String?
    /// Repeat every N hours from the start time (nil: once at the time).
    var repeatHours: Int? = nil
    /// Notify only when there's something new or the condition is met.
    var quiet: Bool? = nil
    /// Approve actions (commands on your computer, Shortcuts…) without asking.
    var autoApprove: Bool? = nil

    static let quietReply = "NOTHING NEW"

    /// The run times on one day.
    func times(on day: Date) -> [Date] {
        let cal = Calendar.current
        guard let first = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day) else { return [] }
        guard let n = repeatHours, n > 0, n < 24 else { return [first] }
        var out: [Date] = []
        var h = hour
        while h < 24 {
            if let t = cal.date(bySettingHour: h, minute: minute, second: 0, of: day) { out.append(t) }
            h += n
        }
        return out.isEmpty ? [first] : out
    }

    var repeatText: String? {
        guard let n = repeatHours, n > 0 else { return nil }
        return n == 1 ? "every hour" : "every \(n) hours"
    }

    var timeText: String {
        var c = DateComponents(); c.hour = hour; c.minute = minute
        return Calendar.current.date(from: c)?.formatted(date: .omitted, time: .shortened) ?? "\(hour):\(minute)"
    }

    var daysText: String {
        if weekdays.count == 7 { return "Every day" }
        if weekdays == Set(2...6) { return "Weekdays" }
        if weekdays == [1, 7] { return "Weekends" }
        let names = Calendar.current.shortWeekdaySymbols
        return weekdays.sorted().map { names[$0 - 1] }.joined(separator: ", ")
    }

    /// The latest scheduled time at or before `now` (within the past week).
    func lastDue(before now: Date) -> Date? {
        let cal = Calendar.current
        for back in 0...7 {
            guard let day = cal.date(byAdding: .day, value: -back, to: now),
                  weekdays.contains(cal.component(.weekday, from: day)) else { continue }
            if let t = times(on: day).last(where: { $0 <= now }) { return t }
        }
        return nil
    }

    /// The next scheduled time after `now`.
    func nextDue(after now: Date) -> Date? {
        let cal = Calendar.current
        for ahead in 0...7 {
            guard let day = cal.date(byAdding: .day, value: ahead, to: now),
                  weekdays.contains(cal.component(.weekday, from: day)) else { continue }
            if let t = times(on: day).first(where: { $0 > now }) { return t }
        }
        return nil
    }

    /// Due and not yet run, missed by no more than `within`.
    func isDue(now: Date = Date(), within: TimeInterval = 12 * 3600) -> Bool {
        guard enabled, let due = lastDue(before: now), now.timeIntervalSince(due) <= within else { return false }
        return due > max(lastRun ?? .distantPast, created)
    }

    static let templates: [Routine] = [
        Routine(name: "Morning brief",
                prompt: "Give me a short morning brief: my calendar for today and anything due in my reminders, today's weather where I live (search for it; my city is ___), and the 3 most important news stories. Keep it under 150 words.",
                hour: 7, minute: 30),
        Routine(name: "Topic digest",
                prompt: "Search for what's new in the last day about: ___. List the 3–5 most important developments with links, one line each. Say \"Nothing new\" if there's nothing worth reading.",
                hour: 18, minute: 0),
        Routine(name: "GitHub check",
                prompt: "Check my GitHub: open pull requests waiting for my review, new issues on my repositories, and failed CI runs since yesterday. One line each, most urgent first.",
                hour: 9, minute: 0, weekdays: Set(2...6)),
        Routine(name: "Evening wind-down",
                prompt: "Ask me one thoughtful question about my day and suggest one small thing to do tomorrow. Two sentences.",
                hour: 21, minute: 0),
        Routine(name: "Price watch",
                prompt: "Search for the current price of ___ at major stores. Tell me only if it's below $___: the store, the price and the link.",
                hour: 8, minute: 0, repeatHours: 6, quiet: true),
        Routine(name: "Page watch",
                prompt: "Fetch ___ and compare it with what you saw on the previous run. Tell me what changed, in one line each.",
                hour: 8, minute: 0, repeatHours: 3, quiet: true),
        Routine(name: "Computer watch",
                prompt: "On my computer ___, run `___` and tell me if ___ (for example: the training run finished, the disk is over 90% full).",
                hour: 8, minute: 0, repeatHours: 1, quiet: true, autoApprove: true),
    ]
}

@MainActor
@Observable
final class RoutineStore {
    static let shared = RoutineStore()
    private(set) var routines: [Routine] = []
    private(set) var running: UUID?
    private static let key = "hub.routines"

    init() {
        if let d = UserDefaults.standard.data(forKey: Self.key), let r = try? JSONDecoder().decode([Routine].self, from: d) {
            routines = r
        }
    }

    func routine(_ id: UUID) -> Routine? { routines.first { $0.id == id } }

    func save(_ r: Routine) {
        if let i = routines.firstIndex(where: { $0.id == r.id }) { routines[i] = r } else { routines.append(r) }
        persist()
    }

    func delete(_ id: UUID) {
        routines.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        if let d = try? JSONEncoder().encode(routines) { UserDefaults.standard.set(d, forKey: Self.key) }
        RoutineScheduler.scheduleRefresh()
    }

    fileprivate func setRunning(_ id: UUID?) { running = id }
}

// MARK: - Running

@MainActor
enum RoutineRunner {
    struct Outcome { var text: String?; var error: String? }

    /// Runs every due routine, one after another.
    static func runDue(background: Bool) async {
        let store = RoutineStore.shared
        for r in store.routines where r.isDue() {
            if Task.isCancelled { return }
            _ = await run(r.id, background: background, notify: true)
        }
    }

    /// Runs one routine now and notifies with the result.
    @discardableResult
    static func run(_ id: UUID, background: Bool, notify: Bool = true) async -> Outcome {
        let store = RoutineStore.shared
        guard var r = store.routine(id) else { return Outcome(error: "No such routine.") }
        let s = HubServices.shared
        guard !s.runner.isRunning else { return Outcome(error: "The app is busy with another chat. Try again in a moment.") }

        guard var ref = r.model ?? s.providers.resolvedDefault() else {
            return finish(&r, Outcome(error: "Add an API key or a model first."), notify: notify)
        }
        let inBackground = UIApplication.shared.applicationState != .active
        if ref.providerId == ProviderStore.onDeviceId && inBackground {
            // the on-device engine needs the app in front (memory, load time)
            guard AppleIntelligence.unavailableReason == nil else {
                return finish(&r, Outcome(error: "This routine uses an on-device model, which can't run in the background. Pick a cloud model for it, or open the app."), notify: true)
            }
            ref = ModelRef(providerId: ProviderStore.appleId, model: "Apple Intelligence")
        }

        // one chat per routine, keeping the last two results for context
        var cid = r.conversationId
        if cid == nil || s.store.conversation(cid) == nil {
            cid = s.store.create(model: ref, toolsEnabled: r.useTools)
        }
        guard let convId = cid else { return Outcome(error: "Couldn't create the chat.") }
        r.conversationId = convId
        let name = r.name
        s.store.update(convId) { c in
            c.model = ref
            c.toolsEnabled = r.useTools
            c.title = "⏰ " + name
            c.systemPrompt = """
            This chat is a scheduled routine called “\(name)” that runs by itself. Nobody is watching while it runs, \
            so don't ask questions; do the task with the tools you have. Start with one plain sentence that sums up \
            the result (it is shown in a notification), then the details. Mention what changed since the previous run \
            if that helps.
            """
            if r.quiet == true {
                c.systemPrompt! += "\n\nThis routine is a watcher: if nothing new happened since the previous run, or the condition the user asked about isn't met, reply with exactly \(Routine.quietReply) and nothing else."
            }
            if c.messages.count > 4 { c.messages = Array(c.messages.suffix(4)) }
        }

        store.setRunning(r.id)
        defer { store.setRunning(nil) }
        let now = Date().formatted(date: .complete, time: .shortened)
        let before = s.store.conversation(convId)?.messages.count ?? 0
        s.runner.send("\(r.prompt)\n\n(Run of \(now).)", attachments: [], in: convId)
        let deadline = Date().addingTimeInterval(inBackground ? 25 : 180)
        while s.runner.activeConversation == convId {
            // nobody to ask: allowed only if the routine says so
            if s.runner.approvalRequest != nil { s.runner.answerApproval(r.autoApprove == true) }
            if Date() > deadline || Task.isCancelled { s.runner.stop(); break }
            try? await Task.sleep(for: .milliseconds(200))
        }
        s.store.update(convId) { $0.title = "⏰ " + name }
        s.store.flush()
        let msgs = s.store.conversation(convId)?.messages ?? []
        let replies = msgs.dropFirst(before).filter { $0.role == .assistant }
        let answer = replies.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        let outcome = answer.isEmpty
            ? Outcome(error: replies.last?.error ?? "No answer came back.")
            : Outcome(text: answer)
        return finish(&r, outcome, notify: notify || inBackground)
    }

    private static func finish(_ r: inout Routine, _ o: Outcome, notify: Bool) -> Outcome {
        r.lastRun = Date()
        let nothing = r.quiet == true && o.error == nil
            && (o.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased().hasPrefix(Routine.quietReply)
        r.lastResult = nothing ? "Nothing new" : o.text.map(summary)
        r.lastError = o.error
        RoutineStore.shared.save(r)
        if let chat = r.conversationId {
            if nothing { HubServices.shared.store.seen(chat) } else { HubServices.shared.store.arrived(chat, returns: true) }
        }
        if notify && !nothing {
            post(title: r.name, body: o.text.map(summary) ?? (o.error ?? ""), conversation: r.conversationId)
        }
        return o
    }

    /// The first sentence or line, without Markdown.
    static func summary(_ text: String) -> String {
        var t = text
        for m in ["**", "__", "`", "#"] { t = t.replacingOccurrences(of: m, with: "") }
        let first = t.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        return first.count > 220 ? String(first.prefix(220)) + "…" : first
    }

    static func post(title: String, body: String, conversation: UUID?) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let conversation { content.userInfo = ["conversation": conversation.uuidString] }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

// MARK: - Background refresh

@MainActor
enum RoutineScheduler {
    /// Listed in Info.plist (BGTaskSchedulerPermittedIdentifiers).
    nonisolated static var identifier: String { (Bundle.main.bundleIdentifier ?? "io.github.utek.flashmoe") + ".routines" }

    /// Call once while the app launches.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else { task.setTaskCompleted(success: false); return }
            let work = Task { @MainActor in
                await RoutineRunner.runDue(background: true)
                scheduleRefresh()
                refresh.setTaskCompleted(success: true)
            }
            refresh.expirationHandler = {
                work.cancel()
                Task { @MainActor in HubServices.shared.runner.stop() }
            }
        }
    }

    /// Asks iOS to wake the app after the next routine's time.
    static func scheduleRefresh() {
        let now = Date()
        let next = RoutineStore.shared.routines.filter(\.enabled).compactMap { $0.nextDue(after: now) }.min()
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        guard let next else { return }
        let req = BGAppRefreshTaskRequest(identifier: identifier)
        req.earliestBeginDate = next
        try? BGTaskScheduler.shared.submit(req)
    }

    /// The app came to the front: run what was missed (only when nothing else is running).
    static func catchUp() {
        guard !HubServices.shared.runner.isRunning, RoutineStore.shared.routines.contains(where: { $0.isDue() }) else { return }
        Task { await RoutineRunner.runDue(background: false) }
    }
}
