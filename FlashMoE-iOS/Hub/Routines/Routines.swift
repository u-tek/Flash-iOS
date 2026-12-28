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
 * Or it starts when something happens instead (RoutineStart): what the app sees itself is
 * RoutineWatch's work, the rest comes from an automation in the Shortcuts app.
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
    /// The last seven runs, the newest last.
    var runs: [Run]? = nil
    /// When its times were last changed: what they'd have been before then isn't caught up on.
    var changed: Date? = nil
    /// What starts it instead of the clock; the days still count.
    var start: RoutineStart? = nil

    enum Run: Int, Codable { case quiet, news, failed }

    static let quietReply = "NOTHING NEW"

    /// The run times on one day.
    func times(on day: Date) -> [Date] {
        guard start == nil else { return [] }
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

    var timeText: String { Self.clock(hour, minute) }
    /// Beside its name: the time, or what it waits for.
    var sideText: String { start?.short ?? timeText }

    /// For the ones the app starts by itself when something happens.
    var waiter: RoutineWaiter? {
        guard enabled, let start, start.when.isSeen else { return nil }
        return RoutineWaiter(id: id, start: start, weekdays: weekdays, since: max(created, changed ?? .distantPast))
    }

    static func clock(_ hour: Int, _ minute: Int) -> String {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date())?.formatted(date: .omitted, time: .shortened) ?? "\(hour):\(minute)"
    }

    /// The same days, time, repeats and start, on or off alike.
    func runs(like r: Routine) -> Bool {
        hour == r.hour && minute == r.minute && weekdays == r.weekdays && repeatHours == r.repeatHours && enabled == r.enabled && start == r.start
    }

    var daysText: String {
        if weekdays.count == 7 { return "Every day" }
        if weekdays == Set(2...6) { return "On weekdays" }
        if weekdays == [1, 7] { return "At weekends" }
        let cal = Calendar.current
        let days = weekdays.sorted { ($0 - cal.firstWeekday + 7) % 7 < ($1 - cal.firstWeekday + 7) % 7 }
        if days.count == 1 { return "On " + cal.weekdaySymbols[days[0] - 1] + "s" }
        return "On " + days.map { cal.shortWeekdaySymbols[$0 - 1] }.formatted(.list(type: .and))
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
        return due > max(lastRun ?? .distantPast, created, changed ?? .distantPast)
    }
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
        if let i = routines.firstIndex(where: { $0.id == r.id }) {
            var new = r
            if !new.runs(like: routines[i]) { new.changed = Date() }
            routines[i] = new
        } else { routines.append(r) }
        persist()
    }

    /// Back where it was.
    func put(_ r: Routine, at i: Int) {
        guard routine(r.id) == nil else { return }
        routines.insert(r, at: min(i, routines.count))
        persist()
    }

    func delete(_ id: UUID) {
        routines.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        if let d = try? JSONEncoder().encode(routines) { UserDefaults.standard.set(d, forKey: Self.key) }
        RoutineScheduler.scheduleRefresh()
        RoutineWatch.shared.changed()
    }

    fileprivate func setRunning(_ id: UUID?) { running = id }
}

// MARK: - Running

@MainActor
enum RoutineRunner {
    struct Outcome {
        var text: String?
        var error: String?
        /// Nothing came of it because the app was needed for something else: another time.
        var isPutOff = false
    }

    /// Runs every due routine, one after another.
    static func runDue(background: Bool) async {
        let store = RoutineStore.shared
        for r in store.routines where r.isDue() {
            if Task.isCancelled { return }
            if await run(r.id, background: background, notify: true, byItself: true).isPutOff { return }
        }
    }

    /// Runs one routine now and notifies with the result. `began` gets the chat it runs in.
    /// `things`: what happened that started it; `given`: what a shortcut handed over.
    /// `byItself`: nobody asked for it just now, so it makes room when someone wants something.
    @discardableResult
    static func run(_ id: UUID, background: Bool, notify: Bool = true, things: [RoutineThing] = [], given: String? = nil, byItself: Bool = false,
                    began: ((UUID) -> Void)? = nil) async -> Outcome {
        let store = RoutineStore.shared
        guard let r = store.routine(id) else { return Outcome(error: "No such routine.") }
        let s = HubServices.shared
        // right after the app was opened, or woken, the ones on this phone aren't known yet
        if s.providers.localModels.isEmpty { await s.providers.refreshLocalModels() }
        let inBackground = UIApplication.shared.applicationState != .active
        var picked = r.model ?? s.providers.resolvedDefault(), needsFront = false
        let hasOne = picked != nil
        if let c = s.store.conversation(r.conversationId), c.sealed, let asked = picked { picked = Seal.model(of: c, asked: asked) }
        if inBackground, let picked { needsFront = await SiriDesk.needsFront(picked) }
        guard !s.runner.isRunning else { return Outcome(error: "The app is busy with another chat. Try again in a moment.", isPutOff: true) }

        guard var ref = picked else {
            return finish(id, Outcome(error: hasOne ? Sealing.word : "Add an API key or a model first."), notify: notify)
        }
        if needsFront {
            // the on-device engine needs the app in front (memory, load time)
            guard AppleIntelligence.unavailableReason == nil else {
                return finish(id, Outcome(error: "This routine uses an on-device model, which can't run in the background. Pick a cloud model for it, or open the app."), notify: true)
            }
            ref = ModelRef(providerId: ProviderStore.appleId, model: "Apple Intelligence")
        }

        // one chat per routine, keeping the last two results for context
        var cid = r.conversationId
        if cid == nil || s.store.conversation(cid) == nil {
            cid = s.store.create(model: ref, toolsEnabled: r.useTools)
        }
        guard let convId = cid else { return Outcome(error: "Couldn't create the chat.") }
        if r.conversationId != convId { var now = r; now.conversationId = convId; store.save(now) }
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
        // what someone else wrote never gets to act without asking, whatever the routine may do
        let isOutside = given?.isEmpty == false || things.contains(where: \.isOutside)
        let mayAct = r.autoApprove == true && !isOutside
        let here = JournalMind.isPrivate(ref), told = things.map { $0.told(here: here) }
        let text = RoutineLog.message(r.prompt, things: told, plainly: mayAct, given: given, now: now)
        send(text, files: told.flatMap(\.files), to: convId, isOutside: isOutside || (!mayAct && told.contains(where: \.quotesOthers)))
        began?(convId)
        let deadline = Date().addingTimeInterval(inBackground ? 25 : 180)
        var ticks = 0
        while s.runner.activeConversation == convId {
            // nobody to ask: allowed only if the routine says so
            // … and nothing is ever installed with nobody there
            if let call = s.runner.approvalRequest { s.runner.answerApproval(mayAct && call.name != "run_python") }
            if Date() > deadline || Task.isCancelled { s.runner.stop(); break }
            ticks += 1
            if byItself, ticks % 4 == 0, isWanted(beside: convId) {
                await makeRoom(convId, back: before)
                return Outcome(isPutOff: true)
            }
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
        return finish(id, outcome, notify: notify || inBackground)
    }

    /// Everything the reply does knows whether someone else's words started it.
    private static func send(_ text: String, files: [Attachment], to chat: UUID, isOutside: Bool) {
        AppTools.$startedOutside.withValue(isOutside) { HubServices.shared.runner.send(text, attachments: files, in: chat) }
    }

    /// Siri or a shortcut waits for the chat engine.
    static var isAsked = false

    /// Someone talks to the app, or their message waits for the chat engine.
    private static func isWanted(beside chat: UUID) -> Bool {
        let s = HubServices.shared
        return isAsked || VoiceStage.shared.isOn || s.store.queued.contains { $0.id != chat && !s.runner.isHeld($0.id) }
    }

    /// Stops halfway, and leaves nothing of it behind.
    private static func makeRoom(_ chat: UUID, back count: Int) async {
        let s = HubServices.shared
        s.runner.stop()
        for _ in 0..<30 where s.runner.activeConversation == chat { try? await Task.sleep(for: .milliseconds(100)) }
        s.store.update(chat, touch: false) { c in if c.messages.count > count { c.messages = Array(c.messages.prefix(count)) } }
        DiagnosticsCenter.shared.log("routine: made room, it goes again later")
    }

    /// Keeps the result with the routine as it is now: it may have been changed, or deleted, meanwhile.
    private static func finish(_ id: UUID, _ o: Outcome, notify: Bool) -> Outcome {
        guard var r = RoutineStore.shared.routine(id) else { return o }
        r.lastRun = Date()
        let nothing = r.quiet == true && o.error == nil
            && (o.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased().hasPrefix(Routine.quietReply)
        r.lastResult = nothing ? "Nothing new" : o.text.map(summary)
        r.lastError = o.error
        r.runs = Array(((r.runs ?? []) + [o.error != nil ? .failed : nothing ? .quiet : .news]).suffix(7))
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
        var t = InReply.plain(text)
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
                await RoutineWatch.shared.wake()
                scheduleRefresh()
                refresh.setTaskCompleted(success: true)
            }
            refresh.expirationHandler = {
                work.cancel()
                Task { @MainActor in HubServices.shared.runner.stop() }
            }
        }
    }

    /// Asks iOS to wake the app after the next routine's time, or to look for what others wait for.
    static func scheduleRefresh() {
        let now = Date()
        let due = RoutineStore.shared.routines.filter(\.enabled).compactMap { $0.nextDue(after: now) }.min()
        let next = [due, RoutineWatch.shared.nextLook(now)].compactMap { $0 }.min()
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
