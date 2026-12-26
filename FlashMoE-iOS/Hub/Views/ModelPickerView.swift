/*
 * ModelPickerView.swift — choose the model: the ones on your phone (with how fast they run
 * here), your cloud accounts', and the recommended ones to download, by what they're for.
 * A long account list starts with your starred models.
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
    @State private var device = DeviceProfile.current
    @State private var problem: String?
    @State private var height: PresentationDetent = UIDemo.scene == "picks" || UIDemo.scene == "pick" ? .large : .medium
    @State private var demoPick = UIDemo.scene == "pick"
    private let downloads = DownloadManager.shared

    /// models shown per account before "Show all"
    private static let few = 5

    private var onPhone: [ProviderConfig] { providers.providers.filter { $0.enabled && ($0.kind == .onDevice || $0.kind == .appleIntelligence) } }
    private var cloud: [ProviderConfig] { providers.providers.filter { $0.enabled && $0.isCloud && !pc.isPC($0.id) } }
    private let pc = PCLink.shared
    /// With the PC switched off, the chat's model is the phone's that stands in for it.
    private var ticked: ModelRef? { pc.use ? selection : pc.now(selection) }
    /// The recommended ones that aren't on the phone yet.
    private var recommended: [RecommendedGroup] {
        SuggestedModels.groups(for: device).compactMap { g in
            let models = g.models.filter { m in
                m.stage != .here && (search.isEmpty || ([m.name, g.purpose.rawValue] + m.goodFor).contains { $0.localizedCaseInsensitiveContains(search) })
            }
            return models.isEmpty ? nil : RecommendedGroup(purpose: g.purpose, models: models)
        }
    }

    private var manyModels: Bool { cloud.reduce(0) { $0 + providers.models(for: $1).count } > 12 }

    var body: some View {
        NavigationStack {
            ScrollViewReader { page in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if manyModels { searchField }
                        if let ref = pc.ref, search.isEmpty {
                            title("Your PC")
                            PCSwitch().toggleStyle(InkSwitch()).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                                .padding(.horizontal, Theme.Space.m).padding(.vertical, Theme.Space.s)
                            PCSpeeds().padding(.horizontal, Theme.Space.m).padding(.vertical, Theme.Space.s)
                            if pc.use { row(ref, name: ref.model, detail: pcLine) }
                        }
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
                        recommendations
                        Hairline().padding(.vertical, Theme.Space.m).padding(.horizontal, Theme.Space.m)
                        NavigationLink { FindModelsView() } label: { linkLabel("Get more models", "arrow.down.circle") }.buttonStyle(.press)
                        NavigationLink { AddProviderView() } label: { linkLabel("Add a cloud account", "plus") }.buttonStyle(.press)
                    }
                    .padding(.horizontal, Theme.Space.m)
                    .padding(.bottom, Theme.Space.xxl)
                    .readableWidth()
                }
                .scrollDismissesKeyboard(.interactively)
                .task {
                    guard UIDemo.scene == "picks" else { return }
                    try? await Task.sleep(for: .seconds(1))
                    page.scrollTo("recommended", anchor: .top)
                }
            }
            .navigationDestination(isPresented: $demoPick) {
                if let m = SuggestedModels.all.first(where: { $0.title == "LFM3 1.7B" }) { ModelDetails(model: RecommendedModel(m)) }
            }
            .navigationTitle("Model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                }
            }
            .task { await providers.refreshLocalModels() }
            .task { await pc.refresh() }
            .task {
                await DeviceProfile.measureIfNeeded()
                device = DeviceProfile.current
            }
            .onChange(of: downloads.activeDownload?.status) { _, now in
                if now == .complete { Task { await providers.refreshLocalModels() } }
            }
        }
        .presentationDetents([.medium, .large], selection: $height)
    }

    // MARK: rows

    private func title(_ s: String) -> some View {
        Text(s).font(Theme.Typography.heading).foregroundStyle(Theme.Palette.textSecondary)
            .padding(.horizontal, Theme.Space.m).padding(.top, Theme.Space.l).padding(.bottom, Theme.Space.s)
            .accessibilityAddTraits(.isHeader)
    }

    /// Which one answers a chat with the PC's model now.
    private var pcLine: String {
        guard !pc.isOn else { return pc.pc?.name ?? "" }
        return pc.phone.map { "\(ModelTitle.short($0.model)) answers now" } ?? "Nothing on this phone to answer instead"
    }

    private func row(_ ref: ModelRef, name: String? = nil, detail: String) -> some View {
        let on = ticked.map { $0 == ref || pc.runs($0) && pc.runs(ref) } == true
        return Button {
            selection = ref
            dismiss()
        } label: {
            HStack(spacing: Theme.Space.m) {
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text(name ?? providers.label(ref)).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                    Text(detail).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if !pc.runs(ref), providers.takesImages(ref) { ImagesMark() }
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

    /// The recommended ones, by purpose.
    @ViewBuilder private var recommendations: some View {
        let groups = recommended
        if !groups.isEmpty {
            Hairline().padding(.top, Theme.Space.l).padding(.horizontal, Theme.Space.m)
            Text("Recommended").font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text)
                .padding(.horizontal, Theme.Space.m).padding(.top, Theme.Space.l)
                .accessibilityAddTraits(.isHeader)
                .id("recommended")
            if let problem { ErrorNotice(text: problem).padding(.horizontal, Theme.Space.m).padding(.top, Theme.Space.s) }
            ForEach(groups) { g in
                title(g.purpose.rawValue)
                ForEach(g.models) { pick($0) }
            }
        }
    }

    /// A recommended one: its details, and a button to download it.
    private func pick(_ m: RecommendedModel) -> some View {
        let fit = m.fit(on: device)
        return HStack(spacing: Theme.Space.m) {
            NavigationLink { ModelDetails(model: m) } label: {
                HStack(spacing: Theme.Space.m) {
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        Text(m.name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                        Text(m.goodFor.joined(separator: ", ")).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                        Text("\(m.size), \(speedLine(fit))").font(Theme.Typography.meta).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    if m.vision { ImagesMark() }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            GetModelButton(model: m, fit: fit, problem: $problem)
        }
        .padding(.leading, Theme.Space.m).padding(.trailing, Theme.Space.xs).padding(.vertical, Theme.Space.s + 2)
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
        return speedLine(m.fit)
    }

    private func speedLine(_ fit: FitEstimate) -> String {
        guard fit.runs, let t = fit.tokensPerSecond else { return fit.title }
        return "\(fit.measured ? "" : "About ")\(ModelFit.formatSpeed(t)) tok/s here"
    }
}
