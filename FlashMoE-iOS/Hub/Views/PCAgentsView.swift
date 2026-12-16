/*
 * PCAgentsView.swift — Settings → Coding agents: hand a task to Claude Code,
 * Codex, Gemini CLI or Aider on one of your computers and follow its output.
 * Styling comes from Theme / Components.
 */

import SwiftUI
import HubKit

struct PCAgentsView: View {
    @State private var store = PCJobStore.shared
    @State private var showNew = false

    var body: some View {
        List {
            if SSHHosts.all.isEmpty {
                Section {
                    NavigationLink { SSHHostsView() } label: { Label("Add a computer first", systemImage: "desktopcomputer") }
                } footer: {
                    Text("Set up SSH on your PC or Mac under Settings → Computers, then come back.")
                }
            } else {
                Section {
                    Button("New task", systemImage: "plus.circle.fill") { showNew = true }
                } footer: {
                    Text("The agent runs on your computer in the background and keeps going if you close the app. You can also ask any chat: “have Claude Code on my PC fix the failing test in ~/code/app”.")
                }
            }
            if !store.jobs.isEmpty {
                Section("Tasks") {
                    ForEach(store.jobs.reversed()) { job in
                        NavigationLink { PCJobView(jobId: job.id) } label: { PCJobRow(job: job) }
                    }
                    .onDelete { offsets in
                        let list = Array(store.jobs.reversed())
                        for i in offsets { store.remove(list[i].id) }
                    }
                }
            }
            Section {
                ForEach(PCAgentKind.allCases) { a in
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        Text(a.name)
                        Text(a.install).font(Theme.Typography.code).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            } header: { Text("Installing an agent") } footer: {
                Text("Run the command on your computer once, and sign in to the agent there (run it once by hand). On Windows, use the account you connect with over SSH.")
            }
        }
        .navigationTitle("Coding agents")
        .sheet(isPresented: $showNew) { NewPCJobView() }
    }
}

private struct PCJobRow: View {
    let job: PCJob
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            Text(job.summary).lineLimit(2)
            HStack(spacing: Theme.Space.s) {
                PCJobStatusLabel(job: job)
                Text("\(job.agent.name) · \(job.hostName) · \(job.started.formatted(.relative(presentation: .named)))")
                    .foregroundStyle(.secondary)
            }
            .font(Theme.Typography.meta)
        }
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
            Label("Stopped", systemImage: "stop.circle").foregroundStyle(.secondary)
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
                            .font(Theme.Typography.meta).foregroundStyle(.secondary)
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
                ToolbarItem(placement: .topBarTrailing) { ShareLink(item: out) { Image(systemName: "square.and.arrow.up") } }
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
    @State private var hostId: UUID?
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
                Section {
                    Picker("Computer", selection: $hostId) {
                        ForEach(hosts) { Text($0.name).tag(Optional($0.id)) }
                    }
                    Picker("Agent", selection: $agentRaw) {
                        ForEach(PCAgentKind.allCases) { Text($0.name).tag($0.rawValue) }
                    }
                    TextField("Folder (e.g. ~/code/app)", text: $folder)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section("Task") {
                    TextField("What should it do?", text: $task, axis: .vertical).lineLimit(4...12)
                }
                Section {
                    Toggle("Full access", isOn: $fullAccess)
                } footer: {
                    Text(fullAccess ? "It can run any command on that computer without asking. Use it only in folders you can afford to lose changes in (a Git repo)."
                         : "It can read and edit files in the folder but won't run commands that need permission.")
                }
                if let error { Section { ErrorNotice(text: error) } }
            }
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
            .onAppear { if hostId == nil { hostId = hosts.first?.id } }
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
