/*
 * BackgroundRun.swift — keep a reply going when the user leaves the app.
 *
 * Every run asks for the usual ~30 s of background time. Runs the user starts
 * themselves also ask iOS 26 for a continued-processing task, which can keep
 * going for minutes and shows its progress in a Live Activity the user can
 * stop. If a reply finishes while the app is in the background, a notification
 * says so.
 */

import Foundation
import HubKit
import UIKit
import BackgroundTasks
import UserNotifications

@MainActor
enum BackgroundRun {
    /// Listed in Info.plist (BGTaskSchedulerPermittedIdentifiers) as $(PRODUCT_BUNDLE_IDENTIFIER).run.
    static var identifier: String { (Bundle.main.bundleIdentifier ?? "io.github.utek.flashmoe") + ".run" }

    private static var shortTask: UIBackgroundTaskIdentifier = .invalid
    private static var longTask: BGContinuedProcessingTask?
    private static var active = false
    private static var steps: Int64 = 0
    private static var onExpire: (() -> Void)?
    /// another run follows straight away
    private static var goingOn = false

    /// A run is done and the next one starts right after it, on the same background time.
    static func goOn(notify text: String?, chat: UUID?) {
        guard active else { return }
        goingOn = true
        if let text, UIApplication.shared.applicationState != .active { notifyDone(text, chat: chat, onCard: false) }
    }

    /// Call once while the app launches.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let task = task as? BGContinuedProcessingTask else { task.setTaskCompleted(success: false); return }
            Task { @MainActor in started(task) }
        }
    }

    /// A run is starting. `title` is shown if iOS lets it continue in the background.
    static func begin(title: String, long: Bool, onExpire: @escaping () -> Void) {
        if goingOn {
            // the next message in line: iOS only hands out this time while the app is open,
            // so it uses what the last one had
            goingOn = false
            self.onExpire = onExpire
            longTask?.updateTitle(title, subtitle: "Working…")
            if longTask != nil || !long || UIApplication.shared.applicationState != .active { return }
        }
        end(success: false)
        active = true
        steps = 0
        self.onExpire = onExpire
        shortTask = UIApplication.shared.beginBackgroundTask(withName: "reply") {
            Task { @MainActor in endShort() }
        }
        guard long else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: "Working…")
        request.strategy = .fail
        do { try BGTaskScheduler.shared.submit(request) } catch {
            // not available (older system, low power, another task running): the short window still applies
        }
    }

    /// Something happened (a tool ran, text arrived): move the progress bar along.
    static func step(_ subtitle: String? = nil) {
        guard active else { return }
        steps += 1
        if let t = longTask {
            t.progress.completedUnitCount = min(95, steps * 3)
            if let subtitle { t.updateTitle(t.title, subtitle: subtitle) }
        }
    }

    /// The run finished (or was stopped).
    static func end(success: Bool, notify text: String? = nil, chat: UUID? = nil) {
        guard active else { return }
        active = false
        goingOn = false
        onExpire = nil
        if let t = longTask {
            t.progress.completedUnitCount = 100
            t.setTaskCompleted(success: success)
            longTask = nil
        }
        if let text, UIApplication.shared.applicationState != .active { notifyDone(text, chat: chat, well: success) }
        endShort()
    }

    private static func started(_ task: BGContinuedProcessingTask) {
        guard active else { task.setTaskCompleted(success: true); return }
        longTask = task
        task.progress.totalUnitCount = 100
        task.progress.completedUnitCount = min(95, steps * 3)
        task.expirationHandler = {
            Task { @MainActor in
                // iOS needed the resources, or the user closed the card. It doesn't say which.
                longTask = nil
                onExpire?()
            }
        }
    }

    /// Half a minute more once the app is left, for something small. Call what it gives when that's done.
    static func moreTime(_ name: String) -> @MainActor () -> Void {
        final class Held { var id = UIBackgroundTaskIdentifier.invalid }
        let held = Held()
        let end: @MainActor () -> Void = {
            guard held.id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(held.id)
            held.id = .invalid
        }
        held.id = UIApplication.shared.beginBackgroundTask(withName: name) { MainActor.assumeIsolated { end() } }
        return end
    }

    private static func endShort() {
        if shortTask != .invalid {
            UIApplication.shared.endBackgroundTask(shortTask)
            shortTask = .invalid
        }
    }

    /// Asks once, at a moment it makes sense (starting a long task).
    static func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// An answer the user isn't there to see: on the card that followed it, or as a notification.
    /// `onCard`: false when that card goes on with the next one.
    static func notifyDone(_ text: String, chat: UUID? = nil, well: Bool = true, onCard: Bool = true) {
        let conv = HubServices.shared.store.conversation(chat), title = conv?.title ?? "Reply ready"
        let said = conv?.isDark == true && well ? AfterDark.banner : Inbox.plain(String(InReply.plain(text).prefix(1200)))
        let content: UNMutableNotificationContent
        if let chat, let who = CompanionStore.shared.companion(conv?.companionId) {
            if onCard { LiveStatus.shared.putAway() }   // theirs can be written back to
            content = NoticeDesk.message(from: who, String(text.prefix(300)), chat: chat)
        } else {
            if onCard, LiveStatus.shared.finish(said, title: title, chat: chat, well: well) { return }
            content = UNMutableNotificationContent()
            content.title = title
            content.body = String(said.prefix(300))
            content.sound = .default
            if let chat { content.userInfo = ["conversation": chat.uuidString] }
        }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
