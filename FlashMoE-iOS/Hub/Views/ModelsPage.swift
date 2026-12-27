/*
 * ModelsPage.swift — every model in one list: on this phone, recommended, popular, and what a
 * search finds on Hugging Face, with how fast each writes here (or on your PC). A row unfolds
 * to the rest of it. Under them the PC, the accounts and the settings about models. As a sheet
 * (`ModelsSheet`) it's also where a chat's model is picked. What's in the lists is
 * Hub/Store/ModelShelf.swift; the rows are ModelRows.swift.
 */

import SwiftUI
import HubKit

/// The page over a chat: what's picked goes to `selection`.
struct ModelsSheet: View {
    var selection: Binding<ModelRef?>?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ModelsPage(selection: selection)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                    }
                }
        }
    }
}

struct ModelsPage: View {
    private let selection: Binding<ModelRef?>?
    @Environment(ProviderStore.self) private var providers
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var typing: Bool
    @State private var use = ModelUse.all
    /// the row that's unfolded
    @State private var open: String?
    /// the numbers are the PC's
    @State private var onPC = false
    @State private var sheet: Sheet?
    /// accounts whose whole list is open
    @State private var whole: Set<UUID> = []
    @State private var problems: [String: String] = [:]
    @AppStorage("models.order") private var order = ModelOrder.fastest
    private let shelf = ModelShelf.shared
    private let downloads = DownloadManager.shared
    private let desk = SettingsDesk.shared
    private let pc = PCLink.shared

    init(selection: Binding<ModelRef?>? = nil) { self.selection = selection }

    private enum Sheet: Identifiable, Hashable {
        case add, account(UUID)
        var id: Self { self }
    }

    /// What the lists are made anew for.
    private struct Key: Equatable {
        var here: [String]
        var active: String?
        var status: DownloadStatus?
        var queue: [String]
    }

    private var picks: Bool { selection != nil }
    private var words: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        SettingsPage(title: "Models") {
            top
            mine
            if picks { pcModel; accountModels }
            if words.isEmpty {
                group("Recommended", sorted(shelf.offered))
                group("Popular on Hugging Face", sorted(shelf.popular))
            } else {
                group("Hugging Face", sorted(shelf.offered) + sorted(shelf.found, byWords: false))
                if shelf.searching, shelf.found.isEmpty { StatusLine(text: "Searching", color: Theme.Palette.working).padding(.leading, Theme.Space.s) }
                if let p = shelf.problem { ErrorNotice(text: p).padding(.leading, Theme.Space.s) }
                if isBare { Text("Nothing for “\(words)”").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).padding(.leading, Theme.Space.s) }
            }
            settings
        }
        .animation(Theme.Motion.pane, value: order)
        .animation(Theme.Motion.pane, value: use)
        .animation(Theme.Motion.pane, value: onPC)
        .animation(Theme.Motion.pane, value: shelf.here)
        .animation(Theme.Motion.pane, value: shelf.offered)
        .overlay(alignment: .bottom) {
            ZStack { if let g = shelf.gone { Toast(word: g.word) { shelf.undo() }.id(g.key) } }
                .padding(.bottom, Theme.Space.xxl)
                .animation(Theme.Motion.pop, value: shelf.gone)
        }
        .task { await shelf.open(providers) }
        .task { await pc.refresh() }
        .task(id: query) {
            if !words.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            if !Task.isCancelled { await shelf.search(query) }
        }
        .onChange(of: Key(here: providers.localModels.map(\.key), active: downloads.activeDownload?.catalogId, status: downloads.activeDownload?.status,
                          queue: downloads.queue.map(\.id))) { was, now in
            shelf.refresh(providers)
            if now.status == .complete, was.status != .complete { Task { await providers.refreshLocalModels() } }
        }
        .onChange(of: desk.target, initial: true) { lead(to: desk.target) }
        .onDisappear { if !words.isEmpty { Task { await shelf.search("") } } }
        .sheet(item: $sheet) { s in
            SettingsSheet {
                switch s {
                case .add: AddProviderView()
                case .account(let id): ProviderDetailView(providerId: id)
                }
            }
        }
    }

    private var isBare: Bool {
        !shelf.searching && shelf.problem == nil && shelf.found.isEmpty && sorted(shelf.offered).isEmpty && sorted(shelf.here).isEmpty
    }

    // MARK: the top

    private var top: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SearchField(text: $query, prompt: "Search Hugging Face", focus: $typing)
                .textInputAutocapitalization(.never)
                .animation(Theme.Motion.quick, value: typing)
                .setting("model.find")
            FilterRow(all: ModelUse.allCases, picked: $use) { $0.rawValue }
                .padding(.horizontal, -Theme.Space.page)
            HStack(spacing: Theme.Space.s + 2) {
                if let name = pc.pc?.name, bandwidth != nil {
                    Seg(all: [(value: false, name: "Phone"), (value: true, name: name)], picked: onPC) { onPC = $0 }
                } else { Spacer(minLength: 0) }
                Button { Feel.tick(); order = order.next } label: {
                    HStack(spacing: Theme.Space.s) {
                        Text(order.rawValue).id(order).transition(.push(from: .bottom).combined(with: .opacity))
                        Image(systemName: "arrow.up.arrow.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Palette.textSecondary)
                    }
                    .font(Theme.Typography.label).foregroundStyle(Theme.Palette.text)
                    .frame(width: 128, height: Theme.Size.seg)
                    .background(Theme.Palette.surface, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.press)
                .accessibilityLabel("Sorted by \(order.rawValue)")
            }
        }
    }

    // MARK: the models

    private var mine: some View {
        let all = sorted(shelf.here)
        return Group {
            if !all.isEmpty || words.isEmpty {
                RowGroup(title: "On this phone") {
                    ForEach(all) { row($0) }
                    if words.isEmpty { StorageLine(models: shelf.here.compactMap { m in m.local.map { (id: m.id, bytes: $0.sizeBytes) } }, free: shelf.device.freeDiskBytes) }
                }
            }
        }
        .id("model.phone")
    }

    @ViewBuilder private func group(_ title: String, _ all: [ModelItem]) -> some View {
        if !all.isEmpty { RowGroup(title: title) { ForEach(all) { row($0) } } }
    }

    private func row(_ m: ModelItem) -> some View {
        ModelRow(item: m, isOpen: open == m.id, speed: speed(m), about: isAbout(m), top: fastest, isOn: isOn(m), picks: picks, onPC: onPC,
                 lanes: open == m.id ? lanes(m) : [], problem: problems[m.id],
                 unfold: { withAnimation(Theme.Motion.grow) { open = open == m.id ? nil : m.id } },
                 choose: { choose(m) },
                 get: { problems[m.id] = await shelf.get(m) },
                 delete: { if let l = m.local { shelf.delete(l, name: m.listing.name) }; open = nil })
            .setting(m.local.map { "local.\($0.key)" } ?? (m.id == "apple" ? "model.apple" : "model.\(m.id)"))
    }

    /// The chips, the search and the order.
    private func sorted(_ items: [ModelItem], byWords: Bool = true) -> [ModelItem] {
        var by: [String: ModelItem] = [:], all: [ModelListing] = []
        for i in items where i.listing.uses.contains(use) && (!byWords || words.isEmpty || i.listing.matches(words)) {
            var l = i.listing
            if onPC { l.speed = speed(i); l.runs = nil }
            by[l.id] = i
            all.append(l)
        }
        return ModelListing.sorted(all, by: order).compactMap { by[$0.id] }
    }

    // MARK: how fast

    /// The PC's, from the speed it measured with its own model.
    private var bandwidth: Double? { pc.pc.flatMap { p in p.speed.flatMap { ModelFit.bandwidth(of: p.model, writing: $0) } } }

    private func speed(_ m: ModelItem) -> Double? { onPC ? speedThere(m) : m.listing.speed }
    private func speedThere(_ m: ModelItem) -> Double? { bandwidth.flatMap { b in m.spec.flatMap { ModelFit.speed($0, at: b) } } }
    private func isAbout(_ m: ModelItem) -> Bool { onPC || m.fit?.measured != true }
    private var fastest: Double { max(1, (shelf.here + shelf.offered).compactMap(speed).max() ?? 1) }

    /// The phone next to the PC, writing.
    private func lanes(_ m: ModelItem) -> [WritingLane] {
        var all: [WritingLane] = []
        if let s = m.listing.speed { all.append(WritingLane(symbol: "iphone", speed: s, about: m.fit?.measured != true)) }
        if let s = speedThere(m) { all.append(WritingLane(symbol: "desktopcomputer", speed: s, about: true)) }
        return all
    }

    // MARK: using one

    private var current: ModelRef? { selection?.wrappedValue ?? providers.defaultModel }

    private func ref(_ m: ModelItem) -> ModelRef? {
        m.local.map { ModelRef(providerId: ProviderStore.onDeviceId, model: $0.name) } ?? (m.isHere ? providers.appleModel : nil)
    }

    /// While the PC is off, the phone's own stands in for it.
    private func isOn(_ m: ModelItem) -> Bool { ref(m).map { $0 == (picks ? pc.now(current) : current) } ?? false }

    private func choose(_ m: ModelItem) {
        guard let r = ref(m) else { return }
        if picks { pick(r) } else if isOn(m) { HubServices.shared.router.newChat() } else {
            Feel.tick()
            withAnimation(Theme.Motion.quick) { providers.defaultModel = r }
            if let l = m.local { shelf.warm(l) }
        }
    }

    private func pick(_ r: ModelRef) {
        Feel.tick()
        selection?.wrappedValue = r
        dismiss()
    }

    // MARK: the PC and the accounts, to pick from

    @ViewBuilder private var pcModel: some View {
        if let r = pc.ref, pc.use, let p = pc.pc, words.isEmpty || p.model.localizedCaseInsensitiveContains(words) {
            RowGroup(title: p.name) {
                cloudRow(r, ModelTitle.short(p.model), pc.isOn ? p.speed.map { "\(ModelFit.formatSpeed($0)) tok/s" } : "Off")
            }
        }
    }

    private var accounts: [ProviderConfig] { providers.cloudProviders.filter { $0.enabled && !pc.isPC($0.id) } }

    private var accountModels: some View {
        ForEach(accounts) { p in
            let all = ordered(p), few = max(5, all.filter { isTop(p, $0) }.count)
            let shown = words.isEmpty && !whole.contains(p.id) ? Array(all.prefix(few)) : all
            if !shown.isEmpty {
                RowGroup(title: p.name) {
                    ForEach(shown, id: \.self) { m in
                        let r = ModelRef(providerId: p.id, model: m)
                        cloudRow(r, ModelTitle.short(providers.label(r)), WhereItGoes.answer(r, mode: .chat, focus: .web, tools: true, providers).price)
                    }
                    if shown.count < all.count {
                        ActRow(title: "All \(all.count)", symbol: "chevron.down") { withAnimation(Theme.Motion.grow) { _ = whole.insert(p.id) } }
                    }
                }
            }
        }
    }

    private func cloudRow(_ r: ModelRef, _ name: String, _ detail: String?) -> some View {
        let on = current.map { $0 == r || pc.runs($0) && pc.runs(r) } ?? false
        return PickRow(title: name, detail: detail, isOn: on) { pick(r) }
            .padding(.vertical, Theme.Space.xs)
            .contextMenu {
                Button("Use for new chats", systemImage: providers.defaultModel == r ? "checkmark" : "pin") { providers.defaultModel = r }
            }
    }

    /// Starred ones and the one in use first.
    private func ordered(_ p: ProviderConfig) -> [String] {
        let all = providers.models(for: p).filter { words.isEmpty || $0.localizedCaseInsensitiveContains(words) }
        return all.filter { isTop(p, $0) } + all.filter { !isTop(p, $0) }
    }

    private func isTop(_ p: ProviderConfig, _ m: String) -> Bool { p.favoriteModels.contains(m) || current == ModelRef(providerId: p.id, model: m) }

    // MARK: the settings

    @ViewBuilder private var settings: some View {
        if words.isEmpty {
            RowGroup(title: "Your PC") { PCRows() }
            RowGroup(title: "Accounts") {
                ForEach(providers.cloudProviders.filter { !pc.isPC($0.id) }) { p in
                    GoRow(title: p.name, value: p.models.count == 1 ? "1 model" : "\(p.models.count) models") { sheet = .account(p.id) }
                        .setting("account.\(p.id.uuidString)")
                }
                GoRow(title: SettingsDesk.name("account.add")) { sheet = .add }.setting("account.add")
            }
            .id("account.edit")
            RowGroup {
                SwitchRow(id: "model.cellular")
                if let why = AppleIntelligence.unavailableReason {
                    RowLine(title: SettingsDesk.name("model.apple"), value: "Off").setting("model.apple")
                    ErrorNotice(text: why).padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.s)
                }
                UnfoldRow(id: "model.token") { SecretField(prompt: "hf_…", account: HuggingFace.tokenAccount) }
            }
        }
    }

    /// A model or a setting that was looked for: its row unfolds.
    private func lead(to id: String?) {
        guard let id else { return }
        if id.hasPrefix("local.") { open = String(id.dropFirst(6)) }
        if id == "model.context" { open = shelf.here.first { $0.local != nil }?.id ?? providers.localModels.first?.key }
    }
}

/// How much of the phone the models take, and what's free.
private struct StorageLine: View {
    let models: [(id: String, bytes: UInt64)]
    let free: UInt64
    private let downloads = DownloadManager.shared

    var body: some View {
        let parts = models.sorted { $0.bytes > $1.bytes }
        let coming: UInt64 = downloads.activeDownload.map { $0.status == .complete ? 0 : downloads.bytesDownloaded } ?? 0
        let used = parts.reduce(coming) { $0 + $1.bytes }, all = Double(max(1, used + free))
        VStack(spacing: Theme.Space.m) {
            GeometryReader { g in
                let width = g.size.width
                HStack(spacing: 2) {
                    ForEach(Array(parts.enumerated()), id: \.element.id) { i, m in
                        Rectangle().fill(Theme.Palette.text.opacity([1, 0.62, 0.42, 0.3][min(i, 3)])).frame(width: max(2, width * CGFloat(Double(m.bytes) / all)))
                    }
                    if coming > 0 { Rectangle().fill(Theme.Palette.working).frame(width: max(2, width * CGFloat(Double(coming) / all))) }
                    Rectangle().fill(Theme.Palette.surfaceStrong)
                }
            }
            .frame(height: 8)
            .clipShape(Capsule())
            HStack {
                Text(Bytes.text(used)).fontWeight(.semibold).foregroundStyle(Theme.Palette.text)
                Spacer(minLength: Theme.Space.m)
                Text("\(Bytes.text(free)) free").foregroundStyle(Theme.Palette.textSecondary)
            }
            .font(Theme.Typography.line).monospacedDigit().contentTransition(.numericText())
        }
        .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.l)
        .accessibilityElement(children: .combine)
    }
}

/// What's coming down now, wherever work is listed: over the chats and on Home.
struct ComingRow: View {
    @Environment(AppRouter.self) private var router
    private let downloads = DownloadManager.shared

    var body: some View {
        if let id = downloads.activeDownload?.catalogId, let c = Coming.of(id) {
            let isModel = ModelCatalog.all.contains { $0.id == id }
            HomeRow(symbol: "arrow.down", title: downloads.activeName.map(ModelTitle.short) ?? "Download", line: c.line,
                    dot: c.status == .failed ? Theme.Palette.danger : nil, progress: c.share,
                    act: c.isHeld ? HomeRow.Act(word: "Go on", main: true) { downloads.resumeDownload() } : nil) {
                if isModel { router.open(.setting(.models), in: .settings) } else { router.open(.create) }
            }
            .transition(.opacity)
        }
    }
}
