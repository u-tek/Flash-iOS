/*
 * SettingsPages.swift — the pages one step into Settings. (Computers, Accounts, Spending, Voice,
 * What was sent and Developer have files of their own.) What takes more than a row opens as a
 * sheet over the page.
 */

import SwiftUI
import HubKit

/// A page of Settings by its name.
struct SettingPageView: View {
    let page: SettingEntry.Page

    var body: some View { content.besideSettings(.setting(page)) }

    @ViewBuilder private var content: some View {
        switch page {
        case .look: LookPage()
        case .models: ModelChoicePage()
        case .every: ModelsPage()
        case .accounts: AccountsPage()
        case .spending: SpendingView()
        case .answers: AnswersPage()
        case .voice: VoiceSettingsView()
        case .computers: ComputersPage()
        case .tools: ToolsPage()
        case .shield: ShieldPage()
        case .memory: MemoryPage()
        case .sent: OutboxView()
        case .chats: ChatsPage()
        case .notifications: NotificationsPage()
        case .books: OfflineLibraryView()
        case .updates: UpdatesPage()
        case .developer: DiagnosticsView()
        case .profiles, .tonight, .create, .journal, .companions: SettingsView()
        }
    }
}

extension View {
    /// With the list of Settings beside it, the list is the way back.
    func besideSettings(_ page: AppPage) -> some View { modifier(BesideSettings(page: page)) }
}

private struct BesideSettings: ViewModifier {
    let page: AppPage
    @Environment(AppRouter.self) private var router
    @Environment(\.roomForSources) private var beside

    func body(content: Content) -> some View {
        content.navigationBarBackButtonHidden(beside && router.path.starts(with: [.settings, page]))
    }
}

// MARK: - Look

private struct LookPage: View {
    @State private var look = Appearance.shared

    var body: some View {
        SettingsPage(title: SettingEntry.Page.look.name) {
            RowGroup {
                Seg(all: [(.system, "Auto"), (.light, "Light"), (.dark, "Dark")], picked: look.scheme) { look.scheme = $0 }
                    .padding(Theme.Space.s)
                    .accessibilityElement(children: .contain).accessibilityLabel(SettingsDesk.name("look.scheme"))
                    .setting("look.scheme")
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    Text(SettingsDesk.name("look.colour")).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                    GlowSwatches().padding(.horizontal, -Theme.Space.s)
                }
                .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.l)
                .setting("look.colour")
                SwitchRow(id: "look.glow")
            }
            RowGroup(title: "Text") {
                SegRow(id: "look.size", all: Appearance.TextSize.allCases.map { ($0, $0.short) }, picked: look.textSize) { look.textSize = $0 }
                SegRow(id: "look.font", all: Appearance.FontStyle.allCases.map { ($0, $0.name) }, picked: look.font) { look.font = $0 }
                SegRow(id: "look.messages", all: Appearance.MessageStyle.allCases.map { ($0, $0.name) }, picked: look.messageStyle) { look.messageStyle = $0 }
                SwitchRow(id: "look.compact")
            }
            RowGroup {
                ActRow(title: SettingsDesk.name("look.reset")) { withAnimation(Theme.Motion.quick) { look.reset() } }.setting("look.reset")
            }
        }
        .onChange(of: look.glowColour) { AppIcon.match(look.glowColour) }
    }
}

// MARK: - Models

private struct ModelChoicePage: View {
    @Environment(ProviderStore.self) private var providers
    @Environment(AppRouter.self) private var router
    @State private var thinking = Thinking.now
    @State private var pickingModel = false

    private var accounts: [ProviderConfig] { providers.cloudProviders.filter { !PCLink.shared.isPC($0.id) } }

    var body: some View {
        SettingsPage(title: SettingEntry.Page.models.name) {
            RowGroup {
                SwitchRow(id: "model.auto")
                if AutoPick.shared.isOn, !accounts.isEmpty { SwitchRow(id: "model.autoCloud").transition(.opacity) }
                forNewChats
                SegRow(id: "model.thinking", all: Thinking.allCases.map { ($0, $0.name) }, picked: thinking) { thinking = $0; Thinking.now = $0 }
            }
            RowGroup {
                go(to: .every, "On this iPhone", "\(providers.localModels.count)")
                if let pc = PCLink.shared.pc { go(to: .computers, "On \(pc.name)", pc.model.isEmpty ? nil : ModelTitle.short(pc.model)) }
                if !accounts.isEmpty { go(to: .accounts, "In the cloud", "\(accounts.map(\.models.count).reduce(0, +))") }
                GoRow(title: SettingsDesk.name("model.find")) { SettingsDesk.shared.show("model.find") }
                GoRow(title: SettingsDesk.name("model.exam")) { router.push(.exam) }.setting("model.exam")
            }
            RowGroup {
                go(to: .accounts, SettingEntry.Page.accounts.name, accounts.isEmpty ? nil : "\(accounts.count)")
                go(to: .spending, SettingEntry.Page.spending.name, SpendLedger.shared.entries.isEmpty ? nil : SpendLedger.money(SpendLedger.shared.monthTotal()))
            }
            RowGroup {
                SwitchRow(id: "model.cellular")
                if MemoryRoom.canGrow { SwitchRow(id: "model.memory") }
            }
        }
        .onAppear { thinking = Thinking.now }
        .task { if providers.localModels.isEmpty { await providers.refreshLocalModels() } }
        .sheet(isPresented: $pickingModel) {
            ModelsSheet(selection: Binding(get: { providers.defaultModel }, set: { providers.defaultModel = $0 }))
        }
    }

    private var forNewChats: some View {
        let picked = providers.defaultModel ?? providers.resolvedDefault()
        return UnfoldRow(id: "model.default", value: ModelTitle.short(providers.label(picked))) {
            ForEach(WhereItGoes.models(picked, providers), id: \.self) { m in
                PickRow(title: ModelTitle.short(providers.label(m)), place: ModelPlace(m, providers), isOn: m == picked) { providers.defaultModel = m }
            }
            ActRow(title: "All models") { pickingModel = true }
        }
    }

    private func go(to p: SettingEntry.Page, _ title: String, _ value: String?) -> some View {
        GoRow(title: title, value: value) { router.push(.setting(p)) }
    }
}

// MARK: - How it answers

private struct AnswersPage: View {
    @Environment(AppRouter.self) private var router
    @AppStorage(HubSettings.systemPromptKey) private var prompt = ""
    @State private var writingPrompt = false

    var body: some View {
        SettingsPage(title: SettingEntry.Page.answers.name) {
            RowGroup {
                GoRow(title: SettingsDesk.name("answers.instructions"), value: prompt.isEmpty ? "None" : PromptShelf.shared.prompts.first(where: { $0.text == prompt })?.name) { writingPrompt = true }
                    .setting("answers.instructions")
                GoRow(title: SettingsDesk.name("style"), value: MyStyle.shared.trained == nil ? "Off" : "Learned") { router.push(.style) }.setting("style")
            }
            RowGroup {
                SwitchRow(id: "answers.ahead")
                SwitchRow(id: "answers.touch")
                SwitchRow(id: "answers.doubt")
                SwitchRow(id: "answers.words")
                DarkSwitch()
                    .font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                    .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.s)
                    .frame(minHeight: RowSpace.height)
                    .setting(AfterDark.setting)
            }
        }
        .sheet(isPresented: $writingPrompt) { SystemPromptSheet(chat: nil) }
    }
}

// MARK: - Tools

private struct ToolsPage: View {
    @Environment(ToolRegistry.self) private var tools
    @Environment(ProviderStore.self) private var providers
    @AppStorage("hub.searchBackend") private var searchBackend = SearchBackend.duckduckgo.rawValue
    @AppStorage(ImageGen.sourceKey) private var imageSource = ""

    var body: some View {
        SettingsPage(title: SettingEntry.Page.tools.name) {
            RowGroup { SwitchRow(id: "tools.on") }
            RowGroup(title: "Ask me before") {
                SwitchRow(id: "tools.ask.browser", title: "Clicks and typing on websites")
                SwitchRow(id: "tools.ask.computer", title: "Commands on computers")
                SwitchRow(id: "tools.ask.shortcuts", title: "Shortcuts")
            }
            RowGroup { ForEach(ToolKind.all) { kind($0) } }.id("tools.each")
            sources
            PythonRows()
            ConnectedRows()
        }
    }

    /// Its tools one by one, with a switch for all of them on top.
    @ViewBuilder private func kind(_ k: ToolKind) -> some View {
        let mine = k.tools.compactMap { tools.entry($0) }, on = mine.filter { tools.isEnabled($0.id) }.count
        if !mine.isEmpty {
            UnfoldRow(id: k.id, title: k.name, value: "\(on) of \(mine.count)") {
                ToggleRow(title: "All", isOn: Binding(get: { on == mine.count }, set: { all in for t in mine { SettingsDesk.shared.set("tool.\(t.id)", all) } }))
                ForEach(mine) { SwitchRow(id: "tool.\($0.id)", title: Self.short($0.title)) }
            }
        }
    }

    /// "Browser: open a page" under Browser is "Open a page".
    private static func short(_ title: String) -> String {
        guard let r = title.range(of: ": ") else { return title }
        let rest = title[r.upperBound...]
        return rest.prefix(1).uppercased() + String(rest.dropFirst())
    }

    private var sources: some View {
        let search = SearchBackend(rawValue: searchBackend) ?? .duckduckgo
        return RowGroup {
            SegRow(id: "tools.search", all: [(.duckduckgo, "DuckDuckGo"), (.brave, "Brave"), (.tavily, "Tavily")], picked: search) { b in
                withAnimation(Theme.Motion.grow) { searchBackend = b.rawValue }
            }
            if search != .duckduckgo { SecretField(prompt: "\(search.title) key", account: search.keyAccount).id(search) }
            PickerRow(title: "Make pictures with", selection: Binding(get: { ImageGen.source(providers, picked: imageSource) }, set: { imageSource = $0 })) {
                Text("Image Playground").tag("apple")
                ForEach(ComfyPacks.all.filter(ComfyPacks.isInstalled)) { p in Text(p.name).tag("comfy:" + p.id) }
                ForEach(providers.cloudProviders.filter { $0.imageModel != nil }) { p in Text("\(p.name), \(p.imageModel ?? "")").tag(p.id.uuidString) }
                ForEach(ImageServers.all) { s in Text(s.name).tag(s.source) }
            }
        }
    }
}

/// What the tools can reach: your servers and shortcuts.
private struct ConnectedRows: View {
    @Environment(MCPStore.self) private var mcp
    @State private var shortcuts = UserShortcuts.all
    @State private var servers = ImageServers.all
    @State private var sheet: Sheet?
    @State private var adding: AddKind?

    private enum Sheet: Identifiable, Hashable {
        case server(UUID), pictures(ImageServer)
        var id: Self { self }
    }

    var body: some View {
        RowGroup(title: "Connected") {
            GoRow(title: SettingsDesk.name("connect.github"), value: Keychain.get(GitHub.tokenAccount) == nil ? nil : "Saved") { SettingsDesk.shared.show("connect.github") }
            UnfoldRow(id: "connect.mcp", value: Self.count(mcp.servers.count)) {
                ForEach(mcp.servers) { s in
                    GoRow(title: s.name, value: mcp.status[s.id] ?? "Not connected") { sheet = .server(s.id) }.setting("server.\(s.id.uuidString)")
                }
                ActRow(title: "Add an MCP server", symbol: "plus") { adding = .server }
            }
            UnfoldRow(id: "connect.pictures", value: Self.count(servers.count)) {
                ForEach(servers) { s in
                    GoRow(title: s.name) { sheet = .pictures(s) }.setting("pictures.\(s.id.uuidString)")
                }
                ActRow(title: "Add a picture server", symbol: "plus") { adding = .pictures }
            }
            UnfoldRow(id: "connect.shortcuts", value: Self.count(shortcuts.count)) {
                ForEach(shortcuts) { shortcut($0) }
                ActRow(title: "Add a shortcut", symbol: "plus") { adding = .shortcut }
                SwitchRow(id: "tools.shortcuts.any")
            }
        }
        .onAppear(perform: reload)
        .adds($adding, changed: reload)
        .sheet(item: $sheet, onDismiss: reload) { s in
            switch s {
            case .server(let id): SettingsSheet { MCPServerDetail(serverId: id) }
            case .pictures(let s): SettingsSheet { ImageServerEditor(server: s) }
            }
        }
    }

    private static func count(_ n: Int) -> String? { n == 0 ? nil : "\(n)" }

    private func shortcut(_ s: UserShortcut) -> some View {
        UnfoldRow(id: "shortcut.\(s.id.uuidString)", title: s.name) {
            TypedRow(title: "Name", value: s.name, capitals: .never) { n in if !n.isEmpty { change(s.id) { $0.name = n } } }
            TypedRow(title: "What it does", value: s.about, capitals: .sentences) { a in change(s.id) { $0.about = a } }
            ShortcutTry(name: s.name)
            ActRow(title: "Remove", danger: true) { UserShortcuts.all.removeAll { $0.id == s.id }; reload() }
        }
    }

    private func change(_ id: UUID, _ how: (inout UserShortcut) -> Void) {
        guard let i = UserShortcuts.all.firstIndex(where: { $0.id == id }) else { return }   // it was removed
        how(&UserShortcuts.all[i])
        reload()
    }

    private func reload() {
        withAnimation(Theme.Motion.pane) { shortcuts = UserShortcuts.all; servers = ImageServers.all }
    }
}

// MARK: - Hide personal details

private struct ShieldPage: View {
    @State private var kinds = PrivacyShieldSettings.kinds
    @State private var reveals = false
    private let shield = PrivacyShieldStatus.shared

    var body: some View {
        SettingsPage(title: SettingEntry.Page.shield.name) {
            RowGroup { SwitchRow(id: "privacy") }
            RowGroup {
                ForEach(ShieldKind.allCases, id: \.self) { k in
                    ToggleRow(title: k.label, isOn: Binding(get: { kinds.contains(k) }, set: { on in
                        if on { kinds.insert(k) } else { kinds.remove(k) }
                        PrivacyShieldSettings.kinds = kinds
                    }))
                }
            }
            .id("privacy.kinds")
            if !shield.lastHidden.isEmpty {
                RowGroup {
                    UnfoldRow(id: "privacy.last", title: "Hidden in the last message", value: "\(shield.lastHidden.count)") {
                        ForEach(shield.lastHidden, id: \.placeholder) { e in
                            RowLine(title: e.placeholder, value: reveals ? e.value : String(repeating: "•", count: min(12, e.value.count)))
                        }
                        ActRow(title: reveals ? "Hide them" : "Show them", symbol: reveals ? "eye.slash" : "eye") { withAnimation(Theme.Motion.quick) { reveals.toggle() } }
                    }
                }
            }
        }
    }
}

// MARK: - Memory

private struct MemoryPage: View {
    @Environment(AppRouter.self) private var router
    @State private var memory = MemoryStore.shared
    @State private var forgotten: (fact: Remembered, before: Memories)?
    @State private var showsPhotos = false
    @State private var photos = PhotoIndexer.shared

    var body: some View {
        SettingsPage(title: SettingEntry.Page.memory.name) {
            RowGroup {
                SwitchRow(id: "memory", title: "Remember things about me")
                if !facts.isEmpty || forgotten != nil {
                    UnfoldRow(id: "memory.facts", title: "What it remembers", value: "\(facts.count)") {
                        ForEach(facts) { f in KnownRow(memory: f, open: { router.push(.chat($0)) }, forget: { forget(f) }) }
                        if let f = forgotten { ActRow(title: "Bring back “\(f.fact.text)”", symbol: "arrow.uturn.backward") { bringBack() } }
                    }
                }
            }
            SkillRows()
            RowGroup(title: SettingsDesk.name("loose")) {
                GoRow(title: "My list", value: LooseEndDesk.shared.ends.open.isEmpty ? nil : "\(LooseEndDesk.shared.ends.open.count)") { router.push(.looseEnds) }.setting("loose")
                SwitchRow(id: "loose.find")
            }
            RowGroup(title: "Photos") {
                GoRow(title: SettingsDesk.name("photos.search"), value: photos.total > 0 ? "\(photos.done.formatted()) of \(photos.total.formatted())" : nil) { showsPhotos = true }.setting("photos.search")
                SwitchRow(id: "photos.screens")
            }
        }
        .task { await photos.refreshCounts() }
        .sheet(isPresented: $showsPhotos) { SettingsSheet { PhotoSearchView() } }
    }

    private var facts: [Remembered] { memory.memories.all }

    private func forget(_ f: Remembered) {
        let before = memory.memories
        withAnimation(Theme.Motion.pane) { memory.change { $0.remove(f.id) }; forgotten = (f, before) }
    }

    private func bringBack() {
        guard let f = forgotten else { return }
        withAnimation(Theme.Motion.pane) { memory.change { $0.putBack(f.fact.id, from: f.before) }; forgotten = nil }
    }
}

// MARK: - the app

private struct ChatsPage: View {
    @Environment(ConversationStore.self) private var store
    @State private var adding: AddKind?
    @State private var deletingAll = false

    var body: some View {
        SettingsPage(title: SettingEntry.Page.chats.name) {
            RowGroup {
                SwitchRow(id: "answers.names")
                GoRow(title: SettingsDesk.name("app.import")) { adding = .chats }.setting("app.import")
            }
            RowGroup {
                ActRow(title: SettingsDesk.name("app.delete"), danger: true) { deletingAll = true }.setting("app.delete")
                    .disabled(store.conversations.isEmpty)
            }
        }
        .adds($adding)
        .confirmationDialog("Delete all chats?", isPresented: $deletingAll, titleVisibility: .visible) {
            Button("Delete all", role: .destructive) { store.deleteAll() }
        }
    }
}

private struct NotificationsPage: View {
    var body: some View {
        SettingsPage(title: SettingEntry.Page.notifications.name) {
            RowGroup {
                SwitchRow(id: "app.lock")
                SwitchRow(id: QuizStore.remindKey)
                DailyToDo()
            }
            NotificationsOff().padding(.horizontal, RowSpace.side)
        }
    }
}

/// This build, and the way to a newer one.
private struct UpdatesPage: View {
    var body: some View {
        SettingsPage(title: SettingEntry.Page.updates.name) {
            RowGroup {
                RowLine(title: "Version", value: "\(build), \(DiagnosticsCenter.shared.gitSHA)").setting("app.updates")
                if let made { RowLine(title: "Made", value: made.formatted(date: .abbreviated, time: .shortened)) }
                if let testFlight = URL(string: "itms-beta://") {
                    Link(destination: testFlight) { RowLine(title: "Open TestFlight") { Image(systemName: "arrow.up.right").foregroundStyle(Theme.Palette.textSecondary) } }.buttonStyle(RowStyle())
                }
            }
        }
    }

    private var made: Date? {
        guard let s = Bundle.main.object(forInfoDictionaryKey: "FMBuildTime") as? String, let t = TimeInterval(s), t > 0 else { return nil }
        return Date(timeIntervalSince1970: t)
    }
    private var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?" }
}
