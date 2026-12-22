/*
 * SettingsView.swift — providers and API keys, on-device models, tools, defaults,
 * diagnostics.
 */

import SwiftUI
import HubKit

struct SettingsView: View {
    @Environment(ProviderStore.self) private var providers
    @Environment(ConversationStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// shown as a sheet (its own stack and a Done button), or opened over Home
    var standalone = true
    @AppStorage(HubSettings.systemPromptKey) private var systemPrompt = ""
    @AppStorage(HubSettings.reasoningKey) private var reasoning = "default"
    @AppStorage(QwenPrompt.effortKey) private var qwenEffort = QwenPrompt.defaultEffort
    @AppStorage("hub.nativeSearch") private var nativeSearch = false
    @AppStorage(HubSettings.localToolsKey) private var localTools = true
    @AppStorage(HubSettings.showDoubtKey) private var showsDoubt = true
    @AppStorage(WorkAhead.readKey) private var readsAhead = true
    @AppStorage(WorkAhead.answerKey) private var answersAhead = true
    @AppStorage(TitleMaker.enabledKey) private var autoTitles = true
    @AppStorage("hub.liveActivity") private var liveActivity = true
    @State private var confirmDeleteAll = false

    var body: some View {
        PageStack(own: standalone) {
            Form {
                SettingsGroup(title: "AI providers") {
                    ForEach(providers.cloudProviders) { p in
                        NavigationLink { ProviderDetailView(providerId: p.id) } label: {
                            SettingsLabel(p.name, "cloud", value: "\(p.models.count) models")
                        }
                    }
                    NavigationLink { AddProviderView() } label: { SettingsLabel("Add provider", "plus") }
                    NavigationLink { SpendingView() } label: {
                        SettingsLabel("Spending", "dollarsign.circle", value: SpendLedger.shared.entries.isEmpty ? nil : SpendLedger.money(SpendLedger.shared.monthTotal()))
                    }
                    NavigationLink { LeaderboardView() } label: { SettingsLabel("Model leaderboard", "trophy") }
                }
                SettingsGroup(title: "On your phone", note: "Tools let these models search the web, run code and use the browser. They take a few seconds longer to start.") {
                    NavigationLink { ModelListView() } label: {
                        SettingsLabel("Models", "iphone", value: providers.localModels.isEmpty ? nil : "\(providers.localModels.count)")
                    }
                    NavigationLink { OfflineLibraryView() } label: {
                        SettingsLabel("Offline library", "books.vertical", value: OfflineLibrary.shared.books.isEmpty ? nil : "\(OfflineLibrary.shared.books.count)")
                    }
                    Picker(selection: $qwenEffort) {
                        ForEach(QwenPrompt.efforts, id: \.self) { Text($0.capitalized).tag($0) }
                    } label: { SettingsLabel("Reasoning", "lightbulb") }
                    Toggle(isOn: $localTools) { SettingsLabel("Use tools", "slider.horizontal.3") }
                    Toggle(isOn: $showsDoubt) { SettingsLabel("Show what it wasn’t sure of", "questionmark.circle") }
                    Toggle(isOn: $readsAhead) { SettingsLabel("Start reading while I type", "text.viewfinder") }
                    Toggle(isOn: $answersAhead) { SettingsLabel("Answer follow-ups early", "bolt") }
                    NavigationLink { TonightView() } label: { SettingsLabel("Tonight", "moon") }
                    NavigationLink { StyleView() } label: { SettingsLabel("Your model", "pencil.line", value: MyStyle.shared.trained == nil ? nil : "Learned") }
                    SettingsLabel("Apple Intelligence", "apple.intelligence", value: AppleIntelligence.unavailableReason == nil ? "On" : "Off")
                }
                SettingsGroup(title: "What it can do", note: "Provider web search is used only when no app tools are on, and may cost extra.") {
                    NavigationLink { ToolsSettingsView() } label: { SettingsLabel("Tools", "wrench.and.screwdriver") }
                    NavigationLink { MCPSettingsView() } label: { SettingsLabel("MCP servers", "puzzlepiece.extension") }
                    NavigationLink { SSHHostsView() } label: { SettingsLabel("Computers", "desktopcomputer") }
                    NavigationLink { PCAgentsView() } label: { SettingsLabel("Coding agents", "hammer") }
                    NavigationLink { ShortcutsSettingsView() } label: { SettingsLabel("Shortcuts", "square.2.layers.3d") }
                    NavigationLink { RoutinesView() } label: { SettingsLabel("Routines", "alarm") }
                    NavigationLink { VoiceSettingsView() } label: { SettingsLabel("Voice", "waveform") }
                    NavigationLink { PhotoSearchView() } label: { SettingsLabel("Photo search", "photo.badge.magnifyingglass") }
                    NavigationLink { PrivacyShieldView() } label: { SettingsLabel("Privacy shield", "checkmark.shield") }
                    Toggle(isOn: $nativeSearch) { SettingsLabel("Provider web search", "globe") }
                }
                SettingsGroup(title: "Chats", note: "Reasoning only works with models that support it.") {
                    TextField("Instructions for every chat", text: $systemPrompt, axis: .vertical).lineLimit(1...8)
                    Picker(selection: $reasoning) {
                        Text("Model default").tag("default")
                        ForEach(ReasoningEffort.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0.rawValue) }
                    } label: { SettingsLabel("Cloud reasoning", "lightbulb") }
                    SettingsLabel("Default model", "star", value: ModelTitle.short(providers.label(providers.resolvedDefault())))
                    Toggle(isOn: $autoTitles) { SettingsLabel("Name chats", "textformat") }
                    Toggle(isOn: $liveActivity) { SettingsLabel("Lock Screen status", "lock.iphone") }
                }
                SettingsGroup(title: "App") {
                    NavigationLink { AppearanceView() } label: { SettingsLabel("Appearance", "circle.lefthalf.filled") }
                    NavigationLink { ImportChatsView() } label: { SettingsLabel("Import chats", "tray.and.arrow.down") }
                    NavigationLink { UpdatesView() } label: {
                        SettingsLabel("Updates", "arrow.down.app", value: AppUpdater.shared.update != nil && AppUpdater.shared.canInstallOTA ? "New" : nil)
                    }
                    Button(role: .destructive) { confirmDeleteAll = true } label: {
                        HStack(spacing: Theme.Space.m) {
                            Image(systemName: "trash").font(.system(size: 17)).frame(width: 26)
                            Text("Delete all chats")
                        }
                        .foregroundStyle(Theme.Palette.danger)
                    }
                }
                SettingsGroup(title: "Help", note: "Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") (\(Bundle.main.object(forInfoDictionaryKey: "FMGitSHA") as? String ?? "dev")). API keys stay in this iPhone's Keychain and go only to the provider they belong to.") {
                    NavigationLink { DiagnosticsView() } label: {
                        SettingsLabel("Diagnostics", "waveform.path.ecg",
                                      value: DiagnosticsCenter.shared.benchmarks.last.map { String(format: "%.1f tok/s", $0.decodeTokPerSec) })
                    }
                    NavigationLink { LogsView() } label: { SettingsLabel("Logs", "doc.text.magnifyingglass") }
                }
            }
            .settingsPage()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if standalone { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            }
            .confirmationDialog("Delete all chats?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button("Delete all", role: .destructive) { store.deleteAll() }
            }
        }
    }
}

struct AddProviderView: View {
    @Environment(ProviderStore.self) private var providers
    @Environment(\.dismiss) private var dismiss
    @State private var preset: ProviderPreset?

    var body: some View {
        List {
            Section {
                ForEach(ProviderPreset.all) { p in
                    Button { preset = p } label: {
                        HStack {
                            Text(p.name).foregroundStyle(.primary)
                            Spacer()
                            if providers.cloudProviders.contains(where: { $0.name == p.name }) {
                                Text("Added").font(.caption).foregroundStyle(.secondary)
                            }
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                }
            } footer: {
                Text("Most providers give you an API key in their web console. Usage is billed to your account with them.")
            }
        }
        .screenBackground()
        .navigationTitle("Add provider")
        .sheet(item: $preset) { p in
            NavigationStack { ProviderSetupView(preset: p, onDone: { dismiss() }) }
        }
    }
}

private struct ProviderSetupView: View {
    let preset: ProviderPreset
    let onDone: () -> Void
    @Environment(ProviderStore.self) private var providers
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var baseURL = ""
    @State private var key = ""
    @State private var testing = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                TextField("Base URL", text: $baseURL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                if preset.needsKey || preset.id == "local" {
                    SecureField(preset.needsKey ? "API key" : "API key (optional)", text: $key)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            } footer: {
                if let k = preset.keyURL, let url = URL(string: k) {
                    Link("Get a key at \(url.host() ?? k)", destination: url)
                }
            }
            if let error {
                Section { Text(error).foregroundStyle(.red).font(.callout) }
            }
            Section {
                Button {
                    Task { await save() }
                } label: {
                    HStack { Text("Connect"); if testing { Spacer(); ProgressView() } }
                }
                .disabled(testing || name.isEmpty || (preset.needsKey && key.isEmpty))
            } footer: {
                Text("Connect checks the key by loading the model list.")
            }
        }
        .navigationTitle(preset.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        .onAppear { name = preset.id == "local" ? "My server" : preset.name; baseURL = preset.baseURL }
    }

    private func save() async {
        testing = true
        defer { testing = false }
        error = nil
        var cfg = preset.makeConfig()
        cfg.name = name
        cfg.baseURL = baseURL.trimmingCharacters(in: .whitespaces)
        cfg.needsKey = preset.needsKey
        do {
            cfg.models = try await ModelLister.list(cfg, apiKey: key.isEmpty ? nil : key)
        } catch {
            self.error = "Couldn't load models: \(error.localizedDescription)"
            return
        }
        providers.add(cfg, apiKey: key.isEmpty ? nil : key)
        dismiss()
        onDone()
    }
}

struct ProviderDetailView: View {
    let providerId: UUID
    @Environment(ProviderStore.self) private var providers
    @Environment(\.dismiss) private var dismiss
    @State private var newKey = ""
    @State private var refreshing = false
    @State private var error: String?
    @State private var filter = ""

    var body: some View {
        if let p = providers.provider(providerId) {
            Form {
                Section("Account") {
                    TextField("Name", text: binding(p, \.name))
                    TextField("Base URL", text: binding(p, \.baseURL)).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField(providers.apiKey(p.id) == nil ? "API key" : "Replace API key (saved)", text: $newKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onSubmit { providers.setAPIKey(newKey, for: p.id); newKey = "" }
                    if !newKey.isEmpty { Button("Save key") { providers.setAPIKey(newKey, for: p.id); newKey = "" } }
                    Toggle("Show in model picker", isOn: binding(p, \.enabled))
                    if p.kind == .openAICompatible || p.kind == .gemini {
                        TextField("Image model (e.g. gpt-image-1)", text: Binding(get: { p.imageModel ?? "" },
                                                                                  set: { v in var c = p; c.imageModel = v.isEmpty ? nil : v; providers.update(c) }))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                }
                Section {
                    Button { Task { await refresh() } } label: {
                        HStack { Text("Reload model list"); if refreshing { Spacer(); ProgressView() } }
                    }
                    if let error { Text(error).foregroundStyle(.red).font(.callout) }
                    TextField("Filter", text: $filter).textInputAutocapitalization(.never)
                    ForEach(p.models.filter { filter.isEmpty || $0.localizedCaseInsensitiveContains(filter) }, id: \.self) { m in
                        Button {
                            var c = p
                            if c.favoriteModels.contains(m) { c.favoriteModels.removeAll { $0 == m } } else { c.favoriteModels.append(m) }
                            providers.update(c)
                        } label: {
                            HStack {
                                Text(m).foregroundStyle(.primary).font(.callout)
                                Spacer()
                                Image(systemName: p.favoriteModels.contains(m) ? "star.fill" : "star")
                                    .foregroundStyle(p.favoriteModels.contains(m) ? .yellow : .secondary)
                            }
                        }
                    }
                } header: { Text("Models (\(p.models.count))") } footer: { Text("Starred models are listed first in the picker.") }
                Section {
                    Button("Remove provider", role: .destructive) { providers.remove(p.id); dismiss() }
                }
            }
            .navigationTitle(p.name)
            .navigationBarTitleDisplayMode(.inline)
        } else {
            Text("Removed")
        }
    }

    private func binding<T>(_ p: ProviderConfig, _ kp: WritableKeyPath<ProviderConfig, T>) -> Binding<T> {
        Binding(get: { providers.provider(providerId)?[keyPath: kp] ?? p[keyPath: kp] },
                set: { v in if var c = providers.provider(providerId) { c[keyPath: kp] = v; providers.update(c) } })
    }

    private func refresh() async {
        refreshing = true
        error = nil
        do { try await providers.refreshModels(providerId) } catch { self.error = error.localizedDescription }
        refreshing = false
    }
}

struct ToolsSettingsView: View {
    @Environment(ToolRegistry.self) private var tools
    @Environment(ProviderStore.self) private var providers
    @AppStorage("hub.searchBackend") private var searchBackend = SearchBackend.duckduckgo.rawValue
    @AppStorage(ImageGen.sourceKey) private var imageSource = ""
    @State private var searchKey = ""
    @State private var githubToken = ""
    @State private var memories: [String] = MemoryStore.items
    @State private var memoryOn = MemoryStore.enabled

    var body: some View {
        Form {
            Section {
                ForEach(tools.builtinEntries) { e in
                    Toggle(isOn: Binding(get: { tools.isEnabled(e.id) }, set: { tools.setEnabled(e.id, $0) })) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.title)
                                Text(e.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: e.symbol) }
                    }
                }
            } footer: {
                Text("Models use these when a chat has Tools on (the + menu). On-device models use them too unless that is turned off in Settings. Code runs in a sandbox on this iPhone.")
            }
            Section {
                Toggle("Ask before the AI clicks or types", isOn: Binding(get: { BrowserSettings.askBeforeActions },
                                                                        set: { UserDefaults.standard.set($0, forKey: "hub.browserAsk") }))
            } header: { Text("Browser") } footer: {
                Text("The AI drives the Browser tab; you can watch it there. Websites you're signed into in the Browser tab are signed in for the AI too.")
            }
            Section("Web search") {
                Picker("Search with", selection: $searchBackend) {
                    ForEach(SearchBackend.allCases) { Text($0.title).tag($0.rawValue) }
                }
                if let b = SearchBackend(rawValue: searchBackend), b != .duckduckgo {
                    SecureField(Keychain.get(b.keyAccount) == nil ? "\(b.title) key" : "Replace key (saved)", text: $searchKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !searchKey.isEmpty {
                        Button("Save key") { Keychain.set(searchKey, for: b.keyAccount); searchKey = "" }
                    }
                }
            }
            Section {
                SecureField(GitHub.token == nil ? "Personal access token" : "Replace token (saved)", text: $githubToken)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if !githubToken.isEmpty {
                    Button("Save token") { Keychain.set(githubToken, for: GitHub.tokenAccount); githubToken = "" }
                }
                if GitHub.token != nil {
                    Button("Remove token", role: .destructive) { Keychain.set(nil, for: GitHub.tokenAccount); githubToken = "" }
                }
                Link("Create a token on GitHub", destination: URL(string: "https://github.com/settings/personal-access-tokens/new")!)
            } header: { Text("GitHub") } footer: {
                Text("Lets the AI download repositories into your workspace, push commits and open pull requests (it asks before pushing). A fine-grained token limited to the repositories you choose, with Contents and Pull requests set to Read and write, is enough. Public repositories can be downloaded without one.")
            }
            Section {
                Picker("Make images with", selection: Binding(get: { imageSource.isEmpty ? ImageGen.defaultSource(providers) : imageSource },
                                                              set: { imageSource = $0 })) {
                    Text("Image Playground (on device)").tag("apple")
                    ForEach(DiffusionCatalog.installed()) { m in
                        Text("\(m.name) (on this phone)").tag("local:" + m.id)
                    }
                    ForEach(ComfyPacks.all.filter(ComfyPacks.isInstalled)) { p in
                        Text("\(p.name) (on this phone)").tag("comfy:" + p.id)
                    }
                    ForEach(providers.cloudProviders.filter { $0.imageModel != nil }) { p in
                        Text("\(p.name) · \(p.imageModel ?? "")").tag(p.id.uuidString)
                    }
                    ForEach(ImageServers.all) { s in
                        Text(s.name).tag(s.source)
                    }
                }
                NavigationLink { ImageServersView() } label: { Text("Image servers on your computers") }
            } header: { Text("Images") } footer: {
                Text("Stable Diffusion models you download in the Create tab run on this phone. You can also set an image model on a provider (e.g. gpt-image-1 for OpenAI, gemini-2.5-flash-image for Gemini), or use Stable Diffusion WebUI or ComfyUI on your computer.")
            }
            Section {
                Toggle("Use memory", isOn: $memoryOn).onChange(of: memoryOn) { MemoryStore.enabled = memoryOn }
                ForEach(memories, id: \.self) { Text($0).font(.callout) }
                    .onDelete { idx in memories.remove(atOffsets: idx); MemoryStore.items = memories }
            } header: { Text("Memory") } footer: {
                Text("Facts the AI saved when you asked it to remember something. They're added to every chat. Swipe to delete.")
            }
        }
        .screenBackground()
        .navigationTitle("Tools")
        .onAppear { memories = MemoryStore.items }
    }
}

struct MCPSettingsView: View {
    @Environment(MCPStore.self) private var mcp
    @Environment(ToolRegistry.self) private var tools
    @State private var adding = false

    var body: some View {
        Form {
            Section {
                ForEach(mcp.servers) { s in
                    NavigationLink { MCPServerDetail(serverId: s.id) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name)
                            Text(mcp.status[s.id] ?? "Not connected").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }
                Button("Add server", systemImage: "plus") { adding = true }
            } footer: {
                Text("MCP servers give the AI more tools (GitHub, calendars, smart home, databases…). Use the server's Streamable HTTP URL, and a token if it needs one.")
            }
        }
        .screenBackground()
        .navigationTitle("MCP servers")
        .sheet(isPresented: $adding) { NavigationStack { MCPAddServerView() } }
        .refreshable { await mcp.connectAll() }
    }
}

private struct MCPAddServerView: View {
    @Environment(MCPStore.self) private var mcp
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = "https://"
    @State private var token = ""
    @State private var header = "Authorization"

    var body: some View {
        Form {
            TextField("Name", text: $name)
            TextField("URL", text: $url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Token (optional)", text: $token).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("Token header", text: $header).textInputAutocapitalization(.never).autocorrectionDisabled()
        }
        .navigationTitle("Add MCP server")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") {
                    let s = MCPServerConfig(name: name, url: url.trimmingCharacters(in: .whitespaces), authHeader: header.isEmpty ? "Authorization" : header)
                    Task { await mcp.add(s, token: token.isEmpty ? nil : token) }
                    dismiss()
                }
                .disabled(name.isEmpty || URL(string: url)?.host() == nil)
            }
        }
    }
}

private struct MCPServerDetail: View {
    let serverId: UUID
    @Environment(MCPStore.self) private var mcp
    @Environment(ToolRegistry.self) private var tools
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""

    var body: some View {
        if let s = mcp.servers.first(where: { $0.id == serverId }) {
            Form {
                Section {
                    LabeledContent("URL", value: s.url)
                    LabeledContent("Status", value: mcp.status[s.id] ?? "Not connected")
                    Toggle("On", isOn: Binding(get: { s.enabled }, set: { v in var c = s; c.enabled = v; Task { await mcp.update(c) } }))
                    Toggle("Ask before each use", isOn: Binding(get: { s.askBeforeUse }, set: { v in var c = s; c.askBeforeUse = v; Task { await mcp.update(c) } }))
                    SecureField(mcp.token(s.id) == nil ? "Token" : "Replace token (saved)", text: $token)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !token.isEmpty { Button("Save token") { let t = token; token = ""; Task { await mcp.setToken(t, for: s.id) } } }
                    Button("Reconnect") { Task { await mcp.connect(s.id) } }
                }
                Section("Tools") {
                    ForEach(tools.entries.filter { $0.group == s.name }) { e in
                        Toggle(isOn: Binding(get: { tools.isEnabled(e.id) }, set: { tools.setEnabled(e.id, $0) })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.title.components(separatedBy: ": ").last ?? e.title)
                                Text(e.detail).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                            }
                        }
                    }
                }
                Section { Button("Remove server", role: .destructive) { mcp.remove(s.id); dismiss() } }
            }
            .navigationTitle(s.name)
        }
    }
}
