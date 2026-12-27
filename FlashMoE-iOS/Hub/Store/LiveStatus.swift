// LiveStatus — puts the reply being written, a search, research or a model download into a Live
// Activity, so it shows in the Dynamic Island and on the Lock Screen after the user leaves the
// app (iOS hides it while the app is in front). Starts while the app is open (iOS only allows
// that), updates at most every couple of seconds, and holds the answer when it's done.

import ActivityKit
import HubKit
import SwiftUI
import UIKit

@MainActor
final class LiveStatus {
    static let shared = LiveStatus()

    private var activity: Activity<HubStatusAttributes>?
    private var sent: HubStatusAttributes.ContentState?
    private var sentAt = Date.distantPast
    private var pending: Task<Void, Never>?
    private var since: (what: String, at: Date)?

    /// Settings → Appearance can turn it off; iOS Settings can too.
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "hub.liveActivity") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "hub.liveActivity") }
    }

    func start() {
        guard !UIDemo.isOn else { return }
        // an activity left over from a crash or a force quit
        for a in Activity<HubStatusAttributes>.activities { Task { await a.end(nil, dismissalPolicy: .immediate) } }
        watch()
    }

    private func watch() {
        withObservationTracking { _ = current() } onChange: {
            Task { @MainActor in
                self.changed()
                self.watch()
            }
        }
    }

    /// What should show now, or nil when nothing is going on.
    private func current() -> HubStatusAttributes.ContentState? {
        let hub = HubServices.shared, model = ModelActivity.shared
        if let id = hub.runner.activeConversation, let c = hub.store.conversation(id) {
            let now = ChatsNow(hub.runner), asks = hub.runner.approvalRequest != nil, p = now.progress(c)
            var pages: PageMarks?
            if !asks, ResearchCenter.shared.isRunning, let r = ResearchCenter.shared.run, r.chat == id { pages = PageMarks(r.job) }
            return .init(kind: asks ? .asking : .working, title: c.title, line: Self.short(now.line(c, at: Date()), beside: p),
                         symbol: c.companionId == nil ? Inbox.symbol(for: c.title) : "person", progress: p, pages: pages, chat: id, since: began(id.uuidString))
        }
        if let s = hub.router.answers.values.first(where: { $0.isRunning }), let t = s.turns.last, t.phase != .done {
            let p = model.phase == .loading || model.phase == .reading ? model.progress : nil
            let doing = t.phase == .searching ? "Searching" : t.phase == .reading ? "Reading" : model.words(at: Date()) ?? "Writing"
            return .init(kind: .working, title: t.question, line: Self.short(doing, beside: p), symbol: "magnifyingglass", progress: p, since: began(t.id.uuidString))
        }
        let d = DownloadManager.shared
        if d.activeDownload?.status == .downloading {
            let gb = { (b: UInt64) in String(format: "%.1f", Double(b) / 1e9) }
            var line = "\(gb(d.bytesDownloaded)) of \(gb(d.totalBytes)) GB"
            if d.downloadSpeed > 0 { line += String(format: " · %.0f MB/s", d.downloadSpeed / 1e6) }
            return .init(kind: .download, title: d.activeName.map { ModelTitle.short($0) } ?? "Model", line: line, symbol: "arrow.down",
                         progress: d.overallProgress, since: began("download"))
        }
        return nil
    }

    /// Without the seconds, which would stand still here, and the percent when that's beside it.
    private static func short(_ line: String?, beside progress: Double?) -> String? {
        guard var s = line?.components(separatedBy: " · ").first else { return nil }
        if progress != nil, let r = s.range(of: #", \d+%$"#, options: .regularExpression) { s.removeSubrange(r) }
        return s
    }

    private func began(_ what: String) -> Date {
        if let s = since, s.what == what { return s.at }
        since = (what, Date())
        return since?.at ?? Date()
    }

    private func changed() {
        guard Self.enabled else { end(nil); return }
        guard let state = current() else {
            // a phase can go quiet for a moment between steps: end only if it stays quiet
            pending?.cancel()
            pending = Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, self.current() == nil else { return }
                self.since = nil
                self.end(self.sent)
            }
            return
        }
        // something else goes out at once; the same thing's numbers every 2 s at most
        let wait = state.kind == sent?.kind && state.title == sent?.title ? max(0, 2 - Date().timeIntervalSince(sentAt)) : 0
        pending?.cancel()
        pending = Task { @MainActor in
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled, let latest = self.current(), latest != self.sent || self.activity == nil else { return }
            self.send(latest)
        }
    }

    private func send(_ state: HubStatusAttributes.ContentState) {
        sent = state
        sentAt = Date()
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(120))
        if let activity, activity.activityState == .active {
            Task { await activity.update(content) }
            return
        }
        // iOS lets an app start a Live Activity only while it's on screen
        guard UIApplication.shared.applicationState == .active,
              ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        activity = try? Activity.request(attributes: HubStatusAttributes(), content: content)
    }

    /// The answer, on the card that's been following it: iOS opens the island for it, once.
    /// False when there's no card, and a notification has to say it.
    func finish(_ text: String, title: String, chat: UUID?, well: Bool) -> Bool {
        guard Self.enabled, UIApplication.shared.applicationState != .active, let activity, activity.activityState == .active else { return false }
        let said = String(text.prefix(300))
        let over = HubStatusAttributes.ContentState(kind: well ? .done : .failed, title: title, symbol: well ? "checkmark" : "exclamationmark",
                                                    said: said, chat: chat, since: Date())
        let content = ActivityContent(state: over, staleDate: nil)
        letGo()
        let time = BackgroundRun.moreTime("answer on the card")
        Task {
            await activity.update(content, alertConfiguration: AlertConfiguration(title: "\(title)", body: "\(said)", sound: .default))
            try? await Task.sleep(for: .seconds(8))   // the island shows it that long; the Lock Screen keeps it
            await activity.end(content, dismissalPolicy: .after(Date().addingTimeInterval(15 * 60)))
            time()
        }
        return true
    }

    /// Something else says how it ended.
    func putAway() {
        guard let activity else { return }
        letGo()
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    /// The app is in front: finished cards have done their work.
    func woke() {
        for a in Activity<HubStatusAttributes>.activities where a.content.state.isOver { Task { await a.end(nil, dismissalPolicy: .immediate) } }
    }

    private func letGo() {
        pending?.cancel()
        activity = nil
        sent = nil
        since = nil
    }

    /// Nothing goes on any more. A download that got there says so if the user is away.
    private func end(_ last: HubStatusAttributes.ContentState?) {
        pending?.cancel()
        let d = DownloadManager.shared.activeDownload
        guard let last, last.kind == .download, (last.progress ?? 0) > 0.97, d == nil || d?.status == .complete,
              finish("Downloaded", title: last.title, chat: nil, well: true) else { putAway(); return }
    }
}
