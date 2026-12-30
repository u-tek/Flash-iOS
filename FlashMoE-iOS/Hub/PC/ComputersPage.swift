/*
 * ComputersPage.swift — Settings → Computers: your PC and what it does for the phone, then every
 * other computer that commands can run on. They're added in AddSheet.swift.
 */

import HubKit
import SwiftUI

struct ComputersPage: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.roomForSources) private var beside
    @State private var hosts = SSHHosts.all
    @State private var sheet: Sheet?
    @State private var adding: AddKind?
    @State private var removing: PCLink.PC?
    private let link = PCLink.shared
    private let help = PCHelp.shared

    private enum Sheet: Identifiable, Hashable {
        case pc, computer(UUID), agents(UUID)
        var id: Self { self }
    }

    /// The PC as a computer that commands can run on, when it has been added as one.
    private var pcHost: SSHHost? {
        guard let pc = link.pc else { return nil }
        return hosts.first { $0.host == pc.base.host() } ?? hosts.first { $0.name.caseInsensitiveCompare(pc.name) == .orderedSame }
    }

    var body: some View {
        SettingsPage(title: SettingEntry.Page.computers.name) {
            if let pc = link.pc { paired(pc) } else {
                RowGroup { PCRows(pair: { adding = .pair }) }
            }
            ForEach(hosts.filter { $0.id != pcHost?.id }) { h in
                ComputerGroup(name: h.name, id: "computer.\(h.id.uuidString)", state: nil, host: h) { commands(h) } more: {
                    Button("Name and address", systemImage: "pencil") { sheet = .computer(h.id) }
                    items(h)
                }
            }
            RowGroup {
                RowLine(title: SettingsDesk.name("connect.key")) { CopyKey().padding(.trailing, -Theme.Space.m) }.setting("connect.key")
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { adding = .computer } label: {
                    if beside { Label("Add", systemImage: "plus").labelStyle(.titleAndIcon) } else { Image(systemName: "plus") }
                }
                .accessibilityLabel("Add a computer")
            }
        }
        .task {
            await link.refresh()
            await ChangeDesk.shared.look()
        }
        .adds($adding, changed: reload)
        .asksToDelete($removing, "Remove", name: \.name) { _ in withAnimation(Theme.Motion.pane) { link.unpair() } }
        .sheet(item: $sheet, onDismiss: reload) { s in
            SettingsSheet {
                switch s {
                case .pc: PCDetails(host: pcHost, changed: reload)
                case .computer(let id):
                    if let h = hosts.first(where: { $0.id == id }) {
                        SettingsPage(title: h.name) { RowGroup { ComputerRows(host: h, changed: reload) } }
                    }
                case .agents(let id): PCAgentsView(host: id)
                }
            }
        }
    }

    // MARK: the PC

    private func paired(_ pc: PCLink.PC) -> some View {
        let videos = VideoMaker.shared.videos.count, running = ChangeDesk.shared.changes.filter(\.isBusy).count
        return ComputerGroup(name: pc.name, id: "model.pc.pair", state: state, host: nil) {
            PCRows(pair: {})
            commands(pcHost)
            GoRow(title: "Videos", value: videos == 0 ? nil : "\(videos)") { WidgetShelf.shared.side = .videos; router.open(.create) }
            GoRow(title: SettingsDesk.name("app.changes"), value: running == 0 ? nil : "\(running) running") { router.push(.changes) }.setting("app.changes")
        } more: {
            Button("Name and address", systemImage: "pencil") { sheet = .pc }
            ForEach(help.always, id: \.from) { a in
                Toggle("Calendar for \(a.from)", systemImage: "calendar", isOn: Binding(get: { true }, set: { _ in help.forget(a) }))
            }
            if let h = pcHost { find(h) }
            Divider()
            Button("Remove", systemImage: "trash", role: .destructive) { removing = pc }
        }
        .id("model.pc.asks")
    }

    private var state: String? {
        guard link.use, link.answers != false else { return "Off" }
        return link.thinks ? link.answers.map { _ in "On" } : "No model running"
    }

    // MARK: any of them

    /// One that wasn't added yet is asked for first.
    @ViewBuilder private func commands(_ h: SSHHost?) -> some View {
        GoRow(title: "Console") { if let h { router.push(.console(h.id)) } else { adding = .computer } }
        GoRow(title: SettingsDesk.name("connect.agents")) { if let h { sheet = .agents(h.id) } else { adding = .computer } }.setting("connect.agents")
    }

    @ViewBuilder private func items(_ h: SSHHost) -> some View {
        find(h)
        Divider()
        Button("Remove", systemImage: "trash", role: .destructive) { ComputerRows.remove(h, changed: reload) }
    }

    private func find(_ h: SSHHost) -> some View {
        Button("Find servers again", systemImage: "arrow.clockwise") {
            Task {
                let all = await ComputerFinds.look(h)
                ComputerFinds.add(all)
                AskStage.shared.say(all.isEmpty ? "Nothing new" : all.count == 1 ? "\(all[0].title) added" : "\(all.count) servers added", undo: all.isEmpty ? nil : { ComputerFinds.remove(all) })
            }
        }
    }

    private func reload() { withAnimation(Theme.Motion.pane) { hosts = SSHHosts.all } }
}

/// A computer: its name, whether it's on, what else can be done with it, and its rows.
private struct ComputerGroup<Rows: View, More: View>: View {
    let name: String
    /// where the search finds it
    let id: String
    /// "On", "Off"; nil: it isn't known yet
    let state: String?
    /// the one that's called to find that out
    let host: SSHHost?
    @ViewBuilder let rows: Rows
    @ViewBuilder let more: () -> More
    @State private var answers: Bool?

    var body: some View {
        let state = state ?? answers.map { $0 ? "On" : "Off" }
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(spacing: Theme.Space.s) {
                GroupTitle(name)
                Spacer(minLength: Theme.Space.s)
                if state == "On" { GlowDot(color: Theme.Palette.good) }
                if let state { Text(state).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
                MoreMenu(of: name, items: more)
            }
            .padding(.leading, Theme.Space.s)
            .setting(id)
            RowGroup { rows }
        }
        .task(id: host?.host) { if let host { answers = await host.answers() } }
    }
}

/// The PC's name, how fast it is, and how commands get in.
private struct PCDetails: View {
    let host: SSHHost?
    let changed: () -> Void
    @Environment(\.dismiss) private var dismiss
    private let link = PCLink.shared

    var body: some View {
        if let pc = link.pc {
            SettingsPage(title: pc.name) {
                RowGroup {
                    TypedRow(title: "Name", value: pc.name) { link.rename($0) }
                    RowLine(title: "Address", value: pc.base.host())
                    RowLine(title: "ComfyUI", value: pc.pictures ? "On" : "Off")
                    PCSpeeds()
                }
                if let host {
                    RowGroup(title: "Console") {
                        ComputerRows(host: host, changed: changed)
                        ActRow(title: "Remove", danger: true) { dismiss(); ComputerRows.remove(host, changed: changed) }
                    }
                }
            }
        }
    }
}

/// What can be changed about a computer.
private struct ComputerRows: View {
    let host: SSHHost
    let changed: () -> Void

    var body: some View {
        TypedRow(title: "Name", value: host.name) { n in if !n.isEmpty { change { $0.name = n } } }
        TypedRow(title: "Address", value: host.port == 22 ? host.host : "\(host.host):\(host.port)", keys: .URL) { a in
            guard let c = AddingThings.computer(a) else { return }
            change { h in
                if h.host != c.host { h.hostKey = nil }   // another computer
                h.host = c.host; h.port = c.port ?? 22
                if let u = c.user { h.user = u }
            }
        }
        TypedRow(title: "User", value: host.user, keys: .asciiCapable) { u in if !u.isEmpty { change { $0.user = u } } }
        ToggleRow(title: "Use this iPhone’s key", isOn: Binding(get: { host.useKey }, set: { on in change { $0.useKey = on } }))
        if !host.useKey { SecretField(prompt: "Password", account: host.passwordAccount).padding(.top, Theme.Space.s) }
        if host.hostKey != nil { ActRow(title: "Forget its identity") { change { $0.hostKey = nil } } }
    }

    private func change(_ how: (inout SSHHost) -> Void) {
        guard var h = SSHHosts.all.first(where: { $0.id == host.id }) else { return }   // it was removed
        how(&h)
        SSHHosts.update(h)
        changed()
    }

    static func remove(_ gone: SSHHost, changed: @escaping () -> Void) {
        let password = Keychain.get(gone.passwordAccount)
        SSHHosts.remove(gone.id)
        changed()
        AskStage.shared.say("\(gone.name) removed") {
            Keychain.set(password, for: gone.passwordAccount)
            SSHHosts.update(gone)
            changed()
        }
    }
}
