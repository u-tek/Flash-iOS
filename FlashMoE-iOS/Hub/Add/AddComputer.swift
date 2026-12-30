/*
 * AddComputer.swift — a computer to run commands on. The ones nearby that can be reached are
 * listed by themselves; you give a user and a password (or this iPhone's key), and what runs
 * there (Ollama, LM Studio, ComfyUI) can come along.
 */

import Network
import Observation
import SwiftUI
import HubKit

/// Computers on this network that say they take SSH, and your own PC.
@MainActor @Observable
final class Neighbours {
    struct One: Identifiable, Equatable { let id: String; let name: String; let host: String; let port: Int }

    private(set) var all: [One] = []
    private(set) var isLooking = false
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var calls: [String: NWConnection] = [:]
    @ObservationIgnored private var ends: Task<Void, Never>?

    func start() {
        guard browser == nil else { return }
        isLooking = true
        if let pc = PCLink.shared.pc, let h = pc.base.host() { put(One(id: "pc", name: pc.name, host: h, port: 22)) }
        let b = NWBrowser(for: .bonjour(type: "_ssh._tcp", domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { [weak self] found, _ in
            MainActor.assumeIsolated { for r in found { self?.call(r.endpoint) } }
        }
        b.start(queue: .main)
        browser = b
        ends = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, !Task.isCancelled else { return }
            withAnimation(Theme.Motion.quick) { self.isLooking = false }
        }
    }

    func stop() {
        browser?.cancel(); browser = nil
        ends?.cancel()
        for c in calls.values { c.cancel() }
        calls = [:]
        isLooking = false
    }

    /// Its name is known; calling it says its address.
    private func call(_ end: NWEndpoint) {
        guard case .service(let name, _, _, _) = end, calls[name] == nil else { return }
        let how = NWParameters.tcp
        (how.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let c = NWConnection(to: end, using: how)
        calls[name] = c
        c.stateUpdateHandler = { [weak self, weak c] state in
            MainActor.assumeIsolated {
                guard case .ready = state, let c else { return }
                if case .hostPort(let host, let port)? = c.currentPath?.remoteEndpoint {
                    // "192.168.1.44%en0"
                    let h = String("\(host)".prefix { $0 != "%" })
                    self?.put(One(id: name, name: name, host: h, port: Int(port.rawValue)))
                }
                c.cancel()
            }
        }
        c.start(queue: .main)
    }

    private func put(_ o: One) {
        guard !all.contains(where: { $0.host == o.host }), !SSHHosts.all.contains(where: { $0.host == o.host }) else { return }
        withAnimation(Theme.Motion.page) { all.append(o) }
    }
}

extension SSHHost {
    /// Whether something answers there now.
    @MainActor func answers() async -> Bool {
        guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: self.port)) else { return false }
        let c = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        defer { c.cancel() }
        c.start(queue: .main)
        for _ in 0..<20 where !Task.isCancelled {
            if case .ready = c.state { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return false
    }
}

struct AddComputer: View {
    let done: (Added) -> Void
    @State private var near = Neighbours()
    @State private var open: String?
    @State private var typed = ""
    @FocusState private var typing: Bool

    var body: some View {
        let mine = AddingThings.computer(typed)
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            AddCard {
                HStack {
                    Text("Nearby").font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary)
                    Spacer()
                    if near.isLooking { ProgressView().transition(.opacity) } else if near.all.isEmpty { Text("None").font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary) }
                }
                .padding(.horizontal, RowSpace.side).frame(minHeight: 48)
                ForEach(near.all) { c in
                    Button {
                        typing = false
                        withAnimation(Theme.Motion.page) { open = open == c.id ? nil : c.id }
                    } label: {
                        HStack(spacing: Theme.Space.m) {
                            Image(systemName: "desktopcomputer").font(.system(size: 17)).foregroundStyle(Theme.Palette.text)
                                .frame(width: 36, height: 36).background(Theme.Palette.surfaceStrong, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            Text(c.name).foregroundStyle(Theme.Palette.text).lineLimit(1)
                            Spacer(minLength: Theme.Space.m)
                            Text(c.host).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).monospacedDigit().lineLimit(1)
                        }
                        .font(Theme.Typography.body)
                        .padding(.horizontal, RowSpace.side).frame(minHeight: RowSpace.height).contentShape(Rectangle())
                    }
                    .buttonStyle(RowStyle())
                    .accessibilityValue(open == c.id ? "Open" : "Closed")
                    if open == c.id {
                        ComputerLogin(name: c.name, host: c.host, port: c.port, user: "", done: done)
                            .padding(.horizontal, Theme.Space.m).padding(.bottom, Theme.Space.s)
                            .transition(TroubleLine.comes)
                    }
                }
            }
            AddBox(isFocused: typing) {
                TextField("Name or address", text: $typed)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).focused($typing).submitLabel(.done)
            }
            if let mine, open == nil {
                ComputerLogin(name: AddingThings.name(from: mine.host), host: mine.host, port: mine.port ?? 22, user: mine.user ?? "", done: done)
                    .id(mine.user ?? "")
                    .transition(TroubleLine.comes)
            }
        }
        .animation(Theme.Motion.page, value: mine != nil && open == nil)
        .onChange(of: typed) { if open != nil { withAnimation(Theme.Motion.page) { open = nil } } }
        .onAppear { near.start() }
        .onDisappear { near.stop() }
    }
}

/// Who you are there. Once it lets you in: what it runs, and Done.
private struct ComputerLogin: View {
    let name: String
    let host: String
    let port: Int
    let done: (Added) -> Void
    @State private var user: String
    @State private var password = ""
    @State private var withKey = false
    @State private var isConnecting = false
    @State private var wrong: String?
    @State private var shakes = 0
    @State private var up: SSHHost?
    @State private var runs: [ComputerFinds.Thing] = []
    /// Where its password is kept, until it's added: closing the sheet before that takes it out again.
    @State private var unsaved: String?
    @FocusState private var focus: Int?

    init(name: String, host: String, port: Int, user: String, done: @escaping (Added) -> Void) {
        self.name = name; self.host = host; self.port = port; self.done = done
        _user = State(initialValue: user)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if let up {
                AddCard {
                    AddHead(name: up.name, value: up.system)
                    ForEach($runs) { $t in
                        ToggleRow(title: t.title, isOn: $t.isOn)
                    }
                }
                Button("Done") { add(up) }.buttonStyle(.wideMain)
            } else {
                AddBox(isWrong: wrong != nil, shakes: shakes, isFocused: focus == 0) {
                    TextField("User", text: $user).textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.username)
                        .focused($focus, equals: 0).submitLabel(.next).onSubmit { focus = 1 }
                } end: { EmptyView() }
                if !withKey {
                    AddBox(isWrong: wrong != nil, shakes: shakes, isFocused: focus == 1) {
                        SecureField("Password", text: $password).textContentType(.password).focused($focus, equals: 1).submitLabel(.go).onSubmit { connect() }
                    } end: { EmptyView() }
                    .transition(.opacity)
                }
                HStack(spacing: Theme.Space.s) {
                    AddChip(title: "Use this iPhone’s key", isOn: withKey) { withKey.toggle() }
                    if withKey { CopyKey().transition(.opacity) }
                }
                if let wrong { ErrorNotice(text: wrong).padding(.horizontal, Theme.Space.s).transition(TroubleLine.comes) }
                Button { connect() } label: { if isConnecting { ProgressView().tint(Theme.Palette.onProminent) } else { Text("Connect") } }
                    .buttonStyle(.wideMain)
                    .disabled(isConnecting || user.trimmingCharacters(in: .whitespaces).isEmpty || !withKey && password.isEmpty)
            }
        }
        .animation(Theme.Motion.page, value: withKey)
        .onDisappear { if let unsaved { Keychain.set(nil, for: unsaved) } }
    }

    private func connect() {
        let who = user.trimmingCharacters(in: .whitespaces)
        guard !isConnecting, !who.isEmpty, withKey || !password.isEmpty else { return }
        focus = nil
        isConnecting = true
        let new = SSHHost(name: name.isEmpty ? host : name, host: host, port: port, user: who, useKey: withKey)
        if !withKey { Keychain.set(password, for: new.passwordAccount); unsaved = new.passwordAccount }
        withAnimation(Theme.Motion.quick) { wrong = nil }
        Task {
            defer { isConnecting = false }
            do {
                var h = new
                let (system, key) = try await SSH.probe(new)
                h.system = system; h.hostKey = key
                let found = await ComputerFinds.look(h)
                Feel.tick()
                withAnimation(Theme.Motion.page) { runs = found; up = h }
            } catch {
                Keychain.set(nil, for: new.passwordAccount)
                unsaved = nil
                shakes += 1
                withAnimation(Theme.Motion.page) { wrong = error.localizedDescription }
            }
        }
    }

    private func add(_ h: SSHHost) {
        unsaved = nil
        SSHHosts.update(h)
        let along = runs.filter(\.isOn)
        ComputerFinds.add(along)
        done(Added(name: h.name, row: "computer.\(h.id.uuidString)") {
            SSHHosts.remove(h.id)
            ComputerFinds.remove(along)
        })
    }
}

/// This iPhone's key, as the line to paste on the computer.
struct CopyKey: View {
    @State private var copied = false

    var body: some View {
        Menu {
            Button("For Windows") { copy(SSHSetup.windows(key: SSH.devicePublicKey)) }
            Button("For Mac or Linux") { copy(SSHSetup.unix(key: SSH.devicePublicKey)) }
            Button("The key alone") { copy(SSH.devicePublicKey) }
        } label: {
            Label(copied ? "Copied" : "Copy it", systemImage: copied ? "checkmark" : "doc.on.doc")
                .font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.text)
                .padding(.horizontal, Theme.Space.m).frame(height: Theme.Size.iconButton).contentShape(Rectangle())
        }
    }

    private func copy(_ t: String) {
        UIPasteboard.general.string = t
        Feel.done()
        withAnimation(Theme.Motion.quick) { copied = true }
    }
}

/// What runs on a computer that this app can use: model servers, and what makes pictures.
enum ComputerFinds {
    struct Thing: Identifiable {
        enum What { case models(ProviderConfig), pictures(ImageServer) }
        let id = UUID()
        let what: What
        var isOn = true

        var title: String {
            switch what {
            case .models(let c): "\(kind(c.name)), \(c.models.count == 1 ? "1 model" : "\(c.models.count) models")"
            case .pictures(let s): kind(s.name)
            }
        }
        private func kind(_ name: String) -> String { name.components(separatedBy: ", ").last ?? name }
    }

    /// Those that aren't here yet.
    @MainActor static func look(_ h: SSHHost) async -> [Thing] {
        let at = h.host.contains(":") ? "[\(h.host)]" : h.host, name = h.name
        async let studio = try? Reach.models(at: ["http://\(at):1234/v1"], key: nil, name: name)
        async let ollama = try? Reach.models(at: ["http://\(at):11434/v1"], key: nil, name: name)
        async let comfy = Reach.pictures(at: "http://\(at):8188", name: name)
        async let webui = Reach.pictures(at: "http://\(at):7860", name: name)
        let models = await [studio, ollama].compactMap { $0 }, pictures = await [comfy, webui].compactMap { $0 }
        let have = Set(HubServices.shared.providers.cloudProviders.map(\.baseURL)), drawn = Set(ImageServers.all.map(\.baseURL))
        return models.filter { !have.contains($0.baseURL) }.map { Thing(what: .models($0)) } + pictures.filter { !drawn.contains($0.baseURL) }.map { Thing(what: .pictures($0)) }
    }

    @MainActor static func add(_ all: [Thing]) {
        for t in all {
            switch t.what {
            case .models(let c): HubServices.shared.providers.add(c, apiKey: nil)
            case .pictures(let s): ImageServers.update(s)
            }
        }
    }

    @MainActor static func remove(_ all: [Thing]) {
        for t in all {
            switch t.what {
            case .models(let c): HubServices.shared.providers.remove(c.id)
            case .pictures(let s): ImageServers.remove(s.id)
            }
        }
    }
}
