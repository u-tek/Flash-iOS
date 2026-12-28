/*
 * RoutineWatch.swift — starts routines when something happens (RoutineStart). The app tells it
 * what it sees: it's opened, the PC answers, something is ready, a file arrives. It looks at the
 * charger, the battery and the calendar itself, while iOS lets the app run: open, or woken for a
 * moment in the background. RoutineLog (HubKit) decides which routine that starts, and when.
 *
 * A run waits until nobody needs the chat engine, and makes room when someone does.
 */

import EventKit
import Foundation
import HubKit
import UIKit

@MainActor
final class RoutineWatch {
    static let shared = RoutineWatch()

    private var log = RoutineLog()
    private static let file = HubPaths.root.appendingPathComponent("routine-log.json")
    private var observers: [NSObjectProtocol] = []
    private var pump: Task<Void, Never>?
    /// Asleep until the next event that matters.
    private var alarm: Task<Void, Never>?
    private var nextEvent: Date?
    private var looksAgain: Task<Void, Never>?
    /// iOS woke the app for a moment: wake() does the runs.
    private var isWoken = false
    /// The PC came on, and its model may still be loading.
    private var pcOn = Date.distantPast

    private init() {
        guard !UIDemo.isOn, let d = try? Data(contentsOf: Self.file) else { return }
        log = (try? JSONDecoder().decode(RoutineLog.self, from: d)) ?? RoutineLog()
    }

    private func save() {
        guard !UIDemo.isOn else { return }
        do { try JSONEncoder().encode(log).write(to: Self.file, options: .atomic) }
        catch { DiagnosticsCenter.shared.recordError("routines", "saving failed (\((error as NSError).code))") }
    }

    private var waiters: [RoutineWaiter] { RoutineStore.shared.routines.compactMap(\.waiter) }
    private func waits(for w: RoutineStart.When...) -> Bool { waiters.contains { w.contains($0.start.when) } }

    // MARK: what the app tells it

    /// Once, when there's a window.
    func start() {
        guard observers.isEmpty, !UIDemo.isOn else { return }
        for n in [UIDevice.batteryStateDidChangeNotification, UIDevice.batteryLevelDidChangeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { _ in
                Task { @MainActor in RoutineWatch.shared.power() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { _ in
            Task { @MainActor in RoutineWatch.shared.changed() }
        })
        look()
    }

    /// The app came to the front.
    func opened() {
        guard !UIDemo.isOn else { return }
        if let t = log.opens(Date()) { happened(t) }
        look()
        go()
    }

    /// Asked, the PC answered or didn't. `since`: when its app began. No answer in the background
    /// says nothing: iOS holds connections back there.
    func pc(_ isOn: Bool, since: Int? = nil) {
        guard isOn || UIApplication.shared.applicationState == .active else { return }
        let was = log
        if let t = log.pc(isOn, session: since, now: Date()) { pcOn = Date(); happened(t) }
        else if was != log, waits(for: .pc) { save() }
    }

    /// Something is ready. `id` is the thing's own, so it counts once.
    /// `plain`: without what's in it, for a run that acts by itself, and all a cloud model is told
    /// unless it wasn't made here (`isPrivate`).
    func ready(_ what: RoutineStart.When, id: String, _ words: String, plain: String? = nil, files: [Attachment] = [], isPrivate: Bool = true) {
        happened(RoutineThing(what, id: id, words: words, plain: plain, at: Date(), files: files, isPrivate: isPrivate && plain != nil))
    }

    /// A picture the user asked for. What's made in a companion's chat, or a sealed one, stays there.
    func picture(_ a: Attachment?, of prompt: String, in chat: UUID? = nil) {
        let c = HubServices.shared.store.conversation(chat)
        guard let a, c?.companionId == nil, Sealing.may(c?.sealed ?? false, .share) else { return }
        ready(.picture, id: a.id.uuidString, "A picture is ready. It was made from: “\(prompt.prefix(400))”", plain: "A picture is ready.", files: [a])
    }

    /// Something was shared to the app.
    func file(_ f: IncomingFile) {
        guard waits(for: .file) else { return }
        let files = f.isMedia ? [] : [FileImport.attachment(f)].compactMap { $0 }
        happened(RoutineThing(.file, id: f.id.uuidString, words: "A file arrived: “\(f.name)”.", at: Date(), files: files, isOutside: true))
    }

    private func happened(_ t: RoutineThing, to some: [RoutineWaiter]? = nil) {
        guard !UIDemo.isOn else { return }
        let starts = log.happened(t, to: some ?? waiters, during: RoutineStore.shared.running != nil)
        save()
        guard starts else { return }
        DiagnosticsCenter.shared.log("routine: \(t.when.rawValue) starts one")
        go()
    }

    // MARK: what it looks at itself

    func look() {
        power()
        calendar()
    }

    /// A routine, or the calendar, was changed.
    func changed() {
        guard !UIDemo.isOn else { return }
        looksAgain?.cancel()
        looksAgain = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.save()
            self?.calendar()
            self?.go()
        }
    }

    private func power() {
        let d = UIDevice.current
        if !d.isBatteryMonitoringEnabled { d.isBatteryMonitoringEnabled = true }
        guard d.batteryState != .unknown else { return }
        let was = log
        let new = log.power(level: d.batteryLevel >= 0 ? Double(d.batteryLevel) : nil, isCharging: d.batteryState != .unplugged, now: Date())
        new.forEach { happened($0) }
        if new.isEmpty, was != log, waits(for: .charging, .battery) { save() }
    }

    private static let clock: (Date) -> String = { $0.formatted(date: .omitted, time: .shortened) }

    /// The calendar app's events, if the app may read them. It never asks from here.
    private func calendar() {
        alarm?.cancel()
        alarm = nil
        nextEvent = nil
        let mine = waiters.filter { $0.start.when == .begins || $0.start.when == .ends }
        guard !mine.isEmpty, EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return }
        let now = Date(), store = PersonalData.store
        let span = store.predicateForEvents(withStart: now.addingTimeInterval(-3 * 3600), end: now.addingTimeInterval(26 * 3600), calendars: nil)
        let events = store.events(matching: span).filter { Self.counts($0) }.map {
            RoutineEvent(id: $0.calendarItemIdentifier, title: $0.title ?? "", start: $0.startDate, end: $0.endDate)
        }
        for w in mine {
            for t in RoutineEvent.things(events, for: w.start, now: now, clock: Self.clock) { happened(t, to: [w]) }
        }
        nextEvent = RoutineEvent.next(events, for: mine.map(\.start), after: now)
        // looked at again then, or in a few hours when nothing is near
        let then = min(nextEvent ?? .distantFuture, now.addingTimeInterval(6 * 3600))
        alarm = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, then.timeIntervalSinceNow + 1)))
            if !Task.isCancelled { self?.calendar() }
        }
    }

    /// It waits for events and the app may not read them.
    static func lacksCalendar(_ s: RoutineStart) -> Bool {
        (s.when == .begins || s.when == .ends) && EKEventStore.authorizationStatus(for: .event) != .fullAccess
    }

    /// Not whole days, and nothing that was called off or turned down.
    private static func counts(_ e: EKEvent) -> Bool {
        guard !e.isAllDay, e.status != .canceled, e.startDate != nil, e.endDate != nil else { return false }
        return e.attendees?.first { $0.isCurrentUser }?.participantStatus != .declined
    }

    // MARK: running

    /// Its chat engine is free and nobody is in the middle of something.
    private var isFree: Bool {
        let hub = HubServices.shared
        guard !hub.runner.isRunning, RoutineStore.shared.running == nil, !PhoneWork.isMaking, !Tonight.shared.isRunning, !VoiceStage.shared.isOn,
              !RecordingNow.isOn, !WorkAhead.shared.isBusy, TalkMaker.shared.making == nil else { return false }
        return UIApplication.shared.applicationState != .active || Date().timeIntervalSince(hub.router.lastInteraction) > 15
    }

    /// A model on the phone runs while the app is in front and the phone isn't hot. Apple's stands in behind it.
    private func mayRun(_ id: UUID) -> Bool {
        guard let r = RoutineStore.shared.routine(id) else { return false }
        let ref = r.model ?? HubServices.shared.providers.resolvedDefault(), pc = PCLink.shared
        var isHere = ref?.providerId == ProviderStore.onDeviceId
        if pc.runs(ref), !(pc.use && pc.answers == true && pc.thinks) {
            // it has just come on: its model gets a moment to load. Otherwise this phone stands in, if it can
            if pc.use, pc.answers == true, Date().timeIntervalSince(pcOn) < 180 { return false }
            guard pc.phone != nil else { return false }
            isHere = true
        }
        guard isHere else { return true }
        return UIApplication.shared.applicationState == .active ? PhoneState.now.heat < .hot : AppleIntelligence.unavailableReason == nil
    }

    /// Runs the one whose turn it is. False: none can run now.
    private func turn() async -> Bool {
        guard isFree else { return false }
        let was = log
        let next = log.next(Date(), routines: waiters, may: { self.mayRun($0) })
        if was != log { save() }
        guard let next else { return false }
        let front = UIApplication.shared.applicationState == .active
        let o = await RoutineRunner.run(next.id, background: !front, notify: true, things: next.things, byItself: true)
        if o.isPutOff { log.putBack(next.id, next.things) } else { log.ended(next.id, well: o.error == nil) }
        save()
        return !o.isPutOff
    }

    private func go() {
        guard pump == nil, !isWoken, log.nextTry(Date()) != nil else { return }
        pump = Task { [weak self] in
            while !Task.isCancelled, let self, let at = self.log.nextTry(Date()) {
                let wait = at.timeIntervalSinceNow
                if wait > 0 { try? await Task.sleep(for: .seconds(min(wait + 0.5, 60))); continue }
                if await !self.turn() { try? await Task.sleep(for: .seconds(5)) }
            }
            guard let self, !Task.isCancelled else { return }
            self.pump = nil
            self.go()   // something may have come in just now
        }
    }

    /// iOS gives the app a moment in the background: looks at everything, and runs what's waiting.
    func wake() async {
        guard !waiters.isEmpty, !isWoken, RoutineStore.shared.running == nil else { return }
        isWoken = true
        pump?.cancel()
        pump = nil
        look()
        let pc = PCLink.shared, usual = HubServices.shared.providers.resolvedDefault()
        if waits(for: .pc) || waiters.contains(where: { pc.runs(RoutineStore.shared.routine($0.id)?.model ?? usual) }) { await pc.refresh() }
        while !Task.isCancelled, await turn() {}
        isWoken = false
        go()
    }

    /// When it's worth being woken: the next event, or a look now and then at what gives no sign of itself.
    func nextLook(_ now: Date) -> Date? {
        var out = [nextEvent, log.nextTry(now).map { max($0, now.addingTimeInterval(60)) }].compactMap { $0 }
        if waits(for: .pc, .charging, .battery, .begins, .ends) { out.append(now.addingTimeInterval(30 * 60)) }
        return out.min()
    }

    // MARK: from outside

    /// Shortcuts runs it for the same thing the app just saw: once is enough.
    func hasJustRun(_ id: UUID) -> Bool { RoutineStore.shared.routine(id)?.waiter != nil && log.justRan(id, now: Date()) }

    /// Shortcuts runs it now: what was waiting for it, or would be seen next, is done with.
    func ranOtherwise(_ id: UUID) {
        guard RoutineStore.shared.routine(id)?.waiter != nil else { return }
        look()
        log.ranOtherwise(id, now: Date())
        save()
    }
}
