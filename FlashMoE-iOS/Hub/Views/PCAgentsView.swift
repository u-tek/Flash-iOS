/*
 * PCAgentsView.swift — Settings → Computers → Coding agents: hand a task to Claude Code,
 * Codex, Gemini CLI or Aider on one of your computers and follow its output.
 * Styling comes from Theme / Components.
 */

import SwiftUI
import HubKit

struct PCAgentsView: View {
    /// the computer they work on
    let host: UUID
    @State private var store = PCJobStore.shared
    @State private var showNew = false

    /// Its tasks, and those of computers that were removed.
    private var jobs: [PCJob] {
        let others = Set(SSHHosts.all.map(\.id)).subtracting([host])
        return store.jobs.reversed().filter { !others.contains($0.hostId) }
    }

    var body: some View {
        SettingsPage(title: SettingsDesk.name("connect.agents")) {
            RowGroup { ActRow(title: "New task", symbol: "plus") { showNew = true } }
            if !jobs.isEmpty {
                RowGroup(title: "Tasks") {
                    ForEach(jobs) { row($0) }
                }
            }
        }
        .sheet(isPresented: $showNew) { NewPCJobView(hostId: host) }
    }

    private func row(_ job: PCJob) -> some View {
        HStack(spacing: 0) {
            NavigationLink { PCJobView(jobId: job.id) } label: { PCJobRow(job: job) }.buttonStyle(RowStyle())
            MoreMenu(of: job.summary) {
                Button("Remove", systemImage: "trash", role: .destructive) { withAnimation(Theme.Motion.pane) { store.remove(job.id) } }
            }
        }
    }
}

private struct PCJobRow: View {
    let job: PCJob
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            Text(job.summary).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).lineLimit(2).multilineTextAlignment(.leading)
            HStack(spacing: Theme.Space.s) {
                PCJobStatusLabel(job: job)
                Text("\(job.agent.name) · \(job.hostName) · \(job.started.formatted(.relative(presentation: .named)))")
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
            .font(Theme.Typography.meta)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, RowSpace.side).padding(.vertical, Theme.Space.m)
        .contentShape(Rectangle())
    }
}

private struct PCJobStatusLabel: View {
    let job: PCJob
    var body: some View {
        if job.running {
            Label("Running", systemImage: "circle.dotted").foregroundStyle(Theme.Palette.accent)
        } else if job.exitCode == 0 {
            Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.Palette.fitGood)
        } else if job.exitCode == 130 {
            Label("Stopped", systemImage: "stop.circle").foregroundStyle(Theme.Palette.textSecondary)
        } else {
            Label("Failed (\(job.exitCode ?? -1))", systemImage: "exclamationmark.circle.fill").foregroundStyle(Theme.Palette.danger)
        }
    }
}

/// One task: its output, refreshed every few seconds while it runs.
struct PCJobView: View {
    let jobId: String
    @State private var store = PCJobStore.shared
    @State private var error: String?
    @State private var stopping = false

    var body: some View {
        let job = store.job(jobId)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    if let job {
                        HStack { PCJobStatusLabel(job: job).font(Theme.Typography.meta); Spacer() }
                        Text(job.task).font(Theme.Typography.secondary).textSelection(.enabled)
                            .card(Theme.Palette.surfaceSubtle, radius: Theme.Radius.card)
                        Text("\(job.agent.name) on \(job.hostName) in \(job.folder)\(job.fullAccess ? " · full access" : "")")
                            .font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                    }
                    if let error { ErrorNotice(text: error) }
                    Text(job?.output.isEmpty == false ? job!.output : (job?.running == true ? "Waiting for output…" : "(no output)"))
                        .font(Theme.Typography.code)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear.frame(height: 1).id("end")
                }
                .padding()
            }
            .onChange(of: job?.output) { _, _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
        }
        .screenBackground()
        .navigationTitle("Task")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if job?.running == true {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Stop", role: .destructive) {
                        stopping = true
                        Task {
                            do { try await store.stop(jobId) } catch { self.error = error.localizedDescription }
                            stopping = false
                        }
                    }
                    .disabled(stopping)
                }
            }
            if let out = job?.output, !out.isEmpty {
                ToolbarItem(placement: .topBarTrailing) { ShareLink(item: out) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Share") }
            }
        }
        .task {
            // poll while it runs and this screen is open
            while !Task.isCancelled {
                do { try await store.refresh(jobId); error = nil }
                catch { self.error = error.localizedDescription }
                if store.job(jobId)?.running != true { break }
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }
}

private struct NewPCJobView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var hosts = SSHHosts.all
    @State var hostId: UUID?
    @AppStorage("hub.pcAgent.folder") private var folder = "~"
    @AppStorage("hub.pcAgent.agent") private var agentRaw = PCAgentKind.claude.rawValue
    @State private var task = ""
    @State private var fullAccess = false
    @State private var starting = false
    @State private var error: String?
    @State private var started: PCJob?

    var body: some View {
        NavigationStack {
            Form {
                SettingsGroup {
                    Picker("Computer", selection: $hostId) {
                        ForEach(hosts) { Text($0.name).tag(Optional($0.id)) }
                    }
                    Picker("Agent", selection: $agentRaw) {
                        ForEach(PCAgentKind.allCases) { Text($0.name).tag($0.rawValue) }
                    }
                    TextField("Folder", text: $folder)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                SettingsGroup(title: "Task") {
                    TextField("What should it do?", text: $task, axis: .vertical).lineLimit(4...12)
                }
                SettingsGroup {
                    Toggle("Full access", isOn: $fullAccess)
                }
                if let error { SettingsGroup { ErrorNotice(text: error) } }
            }
            .settingsPage()
            .navigationTitle("New task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if starting { ProgressView() } else {
                        Button("Start") { start() }
                            .disabled(task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hostId == nil)
                    }
                }
            }
            .navigationDestination(item: $started) { PCJobView(jobId: $0.id) }
        }
    }

    private func start() {
        guard let host = hosts.first(where: { $0.id == hostId }) else { return }
        starting = true
        error = nil
        Task {
            do {
                started = try await PCJobStore.shared.start(host: host, folder: folder, agent: PCAgentKind(rawValue: agentRaw) ?? .claude,
                                                            task: task, fullAccess: fullAccess)
            } catch { self.error = error.localizedDescription }
            starting = false
        }
    }
}
