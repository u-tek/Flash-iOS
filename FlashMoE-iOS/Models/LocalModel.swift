/*
 * LocalModel.swift — a model on this phone, and the scan of Documents that finds them.
 */

import SwiftUI
import HubKit

struct LocalModel: Identifiable, Equatable {
    var id: String { path }
    let name: String
    let path: String
    let sizeBytes: UInt64
    var engine: ModelRuntime = .flashMoE
    /// MLX / GGUF downloads: where it came from, the GGUF file to load, whether it reads images.
    var repo: String? = nil
    var mainFile: String? = nil
    var vision: Bool = false
    /// GGUF: the vision file (mmproj), if it reads images.
    var visionFile: String? = nil
    /// Its engine can show it a picture: MLX vision models, and GGUF ones with their vision file.
    var takesImages: Bool { (engine == .mlx && vision) || (engine == .gguf && visionFile != nil) || (engine == .forge && vision) }

    /// The folder's name: the key for measured speeds.
    var key: String { (path as NSString).lastPathComponent }

    /// How many times over it runs its loop, if it has one.
    var loops: Int? { LoopChoice.count(self) }

    /// The key for its measured speeds: apart for each number of loops.
    var speedKey: String { loops.map { "\(key) \($0)" } ?? key }

    /// With the context it's loaded with.
    var spec: ModelSpec {
        var s = plainSpec
        s.contextTokens = ContextChoice.tokens(self)
        return s
    }

    /// The model itself, whatever its context.
    var plainSpec: ModelSpec {
        if engine == .forge { return SuggestedModels.forge }
        let named = ModelFit.params(fromName: repo ?? name)
        let facts = ModelFacts.of(self)
        let weights = engine == .gguf ? facts.fileBytes ?? sizeBytes : sizeBytes
        let resident = engine == .flashMoE ? facts.fileBytes : nil
        if let pick = SuggestedModels.of(repo: repo, file: mainFile), pick.runtime == engine {
            var s = pick.spec
            s.weightBytes = weights
            return looped(s)
        }
        return looped(ModelSpec(runtime: engine, totalParams: named.total, activeParams: named.active,
                                weightBytes: weights, residentBytes: resident,
                                attention: facts.attention))
    }

    private func looped(_ s: ModelSpec) -> ModelSpec {
        guard let l = ModelFacts.of(self).looping, let n = loops else { return s }
        var s = s
        s.passes = l.passes(n)
        s.attention = l.attention(n)
        return s
    }

    /// This model's badge on this phone.
    var fit: FitEstimate {
        let spec = spec
        return ModelFit.estimate(spec, on: DeviceProfile.current, calibration: ModelSpeeds.calibration(engine),
                                 measuredTPS: ModelSpeeds.measured(speedKey), checkDisk: false)
    }
}

// MARK: - Model Scanner

enum ModelScanner {
    /// The models in the app's Documents, and folders of ones it can't run any more (GoneModels).
    static func scanLocalModels() async -> (models: [LocalModel], left: [LocalModel]) {
        var models: [LocalModel] = [], left: [LocalModel] = []
        let fm = FileManager.default

        // Scan app Documents directory
        if let docsDir = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            await scanDirectory(docsDir.path, into: &models, left: &left)
        }

        // Note: App Groups container removed — no entitlement configured.
        // Models are discovered from the Documents directory (accessible via Files.app).

        for m in models { _ = ModelFacts.of(m) }   // here, so that no list has to wait for it
        return (models.sorted { $0.name < $1.name }, left.sorted { $0.name < $1.name })
    }

    private static func scanDirectory(_ path: String, into models: inout [LocalModel], left: inout [LocalModel]) async {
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
                models.append(LocalModel(name: marker.displayName, path: fullPath, sizeBytes: size, engine: rt,
                                         repo: marker.repo, mainFile: marker.mainFile, vision: marker.vision ?? false,
                                         visionFile: marker.visionFile))
                notes.append("OK '\(entry)': \(marker.runtime), \(size >> 20) MB")
                continue
            }
            func has(_ file: String) -> Bool { fm.fileExists(atPath: (fullPath as NSString).appendingPathComponent(file)) }
            if GoneModels.isLeft(folder: entry, hasExperts: ["packed_experts", "packed_experts_tiered", "packed_experts_2bit"].contains(where: has),
                                 config: fm.contents(atPath: (fullPath as NSString).appendingPathComponent("config.json"))) {
                let size = directorySize(at: fullPath)
                left.append(LocalModel(name: entry, path: fullPath, sizeBytes: size))
                notes.append("LEFT '\(entry)': \(size >> 20) MB, no longer runs")
                continue
            }
            if !FlashMoEEngine.validateModel(at: fullPath) {
                // Debug: show why validation failed
                notes.append("SKIP '\(entry)': config=\(has("config.json")) weights=\(has("model_weights.bin")) manifest=\(has("model_weights.json")) experts=\(has("packed_experts/layer_00.bin"))")
                continue
            }

            // Protect model files from iOS storage optimization / purging
            excludeFromBackup(URL(fileURLWithPath: fullPath))
            let size = directorySize(at: fullPath)
            notes.append("OK '\(entry)': \(size >> 20) MB")
            models.append(LocalModel(name: entry, path: fullPath, sizeBytes: size))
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
        guard (try? url.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup != true else { return }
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
