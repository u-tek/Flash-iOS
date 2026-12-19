/*
 * ModelPickerView.swift — choose the model for a chat: cloud accounts, the
 * on-device engine and Apple Intelligence.
 */

import SwiftUI
import HubKit

struct ModelPickerView: View {
    @Binding var selection: ModelRef?
    @Environment(ProviderStore.self) private var providers
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(providers.providers.filter(\.enabled)) { p in
                    let models = filtered(providers.models(for: p))
                    if !models.isEmpty || (search.isEmpty && p.kind != .appleIntelligence) {
                        Section {
                            if models.isEmpty {
                                emptyRow(p)
                            }
                            ForEach(models, id: \.self) { m in
                                row(p, m)
                            }
                            if p.kind == .onDevice && !models.isEmpty {
                                NavigationLink { ModelListView() } label: {
                                    Label("Download or manage on-device models", systemImage: "arrow.down.circle")
                                }
                            }
                        } header: {
                            HStack(spacing: Theme.Space.s) {
                                Image(systemName: icon(p.kind)).font(.caption)
                                Text(p.name).monoLabel()
                            }
                        } footer: {
                            if p.kind == .appleIntelligence, let why = AppleIntelligence.unavailableReason { Text(why) }
                            if p.kind == .onDevice { Text("Runs fully on this iPhone.") }
                        }
                    }
                }
                Section {
                    Button("Add an AI provider…", systemImage: "plus.circle") { showSettings = true }
                }
            }
            .screenBackground()
            .searchable(text: $search, prompt: "Search models")
            .navigationTitle("Model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $showSettings) { NavigationStack { AddProviderView() } }
            .task { await providers.refreshLocalModels() }
        }
    }

    private func filtered(_ models: [String]) -> [String] {
        search.isEmpty ? models : models.filter { $0.localizedCaseInsensitiveContains(search) }
    }

    @ViewBuilder
    private func emptyRow(_ p: ProviderConfig) -> some View {
        switch p.kind {
        case .onDevice:
            NavigationLink("Download an on-device model") { ModelListView() }
        default:
            Text("No models yet — open the provider in Settings to load its list.").foregroundStyle(.secondary).font(.callout)
        }
    }

    private func row(_ p: ProviderConfig, _ m: String) -> some View {
        let ref = ModelRef(providerId: p.id, model: m)
        return Button {
            selection = ref
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.kind == .appleIntelligence ? "Apple Intelligence" : m).font(Theme.Typography.rowTitle)
                        .foregroundStyle(Theme.Palette.text)
                    if p.favoriteModels.contains(m) { Text("Favorite").monoLabel(Theme.Palette.textTertiary) }
                    if p.kind == .onDevice, let local = providers.localModels.first(where: { $0.name == m }) {
                        HStack(spacing: Theme.Space.xs) {
                            TagPill(text: local.engine.label)
                            if local.vision { TagPill(text: "Vision", symbol: "photo") }
                            FitBadge(fit: local.fit)
                        }
                    }
                }
                Spacer()
                if selection == ref {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.Palette.accent)
                        .accessibilityLabel("Selected")
                }
            }
        }
        .swipeActions {
            Button(providers.defaultModel == ref ? "Default" : "Make default") { providers.defaultModel = ref }.tint(Theme.Palette.accent)
        }
    }

    private func icon(_ k: ProviderConfig.Kind) -> String {
        switch k {
        case .onDevice: return "iphone"
        case .appleIntelligence: return "apple.intelligence"
        case .anthropic, .gemini, .openAICompatible: return "cloud"
        }
    }
}
