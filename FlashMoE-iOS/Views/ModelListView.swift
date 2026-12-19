/*
 * ModelListView.swift — Model discovery and loading
 *
 * Lists locally available models and allows downloading from HuggingFace.
 * For v1, supports loading models already present on device.
 */

import SwiftUI
import HubKit

// MARK: - Local Model Entry

struct LocalModel: Identifiable {
    let id = UUID()
    let name: String
    let path: String
    let sizeBytes: UInt64
    let hasTiered: Bool
    let has4bit: Bool
    let has2bit: Bool
    var engine: ModelRuntime = .flashMoE
    /// MLX / GGUF downloads: where it came from, the GGUF file to load, whether it reads images.
    var repo: String? = nil
    var mainFile: String? = nil
    var vision: Bool = false
    /// GGUF: the vision file (mmproj), if it reads images.
    var visionFile: String? = nil

    /// The folder's name: the key for measured speeds.
    var key: String { (path as NSString).lastPathComponent }

    var spec: ModelSpec {
        let named = ModelFit.params(fromName: repo ?? name)
        var weights = sizeBytes
        var resident: UInt64? = nil
        if engine == .flashMoE {
            let attrs = try? FileManager.default.attributesOfItem(atPath: (path as NSString).appendingPathComponent("model_weights.bin"))
            resident = (attrs?[.size] as? NSNumber)?.uint64Value
        }
        if engine == .gguf, let f = mainFile {
            let attrs = try? FileManager.default.attributesOfItem(atPath: (path as NSString).appendingPathComponent(f))
            weights = (attrs?[.size] as? NSNumber)?.uint64Value ?? sizeBytes
        }
        return ModelSpec(runtime: engine, totalParams: named.total, activeParams: named.active,
                         weightBytes: weights, residentBytes: resident,
                         contextTokens: engine == .flashMoE ? 8192 : 4096)
    }

    /// This model's badge on this phone.
    var fit: FitEstimate {
        let spec = spec
        return ModelFit.estimate(spec, on: DeviceProfile.current, calibration: ModelSpeeds.calibration(engine),
                                 measuredTPS: ModelSpeeds.measured(key), checkDisk: false)
    }

    var sizeMB: Double { Double(sizeBytes) / 1_048_576 }
    var sizeGB: Double { sizeMB / 1024 }
}

// MARK: - Model List View

struct ModelListView: View {
    @Environment(FlashMoEEngine.self) private var engine
    @State private var localModels: [LocalModel] = []
    @State private var isScanning = true
    @State private var loadError: String?
    @State private var selectedModel: LocalModel?
    @AppStorage("cacheIOSplit") private var cacheIOSplit: Int = 1
    @AppStorage("chatTemplateEnabled") private var chatTemplateEnabled: Bool = true
    @AppStorage(QwenPrompt.effortKey) private var reasoningEffort: String = QwenPrompt.defaultEffort
    @AppStorage("allowCellularDownload") private var allowCellularDownload: Bool = false
    @State private var catalog: [CatalogEntry] = ModelCatalog.all
    /// Whether each catalog model can be downloaded, by entry id (one small request each).
    @State private var repoStatus: [String: HuggingFace.RepoStatus] = [:]
    private let downloadManager = DownloadManager.shared

    var body: some View {
        List {
            Section {
                headerView
            }
            .listRowBackground(Color.clear)

            if isScanning {
                Section {
                    HStack {
                        ProgressView()
                        Text("Scanning for models...")
                            .foregroundStyle(.secondary)
                    }
                }
            } else if localModels.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No models found")
                            .font(.headline)
                        Text("Download a model below, or transfer one via Files.app.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            } else {
                Section("On Device") {
                    ForEach(localModels) { model in
                        ModelRow(model: model, isLoading: engine.state == .loading && selectedModel?.id == model.id)
                            .onTapGesture { if model.engine == .flashMoE { loadModel(model) } }
                            .swipeActions {
                                Button("Delete", role: .destructive) { deleteLocal(model) }
                            }
                    }
                }
            }

            // Download section
            Section {
                ForEach(catalog) { entry in
                    let hasActiveDownload = downloadManager.activeDownload?.catalogId == entry.id
                        && downloadManager.activeDownload?.status != .complete
                    ModelDownloadRow(
                        entry: entry,
                        downloadManager: downloadManager,
                        isDownloaded: !hasActiveDownload && downloadManager.isModelDownloaded(entry.id),
                        availability: repoStatus[entry.id] ?? .unknown
                    )
                    .swipeActions {
                        if entry.id.hasPrefix("hf-") && !hasActiveDownload {
                            Button("Remove", role: .destructive) {
                                CustomModels.remove(entry.id)
                                catalog = ModelCatalog.all
                            }
                        }
                    }
                }
                NavigationLink { ModelBrowserView(onAdded: { catalog = ModelCatalog.all }) } label: {
                    Label("Find on Hugging Face", systemImage: "magnifyingglass")
                }
            } header: {
                Text("Download from Hugging Face")
            } footer: {
                Text("Search Hugging Face for MLX, GGUF or Flash-MoE models; each shows whether it runs on this phone and about how fast. Swipe an added model to remove it from this list (downloaded files stay until you delete the model above).")
            }

            Section {
                Toggle("Allow downloads over cellular", isOn: $allowCellularDownload)
            } header: {
                Text("Downloads")
            } footer: {
                Text("Off = Wi-Fi only. Downloads resume after interruptions and app restarts; keep the app open for best speed.")
            }

            Section("I/O Settings") {
                Picker("Expert I/O Fanout", selection: $cacheIOSplit) {
                    Text("Off (single pread)").tag(1)
                    Text("2 chunks").tag(2)
                    Text("4 chunks").tag(4)
                    Text("8 chunks").tag(8)
                }
                .pickerStyle(.menu)
                if cacheIOSplit > 1 {
                    Text("Splits each expert read into \(cacheIOSplit) page-aligned chunks for parallel SSD reads. Reload model to apply.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Chat Settings") {
                Toggle("Chat Template", isOn: $chatTemplateEnabled)
                Text("Wraps prompts in Qwen chat format (<|im_start|>). Disable for smoke test models or raw text mode.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Qwen4 reasoning effort", selection: $reasoningEffort) {
                    ForEach(QwenPrompt.efforts, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                Text("Qwen4 only. \"off\" answers directly; higher settings think longer before answering.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let error = downloadManager.error,
               downloadManager.activeDownload == nil {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .font(.caption)
                }
            }

            if case .error(let msg) = engine.state {
                Section {
                    Label(msg, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .font(.caption)
                }
            }
        }
        .screenBackground()
        .navigationTitle("Flash-MoE")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                DiagnosticsButton()
            }
        }
        .onAppear { scanForModels(); catalog = ModelCatalog.all }
        .task(id: catalog.map(\.id)) { await checkRepos() }
        .refreshable { scanForModels(); repoStatus = [:]; await checkRepos() }
        .onChange(of: downloadManager.activeDownload?.status) { _, newStatus in
            if newStatus == .complete {
                scanForModels()
            }
        }
    }

    private var headerView: some View {
        VStack(spacing: 8) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 48))
                .foregroundStyle(.orange)
            Text("Flash-MoE")
                .font(.largeTitle.bold())
            Text("Run massive MoE models on iPhone")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical)
    }

    /// Ask once per catalog model whether it can be downloaded, so a model that isn't
    /// uploaded yet says so instead of failing with an HTTP error.
    private func checkRepos() async {
        let entries = catalog.filter { repoStatus[$0.id] == nil || repoStatus[$0.id] == .unknown }
        await withTaskGroup(of: (String, HuggingFace.RepoStatus).self) { group in
            for entry in entries { group.addTask { (entry.id, await HuggingFace.availability(of: entry)) } }
            for await (id, status) in group { repoStatus[id] = status }
        }
    }

    private func scanForModels() {
        isScanning = true
        localModels = []

        Task {
            let models = await ModelScanner.scanLocalModels()
            await MainActor.run {
                localModels = models
                isScanning = false
            }
        }
    }

    private func deleteLocal(_ model: LocalModel) {
        if engine.loadedPath == model.path { engine.unloadModel() }
        Task { @MainActor in
            await OnDeviceRuntimes.unloadAll()
            try? FileManager.default.removeItem(atPath: model.path)
            localModels.removeAll { $0.path == model.path }
        }
    }

    private func loadModel(_ model: LocalModel) {
        guard engine.state != .loading && engine.state != .generating else { return }
        selectedModel = model

        Task {
            do {
                try await engine.loadModel(
                    at: model.path,
                    maxContext: 4096,
                    useTiered: model.hasTiered,
                    use2bit: model.has2bit && !model.hasTiered && !model.has4bit,
                    cacheIOSplit: cacheIOSplit,
                    verbose: true
                )
            } catch {
                // Error state is set by the engine
            }
        }
    }
}

// MARK: - Model Row

struct ModelRow: View {
    let model: LocalModel
    let isLoading: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.name)
                    .font(.headline)

                HStack(spacing: 8) {
                    if model.engine != .flashMoE {
                        QuantBadge(text: model.engine.label, color: .purple)
                    }
                    if model.vision {
                        QuantBadge(text: "Vision", color: .teal)
                    }
                    if model.hasTiered {
                        QuantBadge(text: "Tiered", color: .green)
                    } else if model.has4bit {
                        QuantBadge(text: "4-bit", color: .blue)
                    } else if model.has2bit {
                        QuantBadge(text: "2-bit", color: .orange)
                    }

                    Text(String(format: "%.1f GB", model.sizeGB))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                FitBadge(fit: model.fit)
                if model.engine != .flashMoE {
                    Text("Pick it from the model menu in any chat.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if isLoading {
                ProgressView()
            } else {
                Image(systemName: "chevron.right")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

struct QuantBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.bold())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }
}

// MARK: - Model Scanner

enum ModelScanner {
    /// Scan common locations for Flash-MoE model directories
    static func scanLocalModels() async -> [LocalModel] {
        var models: [LocalModel] = []
        let fm = FileManager.default

        // Scan app Documents directory
        if let docsDir = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            await scanDirectory(docsDir.path, into: &models)
        }

        // Note: App Groups container removed — no entitlement configured.
        // Models are discovered from the Documents directory (accessible via Files.app).

        return models.sorted { $0.name < $1.name }
    }

    private static func scanDirectory(_ path: String, into models: inout [LocalModel]) async {
        let fm = FileManager.default

        print("[model-scan] Scanning: \(path)")
        guard let entries = try? fm.contentsOfDirectory(atPath: path) else {
            print("[model-scan] ERROR: cannot list \(path)")
            return
        }
        print("[model-scan] Found \(entries.count) entries: \(entries.sorted().joined(separator: ", "))")

        for entry in entries {
            let fullPath = (path as NSString).appendingPathComponent(entry)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: fullPath, isDirectory: &isDir), isDir.boolValue else { continue }

            // MLX and GGUF downloads carry a marker written when they finished
            if let marker = LocalModelMarker.read(fullPath), let rt = ModelRuntime(rawValue: marker.runtime) {
                excludeFromBackup(URL(fileURLWithPath: fullPath))
                models.append(LocalModel(name: marker.displayName, path: fullPath, sizeBytes: directorySize(at: fullPath),
                                         hasTiered: false, has4bit: false, has2bit: false, engine: rt,
                                         repo: marker.repo, mainFile: marker.mainFile, vision: marker.vision ?? false,
                                         visionFile: marker.visionFile))
                continue
            }
            let valid = FlashMoEEngine.validateModel(at: fullPath)
            if !valid {
                // Debug: show why validation failed
                let hasConfig = fm.fileExists(atPath: (fullPath as NSString).appendingPathComponent("config.json"))
                let hasWeights = fm.fileExists(atPath: (fullPath as NSString).appendingPathComponent("model_weights.bin"))
                let hasManifest = fm.fileExists(atPath: (fullPath as NSString).appendingPathComponent("model_weights.json"))
                let hasExperts4 = fm.fileExists(atPath: (fullPath as NSString).appendingPathComponent("packed_experts/layer_00.bin"))
                let hasExpertsT = fm.fileExists(atPath: (fullPath as NSString).appendingPathComponent("packed_experts_tiered/layer_00.bin"))
                let hasExperts2 = fm.fileExists(atPath: (fullPath as NSString).appendingPathComponent("packed_experts_2bit/layer_00.bin"))
                print("[model-scan] SKIP '\(entry)': config=\(hasConfig) weights=\(hasWeights) manifest=\(hasManifest) experts(4bit=\(hasExperts4) tiered=\(hasExpertsT) 2bit=\(hasExperts2))")
                continue
            }

            // Protect model files from iOS storage optimization / purging
            excludeFromBackup(URL(fileURLWithPath: fullPath))
            let size = directorySize(at: fullPath)
            let hasTiered = fm.fileExists(atPath: (fullPath as NSString).appendingPathComponent("packed_experts_tiered/layer_00.bin"))
            let has4bit = fm.fileExists(atPath: (fullPath as NSString).appendingPathComponent("packed_experts/layer_00.bin"))
            let has2bit = fm.fileExists(atPath: (fullPath as NSString).appendingPathComponent("packed_experts_2bit/layer_00.bin"))

            print("[model-scan] OK '\(entry)': size=\(size / (1024*1024))MB tiered=\(hasTiered) 4bit=\(has4bit) 2bit=\(has2bit)")
            models.append(LocalModel(
                name: entry,
                path: fullPath,
                sizeBytes: size,
                hasTiered: hasTiered,
                has4bit: has4bit,
                has2bit: has2bit
            ))
        }
        print("[model-scan] Total valid models: \(models.count)")
    }

    private static func directorySize(at path: String) -> UInt64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(atPath: path) else { return 0 }
        var total: UInt64 = 0
        while let file = enumerator.nextObject() as? String {
            let fullPath = (path as NSString).appendingPathComponent(file)
            if let attrs = try? fm.attributesOfItem(atPath: fullPath),
               let size = attrs[.size] as? UInt64 {
                total += size
            }
        }
        return total
    }

    /// Mark a directory (and its contents) as excluded from iCloud backup and
    /// iOS storage optimization, preventing the system from purging model files.
    private static func excludeFromBackup(_ url: URL) {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)

        // Also mark all files inside
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: nil) else { return }
        while let fileURL = enumerator.nextObject() as? URL {
            var fileURL = fileURL
            try? fileURL.setResourceValues(values)
        }
    }
}
