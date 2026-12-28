/*
 * OwnRows.swift — a computer or an account of yours as one row that unfolds: its name and
 * address, what it lets in, and what can be done with it. They're added in AddSheet.swift.
 */

import SwiftUI
import HubKit

/// One line of an unfolded row: a name, and what you type for it. It's saved when you leave it.
struct TypedRow: View {
    let title: String
    let value: String
    var prompt = ""
    var keys: UIKeyboardType = .default
    let save: (String) -> Void
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: Theme.Space.l) {
            Text(title).foregroundStyle(Theme.Palette.text).layoutPriority(1)
            TextField(prompt, text: $text).multilineTextAlignment(.trailing).foregroundStyle(Theme.Palette.textSecondary)
                .keyboardType(keys).textInputAutocapitalization(keys == .default ? .words : .never).autocorrectionDisabled()
                .focused($typing).submitLabel(.done)
        }
        .font(Theme.Typography.body)
        .padding(.horizontal, RowSpace.side).frame(minHeight: 48)
        .contentShape(Rectangle())
        .onTapGesture { typing = true }
        .onAppear { text = value }
        .onChange(of: value) { _, v in if !typing { text = v } }
        .onChange(of: typing) { _, on in if !on { done() } }
        .onDisappear(perform: done)
    }

    private func done() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t != value { save(t) }
    }
}

struct ComputerRow: View {
    let host: SSHHost
    let changed: () -> Void
    @Environment(AppRouter.self) private var router
    @State private var isLooking = false
    @State private var found: String?

    var body: some View {
        UnfoldRow(id: "computer.\(host.id.uuidString)", title: host.name, value: "\(host.user)@\(host.host)") {
            GoRow(title: "Console") { router.push(.console(host.id)) }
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
            Toggle("Use this iPhone’s key", isOn: Binding(get: { host.useKey }, set: { on in change { $0.useKey = on } }))
                .toggleStyle(InkSwitch()).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                .padding(.horizontal, RowSpace.side).frame(minHeight: 48)
            if !host.useKey { SecretField(prompt: "Password", account: host.passwordAccount).padding(.top, Theme.Space.s) }
            Button { find() } label: {
                RowLine(title: "Find servers again", value: found) { if isLooking { ProgressView() } }
            }
            .buttonStyle(RowStyle()).disabled(isLooking)
            if host.hostKey != nil { ActRow(title: "Forget its identity") { change { $0.hostKey = nil } } }
            ActRow(title: "Remove", danger: true, action: remove)
        }
    }

    private func change(_ how: (inout SSHHost) -> Void) {
        guard var h = SSHHosts.all.first(where: { $0.id == host.id }) else { return }   // it was removed
        how(&h)
        SSHHosts.update(h)
        changed()
    }

    private func find() {
        isLooking = true
        withAnimation(Theme.Motion.quick) { found = nil }
        Task {
            let all = await ComputerFinds.look(host)
            isLooking = false
            ComputerFinds.add(all)
            withAnimation(Theme.Motion.quick) { found = all.isEmpty ? "Nothing new" : nil }
            if !all.isEmpty {
                let changed = changed
                AskStage.shared.say(all.count == 1 ? "\(all[0].title) added" : "\(all.count) servers added") { ComputerFinds.remove(all); changed() }
                changed()
            }
        }
    }

    private func remove() {
        let gone = host, password = Keychain.get(host.passwordAccount), changed = changed
        withAnimation(Theme.Motion.pane) { SSHHosts.remove(gone.id); changed() }
        AskStage.shared.say("\(gone.name) removed") {
            Keychain.set(password, for: gone.passwordAccount)
            SSHHosts.update(gone)
            changed()
        }
    }
}

/// What can be changed about an account.
struct AccountRows: View {
    let account: ProviderConfig
    let models: () -> Void
    var removed: () -> Void = {}
    @Environment(ProviderStore.self) private var providers

    var body: some View {
        Group {
            GoRow(title: "Models", value: account.favoriteModels.isEmpty ? nil : "\(account.favoriteModels.count) starred", action: models)
            Toggle("Show in the list of models", isOn: Binding(get: { account.enabled }, set: { on in change { $0.enabled = on } }))
                .toggleStyle(InkSwitch()).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                .padding(.horizontal, RowSpace.side).frame(minHeight: 48)
            TypedRow(title: "Name", value: account.name) { n in if !n.isEmpty { change { $0.name = n } } }
            if !account.isPlan { TypedRow(title: "Address", value: account.baseURL, keys: .URL) { a in if let u = AddingThings.url(a) { change { $0.baseURL = u.absoluteString } } } }
            if !account.isPlan, account.kind == .openAICompatible || account.kind == .gemini {
                TypedRow(title: "Pictures with", value: account.imageModel ?? "", prompt: "None", keys: .asciiCapable) { m in change { $0.imageModel = m.isEmpty ? nil : m } }
            }
            if !account.isPlan { SecretField(prompt: "Key", account: account.id.uuidString).padding(.top, RowSpace.side) }
            ActRow(title: account.isPlan ? "Sign out" : "Remove", danger: true, action: remove)
        }
    }

    private func change(_ how: (inout ProviderConfig) -> Void) {
        guard var c = providers.provider(account.id) else { return }
        how(&c)
        providers.update(c)
    }

    private func remove() {
        let gone = account, key = providers.apiKey(account.id), picked = providers.defaultModel, providers = providers
        removed()
        withAnimation(Theme.Motion.pane) { providers.remove(gone.id) }
        AskStage.shared.say(gone.isPlan ? "Signed out of \(gone.name)" : "\(gone.name) removed") {
            withAnimation(Theme.Motion.pane) { providers.add(gone, apiKey: key) }
            if picked?.providerId == gone.id { providers.defaultModel = picked }
        }
    }
}

/// All of an account's models. The starred ones come first wherever you pick one.
struct AccountModels: View {
    let id: UUID
    @Environment(ProviderStore.self) private var providers
    @State private var query = ""
    @State private var wrong: String?
    @State private var isLoading = false

    var body: some View {
        if let p = providers.provider(id) {
            let all = p.models.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
            List {
                if let wrong { ErrorNotice(text: wrong).listRowSeparator(.hidden).pageRow() }
                ForEach(all, id: \.self) { m in
                    let on = p.favoriteModels.contains(m)
                    Button {
                        var c = p
                        if on { c.favoriteModels.removeAll { $0 == m } } else { c.favoriteModels.append(m) }
                        Feel.tick()
                        withAnimation(Theme.Motion.quick) { providers.update(c) }
                    } label: {
                        HStack(spacing: Theme.Space.m) {
                            Text(m).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).lineLimit(2)
                            Spacer(minLength: Theme.Space.m)
                            Image(systemName: on ? "star.fill" : "star").foregroundStyle(on ? Theme.Palette.text : Theme.Palette.textTertiary)
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .frame(minHeight: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .pageRow()
                }
            }
            .listStyle(.plain)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .screenBackground()
            .refreshable { await load() }
            .navigationTitle(p.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { Task { await load() } } label: { if isLoading { ProgressView() } else { Image(systemName: "arrow.clockwise") } }.accessibilityLabel("Load again")
                }
            }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do { try await providers.refreshModels(id); wrong = nil } catch { wrong = error.localizedDescription }
    }
}
