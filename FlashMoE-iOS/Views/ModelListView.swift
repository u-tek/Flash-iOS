/*
 * ModelListView.swift — the models on this phone (what's in Documents) and where to get more.
 * Settings → Models lists them.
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
    /// Its engine can show it a picture: MLX vision models, and GGUF ones with their vision file.
    var takesImages: Bool { (engine == .mlx && vision) || (engine == .gguf && visionFile != nil) }

    /// The folder's name: the key for measured speeds.
    var key: String { (path as NSString).lastPathComponent }

    /// With the context it's loaded with.
    var spec: ModelSpec {
        var s = plainSpec
        s.contextTokens = ContextChoice.tokens(self)
        return s
    }

    /// The model itself, whatever its context.
    var plainSpec: ModelSpec {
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
        if let pick = SuggestedModels.of(repo: repo, file: mainFile), pick.runtime == engine {
            var s = pick.spec
            s.weightBytes = weights
            return s
        }
        return ModelSpec(runtime: engine, totalParams: named.total, activeParams: named.active,
                         weightBytes: weights, residentBytes: resident,
                         attention: ModelFacts.of(self).attention)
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

// MARK: - Finding one

/// Models to download: the recommended ones, the app's own list, and Hugging Face's search.
struct FindModelsView: View {
    @State private var catalog: [CatalogEntry] = ModelCatalog.all
    /// Whether each of them can be downloaded, by entry id (one small request each).
    @State private var repoStatus: [String: HuggingFace.RepoStatus] = [:]
    private let downloads = DownloadManager.shared

    var body: some View {
        List {
            Section {
                NavigationLink { ModelBrowserView(onAdded: added) } label: { Label("Search Hugging Face", systemImage: "magnifyingglass") }
            }
            if let problem = downloads.error, downloads.activeDownload == nil { Section { ErrorNotice(text: problem) } }
            RecommendedModels(onAdded: added)
            Section("More") {
                ForEach(catalog.filter(listed)) { entry in
                    let isComing = downloads.activeDownload?.catalogId == entry.id && downloads.activeDownload?.status != .complete
                    ModelDownloadRow(entry: entry, downloadManager: downloads, isDownloaded: !isComing && downloads.isModelDownloaded(entry.id),
                                     availability: repoStatus[entry.id] ?? .unknown)
                        .swipeActions {
                            if entry.id.hasPrefix("hf-") && !isComing { Button("Remove", role: .destructive) { CustomModels.remove(entry.id); added() } }
                        }
                }
            }
        }
        .screenBackground()
        .navigationTitle("Find a model")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: added)
        .task(id: catalog.map(\.id)) { await checkRepos() }
    }

    private func added() { catalog = ModelCatalog.all }

    /// The recommended ones are above; here only while they're coming down, to pause or stop them.
    private func listed(_ e: CatalogEntry) -> Bool {
        guard e.id == SuggestedModels.biggest?.id || SuggestedModels.all.contains(where: { $0.entryId == e.id }) else { return true }
        if downloads.isQueued(e.id) { return true }
        return downloads.activeDownload.map { $0.catalogId == e.id && $0.status != .complete } ?? false
    }

    /// Asked once each, so one that isn't uploaded says so instead of failing with an HTTP error.
    private func checkRepos() async {
        let entries = catalog.filter { repoStatus[$0.id] == nil || repoStatus[$0.id] == .unknown }
        await withTaskGroup(of: (String, HuggingFace.RepoStatus).self) { group in
            for entry in entries { group.addTask { (entry.id, await HuggingFace.availability(of: entry)) } }
            for await (id, status) in group { repoStatus[id] = status }
        }
    }
}

struct QuantBadge: View {
    let text: String

    var body: some View {
        Text(text).quietLabel()
            .padding(.horizontal, Theme.Space.s + 2).frame(height: 22)
            .background(Theme.Palette.surface, in: Capsule())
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

        var notes: [String] = []
        defer { DiagnosticsCenter.shared.logChanges("models in \((path as NSString).lastPathComponent)", notes) }
        guard let entries = try? fm.contentsOfDirectory(atPath: path) else {
            notes.append("ERROR: cannot list \(path)")
            return
        }

        for entry in entries.sorted() {
            let fullPath = (path as NSString).appendingPathComponent(entry)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: fullPath, isDirectory: &isDir), isDir.boolValue else { continue }

            // MLX and GGUF downloads carry a marker written when they finished
            if let marker = LocalModelMarker.read(fullPath), let rt = ModelRuntime(rawValue: marker.runtime) {
                excludeFromBackup(URL(fileURLWithPath: fullPath))
                let size = directorySize(at: fullPath)
                models.append(LocalModel(name: marker.displayName, path: fullPath, sizeBytes: size,
                                         hasTiered: false, has4bit: false, has2bit: false, engine: rt,
                                         repo: marker.repo, mainFile: marker.mainFile, vision: marker.vision ?? false,
                                         visionFile: marker.visionFile))
                notes.append("OK '\(entry)': \(marker.runtime), \(size >> 20) MB")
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
                notes.append("SKIP '\(entry)': config=\(hasConfig) weights=\(hasWeights) manifest=\(hasManifest) experts(4bit=\(hasExperts4) tiered=\(hasExpertsT) 2bit=\(hasExperts2))")
                continue
            }

            // Protect model files from iOS storage optimization / purging
            excludeFromBackup(URL(fileURLWithPath: fullPath))
            let size = directorySize(at: fullPath)
            let hasTiered = fm.fileExists(atPath: (fullPath as NSString).appendingPathComponent("packed_experts_tiered/layer_00.bin"))
            let has4bit = fm.fileExists(atPath: (fullPath as NSString).appendingPathComponent("packed_experts/layer_00.bin"))
            let has2bit = fm.fileExists(atPath: (fullPath as NSString).appendingPathComponent("packed_experts_2bit/layer_00.bin"))

            notes.append("OK '\(entry)': size=\(size / (1024*1024))MB tiered=\(hasTiered) 4bit=\(has4bit) 2bit=\(has2bit)")
            models.append(LocalModel(
                name: entry,
                path: fullPath,
                sizeBytes: size,
                hasTiered: hasTiered,
                has4bit: has4bit,
                has2bit: has2bit
            ))
        }
        notes.append("Total valid models: \(models.count)")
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
