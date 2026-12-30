/*
 * SettingsView.swift — Settings: a search that knows every setting, and fifteen pages. On the open
 * phone the list is on the left half and the page on the right.
 *
 * What there is and where it is: SettingsDesk and SettingsIndex. The pages: SettingsPages. The
 * rows: SettingsPieces.
 */

import SwiftUI
import HubKit

struct SettingsView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.roomForSources) private var beside

    var body: some View {
        let isAlone = beside && router.path == [.settings]
        Group {
            if beside { ProfilesView() } else { SettingsPage(title: "Settings") { SettingsList() } }
        }
        // with the list on the left half, its first page is on the right one
        .task(id: isAlone) { if isAlone { router.swap(to: SettingsDesk.way(to: .profiles)) } }
    }
}

/// The left half of the open phone: the list of Settings, or your profiles.
struct SettingsSide: View {
    /// Pages that need the width go without.
    static func shows(on path: [AppPage]) -> Bool {
        guard path.first == .settings || path.first == .profiles else { return false }
        switch path.last {
        case .chat, .made, .pcScreen: return false
        default: return true
        }
    }

    @Environment(AppRouter.self) private var router
    /// which of the two it is, also while it goes
    @State private var place = HubServices.shared.router.path.first
    @State private var importing = false

    var body: some View {
        Group {
            if place == .profiles {
                pane(SettingEntry.Page.profiles.name) { ProfileGrid(hasMenus: true, importing: $importing) } more: { ProfilesMenu(importing: $importing).glassEffect(.regular.interactive(), in: Circle()) }
            } else {
                pane("Settings") { SettingsList() } more: { EmptyView() }.modifier(LeadsToSetting())
            }
        }
        .modifier(SidePane())
        .onChange(of: router.path.first) { _, p in if p == .settings || p == .profiles { place = p } }
    }

    private func pane<Page: View, More: View>(_ title: String, @ViewBuilder page: () -> Page, @ViewBuilder more: () -> More) -> some View {
        let more = more()
        return ScrollView {
            page()
                .padding(.leading, Theme.Space.xxxl).padding(.trailing, Theme.Space.xl)
                .padding(.top, Theme.Space.s).padding(.bottom, Theme.Space.xxxl)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Text(title).font(Theme.Typography.title).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                more
            }
            .frame(minHeight: Theme.Size.iconButton)
            .padding(.leading, Theme.Space.wideEdge).padding(.trailing, Theme.Space.xl).padding(.top, Theme.Space.xl).padding(.bottom, Theme.Space.s)
            .background { Backdrop().ignoresSafeArea() }
        }
    }
}

// MARK: - the list

struct SettingsList: View {
    @Environment(ProviderStore.self) private var providers
    @Environment(AppRouter.self) private var router
    @Environment(\.roomForSources) private var beside
    @Bindable private var desk = SettingsDesk.shared
    @FocusState private var searching: Bool

    var body: some View {
        let looksFor = !desk.query.trimmingCharacters(in: .whitespaces).isEmpty
        VStack(alignment: .leading, spacing: Theme.Space.xxl) {
            SearchField(text: $desk.query, prompt: "Search settings", focus: $searching)
            if looksFor {
                FoundSettings().transition(.opacity)
            } else {
                Group { first; answers; connections; privacy; app }.transition(.opacity)
            }
        }
        .animation(Theme.Motion.quick, value: looksFor)
        .onDisappear { desk.query = "" }
    }

    private var first: some View {
        RowGroup {
            way(to: .profiles) { ProfilesLine() }
            row(.look, Appearance.shared.scheme.name)
        }
    }

    private var answers: some View {
        RowGroup(title: "Answers") {
            row(.models, AutoPick.shared.isOn ? "Auto" : ModelTitle.short(providers.label(providers.defaultModel ?? providers.resolvedDefault())))
            row(.answers)
            row(.voice, NaturalVoice.speaker(providers))
        }
    }

    private var connections: some View {
        RowGroup(title: "Connections") {
            row(.computers, PCLink.shared.pc?.name)
            row(.tools)
        }
    }

    private var privacy: some View {
        RowGroup(title: "Privacy") {
            row(.shield, desk.isOn("privacy") ? "On" : "Off")
            row(.memory, "\(MemoryStore.shared.memories.all.count)")
            row(.sent)
        }
    }

    private var app: some View {
        RowGroup(title: "App") {
            row(.chats)
            row(.notifications)
            row(.books, "\(OfflineLibrary.shared.books.count)")
            row(.updates)
            row(.developer)
        }
    }

    private func row(_ p: SettingEntry.Page, _ value: String? = nil) -> some View {
        way(to: p) { RowLine(title: p.name, value: value) { RowArrow() } }
    }

    /// Opens a page: beside the list on the open phone, over it otherwise.
    private func way<Line: View>(to p: SettingEntry.Page, @ViewBuilder line: () -> Line) -> some View {
        let line = line(), page = SettingsDesk.way(to: p)[1]
        let isHere = beside && router.path.dropFirst().first == page
        return Button { if beside { router.open(page, in: .settings) } else { router.push(page) } } label: { line }
            .buttonStyle(RowStyle())
            .background(Theme.Palette.selected.opacity(isHere ? 1 : 0))
            .accessibilityAddTraits(isHere ? .isSelected : [])
    }
}

/// The one that's on, and how the first three look.
private struct ProfilesLine: View {
    private let shelf = ProfileShelf.shared

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text(SettingEntry.Page.profiles.name).font(Theme.Typography.rowTitle.weight(.semibold)).foregroundStyle(Theme.Palette.text)
                Text(shelf.current?.name ?? ProfileGrid.standard).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
            }
            Spacer(minLength: Theme.Space.s)
            HStack(spacing: -12) {
                face(nil)
                ForEach(shelf.all.prefix(2)) { face($0) }
            }
            RowArrow()
        }
        .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.m)
        .contentShape(Rectangle())
    }

    private func face(_ p: AppProfile?) -> some View {
        ProfileFace(profile: p, radius: 9).frame(width: 44, height: 62)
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
                                    if e.page.name != e.name { Text(e.page.name).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary) }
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
