// LiveStatus — puts what the phone's model is doing (loading, reading, thinking, writing)
// or the model download into a Live Activity, so it shows in the Dynamic Island and on the
// Lock Screen after the user leaves the app. Starts while the app is open (iOS only allows
// that), updates at most every couple of seconds, and ends when the work does.

import ActivityKit
import SwiftUI
import UIKit

@MainActor
final class LiveStatus {
    static let shared = LiveStatus()

    private var activity: Activity<HubStatusAttributes>?
    private var sent: HubStatusAttributes.ContentState?
    private var sentAt = Date.distantPast
    private var pending: Task<Void, Never>?
    private var since: [String: Date] = [:]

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
        let m = ModelActivity.shared
        if let phase = m.phase {
            let kind: String
            switch phase {
            case .loading: kind = "loading"
            case .reading: kind = "reading"
            case .thinking: kind = "thinking"
            case .writing: kind = "writing"
            }
            let title = phase == .loading ? (m.title.isEmpty ? "Loading model" : m.title) : m.title
            return .init(kind: kind, title: title, detail: m.detail, readout: phase == .loading ? nil : m.readout,
                         progress: m.progress, since: began(kind, m.since))
        }
        let d = DownloadManager.shared
        if d.activeDownload?.status == .downloading {
            let gb = { (b: UInt64) in String(format: "%.1f", Double(b) / 1e9) }
            var detail = "\(gb(d.bytesDownloaded)) of \(gb(d.totalBytes)) GB"
            if d.downloadSpeed > 0 { detail += String(format: " · %.0f MB/s", d.downloadSpeed / 1e6) }
            return .init(kind: "download", title: "Downloading " + (d.activeName ?? "model"), detail: detail,
                         readout: "\(Int((d.overallProgress * 100).rounded()))%", progress: d.overallProgress,
                         since: began("download", Date()))
        }
        return nil
    }

    private func began(_ kind: String, _ fallback: Date) -> Date {
        if let d = since[kind] { return d }
        since = [kind: fallback]
        return fallback
    }

    private func changed() {
        guard Self.enabled else { end(nil); return }
        guard let state = current() else {
            // a phase can go quiet for a moment between steps: end only if it stays quiet
            pending?.cancel()
            pending = Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, self.current() == nil else { return }
                self.since = [:]
                self.end(self.sent)
            }
            return
        }
        // phase changes go out at once; numbers within a phase every 2 s at most
        let wait = state.kind == sent?.kind ? max(0, 2 - Date().timeIntervalSince(sentAt)) : 0
        pending?.cancel()
        pending = Task { @MainActor in
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled, let latest = self.current() else { return }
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
        activity = try? Activity.request(attributes: HubStatusAttributes(place: "On this phone"), content: content)
    }

    /// When the work ends: a short "done" if the user is away (so they know to come back), else gone.
    private func end(_ last: HubStatusAttributes.ContentState?) {
        pending?.cancel()
        guard let activity else { return }
        self.activity = nil
        sent = nil
        let away = UIApplication.shared.applicationState != .active
        guard away, let last else {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
            return
        }
        let done = HubStatusAttributes.ContentState(
            kind: "done", title: last.kind == "download" ? "Download finished" : "Reply ready",
            detail: last.kind == "download" ? last.title.replacingOccurrences(of: "Downloading ", with: "") : "Tap to read it",
            readout: nil, progress: nil, since: Date())
        Task { await activity.end(ActivityContent(state: done, staleDate: nil), dismissalPolicy: .after(Date().addingTimeInterval(15 * 60))) }
    }
}
