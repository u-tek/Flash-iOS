/*
 * UpdatesView.swift — Settings → Updates: this build, a newer over-the-air
 * build if there is one, and the newest build for sideloading.
 */

import SwiftUI

struct UpdatesView: View {
    @State private var updater = AppUpdater.shared

    var body: some View {
        Form {
            Section("This app") {
                LabeledContent("Build", value: build)
                if let t = updater.buildTime { LabeledContent("Made", value: t.formatted(date: .abbreviated, time: .shortened)) }
                LabeledContent("Installed with", value: updater.canInstallOTA ? "Developer or ad hoc signing" : "App Store or TestFlight")
            }

            Section {
                if let u = updater.update {
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text("\(u.tag) is ready").font(.headline)
                        Text(u.date.formatted(date: .abbreviated, time: .shortened)).font(Theme.Typography.meta).foregroundStyle(.secondary)
                        if !u.notes.isEmpty { Text(u.notes).font(Theme.Typography.secondary).lineLimit(6) }
                    }
                    Button { updater.install(u) } label: { Label("Install update", systemImage: "arrow.down.app") }
                        .disabled(!updater.canInstallOTA)
                } else if updater.checking {
                    HStack { ProgressView(); Text("Checking…") }
                } else {
                    Text(updater.lastChecked == nil ? "Not checked yet." : "You have the newest over-the-air build.")
                        .foregroundStyle(.secondary)
                }
                Button("Check now") { Task { await updater.check(force: true) } }
                    .disabled(updater.checking)
                if let e = updater.lastError { ErrorNotice(text: e) }
            } header: { Text("Over the air") } footer: {
                Text("Over-the-air builds are signed for your iPhone and install straight from here; your chats and downloaded models stay. After tapping Install, go to the Home Screen to watch it install.")
            }

            if let s = updater.sideload, let ipa = s.ipa {
                Section {
                    LabeledContent("Newest", value: s.tag)
                    ShareLink(item: ipa) { Label("Share download link", systemImage: "square.and.arrow.up") }
                } header: { Text("For sideloading") } footer: {
                    Text("Unsigned builds come out after every change; install them from your PC with Sideloadly.")
                }
            }
        }
        .navigationTitle("Updates")
        .task { await updater.check() }
    }

    private var build: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let n = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(n), \(updater.currentSHA))"
    }
}
