/*
 * SettingsPages.swift — the pages one step into Settings: Models, Tools, Connections and
 * About you. (Spending, Voice and Developer have files of their own.) What takes more than a
 * row opens as a sheet over the page.
 */

import SwiftUI
import HubKit

/// A page of Settings by its name.
struct SettingPageView: View {
    let page: SettingEntry.Page
    @Environment(\.roomForSources) private var beside

    var body: some View {
        // with the list beside it, the list is the way back
        content.navigationBarBackButtonHidden(beside && SettingsSide.shows(on: [.settings, .setting(page)]))
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .models: ModelsPage()
        case .spending: SpendingView()
        case .voice: VoiceSettingsView()
        case .tools: ToolsPage()
        case .connections: ConnectionsPage()
        case .you: AboutYouPage()
        case .developer: DiagnosticsView()
        default: SettingsView()
        }
    }
}

// MARK: - Models

struct ModelsPage: View {
    @Environment(ProviderStore.self) private var providers
    @Environment(FlashMoEEngine.self) private var engine
    @State private var sheet: Sheet?
    @State private var deleting: LocalModel?
    private let downloads = DownloadManager.shared

    private enum Sheet: Identifiable, Hashable {
        case find, best, add, account(UUID)
        var id: Self { self }
    }

    var body: some View {
        SettingsPage(title: "Models") {
            RowGroup {
                ForEach(coming) { e in
                    ModelDownloadRow(entry: e, downloadManager: downloads, isDownloaded: false)
                        .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.s)
                }
                ForEach(providers.localModels, id: \.key) { m in one(m) }
                GoRow(title: SettingsDesk.name("model.find")) { sheet = .find }.setting("model.find")
            }
            .id("model.phone")
            RowGroup {
                SwitchRow(id: "model.cellular")
                GoRow(title: SettingsDesk.name("model.best")) { sheet = .best }.setting("model.best")
                let why = AppleIntelligence.unavailableReason
                RowLine(title: SettingsDesk.name("model.apple"), value: why == nil ? "On" : "Off").setting("model.apple")
                if let why { ErrorNotice(text: why).padding(.horizontal, RowSpace.side).padding(.bottom, Theme.Space.l) }
            }
            RowGroup(title: "Your PC") { PCRows() }
            RowGroup(title: "Accounts") {
                ForEach(providers.cloudProviders.filter { $0.id != PCLink.shared.pc?.provider }) { p in
                    GoRow(title: p.name, value: p.models.count == 1 ? "1 model" : "\(p.models.count) models") { sheet = .account(p.id) }
                        .setting("account.\(p.id.uuidString)")
                }
                GoRow(title: SettingsDesk.name("account.add")) { sheet = .add }.setting("account.add")
            }
            .id("account.edit")
        }
        .animation(Theme.Motion.pane, value: providers.localModels.map(\.key))
        .task { await providers.refreshLocalModels(); await PCLink.shared.refresh() }
        .onChange(of: downloads.activeDownload?.status) { _, now in if now == .complete { Task { await providers.refreshLocalModels() } } }
        .sheet(item: $sheet, onDismiss: { Task { await providers.refreshLocalModels() } }) { s in
            SettingsSheet {
                switch s {
                case .find: FindModelsView()
                case .best: LeaderboardView()
                case .add: AddProviderView()
                case .account(let id): ProviderDetailView(providerId: id)
                }
            }
        }
        .confirmationDialog("Delete \(deleting.map { ModelTitle.short($0.name) } ?? "it")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { m in
            Button("Delete, frees \(gigabytes(m))", role: .destructive) { delete(m) }
        }
    }

    /// Being downloaded, or waiting for it.
    private var coming: [CatalogEntry] {
        ModelCatalog.all.filter { e in downloads.isQueued(e.id) || downloads.activeDownload.map { $0.catalogId == e.id && $0.status != .complete } == true }
    }

    private func one(_ m: LocalModel) -> some View {
        UnfoldRow(id: "local.\(m.key)", title: ModelTitle.short(m.name), value: gigabytes(m)) {
            HStack {
                FitBadge(fit: m.fit)
                Spacer(minLength: Theme.Space.m)
                if m.takesImages { ImagesMark() }
            }
            .padding(.horizontal, RowSpace.side).padding(.bottom, Theme.Space.s)
            HStack {
                Text(SettingsDesk.name("model.context")).foregroundStyle(Theme.Palette.text)
                Spacer(minLength: Theme.Space.m)
                ContextPicker(model: m) { Text(SettingsDesk.name("model.context")) }.labelsHidden()
            }
            .font(Theme.Typography.body)
            .padding(.leading, RowSpace.side).padding(.trailing, Theme.Space.s)
            .frame(minHeight: RowSpace.height)
            .modifier(FirstSetting(id: "model.context", on: m.key == providers.localModels.first?.key))
            if providers.defaultModel != ref(m) { ActRow(title: "Use for new chats") { withAnimation(Theme.Motion.quick) { providers.defaultModel = ref(m) } } }
            if m.engine == .flashMoE, engine.loadedPath != m.path {
                ActRow(title: engine.state == .loading ? "Loading" : "Load it now") { load(m) }
                    .disabled(engine.state == .loading || engine.state == .generating)
            }
            ActRow(title: "Delete", symbol: "trash", danger: true) { deleting = m }
        }
    }

    private func ref(_ m: LocalModel) -> ModelRef { ModelRef(providerId: ProviderStore.onDeviceId, model: m.name) }
    private func gigabytes(_ m: LocalModel) -> String { String(format: m.sizeGB >= 10 ? "%.0f GB" : "%.1f GB", m.sizeGB) }

    private func delete(_ m: LocalModel) {
        if engine.loadedPath == m.path { engine.unloadModel() }
        Task { @MainActor in
            await OnDeviceRuntimes.unloadAll()
            try? FileManager.default.removeItem(atPath: m.path)
            await providers.refreshLocalModels()
        }
    }

    private func load(_ m: LocalModel) {
        let split = UserDefaults.standard.object(forKey: "cacheIOSplit") as? Int ?? 1
        Task {
            // what goes wrong is in the engine's state
            try? await engine.loadModel(at: m.path, maxContext: ContextChoice.tokens(m), useTiered: m.hasTiered,
                                        use2bit: m.has2bit && !m.hasTiered && !m.has4bit, cacheIOSplit: split, verbose: true)
        }
    }
}

/// A setting that every one of a list has: the search leads to the first.
private struct FirstSetting: ViewModifier {
    let id: String
    let on: Bool
    func body(content: Content) -> some View { if on { content.setting(id) } else { content } }
}

// MARK: - Tools

struct ToolsPage: View {
    @Environment(ToolRegistry.self) private var tools
    @Environment(ProviderStore.self) private var providers
    @AppStorage("hub.searchBackend") private var searchBackend = SearchBackend.duckduckgo.rawValue
    @AppStorage(ImageGen.sourceKey) private var imageSource = ""
    private let desk = SettingsDesk.shared

    var body: some View {
        let search = SearchBackend(rawValue: searchBackend) ?? .duckduckgo
        let on = desk.isOn("tools.on")
        SettingsPage(title: "Tools") {
            RowGroup { SwitchRow(id: "tools.on") }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 98), spacing: Theme.Space.s + 2)], spacing: Theme.Space.s + 2) {
                ForEach(ToolKind.all + [ToolKind.other(tools)].compactMap { $0 }) { KindTile(kind: $0) }
            }
            .opacity(on ? 1 : 0.45)
            .animation(Theme.Motion.quick, value: on)
            .id("tools.each")
            RowGroup(title: "Web search") {
                SegRow(id: "tools.search", all: [(.duckduckgo, "DuckDuckGo"), (.brave, "Brave"), (.tavily, "Tavily")], picked: search) { b in
                    withAnimation(Theme.Motion.grow) { searchBackend = b.rawValue }
                }
                if search != .duckduckgo { SecretField(prompt: "\(search.title) key", account: search.keyAccount).id(search) }
                SwitchRow(id: "tools.paid")
            }
            RowGroup(title: "Pictures") {
                HStack {
                    Text("Make pictures with").foregroundStyle(Theme.Palette.text)
                    Spacer(minLength: Theme.Space.m)
                    pictures.labelsHidden()
                }
                .font(Theme.Typography.body)
                .padding(.leading, RowSpace.side).padding(.trailing, Theme.Space.s)
                .frame(minHeight: RowSpace.height)
            }
            RowGroup(title: "Ask first") {
                SwitchRow(id: "tools.ask.browser")
                SwitchRow(id: "tools.ask.computer")
                SwitchRow(id: "tools.ask.shortcuts")
                SwitchRow(id: "tools.shortcuts.any")
            }
        }
    }

    private var pictures: some View {
        Picker("Make pictures with", selection: Binding(get: { imageSource.isEmpty ? ImageGen.defaultSource(providers) : imageSource }, set: { imageSource = $0 })) {
            Text("Image Playground").tag("apple")
            ForEach(ComfyPacks.all.filter(ComfyPacks.isInstalled)) { p in Text(p.name).tag("comfy:" + p.id) }
            ForEach(DiffusionCatalog.installed()) { m in Text(m.name).tag("local:" + m.id) }
            ForEach(providers.cloudProviders.filter { $0.imageModel != nil }) { p in Text("\(p.name), \(p.imageModel ?? "")").tag(p.id.uuidString) }
            ForEach(ImageServers.all) { s in Text(s.name).tag(s.source) }
        }
        .pickerStyle(.menu).tint(Theme.Palette.textSecondary)
    }
}

/// One kind of tool: tap to turn all of it on or off, hold for the single ones.
private struct KindTile: View {
    let kind: ToolKind
    @Environment(ToolRegistry.self) private var tools
    private let desk = SettingsDesk.shared

    var body: some View {
        let mine = kind.tools.compactMap { tools.entry($0) }
        let on = mine.filter { tools.isEnabled($0.id) }.count
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
        Menu {
            ForEach(mine) { t in
                Toggle(Self.short(t.title), isOn: Binding(get: { tools.isEnabled(t.id) }, set: { desk.set("tool.\(t.id)", $0) }))
            }
            .menuActionDismissBehavior(.disabled)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    Image(systemName: kind.symbol).font(.system(size: 20, weight: .medium)).frame(height: 24)
                    Spacer(minLength: 0)
                    if on > 0, on < mine.count {
                        Text("\(on)/\(mine.count)").font(Theme.Typography.label).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
                    } else {
                        Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).scaleEffect(on > 0 ? 1 : 0.3).opacity(on > 0 ? 1 : 0)
                    }
                }
                Spacer(minLength: Theme.Space.m)
                Text(kind.name).font(Theme.Typography.line.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(on > 0 ? Theme.Palette.text : Theme.Palette.textTertiary)
            .padding(Theme.Space.l)
            .frame(height: 88)
            .background(on > 0 ? Theme.Palette.card : .clear, in: shape)
            .overlay { shape.strokeBorder(on > 0 ? Theme.Palette.hairline : Theme.Palette.hairlineStrong, lineWidth: 1) }
            .contentShape(shape)
        } primaryAction: {
            Feel.tick()
            withAnimation(Theme.Motion.pop) { for t in mine { desk.set("tool.\(t.id)", on == 0) } }
        }
        .menuStyle(.button).buttonStyle(.press)
        .modifier(HoldsTools(ids: kind.tools))
        .accessibilityLabel(kind.name)
        .accessibilityValue(on == 0 ? "Off" : on == mine.count ? "On" : "\(on) of \(mine.count) on")
    }

    /// "Browser: open a page" under Browser is "Open a page".
    private static func short(_ title: String) -> String {
        guard let r = title.range(of: ": ") else { return title }
        let rest = title[r.upperBound...]
        return rest.prefix(1).uppercased() + String(rest.dropFirst())
    }
}

/// A single tool that was looked for is behind its kind's tile.
private struct HoldsTools: ViewModifier {
    let ids: [String]
    private let desk = SettingsDesk.shared
    func body(content: Content) -> some View {
        if let t = desk.target, t.hasPrefix("tool."), ids.contains(String(t.dropFirst(5))) { content.setting(t) } else { content }
    }
}

// MARK: - Connections

struct ConnectionsPage: View {
    @Environment(MCPStore.self) private var mcp
    @State private var hosts = SSHHosts.all
    @State private var shortcuts = UserShortcuts.all
    @State private var servers = ImageServers.all
    @State private var sheet: Sheet?
    @State private var copied: String?

    private enum Sheet: Identifiable, Hashable {
        case computer(UUID), newComputer, agents, server(UUID), newServer, pictures, shortcut(UserShortcut), newShortcut
        var id: Self { self }
    }

    var body: some View {
        SettingsPage(title: "Connections") {
            RowGroup(title: "Computers") {
                ForEach(hosts) { h in
                    GoRow(title: h.name, value: "\(h.user)@\(h.host)") { sheet = .computer(h.id) }
                        .contextMenu { Button("Remove", systemImage: "trash", role: .destructive) { SSHHosts.remove(h.id); reload() } }
                }
                ActRow(title: "Add a computer", symbol: "plus") { sheet = .newComputer }.setting("connect.computers")
                UnfoldRow(id: "connect.key") {
                    copy("Copy for Windows", SSHSetup.windows(key: SSH.devicePublicKey))
                    copy("Copy for Mac or Linux", SSHSetup.unix(key: SSH.devicePublicKey))
                    copy("Copy the key alone", SSH.devicePublicKey)
                }
                GoRow(title: SettingsDesk.name("connect.agents")) { sheet = .agents }.setting("connect.agents")
                GoRow(title: SettingsDesk.name("connect.pictures"), value: servers.isEmpty ? nil : "\(servers.count)") { sheet = .pictures }.setting("connect.pictures")
            }
            RowGroup(title: SettingsDesk.name("connect.mcp")) {
                ForEach(mcp.servers) { s in
                    GoRow(title: s.name, value: mcp.status[s.id] ?? "Not connected") { sheet = .server(s.id) }
                }
                ActRow(title: "Add a server", symbol: "plus") { sheet = .newServer }.setting("connect.mcp")
            }
            RowGroup(title: SettingsDesk.name("connect.shortcuts")) {
                ForEach(shortcuts) { s in
                    GoRow(title: s.name) { sheet = .shortcut(s) }
                        .contextMenu { Button("Remove", systemImage: "trash", role: .destructive) { UserShortcuts.all.removeAll { $0.id == s.id }; reload() } }
                }
                ActRow(title: "Add a shortcut", symbol: "plus") { sheet = .newShortcut }.setting("connect.shortcuts")
            }
            RowGroup(title: SettingsDesk.name("connect.github")) {
                SecretField(prompt: "Personal access token", account: GitHub.tokenAccount).padding(.top, RowSpace.side).padding(.bottom, Theme.Space.s).setting("connect.github")
                Link(destination: GitHub.newTokenURL) { RowLine(title: "Create a token") { Image(systemName: "arrow.up.right").foregroundStyle(Theme.Palette.textSecondary) } }.buttonStyle(RowStyle())
            }
        }
        .onAppear(perform: reload)
        .sheet(item: $sheet, onDismiss: reload) { s in
            switch s {
            case .computer(let id): SettingsSheet { SSHConsoleView(hostId: id) }
            case .newComputer: SettingsSheet { SSHHostEditor(host: nil) }
            case .agents: SettingsSheet { PCAgentsView() }
            case .server(let id): SettingsSheet { MCPServerDetail(serverId: id) }
            case .newServer: NavigationStack { MCPAddServerView() }
            case .pictures: SettingsSheet { ImageServersView() }
            case .shortcut(let s): ShortcutEditor(shortcut: s) { new in
                if let i = UserShortcuts.all.firstIndex(where: { $0.id == new.id }) { UserShortcuts.all[i] = new }
            }
            case .newShortcut: ShortcutEditor(shortcut: UserShortcut(name: "")) { UserShortcuts.all.append($0) }
            }
        }
    }

    private func reload() {
        withAnimation(Theme.Motion.pane) { hosts = SSHHosts.all; shortcuts = UserShortcuts.all; servers = ImageServers.all }
    }

    private func copy(_ title: String, _ text: String) -> some View {
        ActRow(title: copied == title ? "Copied" : title, symbol: copied == title ? "checkmark" : "doc.on.doc") {
            UIPasteboard.general.string = text
            withAnimation(Theme.Motion.quick) { copied = title }
            Feel.done()
        }
    }
}

// MARK: - About you

struct AboutYouPage: View {
    @Environment(AppRouter.self) private var router
    @State private var facts = MemoryStore.items
    @State private var kinds = PrivacyShieldSettings.kinds
    @State private var forgotten: (fact: String, at: Int)?
    @State private var showsPhotos = false
    @State private var reveals = false
    @State private var photos = PhotoIndexer.shared
    private let shield = PrivacyShieldStatus.shared

    var body: some View {
        SettingsPage(title: "About you") {
            RowGroup {
                SwitchRow(id: "memory")
                ForEach(facts, id: \.self) { f in
                    HStack(spacing: Theme.Space.m) {
                        Text(f).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).frame(maxWidth: .infinity, alignment: .leading)
                        Button { forget(f) } label: {
                            Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.Palette.textTertiary)
                                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
                        }
                        .buttonStyle(.press)
                        .accessibilityLabel("Forget")
                    }
                    .padding(.leading, RowSpace.side).padding(.trailing, Theme.Space.xs).padding(.vertical, Theme.Space.xs)
                }
                if let f = forgotten { ActRow(title: "Bring back “\(f.fact)”", symbol: "arrow.uturn.backward") { bringBack() } }
            }
            RowGroup {
                GoRow(title: SettingsDesk.name("style"), value: MyStyle.shared.trained == nil ? nil : "Learned") { router.push(.style) }.setting("style")
                GoRow(title: SettingsDesk.name("photos.search"), value: photos.total > 0 ? "\(photos.done.formatted()) of \(photos.total.formatted())" : nil) { showsPhotos = true }.setting("photos.search")
                SwitchRow(id: "photos.screens")
            }
            RowGroup {
                SwitchRow(id: "privacy")
                UnfoldRow(id: "privacy.kinds", value: "\(kinds.count)") {
                    Pills(all: ShieldKind.allCases.map(\.label), isOn: { l in kinds.contains { $0.label == l } }) { l in
                        guard let k = ShieldKind.allCases.first(where: { $0.label == l }) else { return }
                        if kinds.contains(k) { kinds.remove(k) } else { kinds.insert(k) }
                        PrivacyShieldSettings.kinds = kinds
                    }
                    .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.m)
                }
                if !shield.lastHidden.isEmpty {
                    UnfoldRow(id: "privacy.last", title: "Hidden in the last message", value: "\(shield.lastHidden.count)") {
                        ForEach(shield.lastHidden, id: \.placeholder) { e in
                            RowLine(title: e.placeholder, value: reveals ? e.value : String(repeating: "•", count: min(12, e.value.count)))
                        }
                        ActRow(title: reveals ? "Hide them" : "Show them", symbol: reveals ? "eye.slash" : "eye") { withAnimation(Theme.Motion.quick) { reveals.toggle() } }
                    }
                }
            }
        }
        .onAppear { facts = MemoryStore.items }
        .task { await photos.refreshCounts() }
        .sheet(isPresented: $showsPhotos) { SettingsSheet { PhotoSearchView() } }
    }

    private func forget(_ f: String) {
        guard let i = facts.firstIndex(of: f) else { return }
        withAnimation(Theme.Motion.pane) { facts.remove(at: i); forgotten = (f, i) }
        MemoryStore.items = facts
    }

    private func bringBack() {
        guard let f = forgotten else { return }
        withAnimation(Theme.Motion.pane) { facts.insert(f.fact, at: min(f.at, facts.count)); forgotten = nil }
        MemoryStore.items = facts
    }
}
