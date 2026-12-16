/*
 * SSHViews.swift — Settings → Computers: add the computers the AI may run
 * commands on, test them, and a simple console to run commands yourself.
 */

import SwiftUI
import HubKit

struct SSHHostsView: View {
    @State private var hosts: [SSHHost] = SSHHosts.all
    @State private var askFirst = SSHHosts.askFirst
    @State private var copied = false

    var body: some View {
        Form {
            Section {
                ForEach(hosts) { h in
                    NavigationLink { SSHConsoleView(hostId: h.id) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(h.name)
                            Text("\(h.user)@\(h.host)\(h.port == 22 ? "" : ":\(h.port)")\(h.system.map { " · \($0)" } ?? "")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { SSHHosts.remove(h.id); hosts = SSHHosts.all }
                    }
                }
                NavigationLink { SSHHostEditor(host: nil) } label: { Label("Add computer", systemImage: "plus") }
            } footer: {
                Text("The AI can run commands on these computers with the ssh_run tool (turn it on in Tools). Tap one to open a console (its ⚙︎ button edits it). Swipe to delete.")
            }
            Section {
                Toggle("Ask before each command", isOn: $askFirst)
                    .onChange(of: askFirst) { UserDefaults.standard.set(askFirst, forKey: SSHHosts.askKey) }
            } footer: {
                Text("Turning this off lets the AI run commands without asking. Only do that for a computer you don't mind it changing.")
            }
            Section {
                Text(SSH.devicePublicKey).font(.caption.monospaced()).textSelection(.enabled).lineLimit(3)
                Button(copied ? "Copied" : "Copy key", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = SSH.devicePublicKey; copied = true
                }
            } header: { Text("This iPhone's key") } footer: {
                Text("To log in without a password, add this line to the computer's authorized keys: ~/.ssh/authorized_keys on Mac and Linux; on Windows, C:\\Users\\you\\.ssh\\authorized_keys, or C:\\ProgramData\\ssh\\administrators_authorized_keys if your account is an administrator.")
            }
            Section("Setting up a Windows PC") {
                Text("""
                1. Settings → System → Optional features → View features → add "OpenSSH Server".
                2. Open PowerShell as administrator and run:
                   Start-Service sshd; Set-Service sshd -StartupType Automatic
                3. Add it here with the PC's IP address (Settings → Network & internet → Wi-Fi → Hardware properties → IPv4 address), your Windows user name and password.
                Away from home, install Tailscale on both the PC and this iPhone and use the PC's Tailscale name.
                """).font(.callout)
            }
        }
        .navigationTitle("Computers")
        .onAppear { hosts = SSHHosts.all }
    }
}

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
            Section {
                TextField("Name (e.g. PC)", text: $host.name)
                TextField("Address (192.168.1.20 or pc.tailnet.ts.net)", text: $host.host)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                TextField("Port", text: $port).keyboardType(.numberPad)
                TextField("User name", text: $host.user)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Section {
                Picker("Log in with", selection: $host.useKey) {
                    Text("Password").tag(false)
                    Text("This iPhone's key").tag(true)
                }
                if !host.useKey {
                    SecureField(hasPassword ? "Replace password (saved)" : "Password", text: $password)
                }
            } footer: {
                if host.useKey { Text("Add this iPhone's key to the computer first (see Computers).") }
            }
            Section {
                Button(testing ? "Testing…" : "Test connection") { Task { await test() } }
                    .disabled(!ready || testing)
                if let result {
                    Text(result).font(.callout).foregroundStyle(failed ? .red : .secondary)
                }
                if let k = host.hostKey {
                    LabeledContent("Identity", value: SSH.fingerprint(k)).font(.caption.monospaced())
                    Button("Forget identity", role: .destructive) { host.hostKey = nil }
                }
            } footer: {
                Text("The computer's identity is remembered at the first connection; if it ever changes, the app refuses to connect.")
            }
            Section {
                Button(finding ? "Looking…" : "Find LM Studio or Ollama") { Task { await findServers() } }
                    .disabled(host.host.isEmpty || finding)
                Button(finding ? "Looking…" : "Find image servers (Stable Diffusion, ComfyUI)") {
                    Task {
                        finding = true
                        found = await ImageServers.find(host: host.host, computer: host.name).joined(separator: "\n")
                        finding = false
                    }
                }
                .disabled(host.host.isEmpty || finding)
                if let found { Text(found).font(.callout).foregroundStyle(.secondary) }
            } header: { Text("AI models on this computer") } footer: {
                Text("Run bigger models on the computer and chat with them from here. In LM Studio, turn on Serve on Local Network in the Developer tab's server settings. For Ollama, set the OLLAMA_HOST environment variable to 0.0.0.0 and restart it. For images, start Stable Diffusion WebUI or Forge with --api --listen, or ComfyUI with --listen 0.0.0.0. Allow them through the firewall if asked.")
            }
        }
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
            if providers.cloudProviders.contains(where: { $0.baseURL == base }) { lines.append("\(label): already added."); continue }
            var cfg = ProviderConfig(kind: .openAICompatible, name: "\(host.name) · \(label)", baseURL: base, needsKey: false)
            do {
                cfg.models = try await ModelLister.list(cfg, apiKey: nil, session: session)
                providers.add(cfg, apiKey: nil)
                lines.append("\(label): added, \(cfg.models.count) model\(cfg.models.count == 1 ? "" : "s"). Pick one from the model menu in a chat.")
            } catch {
                lines.append("\(label): not found.")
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
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if log.isEmpty {
                            Text("Each command runs in a fresh shell in your home folder. Chain steps with &&.")
                                .font(.callout).foregroundStyle(.secondary).padding(.top, 8)
                        }
                        ForEach(log) { e in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("$ " + e.command).bold()
                                Text(e.output.isEmpty ? "(no output)" : e.output)
                                    .foregroundStyle(e.failed ? .red : .primary)
                                    .textSelection(.enabled)
                            }
                            .font(.caption.monospaced())
                            .id(e.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
                .onChange(of: log.count) { if let last = log.last { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
            Divider()
            HStack {
                TextField("Command", text: $command)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused)
                    .onSubmit(run)
                if running != nil {
                    Button { running?.cancel() } label: { Image(systemName: "stop.circle.fill").font(.title2) }
                } else {
                    Button(action: run) { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                        .disabled(command.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(10)
        }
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
