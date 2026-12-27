/*
 * ModelBrowserView.swift — search Hugging Face for models this phone can run.
 *
 * One search request per query; each result is judged from what it returns
 * (format tags, parameter count, quantization) against this phone (DeviceProfile)
 * and gets a badge: runs well / runs / slow / tight / too big, with an estimated
 * speed (ModelFit). Opening a result lists its downloads (each GGUF quant, the
 * MLX folder, or the Flash-MoE layout) with exact sizes, and marks the best fit.
 * Layout and colours come from Theme / Components, so restyling happens there.
 */

import SwiftUI
import HubKit

struct ModelBrowserView: View {
    var onAdded: () -> Void = {}

    @State private var query = ""
    @State private var filter: HuggingFace.Filter = .all
    @State private var onlyRunnable = true
    @State private var results: [HuggingFace.ModelInfo] = []
    @State private var searching = false
    @State private var error: String?
    @State private var device = DeviceProfile.current
    @State private var token = HuggingFace.token ?? ""
    @State private var searchTask: Task<Void, Never>?

    @AppStorage("models.sort") private var sort = Sort.popular

    enum Sort: String, CaseIterable, Identifiable {
        case popular = "Popular", downloads = "Downloads", speed = "Tokens per second"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .popular: return "flame"
            case .downloads: return "arrow.down.circle"
            case .speed: return "speedometer"
            }
        }
    }

    private struct Row: Identifiable {
        var info: HuggingFace.ModelInfo
        var fit: FitEstimate?
        var id: String { info.id }
    }

    private var shown: [Row] {
        let all: [Row] = results.map { m in Row(info: m, fit: m.spec.map { estimate($0) }) }
        let rows: [Row] = all.filter { r in !onlyRunnable || r.fit?.runs == true || r.fit?.verdict == .unknown }
        guard sort == .speed else { return rows }
        // fastest on this phone first; what can't run, or has no known speed, goes last
        let ranked: [(row: Row, speed: Double)] = rows.map { r in
            guard let fit = r.fit, fit.runs, let speed = fit.tokensPerSecond else { return (r, -1) }
            return (r, speed)
        }
        let sorted = ranked.sorted { x, y in
            if x.speed != y.speed { return x.speed > y.speed }
            return x.row.info.downloads > y.row.info.downloads
        }
        return sorted.map(\.row)
    }

    private func estimate(_ spec: ModelSpec) -> FitEstimate {
        ModelFit.estimate(spec, on: device, calibration: ModelSpeeds.calibration(spec.runtime))
    }

    var body: some View {
        List {
            phoneSection

            if let repo = HuggingFace.repoId(query), query.contains("/") {
                SettingsGroup {
                    NavigationLink { ModelRepoView(repo: repo, info: nil, onAdded: onAdded) } label: {
                        Label("Open \(repo)", systemImage: "arrow.up.right.square")
                    }
                }
            }

            if let error {
                SettingsGroup { ErrorNotice(text: error) }
            }

            if query.isEmpty && filter == .all && sort == .popular {
                RecommendedModels(onAdded: onAdded)
            }

            resultsSection
            tokenSection
        }
        .settingsPage()
        .navigationTitle("Hugging Face")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                sortMenu
            }
        }
        .searchable(text: $query, prompt: "Search models, or paste a repo link")
        .onSubmit(of: .search) { runSearch() }
        .onChange(of: query) { _, q in
            if q.isEmpty { runSearch() }
        }
        .onChange(of: filter) { _, _ in runSearch() }
        .onChange(of: sort) { _, _ in runSearch() }
        .task {
            await DeviceProfile.measureIfNeeded()
            device = DeviceProfile.current
            if results.isEmpty { runSearch() }
        }
        .refreshable { device = DeviceProfile.current; runSearch() }
    }

    private var phoneSection: some View {
        SettingsGroup {
            Label(DeviceProfile.summary, systemImage: "iphone")
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.Palette.textSecondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Space.s) {
                    ForEach(HuggingFace.Filter.allCases) { f in
                        Button { filter = f } label: { Chip(text: f.rawValue, selected: filter == f) }
                            .buttonStyle(.plain)
                    }
                }
            }
            Toggle("Only models that run on this phone", isOn: $onlyRunnable)
                .font(Theme.Typography.secondary)
        }
    }

    private var resultsSection: some View {
        SettingsGroup(title: resultsTitle) {
            if searching && results.isEmpty {
                HStack { ProgressView(); Text("Searching…").foregroundStyle(Theme.Palette.textSecondary) }
            }
            ForEach(shown) { row in
                NavigationLink { ModelRepoView(repo: row.info.id, info: row.info, onAdded: onAdded) } label: {
                    ModelResultRow(model: row.info, fit: row.fit)
                }
            }
            if !searching && shown.isEmpty && error == nil {
                Text(results.isEmpty ? "No models found." : "None of these run on this phone.")
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
        }
    }

    private var resultsTitle: String {
        if sort == .speed { return "Fastest on this phone" }
        if !query.isEmpty { return "Results" }
        return sort == .downloads ? "Most downloaded" : "Popular right now"
    }

    private var tokenSection: some View {
        SettingsGroup(title: "Hugging Face token (optional)") {
            SecureField("hf_…", text: $token)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .onSubmit { saveToken() }
            Button("Save token") { saveToken() }.disabled(token == (HuggingFace.token ?? ""))
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort by", selection: $sort) {
                ForEach(Sort.allCases) { s in Label(s.rawValue, systemImage: s.symbol).tag(s) }
            }
        } label: { Image(systemName: "arrow.up.arrow.down") }
        .accessibilityLabel("Sort by")
    }

    private func saveToken() {
        Keychain.set(token.trimmingCharacters(in: .whitespacesAndNewlines), for: HuggingFace.tokenAccount)
    }

    private func runSearch() {
        searchTask?.cancel()
        let q = query, f = filter
        // the site can't sort by speed: get a longer list and put the fastest first here
        let by = sort == .popular && q.isEmpty ? "trendingScore" : "downloads"
        let limit = sort == .speed ? 100 : 40
        searchTask = Task {
            searching = true
            defer { searching = false }
            do {
                var r: [HuggingFace.ModelInfo]
                if q.isEmpty && f == .all {
                    // the formats a phone runs
                    async let mlx = HuggingFace.search("", filter: .mlx, sort: by, limit: limit)
                    async let gguf = HuggingFace.search("", filter: .gguf, sort: by, limit: limit)
                    let (a, b) = try await (mlx, gguf)
                    r = zip(a, b).flatMap { [$0, $1] } + a.dropFirst(b.count) + b.dropFirst(a.count)
                    var seen = Set<String>()
                    r = r.filter { seen.insert($0.id).inserted }
                } else {
                    r = try await HuggingFace.search(q, filter: f, sort: by, limit: limit)
                }
                if !Task.isCancelled { results = r.filter(\.chats); error = nil }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}

struct ModelResultRow: View {
    let model: HuggingFace.ModelInfo
    let fit: FitEstimate?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(model.name).font(Theme.Typography.body.weight(.medium)).lineLimit(1)
            Text("\(model.owner) · \(Self.count(model.downloads)) downloads")
                .font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
            HStack(spacing: Theme.Space.xs) {
                if let rt = model.runtime { TagPill(text: rt.label) }
                if let p = Self.paramsText(model) { TagPill(text: p) }
                if model.vision { TagPill(text: "Vision", symbol: "photo") }
                if let fit { FitBadge(fit: fit) } else { TagPill(text: "Not a phone format") }
            }
        }
        .padding(.vertical, Theme.Space.xxs)
    }

    static func paramsText(_ m: HuggingFace.ModelInfo) -> String? {
        let named = ModelFit.params(fromName: m.id)
        guard let total = m.params ?? named.total else { return nil }
        let t = billions(total)
        return named.active.map { "\(t)-A\(billions($0))" } ?? t
    }

    static func billions(_ p: Double) -> String {
        p >= 1e9 ? (p >= 10e9 ? "\(Int((p / 1e9).rounded()))B" : String(format: "%.1fB", p / 1e9).replacingOccurrences(of: ".0B", with: "B"))
            : "\(Int((p / 1e6).rounded()))M"
    }

    static func count(_ n: Int) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1e6) : n >= 1000 ? "\(n / 1000)K" : "\(n)"
    }
}

/// One repo: what can be downloaded from it, each with its badge.
struct ModelRepoView: View {
    let repo: String
    let info: HuggingFace.ModelInfo?
    var onAdded: () -> Void = {}

    @State private var options: HuggingFace.Options?
    @State private var error: String?
    @State private var added: Set<String> = []
    @State private var message: String?
    private let downloads = DownloadManager.shared

    private var device: DeviceSpec { DeviceProfile.current }

    private func estimate(_ v: HuggingFace.Variant) -> FitEstimate {
        ModelFit.estimate(v.spec, on: device, calibration: ModelSpeeds.calibration(v.spec.runtime))
    }

    /// The largest download that runs comfortably, else the largest that runs at all;
    /// never one that loses a lot of quality.
    private var best: String? {
        guard let vs = options?.variants else { return nil }
        let fits = vs.filter { (ModelFit.quality($0.spec) ?? .good) >= .someLoss }.map { ($0, estimate($0)) }
        let comfy = fits.filter { $0.1.verdict == .great || $0.1.verdict == .good }
        return (comfy.isEmpty ? fits.filter { $0.1.runs } : comfy)
            .max { $0.0.entry.totalSizeBytes < $1.0.entry.totalSizeBytes }?.0.id
    }

    var body: some View {
        List {
            SettingsGroup {
                if let info {
                    ModelResultRow(model: info, fit: info.spec.map { ModelFit.estimate($0, on: device) })
                }
                Link(destination: URL(string: "https://huggingface.co/\(repo)")!) {
                    Label("Model card on huggingface.co", systemImage: "safari")
                }
            }
            if let error { SettingsGroup { ErrorNotice(text: error) } }
            if let message { SettingsGroup { Text(message).foregroundStyle(Theme.Palette.textSecondary) } }
            if let o = options {
                if let p = o.problem { SettingsGroup { Label(p, systemImage: "info.circle").foregroundStyle(Theme.Palette.textSecondary) } }
                if !o.variants.isEmpty {
                    SettingsGroup(title: "Downloads") {
                        ForEach(o.variants) { v in variantRow(v) }
                    }
                }
            } else if error == nil {
                SettingsGroup { HStack { ProgressView(); Text("Reading the repo…").foregroundStyle(Theme.Palette.textSecondary) } }
            }
        }
        .settingsPage()
        .navigationTitle(repo.split(separator: "/").last.map(String.init) ?? repo)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { options = try await HuggingFace.options(repo, info: info) }
            catch { self.error = error.localizedDescription }
        }
    }

    @ViewBuilder private func variantRow(_ v: HuggingFace.Variant) -> some View {
        let fit = estimate(v)
        let isAdded = added.contains(v.id) || downloads.isModelDownloaded(v.entry.id)
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack {
                Text(v.title).font(Theme.Typography.body.weight(.medium))
                if v.id == best { TagPill(text: "Best for this phone", symbol: "star.fill") }
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: Int64(v.entry.totalSizeBytes), countStyle: .file))
                    .font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
            }
            if let q = ModelFit.quality(v.spec) {
                Text(q.label)
                    .font(Theme.Typography.tiny)
                    .foregroundStyle(q == .heavyLoss ? Theme.Palette.fitBad : q == .bigLoss ? Theme.Palette.fitWarn : .secondary)
            }
            HStack {
                FitBadge(fit: fit)
                if let ram = fit.ramBytes {
                    Text("needs \(String(format: "%.1f", Double(ram) / 1_073_741_824)) GB")
                        .font(Theme.Typography.tiny).foregroundStyle(Theme.Palette.textSecondary)
                }
                Spacer()
                Button(isAdded ? "Added" : "Download") { download(v) }
                    .buttonStyle(.prominent)
                    .controlSize(.small)
                    .disabled(isAdded || fit.verdict == .noDisk)
            }
        }
        .padding(.vertical, Theme.Space.xxs)
    }

    private func download(_ v: HuggingFace.Variant) {
        CustomModels.add(v.entry)
        added.insert(v.id)
        onAdded()
        let busy = downloads.activeDownload.map { $0.status == .downloading || $0.status == .paused } ?? false
        if busy {
            message = "Added to your downloads"
        } else {
            downloads.startDownload(entry: v.entry)
            message = downloads.error ?? "Downloading"
        }
    }
}
