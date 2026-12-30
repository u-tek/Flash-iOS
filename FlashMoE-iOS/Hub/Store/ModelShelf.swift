/*
 * ModelShelf.swift — what the Models page lists: the models on this phone and the ones on
 * their way, the recommended ones, what's popular on Hugging Face and what a search finds
 * there. All formats this phone runs come as the same `ModelItem`. Also gets one and deletes
 * one (with a moment to undo it). The page is Hub/Views/ModelsPage.swift.
 */

import SwiftUI
import Observation
import HubKit
import Forge
import LocalEngines

struct ModelItem: Identifiable, Equatable {
    /// `left`: a folder of a model the app can't run any more, to be deleted
    enum Kind { case here(LocalModel), left(LocalModel), apple, pick(RecommendedModel), entry(CatalogEntry), found(HuggingFace.ModelInfo) }
    let kind: Kind
    /// what it's sorted, filtered and found by
    let listing: ModelListing
    let spec: ModelSpec?
    let fit: FitEstimate?

    var id: String { listing.id }
    var local: LocalModel? { if case .here(let m) = kind { m } else { nil } }
    /// What there is to delete.
    var folder: LocalModel? { if case .left(let m) = kind { m } else { local } }
    var isHere: Bool {
        switch kind {
        case .here, .apple: true
        default: false
        }
    }
    /// Its page on Hugging Face.
    var repo: String? {
        switch kind {
        case .here(let m): m.repo
        case .left, .apple: nil
        case .pick(let m): m.repo == ModelCatalog.qwen4RepoId ? nil : m.repo
        case .entry(let e): e.downloadBase == nil ? e.repoId : nil
        case .found(let m): m.id
        }
    }
    /// "GGUF, Q4_K_M"
    var format: String {
        let kept: String?
        switch kind {
        case .here(let m): kept = m.mainFile.flatMap(ModelFit.ggufQuant)
        case .pick(let m): kept = m.quant
        case .entry(let e): kept = e.quantization
        case .left, .apple, .found: kept = nil
        }
        return kept.map { "\(listing.format), \($0)" } ?? listing.format
    }

    static func == (a: ModelItem, b: ModelItem) -> Bool { a.listing == b.listing && a.fit == b.fit && a.isHere == b.isHere }

    // MARK: making one

    @MainActor init(_ m: LocalModel) {
        let pick = SuggestedModels.of(repo: m.repo, file: m.mainFile), big = SuggestedModels.bigName(m.key)
        let s = m.plainSpec, f = m.fit
        kind = .here(m); spec = s; fit = f
        // asked again for something better: that counts against it
        let again = 0.15 * Double(min(4, ModelRatings.shared.redos[m.name] ?? 0))
        listing = Self.listing(m.key, big ?? pick?.title ?? ModelTitle.short(m.name), owner: Self.owner(m.repo),
                               goodFor: big != nil ? SuggestedModels.biggestGoodFor : pick?.goodFor ?? [], vision: m.takesImages, bytes: m.sizeBytes, s, f,
                               wit: ModelWit.of(repo: m.repo, name: m.repo ?? m.name, spec: s) - again)
    }

    @MainActor init(left m: LocalModel) {
        kind = .left(m); spec = nil; fit = nil
        listing = ModelListing(id: m.key, name: ModelTitle.short(m.name), format: m.engine.label, bytes: Double(m.sizeBytes))
    }

    @MainActor init(_ m: RecommendedModel, on device: DeviceSpec) {
        let f = m.fit(on: device)
        kind = .pick(m); spec = m.spec; fit = f
        listing = Self.listing(m.id, m.name, owner: Self.owner(m.repo), goodFor: m.goodFor, vision: m.vision, bytes: m.bytes, m.spec, f,
                               wit: ModelWit.of(repo: m.repo, name: m.name, spec: m.spec))
    }

    @MainActor init(_ e: CatalogEntry, on device: DeviceSpec) {
        let s: ModelSpec
        if e.engine == .flashMoE || e.engine == .forge { s = SuggestedModels.spec(e) } else {
            let p = ModelFit.params(fromName: e.repoId)
            s = ModelSpec(runtime: e.engine, totalParams: p.total, activeParams: p.active, weightBytes: e.totalSizeBytes,
                          bitsPerWeight: ModelFit.bits(name: e.mainFile ?? e.repoId))
        }
        let f = ModelShelf.estimate(s, device)
        kind = .entry(e); spec = s; fit = f
        listing = Self.listing(e.id, ModelTitle.short(e.displayName), owner: Self.owner(e.repoId), goodFor: [], vision: e.vision == true,
                               bytes: e.totalSizeBytes, s, f, wit: ModelWit.of(repo: e.repoId, name: e.displayName, spec: s))
    }

    @MainActor init?(_ m: HuggingFace.ModelInfo, on device: DeviceSpec) {
        guard let s = m.spec else { return nil }
        let f = ModelShelf.estimate(s, device)
        kind = .found(m); spec = s; fit = f
        listing = Self.listing(HuggingFace.entryID(m.id), ModelTitle.short(m.id), owner: m.owner, goodFor: [], vision: m.vision,
                               bytes: ModelFit.weightBytes(s).map { UInt64($0) }, s, f,
                               wit: ModelWit.of(repo: m.id, name: m.id, spec: s, year: m.updated.flatMap { Int($0.prefix(4)) }))
    }

    private init(apple: ModelListing) { kind = .apple; listing = apple; spec = nil; fit = nil }

    static let apple = ModelItem(apple: ModelListing(id: "apple", name: "Apple Intelligence", goodFor: ["Short questions"], format: "Apple", runs: true, wit: 1.6))

    private static func owner(_ repo: String?) -> String? { repo?.split(separator: "/").first.map(String.init) }

    private static func listing(_ id: String, _ name: String, owner: String?, goodFor: [String], vision: Bool, bytes: UInt64?, _ s: ModelSpec, _ f: FitEstimate,
                                wit: Double) -> ModelListing {
        ModelListing(id: id, name: name, owner: owner, goodFor: goodFor, format: s.runtime.label, vision: vision, bytes: bytes.map { Double($0) },
                     speed: f.runs ? f.tokensPerSecond : nil, runs: f.verdict == .unknown ? nil : f.runs, wit: wit)
    }
}

@MainActor
@Observable
final class ModelShelf {
    static let shared = ModelShelf()

    /// On this phone, or on the way.
    private(set) var here: [ModelItem] = []
    /// Recommended, and not here yet.
    private(set) var offered: [ModelItem] = []
    /// What people download most on Hugging Face at the moment.
    private(set) var popular: [ModelItem] = []
    /// What the search found there.
    private(set) var found: [ModelItem] = []
    private(set) var searching = false
    private(set) var problem: String?
    private(set) var device = DeviceProfile.current

    @ObservationIgnored private var trending: [HuggingFace.ModelInfo] = []
    @ObservationIgnored private var results: [HuggingFace.ModelInfo] = []
    @ObservationIgnored private var options: [String: HuggingFace.Options] = [:]

    nonisolated static func estimate(_ s: ModelSpec, _ device: DeviceSpec) -> FitEstimate {
        ModelFit.estimate(s, on: device, calibration: ModelSpeeds.calibration(s.runtime))
    }

    // MARK: the lists

    func refresh(_ providers: ProviderStore) {
        let d = DeviceProfile.read()
        if d != device { device = d }
        let picks = SuggestedModels.groups(for: device).flatMap(\.models)
        let local = providers.localModels.filter { !leaving.contains($0.key) }
        var mine = local.map { ModelItem($0) } + providers.leftModels.filter { !leaving.contains($0.key) }.map { ModelItem(left: $0) }
        var seen = Set(mine.map(\.id))
        for e in ModelCatalog.all where Coming.of(e.id) != nil && seen.insert(e.id).inserted {
            mine.append(picks.first { $0.id == e.id }.map { ModelItem($0, on: device) } ?? ModelItem(e, on: device))
        }
        if AppleIntelligence.unavailableReason == nil, providers.appleModel != nil { mine.append(.apple) }
        var rest = picks.filter { seen.insert($0.id).inserted }.map { ModelItem($0, on: device) }
        rest += ModelCatalog.models.filter { seen.insert($0.id).inserted }.map { ModelItem($0, on: device) }
        if here != mine { here = mine }
        if offered != rest { offered = rest }
        sift()
    }

    /// What came from Hugging Face, without what's listed above it.
    private func sift() {
        let there = Set((here + offered).compactMap(\.repo))
        func new(_ all: [HuggingFace.ModelInfo]) -> [ModelItem] {
            var seen = there
            return all.filter { $0.chats && seen.insert($0.id).inserted }.compactMap { ModelItem($0, on: device) }
        }
        let p = new(trending).filter { $0.fit?.runs == true }, f = new(results)
        if p != popular { popular = p }
        if f != found { found = f }
    }

    /// The phone's bandwidth is measured once; then what's popular is asked for.
    func open(_ providers: ProviderStore) async {
        let log = DiagnosticsCenter.shared, began = Date()
        refresh(providers)
        log.log(String(format: "models page: %d here, %d offered, listed in %.0f ms", here.count, offered.count, Date().timeIntervalSince(began) * 1000))
        await providers.refreshLocalModels()
        await DeviceProfile.measureIfNeeded()
        refresh(providers)
        guard trending.isEmpty else { return }
        async let mlx = HuggingFace.search("", filter: .mlx, sort: "trendingScore", limit: 30)
        async let gguf = HuggingFace.search("", filter: .gguf, sort: "trendingScore", limit: 30)
        guard let (a, b) = try? await (mlx, gguf) else { return log.log("models page: no answer from Hugging Face") }
        trending = Self.mixed(a, b)
        sift()
        log.log("models page: \(popular.count) popular ones")
    }

    /// Hugging Face's answer to what's typed, in the formats a phone runs.
    func search(_ words: String) async {
        let q = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            results = []; problem = nil; searching = false
            sift()
            return
        }
        searching = true
        problem = nil
        do {
            let got: [HuggingFace.ModelInfo]
            if q.contains("huggingface.co/") || q.contains("hf.co/"), let repo = HuggingFace.repoId(q) {
                got = [HuggingFace.ModelInfo(id: repo, downloads: 0, likes: 0, updated: nil)]
            } else {
                async let mlx = HuggingFace.search(q, filter: .mlx, sort: "downloads", limit: 30)
                async let gguf = HuggingFace.search(q, filter: .gguf, sort: "downloads", limit: 30)
                let (a, b) = try await (mlx, gguf)
                got = Self.mixed(a, b)
            }
            guard !Task.isCancelled else { return }
            results = got
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            problem = Trouble.from(error)?.line ?? error.localizedDescription
        }
        searching = false
        sift()
    }

    private static func mixed(_ a: [HuggingFace.ModelInfo], _ b: [HuggingFace.ModelInfo]) -> [HuggingFace.ModelInfo] {
        zip(a, b).flatMap { [$0, $1] } + a.dropFirst(b.count) + b.dropFirst(a.count)
    }

    // MARK: getting one

    /// The files of a repo that this phone could run.
    func options(_ repo: String) async throws -> HuggingFace.Options {
        if let o = options[repo] { return o }
        let o = try await HuggingFace.options(repo, info: (results + trending).first { $0.id == repo })
        options[repo] = o
        return o
    }

    /// The largest that runs comfortably, else the largest that runs at all; never one that
    /// loses a lot of quality.
    func best(_ o: HuggingFace.Options) -> HuggingFace.Variant? {
        let fits = o.variants.filter { (ModelFit.quality($0.spec) ?? .good) >= .someLoss }.map { ($0, Self.estimate($0.spec, device)) }
        let comfy = fits.filter { $0.1.verdict == .great || $0.1.verdict == .good }
        return (comfy.isEmpty ? fits.filter { $0.1.runs } : comfy).max { $0.0.entry.totalSizeBytes < $1.0.entry.totalSizeBytes }?.0
    }

    /// Starts its download, or puts it in line; returns what went wrong.
    func get(_ item: ModelItem) async -> String? {
        switch item.kind {
        case .here, .left, .apple: return nil
        case .pick(let m): return await m.get()
        case .entry(let e): return get(e)
        case .found(let m):
            do {
                let o = try await options(m.id)
                guard let v = best(o) else { return o.problem ?? "None of its files run on this iPhone" }
                return get(v.entry)
            } catch { return Trouble.from(error)?.line ?? error.localizedDescription }
        }
    }

    func get(_ e: CatalogEntry) -> String? {
        if !ModelCatalog.models.contains(where: { $0.id == e.id }) { CustomModels.add(e) }
        DownloadManager.shared.startDownload(entry: e)
        return DownloadManager.shared.error
    }

    // MARK: deleting one

    struct Gone: Equatable {
        let key: String
        let path: String
        let word: String
        /// it was the model for new chats
        let wasDefault: ModelRef?
    }
    /// Just deleted: its files go when the word about it has gone.
    private(set) var gone: Gone?
    private(set) var leaving: Set<String> = []
    @ObservationIgnored private var wait: Task<Void, Never>?

    func delete(_ m: LocalModel, name: String) {
        remove()
        let providers = HubServices.shared.providers, ref = ModelRef(providerId: ProviderStore.onDeviceId, model: m.name)
        let was = providers.defaultModel == ref ? ref : nil
        leaving.insert(m.key)
        gone = Gone(key: m.key, path: m.path, word: "\(name) deleted, frees \(Bytes.text(m.sizeBytes))", wasDefault: was)
        if was != nil {
            let next = providers.localModels.first { $0.key != m.key && $0.fit.runs }.map { ModelRef(providerId: ProviderStore.onDeviceId, model: $0.name) }
            providers.defaultModel = next ?? (AppleIntelligence.unavailableReason == nil ? providers.appleModel : nil)
        }
        refresh(providers)
        wait = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { remove() }
        }
    }

    func undo() {
        guard let g = gone else { return }
        wait?.cancel()
        gone = nil
        leaving.remove(g.key)
        let providers = HubServices.shared.providers
        if let d = g.wasDefault { providers.defaultModel = d }
        refresh(providers)
    }

    /// Now for good.
    private func remove() {
        wait?.cancel()
        guard let g = gone else { return }
        gone = nil
        let s = HubServices.shared
        Task {
            if s.engine.loadedPath == g.path { s.engine.unloadModel() }
            if await MLXRunner.shared.loadedPath == g.path { await MLXRunner.shared.unload() }
            if await LlamaRunner.shared.loadedPath?.hasPrefix(g.path + "/") == true { await LlamaRunner.shared.unload() }
            if await LlamaRunner.reader.loadedPath?.hasPrefix(g.path + "/") == true { await LlamaRunner.reader.unload() }
            if LocalModelMarker.read(g.path)?.runtime == ModelRuntime.forge.rawValue { await ForgeRunner.shared.forget(URL(fileURLWithPath: g.path)) }
            try? FileManager.default.removeItem(atPath: g.path)
            CustomModels.remove(g.key)
            await s.providers.refreshLocalModels()
            leaving.remove(g.key)
            refresh(s.providers)
        }
    }

    // MARK: using one

    /// The big model takes a while to open: it does so as soon as it's picked, if nothing else is at work.
    func warm(_ m: LocalModel) {
        let s = HubServices.shared, engine = s.engine
        if m.engine == .forge, !s.runner.isRunning {
            Task { await ForgeProvider(model: m, engine: engine, effort: QwenPrompt.defaultEffort).readAhead(ChatRequest(model: m.name, messages: [])) }
            return
        }
        guard m.engine == .flashMoE, engine.loadedPath != m.path, engine.state != .loading, engine.state != .generating, !s.runner.isRunning else { return }
        let split = UserDefaults.standard.object(forKey: "cacheIOSplit") as? Int ?? 1
        Task {
            await OnDeviceRuntimes.unloadAll(except: .flashMoE, engine: engine)
            ModelActivity.shared.set(.loading, "Loading \(m.name)")
            // what goes wrong is in the engine's state, and is said when it's asked something
            try? await engine.loadModel(at: m.path, maxContext: ContextChoice.tokens(m), cacheIOSplit: split, verbose: false)
            LocalKVState.fingerprint = nil
            LocalKVState.ahead = nil
            if ModelActivity.shared.phase == .loading { ModelActivity.shared.set(nil) }
        }
    }
}

/// A model's download, as far as it is.
struct Coming: Equatable {
    /// nil: it waits behind another
    var status: DownloadStatus?
    var share: Double
    var line: String
    var isHeld: Bool { status == .paused || status == .failed }

    @MainActor static func of(_ id: String) -> Coming? {
        let d = DownloadManager.shared
        if let a = d.activeDownload, a.catalogId == id, a.status != .complete {
            let moves = a.status == .downloading
            let far = Bytes.progress(d.bytesDownloaded, of: d.totalBytes, perSecond: moves ? d.downloadSpeed : 0)
            return Coming(status: a.status, share: d.overallProgress,
                          line: moves ? far : a.status == .paused ? "Paused, \(far)" : d.lostConnection ? "Connection lost, \(far)" : a.errorMessage ?? "Stopped, \(far)")
        }
        return d.isQueued(id) ? Coming(status: nil, share: 0, line: "Waiting") : nil
    }

    @MainActor static func goOn(_ id: String) { if of(id)?.isHeld == true { DownloadManager.shared.resumeDownload() } else { DownloadManager.shared.pauseDownload() } }
    @MainActor static func stop(_ id: String) {
        let d = DownloadManager.shared
        if d.isQueued(id) { d.unqueue(id) } else if of(id) != nil { d.cancelDownload() }
    }
}
