/*
 * ModelPickerView.swift — choose the model: the ones on your phone (with how fast they run
 * here) and your cloud accounts'. A long account list starts with your starred models.
 */

import SwiftUI
import HubKit

struct ModelPickerView: View {
    @Binding var selection: ModelRef?
    @Environment(ProviderStore.self) private var providers
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    /// cloud accounts whose whole list is open
    @State private var open: Set<UUID> = []

    /// models shown per account before "Show all"
    private static let few = 5

    private var onPhone: [ProviderConfig] { providers.providers.filter { $0.enabled && ($0.kind == .onDevice || $0.kind == .appleIntelligence) } }
    private var cloud: [ProviderConfig] { providers.providers.filter { $0.enabled && $0.isCloud } }
    private var manyModels: Bool { cloud.reduce(0) { $0 + providers.models(for: $1).count } > 12 }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if manyModels { searchField }
                    let mine = onPhone.flatMap { p in filtered(providers.models(for: p)).map { ModelRef(providerId: p.id, model: $0) } }
                    if !mine.isEmpty {
                        title("On your phone")
                        ForEach(mine, id: \.self) { ref in
                            row(ref, detail: phoneLine(ref))
                            if selection == ref, let m = providers.localModels.first(where: { $0.name == ref.model }), providers.provider(ref.providerId)?.kind == .onDevice {
                                contextRow(m)
                            }
                        }
                    }
                    if !cloud.isEmpty { title("Cloud") }
                    ForEach(cloud) { p in
                        let all = ordered(p)
                        let shown = search.isEmpty && !open.contains(p.id) ? Array(all.prefix(max(Self.few, starred(p, all)))) : all
                        ForEach(shown, id: \.self) { m in row(ModelRef(providerId: p.id, model: m), detail: p.name) }
                        if shown.count < all.count {
                            link("Show all \(all.count) from \(p.name)", "chevron.down") { open.insert(p.id) }
                        } else if all.isEmpty, search.isEmpty {
                            Text("No models")
                                .font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                                .padding(.horizontal, Theme.Space.m).padding(.vertical, Theme.Space.s)
                        }
                    }
                    Hairline().padding(.vertical, Theme.Space.m).padding(.horizontal, Theme.Space.m)
                    NavigationLink { ModelListView() } label: { linkLabel("Get more models", "arrow.down.circle") }.buttonStyle(.press)
                    NavigationLink { AddProviderView() } label: { linkLabel("Add a cloud account", "plus") }.buttonStyle(.press)
                }
                .padding(.horizontal, Theme.Space.m)
                .padding(.bottom, Theme.Space.xxl)
                .readableWidth()
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                }
            }
            .task { await providers.refreshLocalModels() }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: rows

    private func title(_ s: String) -> some View {
        Text(s).font(Theme.Typography.heading).foregroundStyle(Theme.Palette.textSecondary)
            .padding(.horizontal, Theme.Space.m).padding(.top, Theme.Space.l).padding(.bottom, Theme.Space.s)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ ref: ModelRef, detail: String) -> some View {
        let on = selection == ref
        return Button {
            selection = ref
            dismiss()
        } label: {
            HStack(spacing: Theme.Space.m) {
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text(providers.label(ref)).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                    Text(detail).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if providers.takesImages(ref) { ImagesMark() }
                if providers.provider(ref.providerId)?.favoriteModels.contains(ref.model) == true {
                    Image(systemName: "star.fill").font(.system(size: 12)).foregroundStyle(Theme.Palette.textTertiary).accessibilityLabel("Starred")
                }
                if on { Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.Palette.text) }
            }
            .padding(.horizontal, Theme.Space.m).padding(.vertical, Theme.Space.s + 2)
            .background(on ? Theme.Palette.selected : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityAddTraits(on ? .isSelected : [])
        .contextMenu {
            Button(providers.defaultModel == ref ? "Default for new chats" : "Use for new chats", systemImage: providers.defaultModel == ref ? "checkmark" : "pin") {
                providers.defaultModel = ref
            }
        }
    }

    /// How long a chat the chosen model holds.
    private func contextRow(_ m: LocalModel) -> some View {
        HStack(spacing: Theme.Space.s) {
            Text("Context window").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
            Spacer(minLength: 0)
            ContextPicker(model: m) { Text("Context window") }.labelsHidden()
        }
        .padding(.leading, Theme.Space.m).frame(minHeight: 44)
        .id(m.path)
    }

    private func link(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { linkLabel(title, symbol) }.buttonStyle(.press)
    }

    private func linkLabel(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: symbol).font(.system(size: 15)).frame(width: 22)
            Text(title)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.Palette.text)
        .padding(.horizontal, Theme.Space.m).frame(minHeight: 46)
        .contentShape(Rectangle())
    }

    private var searchField: some View {
        HStack(spacing: Theme.Space.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.Palette.textSecondary)
            TextField("Search models", text: $search).autocorrectionDisabled().textInputAutocapitalization(.never)
        }
        .fieldStyle()
        .padding(.horizontal, Theme.Space.xs)
        .padding(.top, Theme.Space.s)
    }

    // MARK: lists

    private func filtered(_ models: [String]) -> [String] {
        search.isEmpty ? models : models.filter { $0.localizedCaseInsensitiveContains(search) }
    }

    /// Starred ones and the one in use first.
    private func ordered(_ p: ProviderConfig) -> [String] {
        let all = filtered(providers.models(for: p))
        let top = all.filter { isTop(p, $0) }
        return top.isEmpty ? all : top + all.filter { !isTop(p, $0) }
    }

    private func isTop(_ p: ProviderConfig, _ m: String) -> Bool {
        p.favoriteModels.contains(m) || selection == ModelRef(providerId: p.id, model: m)
    }

    private func starred(_ p: ProviderConfig, _ all: [String]) -> Int { all.filter { isTop(p, $0) }.count }

    /// "About 11 tok/s here": how a model on the phone runs.
    private func phoneLine(_ ref: ModelRef) -> String {
        if providers.provider(ref.providerId)?.kind == .appleIntelligence {
            return AppleIntelligence.unavailableReason ?? "Built in, no download"
        }
        guard let m = providers.localModels.first(where: { $0.name == ref.model }) else { return "On this iPhone" }
        let fit = m.fit
        var s = fit.title
        if fit.runs, let t = fit.tokensPerSecond { s = "\(fit.measured ? "" : "About ")\(ModelFit.formatSpeed(t)) tok/s here" }
        return s
    }
}
