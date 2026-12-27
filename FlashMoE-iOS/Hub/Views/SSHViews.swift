/*
 * SSHViews.swift — the computers the AI may run commands on: adding and testing one, and a
 * simple console to run commands yourself. Sheets over Settings → Connections.
 */

import SwiftUI
import HubKit

struct SSHHostEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ProviderStore.self) private var providers
    @State private var finding = false
    @State private var found: String?
    @State private var host: SSHHost
    @State private var password = ""
    @State private var port = "22"
    @State private var testing = false
    @State private var result: String?
    @State private var failed = false
    private let isNew: Bool

    init(host: SSHHost?) {
        isNew = host == nil
        let h = host ?? SSHHost(name: "", host: "", user: "")
        _host = State(initialValue: h)
        _port = State(initialValue: String(h.port))
    }

    private var hasPassword: Bool { Keychain.get(host.passwordAccount) != nil }
    private var ready: Bool { !host.name.isEmpty && !host.host.isEmpty && !host.user.isEmpty }

    var body: some View {
        Form {
            SettingsGroup {
                TextField("Name (e.g. PC)", text: $host.name)
                TextField("Address (192.168.1.20 or pc.tailnet.ts.net)", text: $host.host)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                TextField("Port", text: $port).keyboardType(.numberPad)
                TextField("User name", text: $host.user)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            SettingsGroup {
                Picker("Log in with", selection: $host.useKey) {
                    Text("Password").tag(false)
                    Text("This iPhone's key").tag(true)
                }
                if !host.useKey {
                    SecureField(hasPassword ? "Replace password (saved)" : "Password", text: $password)
                }
            }
            SettingsGroup {
                Button(testing ? "Testing…" : "Test connection") { Task { await test() } }
                    .disabled(!ready || testing)
                if let result {
                    Text(result).font(Theme.Typography.secondary).foregroundStyle(failed ? Theme.Palette.danger : Theme.Palette.textSecondary)
                }
                if let k = host.hostKey {
                    LabeledContent("Identity", value: SSH.fingerprint(k)).font(Theme.Typography.code)
                    Button("Forget identity", role: .destructive) { host.hostKey = nil }
                }
            }
            SettingsGroup(title: "AI models on this computer") {
                Button(finding ? "Looking…" : "Find LM Studio or Ollama") { Task { await findServers() } }
                    .disabled(host.host.isEmpty || finding)
                Button(finding ? "Looking…" : "Find image servers") {
                    Task {
                        finding = true
                        found = await ImageServers.find(host: host.host, computer: host.name).joined(separator: "\n")
                        finding = false
                    }
                }
                .disabled(host.host.isEmpty || finding)
                if let found { Text(found).font(Theme.Typography.secondary).foregroundStyle(Theme.Palette.textSecondary) }
            }
        }
        .settingsPage()
        .navigationTitle(isNew ? "Add computer" : host.name)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save(); dismiss() }.disabled(!ready)
            }
        }
    }

    private func save() {
        host.port = Int(port) ?? 22
        host.name = host.name.trimmingCharacters(in: .whitespaces)
        host.host = host.host.trimmingCharacters(in: .whitespaces)
        if !password.isEmpty { Keychain.set(password, for: host.passwordAccount); password = "" }
        SSHHosts.update(host)
    }

    /// Adds LM Studio (port 1234) and Ollama (11434) on this computer as providers if they answer.
    private func findServers() async {
        finding = true
        defer { finding = false }
        let cfgSession = URLSessionConfiguration.ephemeral
        cfgSession.timeoutIntervalForRequest = 5
        let session = URLSession(configuration: cfgSession)
        var lines: [String] = []
        for (label, port) in [("LM Studio", 1234), ("Ollama", 11434)] {
            let base = "http://\(host.host.trimmingCharacters(in: .whitespaces)):\(port)/v1"
            if providers.cloudProviders.contains(where: { $0.baseURL == base }) { lines.append("\(label): already added"); continue }
            var cfg = ProviderConfig(kind: .openAICompatible, name: "\(host.name) · \(label)", baseURL: base, needsKey: false)
            do {
                try await ModelLister.refresh(&cfg, apiKey: nil, session: session)
                providers.add(cfg, apiKey: nil)
                lines.append("\(label): added, \(cfg.models.count) model\(cfg.models.count == 1 ? "" : "s")")
            } catch {
                lines.append(label == "Ollama" ? "Ollama: not found. Set OLLAMA_HOST to 0.0.0.0 on the computer." : "LM Studio: not found. Turn on Serve on Local Network in it.")
            }
        }
        found = lines.joined(separator: "\n")
    }

    private func test() async {
        save()
        testing = true; failed = false; result = nil
        defer { testing = false }
        do {
            let (system, key) = try await SSH.probe(host)
            host.system = system
            if host.hostKey == nil { host.hostKey = key }
            SSHHosts.update(host)
            result = "Connected: \(system)."
        } catch {
            failed = true
            result = error.localizedDescription
        }
    }
}

/// Run commands yourself. Each runs in a fresh shell, like the AI's.
struct SSHConsoleView: View {
    let hostId: UUID
    @State private var command = ""
    @State private var log: [Entry] = []
    @State private var running: Task<Void, Never>?
    @FocusState private var focused: Bool

    struct Entry: Identifiable {
        let id = UUID()
        var command: String
        var output: String
        var failed: Bool
    }

    private var host: SSHHost? { SSHHosts.all.first { $0.id == hostId } }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Theme.Space.l) {
                        ForEach(log) { e in
                            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                                Text("$ " + e.command).bold()
                                Text(e.output.isEmpty ? "(no output)" : e.output)
                                    .foregroundStyle(e.failed ? Theme.Palette.danger : Theme.Palette.text)
                                    .textSelection(.enabled)
                            }
                            .font(Theme.Typography.code)
                            .id(e.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
                .onChange(of: log.count) { if let last = log.last { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
            HStack(spacing: Theme.Space.s) {
                TextField("Command", text: $command)
                    .font(Theme.Typography.code)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused)
                    .onSubmit(run)
                    .frame(minHeight: 26).fieldStyle()
                if running != nil {
                    disc("stop.fill", "Stop") { running?.cancel() }
                } else {
                    disc("arrow.up", "Run", action: run)
                        .disabled(command.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(.horizontal, Theme.Space.xl).padding(.vertical, Theme.Space.m)
        }
        .screenBackground()
        .navigationTitle(host?.name ?? "Console")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let h = host {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink { SSHHostEditor(host: h) } label: { Image(systemName: "gearshape") }
                }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button("Clear", systemImage: "trash") { log.removeAll() }
            }
        }
        .onAppear { focused = true }
    }

    private func disc(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.Palette.onProminent)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                .background(Theme.Palette.prominent, in: Circle())
        }
        .buttonStyle(.press)
        .accessibilityLabel(name)
    }

    private func run() {
        let cmd = command.trimmingCharacters(in: .whitespaces)
        guard !cmd.isEmpty, running == nil, var h = host else { return }
        command = ""
        let entry = Entry(command: cmd, output: "…", failed: false)
        log.append(entry)
        running = Task {
            var text: String
            var failed = false
            do {
                let out = try await SSH.run(h, cmd, timeout: 600)
                if h.hostKey == nil, let k = out.hostKey { h.hostKey = k; SSHHosts.update(h) }
                text = [out.text, out.errorText].filter { !$0.isEmpty }.joined(separator: "\n")
                    .trimmingCharacters(in: .newlines)
                if out.timedOut { text += "\n[stopped]" }
                if let s = out.exitStatus, s != 0 { text += "\n[exit status \(s)]"; failed = out.text.isEmpty }
            } catch {
                text = error.localizedDescription
                failed = true
            }
            if let i = log.firstIndex(where: { $0.id == entry.id }) {
                log[i].output = SSHRunTool.clip(text, head: 60_000, tail: 20_000)
                log[i].failed = failed
            }
            running = nil
        }
    }
}
