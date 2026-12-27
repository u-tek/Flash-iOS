/*
 * AccountViews.swift — the accounts whose models you use: adding one, its key, its models.
 * Sheets over Settings → Models.
 */

import SwiftUI
import HubKit

struct AddProviderView: View {
    @Environment(ProviderStore.self) private var providers
    @Environment(\.dismiss) private var dismiss
    @State private var preset: ProviderPreset?

    var body: some View {
        List {
            SettingsGroup {
                ForEach(ProviderPreset.all) { p in
                    Button { preset = p } label: {
                        HStack {
                            Text(p.name).foregroundStyle(Theme.Palette.text)
                            Spacer()
                            if providers.cloudProviders.contains(where: { $0.name == p.name }) {
                                Text("Added").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                            }
                            Image(systemName: "chevron.right").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textTertiary)
                        }
                    }
                }
            }
        }
        .settingsPage()
        .navigationTitle("Add an account")
        .navigationBarTitleDisplayMode(.inline)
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
            }.groupRows()
            if let error {
                SettingsGroup { Text(error).font(Theme.Typography.secondary).foregroundStyle(Theme.Palette.danger) }
            }
            SettingsGroup {
                Button {
                    Task { await save() }
                } label: {
                    HStack { Text("Connect"); if testing { Spacer(); ProgressView() } }
                }
                .disabled(testing || name.isEmpty || (preset.needsKey && key.isEmpty))
            }
        }
        .settingsPage()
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
            try await ModelLister.refresh(&cfg, apiKey: key.isEmpty ? nil : key)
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
                SettingsGroup(title: "Account") {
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
                SettingsGroup(title: "Models (\(p.models.count))") {
                    Button { Task { await refresh() } } label: {
                        HStack { Text("Reload model list"); if refreshing { Spacer(); ProgressView() } }
                    }
                    if let error { Text(error).font(Theme.Typography.secondary).foregroundStyle(Theme.Palette.danger) }
                    TextField("Filter", text: $filter).textInputAutocapitalization(.never)
                    ForEach(p.models.filter { filter.isEmpty || $0.localizedCaseInsensitiveContains(filter) }, id: \.self) { m in
                        Button {
                            var c = p
                            if c.favoriteModels.contains(m) { c.favoriteModels.removeAll { $0 == m } } else { c.favoriteModels.append(m) }
                            providers.update(c)
                        } label: {
                            HStack {
                                Text(m).foregroundStyle(Theme.Palette.text).font(Theme.Typography.secondary)
                                Spacer()
                                Image(systemName: p.favoriteModels.contains(m) ? "star.fill" : "star")
                                    .foregroundStyle(p.favoriteModels.contains(m) ? Theme.Palette.text : Theme.Palette.textTertiary)
                            }
                        }
                    }
                }
                SettingsGroup {
                    Button("Remove account", role: .destructive) { providers.remove(p.id); dismiss() }
                }
            }
            .settingsPage()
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
