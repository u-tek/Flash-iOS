/*
 * OwnRows.swift — what can be changed about an account of yours, its models, and a row that's
 * typed in. Accounts are added in AddSheet.swift.
 */

import SwiftUI
import HubKit

/// One line of an unfolded row: a name, and what you type for it. It's saved when you leave it.
struct TypedRow: View {
    let title: String
    let value: String
    var prompt = ""
    var keys: UIKeyboardType = .default
    var capitals = TextInputAutocapitalization.words
    let save: (String) -> Void
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: Theme.Space.l) {
            Text(title).foregroundStyle(Theme.Palette.text).layoutPriority(1)
            TextField(prompt, text: $text).multilineTextAlignment(.trailing).foregroundStyle(Theme.Palette.textSecondary)
                .keyboardType(keys).textInputAutocapitalization(keys == .default ? capitals : .never).autocorrectionDisabled()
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

/// What can be changed about an account.
struct AccountRows: View {
    let account: ProviderConfig
    let models: () -> Void
    var removed: () -> Void = {}
    @Environment(ProviderStore.self) private var providers

    var body: some View {
        Group {
            GoRow(title: "Models", value: account.favoriteModels.isEmpty ? nil : "\(account.favoriteModels.count) starred", action: models)
            ToggleRow(title: "Show in the list of models", isOn: Binding(get: { account.enabled }, set: { on in change { $0.enabled = on } }))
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
                        .frame(minHeight: Theme.Size.iconButton).contentShape(Rectangle())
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
