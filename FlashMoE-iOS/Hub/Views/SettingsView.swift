/*
 * SettingsView.swift — Settings: a search that knows every setting, then the ones that are
 * changed often, right on their rows. The rest is on seven pages (SettingsPages), one step in.
 *
 * On the unfolded Duo this list is down the left and the page is beside it. What there is and
 * where it is: SettingsDesk and SettingsIndex. The rows: SettingsPieces.
 */

import SwiftUI
import HubKit

struct SettingsView: View {
    @Environment(\.roomForSources) private var beside

    var body: some View {
        if beside { ModelsPage() } else { SettingsPage(title: "Settings") { SettingsList() } }
    }
}

/// The list down the left of the unfolded Duo.
struct SettingsSide: View {
    /// Pages that need the width go without.
    static func shows(on path: [AppPage]) -> Bool {
        guard path.first == .settings else { return false }
        switch path.last {
        case .setting(.spending), .setting(.developer), .style, .pcScreen: return false
        default: return true
        }
    }

    var body: some View {
        ScrollView {
            SettingsList()
                .padding(.leading, Theme.Space.xxxl).padding(.trailing, Theme.Space.xl)
                .padding(.top, Theme.Space.s).padding(.bottom, Theme.Space.xxxl)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .modifier(LeadsToSetting())
        .safeAreaInset(edge: .top, spacing: 0) {
            Text("Settings").font(Theme.Typography.title).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, minHeight: Theme.Size.iconButton, alignment: .leading)
                .padding(.leading, Theme.Space.wideEdge).padding(.top, Theme.Space.xl).padding(.bottom, Theme.Space.s)
                .background { Backdrop().ignoresSafeArea() }
        }
        .modifier(SidePane(folds: false))
    }
}

// MARK: - the list

struct SettingsList: View {
    @Environment(ProviderStore.self) private var providers
    @Environment(ConversationStore.self) private var store
    @Environment(ToolRegistry.self) private var tools
    @Environment(AppRouter.self) private var router
    @Environment(\.roomForSources) private var beside
    @AppStorage(HubSettings.systemPromptKey) private var instructions = ""
    @Bindable private var desk = SettingsDesk.shared
    @State private var look = Appearance.shared
    @State private var updater = AppUpdater.shared
    @State private var thinking = Thinking.now
    @State private var pickingModel = false
    @State private var adding: AddKind?
    @State private var deletingAll = false
    @FocusState private var searching: Bool

    var body: some View {
        let looksFor = !desk.query.trimmingCharacters(in: .whitespaces).isEmpty
        VStack(alignment: .leading, spacing: Theme.Space.xxl) {
            SearchField(text: $desk.query, prompt: "Search settings", focus: $searching)
            if looksFor {
                FoundSettings().transition(.opacity)
            } else {
                Group { models; answers; abilities; app; developer }.transition(.opacity)
            }
        }
        .animation(Theme.Motion.quick, value: looksFor)
        .onAppear { thinking = Thinking.now }
        .onDisappear { desk.query = "" }
        .task { if providers.localModels.isEmpty { await providers.refreshLocalModels() } }
        .task { await updater.check() }
        .sheet(isPresented: $pickingModel) {
            ModelsSheet(selection: Binding(get: { providers.defaultModel }, set: { providers.defaultModel = $0 }))
        }
        .adds($adding)
        .confirmationDialog("Delete all chats?", isPresented: $deletingAll, titleVisibility: .visible) {
            Button("Delete all", role: .destructive) { store.deleteAll() }
        }
    }

    // MARK: models

    private var models: some View {
        let picked = providers.defaultModel ?? providers.resolvedDefault()
        let accounts = providers.cloudProviders.filter { !PCLink.shared.isPC($0.id) }.count
        return RowGroup(title: "Models") {
            UnfoldRow(id: "model.default", value: ModelTitle.short(providers.label(picked))) {
                ForEach(WhereItGoes.models(picked, providers), id: \.self) { m in
                    PickRow(title: ModelTitle.short(providers.label(m)), detail: place(m), dot: leaves(m) ? Theme.Glows.thinking.a : Theme.Palette.good, isOn: m == picked) {
                        providers.defaultModel = m
                    }
                }
                ActRow(title: "All models") { pickingModel = true }
            }
            SwitchRow(id: "model.auto")
            if AutoPick.shared.isOn, accounts > 0 { SwitchRow(id: "model.autoCloud").transition(.opacity) }
            SegRow(id: "model.thinking", all: Thinking.allCases.map { ($0, $0.name) }, picked: thinking) { thinking = $0; Thinking.now = $0 }
            page(.models, value: providers.localModels.isEmpty ? nil : "\(providers.localModels.count)")
            page(.accounts, value: accounts == 0 ? nil : "\(accounts)")
            page(.spending, value: SpendLedger.shared.entries.isEmpty ? nil : SpendLedger.money(SpendLedger.shared.monthTotal()))
        }
    }

    private func leaves(_ m: ModelRef) -> Bool { providers.provider(m.providerId)?.isCloud == true && !PCLink.shared.runs(m) }
    private func place(_ m: ModelRef) -> String {
        if PCLink.shared.runs(m) { return PCLink.shared.pc?.name ?? "PC" }
        return leaves(m) ? providers.provider(m.providerId)?.name ?? "" : "On this phone"
    }

    // MARK: answers

    private var answers: some View {
        RowGroup(title: "Answers") {
            UnfoldRow(id: "answers.instructions", value: instructions.isEmpty ? "None" : nil) {
                TextField("For every chat", text: $instructions, axis: .vertical).lineLimit(3...10)
                    .fieldStyle().padding(.horizontal, RowSpace.side).padding(.bottom, Theme.Space.m)
            }
            page(.voice, value: NaturalVoice.speaker(providers))
            SwitchRow(id: "answers.doubt")
            SwitchRow(id: "answers.words")
            SwitchRow(id: "answers.touch")
            SwitchRow(id: "answers.ahead")
            DarkSwitch()
                .font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.s)
                .frame(minHeight: RowSpace.height)
                .setting(AfterDark.setting)
        }
    }

    // MARK: what it can do

    private var abilities: some View {
        RowGroup(title: "Tools") {
            page(.tools, value: desk.isOn("tools.on") ? "\(tools.builtinEntries.filter { tools.isEnabled($0.id) }.count)" : "Off")
            page(.connections, value: PCLink.shared.pc?.name)
            page(.you)
            SwitchRow(id: "privacy")
        }
    }

    // MARK: the app

    private var app: some View {
        RowGroup(title: "App") {
            GoRow(title: SettingsDesk.name("app.profiles"), value: Skin.shared.profile?.name ?? "Standard") { router.push(.profiles) }.setting("app.profiles")
            if PCLink.shared.pc != nil { GoRow(title: SettingsDesk.name("app.changes")) { router.push(.changes) }.setting("app.changes") }
            SegRow(id: "look.scheme", beside: 210, all: [(.system, "Auto"), (.light, "Light"), (.dark, "Dark")], picked: look.scheme) { look.scheme = $0 }
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                Text(SettingsDesk.name("look.colour")).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                GlowSwatches().padding(.horizontal, -Theme.Space.s)
            }
            .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.l)
            .setting("look.colour")
            UnfoldRow(id: "text", title: "Text") {
                SegRow(id: "look.size", all: Appearance.TextSize.allCases.map { ($0, $0.short) }, picked: look.textSize) { look.textSize = $0 }
                SegRow(id: "look.font", all: Appearance.FontStyle.allCases.map { ($0, $0.name) }, picked: look.font) { look.font = $0 }
                SegRow(id: "look.messages", all: Appearance.MessageStyle.allCases.map { ($0, $0.name) }, picked: look.messageStyle) { look.messageStyle = $0 }
                SwitchRow(id: "look.compact")
                SwitchRow(id: "look.glow")
                ActRow(title: SettingsDesk.name("look.opening")) { router.home(); FirstLaunch.shared.again() }.setting("look.opening")
                ActRow(title: SettingsDesk.name("look.reset")) { withAnimation(Theme.Motion.quick) { look.reset() } }.setting("look.reset")
            }
            SwitchRow(id: "app.itself")
            SwitchRow(id: "app.touch")
            if !AppDesk.shared.commands.isEmpty {
                UnfoldRow(id: "app.own", value: "\(AppDesk.shared.commands.count)") { OwnCommands() }
            }
            SwitchRow(id: "app.lock")
            SwitchRow(id: QuizStore.remindKey)
            UnfoldRow(id: "app.chats", title: "Chats", value: "\(store.conversations.count)") {
                SwitchRow(id: "answers.names")
                GoRow(title: SettingsDesk.name("app.import")) { adding = .chats }.setting("app.import")
                ActRow(title: SettingsDesk.name("app.delete"), danger: true) { deletingAll = true }.setting("app.delete")
                    .disabled(store.conversations.isEmpty)
            }
            Updates()
        }
        .onChange(of: look.glowColour) { AppIcon.match(look.glowColour) }
    }

    private var developer: some View { RowGroup { page(.developer) } }

    // MARK: rows

    private func page(_ p: SettingEntry.Page, value: String? = nil) -> some View {
        let here = beside && (router.path.last == .setting(p) || p == .models && router.path == [.settings])
        return GoRow(title: p.name, value: value) {
            if beside { router.open(.setting(p), in: .settings) } else { router.push(.setting(p)) }
        }
        .background(Theme.Palette.selected.opacity(here ? 1 : 0))
        .accessibilityAddTraits(here ? .isSelected : [])
    }
}

/// What the search found. A switch is flipped right here; a name leads to where it is.
private struct FoundSettings: View {
    private let desk = SettingsDesk.shared

    var body: some View {
        let found = desk.results
        if found.isEmpty {
            Text("Nothing found").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                .frame(maxWidth: .infinity).padding(.top, Theme.Space.xxxl)
        } else {
            RowGroup {
                ForEach(found) { e in
                    HStack(spacing: 0) {
                        Button { desk.show(e) } label: {
                            HStack(spacing: Theme.Space.m) {
                                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                                    Text(e.name).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).lineLimit(2)
                                    Text(SettingsDesk.isInFront(e) ? "Settings" : e.page.name).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                                }
                                Spacer(minLength: Theme.Space.m)
                                if !e.control.flips { RowArrow() }
                            }
                            .padding(.leading, RowSpace.side).padding(.trailing, e.control.flips ? Theme.Space.m : RowSpace.side).padding(.vertical, Theme.Space.m)
                            .frame(minHeight: RowSpace.height + Theme.Space.s)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowStyle())
                        if e.id == AfterDark.setting {
                            DarkSwitch().labelsHidden().padding(.trailing, RowSpace.side)
                        } else if e.control.flips {
                            Toggle(e.name, isOn: Binding(get: { desk.isOn(e) }, set: { desk.set(e.id, $0) }))
                                .toggleStyle(InkSwitch()).labelsHidden()
                                .padding(.trailing, RowSpace.side)
                        }
                    }
                }
            }
            .animation(Theme.Motion.quick, value: found.map(\.id))
        }
    }
}

/// This build, and a newer one when there is one.
private struct Updates: View {
    @State private var updater = AppUpdater.shared

    var body: some View {
        UnfoldRow(id: "app.updates", value: updater.update != nil && updater.canInstallOTA ? "New" : build) {
            RowLine(title: "This build", value: "\(build), \(updater.currentSHA)")
            if let t = updater.buildTime { RowLine(title: "Made", value: t.formatted(date: .abbreviated, time: .shortened)) }
            if updater.canInstallOTA {
                if let u = updater.update {
                    ActRow(title: "Install \(u.tag)", symbol: "arrow.down.app") { updater.install(u) }
                } else {
                    ActRow(title: updater.checking ? "Checking" : updater.lastChecked == nil ? "Check now" : "Up to date, check again") { Task { await updater.check(force: true) } }
                        .disabled(updater.checking)
                }
                if let s = updater.sideload, let ipa = s.ipa {
                    ShareLink(item: ipa) { RowLine(title: "Share \(s.tag)") { Image(systemName: "square.and.arrow.up").foregroundStyle(Theme.Palette.textSecondary) } }.buttonStyle(RowStyle())
                }
            } else if let testFlight = URL(string: "itms-beta://") {
                Link(destination: testFlight) { RowLine(title: "Open TestFlight") { Image(systemName: "arrow.up.right").foregroundStyle(Theme.Palette.textSecondary) } }.buttonStyle(RowStyle())
            }
            if let e = updater.lastError { ErrorNotice(text: e).padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.m) }
        }
    }

    private var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?" }
}

/// Things the app was shown once, by the name it does them under.
private struct OwnCommands: View {
    @State private var desk = AppDesk.shared

    var body: some View {
        ForEach(desk.commands) { c in
            Button { desk.play(c) } label: {
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text(c.name).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                    Text(c.steps.map(desk.line).filter { !$0.isEmpty }.joined(separator: ", ")).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.m)
            }
            .buttonStyle(RowStyle())
            .contextMenu { Button("Forget", systemImage: "trash", role: .destructive) { withAnimation(Theme.Motion.quick) { desk.forget(c) } } }
        }
    }
}
