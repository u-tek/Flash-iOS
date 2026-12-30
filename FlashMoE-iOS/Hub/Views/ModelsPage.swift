/*
 * ModelsPage.swift — every model in one list: on this iPhone, recommended, popular, and what a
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
                .environment(\.isModelsSheet, true)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                    }
                }
        }
    }
}

extension EnvironmentValues {
    /// The models are a sheet over another page: it goes when a page opens.
    @Entry var isModelsSheet = false
}

struct ModelsPage: View {
    private let selection: Binding<ModelRef?>?
    @Environment(ProviderStore.self) private var providers
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isModelsSheet) private var isSheet
    /// picked for a private chat
    @Environment(\.isSealed) private var isSealed
    @State private var query = ""
    @FocusState private var typing: Bool
    @State private var use = ModelUse.all
    /// the row that's unfolded
    @State private var open: String?
    /// the numbers are the PC's
    @State private var onPC = false
    /// the accounts, over this page when it's a sheet itself
    @State private var accountsOpen = false
    /// what is being added: an account, the PC
    @State private var adding: AddKind?
    /// lists that are open to the end: a group's title, or an account's id
    @State private var whole: Set<String> = []
    @State private var problems: [String: String] = [:]
    @State private var songProblem: String?
    @AppStorage("models.order") private var order = ModelOrder.fastest
    private let shelf = ModelShelf.shared
    private let downloads = DownloadManager.shared
    private let desk = SettingsDesk.shared
    private let pc = PCLink.shared

    init(selection: Binding<ModelRef?>? = nil) { self.selection = selection }

    /// What the lists are made anew for.
    private struct Key: Equatable {
        var here: [String]
        var active: String?
        var status: DownloadStatus?
        var queue: [String]
    }

    /// What every row is told, worked out once for all of them.
    private struct Facts {
        /// the model in use; while the PC is off, the phone's own stands in for it
        var using: ModelRef?
        /// the PC's, from the speed it measured with its own model
        var bandwidth: Double?
        /// the fastest in the list
        var top: Double = 1
    }

    private var facts: Facts {
        var f = Facts(using: picks ? pc.now(current) : current, bandwidth: bandwidth)
        f.top = max(1, (shelf.here + shelf.offered).compactMap { speed($0, f) }.max() ?? 1)
        return f
    }

    /// A download is done: it's in the list as a model of the phone's, and its square shows it.
    private func land(_ id: String) async {
        await providers.refreshLocalModels()
        shelf.refresh(providers)
        let name = ModelCatalog.all.first { $0.id == id }.map(ModelArrival.localName)
        Moment.shared.landed(providers.localModels.first { $0.key == id || $0.name == name }?.key ?? id)
    }

    private var picks: Bool { selection != nil }
    private var words: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let f = facts
        SettingsPage(title: "Models") {
            top
            mine(f)
            if !picks, words.isEmpty { songs }
            if picks { pcModel }
            if picks, !isSealed { accountModels }
            if words.isEmpty {
                group("Recommended", sorted(shelf.offered, f), f)
                group("Popular on Hugging Face", sorted(shelf.popular, f), f)
            } else {
                group("Hugging Face", sorted(shelf.offered, f) + sorted(shelf.found, f, byWords: false), f)
                if shelf.searching, shelf.found.isEmpty { StatusLine(text: "Searching", color: Theme.Palette.working).padding(.leading, Theme.Space.s) }
                if let p = shelf.problem { ErrorNotice(text: p).padding(.leading, Theme.Space.s) }
                if isBare(f) { Text("Nothing for “\(words)”").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).padding(.leading, Theme.Space.s) }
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
                .clearOfFold()
        }
        .task {
            DiagnosticsCenter.shared.doing("models page", "open")
            await shelf.open(providers)
        }
        .task { SongMaker.shared.refresh(); await pc.refresh() }
        .task(id: query) {
            if !words.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            if !Task.isCancelled { await shelf.search(query) }
        }
        .onChange(of: Key(here: (providers.localModels + providers.leftModels).map(\.key), active: downloads.activeDownload?.catalogId, status: downloads.activeDownload?.status,
                          queue: downloads.queue.map(\.id))) { was, now in
            shelf.refresh(providers)
            if let id = now.active, Moments.hasLanded(was: was.active == id && was.status != nil && was.status != .complete, isDone: now.status == .complete) {
                Task { await land(id) }
            }
        }
        .onChange(of: desk.target, initial: true) { lead(to: desk.target) }
        .onDisappear {
            DiagnosticsCenter.shared.doing("models page", nil)
            if !words.isEmpty { Task { await shelf.search("") } }
        }
        .adds($adding)
        .navigationDestination(isPresented: $accountsOpen) { AccountsPage() }
    }

    private func isBare(_ f: Facts) -> Bool {
        !shelf.searching && shelf.problem == nil && shelf.found.isEmpty && sorted(shelf.offered, f).isEmpty && sorted(shelf.here, f).isEmpty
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
                Menu {
                    Picker("Sort by", selection: $order) { ForEach(ModelOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                } label: {
                    HStack(spacing: Theme.Space.s) {
                        Text(order.rawValue)
                        Image(systemName: "arrow.up.arrow.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Palette.textSecondary)
                    }
                    .font(Theme.Typography.label).foregroundStyle(Theme.Palette.text)
                    .frame(width: 128, height: Theme.Size.seg)
                    .background(Theme.Palette.surface, in: Pill())
                    .contentShape(Pill())
                }
                .menuStyle(.button).buttonStyle(.press)
                .accessibilityLabel("Sorted by \(order.rawValue)")
            }
        }
    }

    // MARK: the models

    private func mine(_ f: Facts) -> some View {
        let all = sorted(shelf.here, f)
        return Group {
            if !all.isEmpty || words.isEmpty {
                RowGroup(title: "On this iPhone") {
                    ForEach(all) { row($0, f) }
                    if words.isEmpty { StorageLine(models: shelf.here.compactMap { m in m.folder.map { (id: m.id, bytes: $0.sizeBytes) } }, free: shelf.device.freeDiskBytes) }
                }
            }
        }
        .id("model.phone")
    }

    /// The one that makes songs, once it's here or on its way.
    @ViewBuilder private var songs: some View {
        if SongMaker.shared.hasModel || Coming.of(SongModel.id) != nil {
            RowGroup(title: "Songs") { SongModelRow(problem: $songProblem).padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.s) }
            if let songProblem { ErrorNotice(text: songProblem).padding(.leading, Theme.Space.s) }
        }
    }

    /// The first rows of a long list; the rest when it's asked for.
    private static let few = 10

    @ViewBuilder private func group(_ title: String, _ all: [ModelItem], _ f: Facts) -> some View {
        if !all.isEmpty {
            let isLong = all.count > Self.few + 2 && !whole.contains(title)
            RowGroup(title: title) {
                ForEach(isLong ? Array(all.prefix(Self.few)) : all) { row($0, f) }
                if isLong { ActRow(title: "All \(all.count)", symbol: "chevron.down") { withAnimation(Theme.Motion.grow) { _ = whole.insert(title) } } }
            }
        }
    }

    private func row(_ m: ModelItem, _ f: Facts) -> some View {
        ModelRow(item: m, isOpen: open == m.id, speed: speed(m, f), about: isAbout(m), top: f.top, isOn: isOn(m, f.using), picks: picks, onPC: onPC,
                 lanes: open == m.id ? lanes(m, f) : [], problem: problems[m.id],
                 unfold: { withAnimation(Theme.Motion.grow) { open = open == m.id ? nil : m.id } },
                 choose: { choose(m) },
                 get: { problems[m.id] = await shelf.get(m) },
                 delete: { if let l = m.folder { shelf.delete(l, name: m.listing.name) }; open = nil })
            .setting(m.local.map { "local.\($0.key)" } ?? (m.id == "apple" ? "model.apple" : "model.\(m.id)"))
    }

    /// The chips, the search and the order.
    private func sorted(_ items: [ModelItem], _ f: Facts, byWords: Bool = true) -> [ModelItem] {
        var by: [String: ModelItem] = [:], all: [ModelListing] = []
        for i in items where i.listing.uses.contains(use) && (!byWords || words.isEmpty || i.listing.matches(words)) {
            var l = i.listing
            if onPC { l.speed = speed(i, f); l.runs = nil }
            by[l.id] = i
            all.append(l)
        }
        return ModelListing.sorted(all, by: order).compactMap { by[$0.id] }
    }

    // MARK: how fast

    private var bandwidth: Double? { pc.pc.flatMap { p in p.speed.flatMap { ModelFit.bandwidth(of: p.model, writing: $0) } } }

    private func speed(_ m: ModelItem, _ f: Facts) -> Double? { onPC ? speedThere(m, f) : m.listing.speed }
    private func speedThere(_ m: ModelItem, _ f: Facts) -> Double? { f.bandwidth.flatMap { b in m.spec.flatMap { ModelFit.speed($0, at: b) } } }
    private func isAbout(_ m: ModelItem) -> Bool { onPC || m.fit?.measured != true }

    /// The phone next to the PC.
    private func lanes(_ m: ModelItem, _ f: Facts) -> [(name: String, speed: String)] {
        guard let there = speedThere(m, f), let name = pc.pc?.name else { return [] }
        var all: [(name: String, speed: String)] = []
        if let here = m.listing.speed { all.append((name: "On this iPhone", speed: "\(m.fit?.measured == true ? "" : "~")\(ModelFit.formatSpeed(here)) tok/s")) }
        all.append((name: name, speed: "~\(ModelFit.formatSpeed(there)) tok/s"))
        return all
    }

    // MARK: using one

    private var current: ModelRef? { selection?.wrappedValue ?? providers.defaultModel }

    private func ref(_ m: ModelItem) -> ModelRef? {
        m.local.map { ModelRef(providerId: ProviderStore.onDeviceId, model: $0.name) } ?? (m.isHere ? providers.appleModel : nil)
    }

    private func isOn(_ m: ModelItem, _ using: ModelRef?) -> Bool { ref(m).map { $0 == using } ?? false }

    private func choose(_ m: ModelItem) {
        guard let r = ref(m) else { return }
        if picks { pick(r) } else if isOn(m, current) { HubServices.shared.router.newChat() } else {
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
            let shown = words.isEmpty && !whole.contains(p.id.uuidString) ? Array(all.prefix(few)) : all
            if !shown.isEmpty {
                RowGroup(title: p.name) {
                    ForEach(shown, id: \.self) { m in
                        let r = ModelRef(providerId: p.id, model: m)
                        cloudRow(r, ModelTitle.short(providers.label(r)), WhereItGoes.answer(r, mode: .chat, focus: .web, tools: true, providers).price)
                    }
                    if shown.count < all.count {
                        ActRow(title: "All \(all.count)", symbol: "chevron.down") { withAnimation(Theme.Motion.grow) { _ = whole.insert(p.id.uuidString) } }
                    }
                }
            }
        }
    }

    private func cloudRow(_ r: ModelRef, _ name: String, _ detail: String?) -> some View {
        let on = current.map { $0 == r || pc.runs($0) && pc.runs(r) } ?? false, exam = ExamStore.shared.round(of: r)
        let line = [exam?.resultWithSpeed.map { "Won \($0)" }, detail].compactMap { $0 }.joined(separator: ", ")
        return HStack(spacing: 0) {
            PickRow(title: name, detail: line.isEmpty ? nil : line, isOn: on) { pick(r) }
            MoreMenu(of: name) { menu(r) }.padding(.trailing, Theme.Space.s)
        }
        .padding(.vertical, Theme.Space.xs)
        .contextMenu { menu(r) }
    }

    @ViewBuilder private func menu(_ r: ModelRef) -> some View {
        Button("Use for new chats", systemImage: providers.defaultModel == r ? "checkmark" : "pin") { providers.defaultModel = r }
        Button(SettingsDesk.name("model.exam"), systemImage: "checklist") { dismiss(); ExamStore.shared.open(r) }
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
            RowGroup(title: "Your PC") { PCRows(pair: { adding = .pair }, goes: !picks) }
            RowGroup(title: "Accounts") { AccountsRow { accountsOpen = true } }
            RowGroup {
                GoRow(title: SettingsDesk.name("model.exam")) {
                    if isSheet { dismiss() }
                    let router = HubServices.shared.router
                    if router.path.last != .exam { router.push(.exam) }
                }
                .setting("model.exam")
                if MemoryRoom.canGrow {
                    SwitchRow(id: "model.memory")
                    TimelineView(.periodic(from: .now, by: 3)) { _ in
                        RowLine(title: "Game Mode", value: gameMode)
                    }
                }
                SwitchRow(id: "model.cellular")
                if let why = AppleIntelligence.unavailableReason {
                    RowLine(title: SettingsDesk.name("model.apple"), value: "Off").setting("model.apple")
                    ErrorNotice(text: why).padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.s)
                }
            }
        }
    }

    /// Only iOS knows whether it's on; what it allows the app tells.
    private var gameMode: String {
        let gb = MemoryRoom.limit / 1_073_741_824
        return String(format: gb > 6.5 ? "On, %.1f GB" : "Off, %.1f GB", gb)
    }

    /// A model or a setting that was looked for: its row unfolds.
    private func lead(to id: String?) {
        guard let id else { return }
        if id.hasPrefix("local.") { open = String(id.dropFirst(6)) }
        if id == "model.context" { open = shelf.here.first { $0.local != nil }?.id ?? providers.localModels.first?.key }
    }
}

/// Leads to the accounts, with the logos of those there are.
private struct AccountsRow: View {
    let open: () -> Void
    @Environment(ProviderStore.self) private var providers

    var body: some View {
        let brands = providers.cloudProviders.filter { !PCLink.shared.isPC($0.id) }.compactMap { Brand.of($0.knownService) }
        Button(action: open) {
            RowLine(title: brands.isEmpty ? "Connect an account" : "Accounts") {
                HStack(spacing: -Theme.Space.s) { ForEach(Array(brands.prefix(5).enumerated()), id: \.offset) { _, b in BrandIcon(brand: b, size: 30) } }
                RowArrow()
            }
        }
        .buttonStyle(RowStyle())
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
                let landed = parts.firstIndex { $0.id == Moment.shared.model }
                HStack(spacing: 2) {
                    ForEach(Array(parts.enumerated()), id: \.element.id) { i, m in
                        Rectangle().fill(Theme.Palette.text.opacity([1, 0.62, 0.42, 0.3][min(i, 3)])).frame(width: part(m.bytes, all, width))
                    }
                    if coming > 0 { Rectangle().fill(Theme.Palette.working).frame(width: part(coming, all, width)) }
                    Rectangle().fill(Theme.Palette.surfaceStrong)
                }
                .clipShape(Pill())
                .overlay(alignment: .leading) {
                    if let landed {
                        let before = parts[..<landed].reduce(CGFloat(0)) { $0 + part($1.bytes, all, width) + 2 }
                        LandedPart().frame(width: part(parts[landed].bytes, all, width)).offset(x: before)
                            .transition(.opacity)
                    }
                }
            }
            .frame(height: 8)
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

    private func part(_ bytes: UInt64, _ all: Double, _ width: CGFloat) -> CGFloat { max(2, width * CGFloat(Double(bytes) / all)) }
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
                if isModel { router.open(.setting(.models), in: .settings) } else if id == LivelyModel.id { router.open(.setting(.voice), in: .settings) } else {
                    WidgetShelf.shared.side = id == SongModel.id ? .songs : .pictures
                    router.open(.create)
                }
            }
            .transition(.opacity)
        }
    }
}
