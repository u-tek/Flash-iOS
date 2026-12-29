/*
 * AddThings.swift — what the add sheet shows for an account, an MCP server, a picture server
 * and a shortcut (AddSheet.swift has the field they share).
 */

import SwiftUI
import HubKit

// MARK: - an account

/// A key says itself whose it is; an address is a server of yours.
struct AddAccount: View {
    /// What's around the field: every service to pick from, only the field, or the page of one service.
    enum Shows { case all, field, service }
    let shows: Shows
    let done: (Added) -> Void
    @Environment(ProviderStore.self) private var providers
    /// the service that was tapped, and the one a key turned out to be for
    @State private var picked: String?
    @State private var known: String?
    @State private var hasText = false
    @State private var getsKey = false

    init(service: String? = nil, shows: Shows = .all, done: @escaping (Added) -> Void) {
        self.shows = shows
        self.done = done
        _picked = State(initialValue: service)
    }

    private struct Found {
        let config: ProviderConfig
        let key: String?
        let offered: [String]
        var on: Set<String>
        mutating func turn(_ m: String) { on.formSymmetricDifference([m]) }
    }
    private static let services = ProviderPreset.all.filter { $0.id != "custom" }

    private static func name(_ p: ProviderPreset) -> String {
        switch p.id { case "local": "Your server"; case "gemini": "Google"; default: p.name }
    }

    var body: some View {
        let lit = known ?? picked, service = Self.services.first { $0.id == picked }
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if shows == .service, !hasText, let k = service?.keyURL, let url = URL(string: k) {
                // the first of two steps: it opens over the app, so the key is one tap away when it closes
                Button("Get a key") { getsKey = true }.buttonStyle(.wideQuiet)
                    .sheet(isPresented: $getsKey) { SafariSheet(url: url).ignoresSafeArea() }
                    .transition(.opacity)
            }
            if shows == .all { ScrollViewReader { to in
                ScrollView(.horizontal) {
                    HStack(spacing: Theme.Space.s) {
                        ForEach(Self.services) { p in
                            AddChip(title: Self.name(p), isOn: lit == p.id) { picked = picked == p.id ? nil : p.id }.id(p.id)
                        }
                    }
                    .padding(.horizontal, Theme.Space.xl)
                }
                .scrollIndicators(.hidden)
                .padding(.horizontal, -Theme.Space.xl)
                .onChange(of: known) { _, id in if let id { withAnimation(Theme.Motion.page) { to.scrollTo(id, anchor: .center) } } }
            } }
            FindsOut(prompt: service.map { $0.id == "local" ? "Your computer’s address" : "\(Self.name($0)) key" } ?? (shows == .field ? "Paste any key or address" : "Key or address"),
                     starts: shows == .all || picked == "local", again: picked,
                     onTyping: { t in hasText = !t.isEmpty; if known != nil { withAnimation(Theme.Motion.quick) { known = nil } } },
                     find: find, add: add) { (f: Binding<Found>) in
                AddCard {
                    let c = f.wrappedValue.config
                    AddHead(name: c.name, count: c.models.count, unit: "model")
                    AddChips(all: f.wrappedValue.offered, name: { ModelTitle.short(Self.bare($0)) }, isOn: { f.wrappedValue.on.contains($0) }) { f.wrappedValue.turn($0) }
                }
            }
            if shows == .all, !hasText, let k = service?.keyURL, let url = URL(string: k) {
                Link(destination: url) { Label("Get a key", systemImage: "arrow.up.right") }
                    .font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.textSecondary)
                    .padding(.leading, Theme.Space.s)
                    .transition(.opacity)
            }
        }
        .animation(Theme.Motion.quick, value: picked)
    }

    /// "anthropic/claude-sonnet" without its maker.
    private static func bare(_ m: String) -> String { m.split(separator: "/").last.map(String.init) ?? m }

    private func find(_ said: String, _ key: String?) async throws -> Found {
        if picked == "local" || AddingThings.isAddress(said) {
            let places = AddingThings.modelServers(said)
            guard !places.isEmpty else { throw CantAdd("This isn't an address") }
            let c = try await Reach.models(at: places, key: key, name: AddingThings.name(from: said))
            known = "local"
            return found(c, key)
        }
        guard let id = AddingThings.service(of: said, picked: picked), let preset = ProviderPreset.all.first(where: { $0.id == id }) else {
            throw CantAdd("Unknown key")
        }
        let name = Self.name(preset)
        do {
            let c = try await Reach.within(15) {
                var c = preset.makeConfig()
                c.needsKey = preset.needsKey
                try await ModelLister.refresh(&c, apiKey: said)
                return c
            }
            known = id
            return found(c, said)
        } catch let e as ProviderError {
            throw CantAdd([400, 401, 403].contains(e.status) ? "\(name) doesn't accept this key" : e.localizedDescription)
        } catch { throw CantAdd("No answer from \(name)") }
    }

    private func found(_ c: ProviderConfig, _ key: String?) -> Found {
        let offered = AddingThings.suggested(c.models)
        return Found(config: c, key: key, offered: offered, on: Set(offered.prefix(3)))
    }

    private func add(_ f: Found) {
        var c = f.config
        c.favoriteModels = f.offered.filter(f.on.contains)
        done(providers.connect(c, key: f.key))
    }
}

// MARK: - an MCP server

struct AddServer: View {
    let done: (Added) -> Void
    @Environment(MCPStore.self) private var mcp
    @Environment(ToolRegistry.self) private var tools

    private struct Found { let name: String; let url: String; let key: String?; let tools: [MCPToolInfo]; var off: Set<String>
        mutating func turn(_ t: String) { off.formSymmetricDifference([t]) }
    }

    var body: some View {
        FindsOut(prompt: "Address", keyPrompt: "Token", find: find, add: add) { (f: Binding<Found>) in
            AddCard {
                AddHead(name: f.wrappedValue.name, count: f.wrappedValue.tools.count, unit: "tool")
                AddChips(all: f.wrappedValue.tools.map(\.name), name: AddingThings.title, isOn: { !f.wrappedValue.off.contains($0) }) { f.wrappedValue.turn($0) }
            }
        }
    }

    private func find(_ said: String, _ key: String?) async throws -> Found {
        guard let url = AddingThings.url(said) else { throw CantAdd("This isn't an address") }
        // many are at /mcp, and people paste the site
        let places = url.path().isEmpty || url.path() == "/" ? [url, url.appending(path: "mcp")] : [url]
        var trouble: Error?
        for u in places {
            do {
                let (name, all) = try await Reach.within(15) {
                    let c = MCPClient(url: u, headers: key.map { ["Authorization": $0.lowercased().hasPrefix("bearer ") ? $0 : "Bearer \($0)"] } ?? [:])
                    let t = try await c.listTools()
                    return (await c.serverName, t)
                }
                var n = AddingThings.name(from: u.absoluteString)
                if n.isEmpty { n = name ?? "Server" }
                return Found(name: free(n), url: u.absoluteString, key: key, tools: all, off: Set(all.filter(\.changes).map(\.name)))
            } catch {
                if Reach.isRefusal(error) { throw CantAdd(key == nil ? "It wants a token" : "It doesn't accept this token", wantsKey: key == nil) }
                trouble = trouble ?? error
            }
        }
        throw CantAdd(trouble is ProviderError ? "This isn't an MCP server" : "No answer from this address")
    }

    /// Tools are kept by their server's name, so no two are called the same.
    private func free(_ name: String) -> String {
        let taken = Set(mcp.servers.map { $0.name.lowercased() })
        guard taken.contains(name.lowercased()) else { return name }
        return (2...99).lazy.map { "\(name) \($0)" }.first { !taken.contains($0.lowercased()) } ?? name
    }

    private func add(_ f: Found) {
        let s = MCPServerConfig(name: f.name, url: f.url)
        for t in f.tools { tools.setEnabled(mcpToolName(server: s.name, tool: t.name), !f.off.contains(t.name)) }
        let mcp = mcp
        Task { await mcp.add(s, token: f.key) }
        done(Added(name: s.name, row: "server.\(s.id.uuidString)") { mcp.remove(s.id) })
    }
}

// MARK: - a picture server

struct AddPictureServer: View {
    let done: (Added) -> Void

    private struct Found { var server: ImageServer; let checkpoints: [String] }

    var body: some View {
        FindsOut(prompt: "Address", find: find, add: add) { (f: Binding<Found>) in
            AddCard {
                AddHead(name: f.wrappedValue.server.kindName, value: f.wrappedValue.server.name.components(separatedBy: ", ").first.flatMap { $0 == "ComfyUI" || $0 == "Stable Diffusion" ? nil : $0 })
                if !f.wrappedValue.checkpoints.isEmpty {
                    AddChips(all: f.wrappedValue.checkpoints, name: Self.title, isOn: { f.wrappedValue.server.checkpoint == $0 }) { f.wrappedValue.server.checkpoint = $0 }
                } else if f.wrappedValue.server.kind == .comfy {
                    TextField("Workflow as JSON, with %prompt%", text: Binding(get: { f.wrappedValue.server.workflow ?? "" }, set: { f.wrappedValue.server.workflow = $0.isEmpty ? nil : $0 }), axis: .vertical)
                        .lineLimit(2...6).font(Theme.Typography.code).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .padding(.horizontal, RowSpace.side).padding(.bottom, Theme.Space.m)
                }
            }
        }
    }

    /// "models/sd_xl_base_1.0.safetensors" is "sd xl base 1.0".
    private static func title(_ file: String) -> String {
        let name = file.split(whereSeparator: { "/\\".contains($0) }).last.map(String.init) ?? file
        return ["safetensors", "ckpt", "gguf", "sft"].reduce(name) { $0.hasSuffix("." + $1) ? String($0.dropLast($1.count + 1)) : $0 }.replacingOccurrences(of: "_", with: " ")
    }

    private func find(_ said: String, _ key: String?) async throws -> Found {
        guard let u = AddingThings.url(said), let host = u.host() else { throw CantAdd("This isn't an address") }
        let base = u.absoluteString
        let places = u.port == nil && AddingThings.isAtHome(host) ? ["\(base):8188", "\(base):7860"] : [base]
        var name = AddingThings.name(from: said)
        if let h = SSHHosts.all.first(where: { $0.host == host }) { name = h.name }
        for p in places {
            guard var s = await Reach.pictures(at: p, name: name) else { continue }
            let all = s.kind == .comfy ? (try? await ImageServers.checkpoints(s)) ?? [] : []
            s.checkpoint = all.first
            return Found(server: s, checkpoints: all)
        }
        throw CantAdd("No answer from this address")
    }

    private func add(_ f: Found) {
        let before = ImageServers.all
        var s = f.server
        if let old = before.first(where: { $0.baseURL == s.baseURL }) { s.id = old.id }
        ImageServers.update(s)
        done(Added(name: s.name, row: "pictures.\(s.id.uuidString)") { ImageServers.all = before })
    }
}

// MARK: - a shortcut

struct AddShortcut: View {
    let done: (Added) -> Void
    @State private var name = ""
    @State private var about = ""
    @FocusState private var focus: Int?

    var body: some View {
        let called = name.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            AddBox(isFocused: focus == 0) {
                TextField("Name in Shortcuts", text: $name).autocorrectionDisabled().focused($focus, equals: 0).submitLabel(.next).onSubmit { focus = 1 }
            }
            if !called.isEmpty {
                AddBox(isFocused: focus == 1) {
                    TextField("What it does", text: $about, axis: .vertical).lineLimit(1...4).focused($focus, equals: 1)
                }
                .transition(TroubleLine.comes)
                AddCard { ShortcutTry(name: called) }.transition(TroubleLine.comes)
                Button("Done") { add(called) }.buttonStyle(.wideMain).transition(TroubleLine.comes)
            }
        }
        .animation(Theme.Motion.page, value: called.isEmpty)
        .onAppear { focus = 0 }
    }

    private func add(_ called: String) {
        let s = UserShortcut(name: called, about: about.trimmingCharacters(in: .whitespacesAndNewlines))
        UserShortcuts.all.append(s)
        done(Added(name: s.name, row: "shortcut.\(s.id.uuidString)") { UserShortcuts.all.removeAll { $0.id == s.id } })
    }
}

/// Runs it once: how long it took, or what went wrong.
struct ShortcutTry: View {
    let name: String
    @State private var words = "Not run yet"
    @State private var dot: Color?
    @State private var isRunning = false

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            if let dot { GlowDot(color: dot) }
            Text(words).font(Theme.Typography.body).foregroundStyle(dot == nil ? Theme.Palette.textSecondary : Theme.Palette.text).lineLimit(3)
            Spacer(minLength: Theme.Space.m)
            Button { Task { await run() } } label: { if isRunning { ProgressView() } else { Text("Test") } }
                .buttonStyle(.pillQuiet).disabled(isRunning)
        }
        .padding(.leading, RowSpace.side).padding(.trailing, Theme.Space.m).padding(.vertical, Theme.Space.xs)
        .animation(Theme.Motion.quick, value: words)
        .onChange(of: name) { words = "Not run yet"; dot = nil }
    }

    private func run() async {
        isRunning = true
        defer { isRunning = false }
        let began = Date()
        let trouble: String?
        switch await ShortcutRunner.run(name, input: nil) {
        case .output: trouble = nil
        case .failed(let m): trouble = m
        case .cancelled: trouble = "Cancelled"
        case .timedOut: trouble = "No answer from Shortcuts"
        case .noShortcutsApp: trouble = "The Shortcuts app isn't installed"
        }
        words = trouble ?? "Ran in \(Date().timeIntervalSince(began).formatted(.number.precision(.fractionLength(1)))) s"
        dot = trouble == nil ? Theme.Palette.good : Theme.Palette.danger
    }
}
