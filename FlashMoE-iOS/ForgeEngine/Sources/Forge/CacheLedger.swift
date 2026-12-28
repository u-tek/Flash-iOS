#if canImport(CoreAI)
import CoreAI
import Foundation

// MARK: - CoreAI Cache Ledger (Versioned tracking of every specialized .aimodelc bookmark + auto-purge & clean uninstall)

struct CoreAICacheEntryRecord: Codable, Identifiable, Equatable {
    var id: String { modelPath }
    let bundleName: String
    let modelPath: String
    let bookmarkBase64: String
    let deviceArch: String
    let sourceBytes: Int64
    let cachedAtISO: String
    let purgePolicy: String
    let schemaVersion: String?
    let osVersion: String?
    let bondedCompileMode: String?
}

struct CoreAICacheStamp: Codable, Equatable, Sendable {
    let schemaVersion: String
    let osVersion: String
    let bondedCompileMode: String
    let deviceArch: String
    let bundleFingerprint: String
    let updatedAtISO: String

    func matchesCompatibility(with other: CoreAICacheStamp) -> Bool {
        return schemaVersion == other.schemaVersion
            && osVersion == other.osVersion
            && bondedCompileMode == other.bondedCompileMode
            && deviceArch == other.deviceArch
            && bundleFingerprint == other.bundleFingerprint
    }
}

struct CoreAICacheAuditResult: Sendable {
    let requiresRecompile: Bool
    let reason: String?
    let purgedOldCache: Bool
    let purgedSummary: String?
    let stamp: CoreAICacheStamp
}

@available(iOS 27.0, macOS 27.0, *)
actor CoreAICacheLedger {
    static let shared = CoreAICacheLedger()

    /// Bump ONLY when ANE bundle graph format or CoreAI compile flags change.
    /// Metal 4 GPU context window (5K/8K/16K/32K), Max Output, and Thinking Level changes do NOT require ANE recompile.
    static let currentSchemaVersion = "qwen4-35b-ane-m2-v1"

    /// Store cache tracking files inside the app's own local container (matching `AIModelCache.default`),
    /// NOT inside a user-selected/external weights folder that may be moved across machines or re-selected.
    private static var ledgerDir: URL {
        ModelWeightsManager.documentsDir
    }

    private static var ledgerURL: URL {
        ledgerDir.appendingPathComponent("coreai_cache_log.json")
    }

    private static var stampURL: URL {
        ledgerDir.appendingPathComponent("coreai_cache_stamp.json")
    }

    private var entries: [CoreAICacheEntryRecord] = []
    private var stamp: CoreAICacheStamp?
    private var verifiedInCurrentProcess: Bool = false

    init() {
        if CoreAICacheGuard.noCacheMutations {
            self.entries = []
            self.stamp = nil
            return
        }
        let loaded = Self.loadFromDisk()
        let deduped = Self.deduplicateEntries(loaded)
        self.entries = deduped
        self.stamp = Self.loadStampFromDisk()
        if deduped.count != loaded.count {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(deduped) {
                try? data.write(to: Self.ledgerURL, options: .atomic)
            }
        }
    }

    /// Stable logical bundle key independent of iOS's ephemeral app-container UUID
    /// (`/var/mobile/Containers/Data/Application/<UUID>/Documents/...`), so app updates
    /// never accumulate duplicate ledger rows for the same ANE bundle.
    private static func logicalBundleKey(for modelPath: String) -> String {
        if let range = modelPath.range(of: "/Documents/", options: .backwards) {
            return String(modelPath[range.upperBound...])
        }
        let u = URL(fileURLWithPath: modelPath)
        let parent = u.deletingLastPathComponent().lastPathComponent
        let name = u.lastPathComponent
        return parent.isEmpty ? name : "\(parent)/\(name)"
    }

    private static func deduplicateEntries(_ raw: [CoreAICacheEntryRecord]) -> [CoreAICacheEntryRecord] {
        var latestByKey: [String: CoreAICacheEntryRecord] = [:]
        for rec in raw {
            let key = logicalBundleKey(for: rec.modelPath)
            if let prev = latestByKey[key] {
                if rec.cachedAtISO >= prev.cachedAtISO {
                    latestByKey[key] = rec
                }
            } else {
                latestByKey[key] = rec
            }
        }
        return latestByKey.values.sorted {
            logicalBundleKey(for: $0.modelPath) < logicalBundleKey(for: $1.modelPath)
        }
    }

    func isVerifiedInCurrentProcess() -> Bool {
        verifiedInCurrentProcess
    }

    func markVerifiedInCurrentProcess(_ verified: Bool) {
        verifiedInCurrentProcess = verified
    }

    /// Canonicalizes a CoreAI JSON bookmark so random dictionary key order never looks like a change.
    private static func canonicalBookmarkKey(_ data: Data) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data),
           JSONSerialization.isValidJSONObject(obj),
           let norm = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) {
            return norm.base64EncodedString()
        }
        return data.base64EncodedString()
    }

    private static func loadFromDisk() -> [CoreAICacheEntryRecord] {
        guard let data = try? Data(contentsOf: ledgerURL),
              let decoded = try? JSONDecoder().decode([CoreAICacheEntryRecord].self, from: data) else {
            return []
        }
        return decoded
    }

    private static func loadStampFromDisk() -> CoreAICacheStamp? {
        guard let data = try? Data(contentsOf: stampURL),
              let decoded = try? JSONDecoder().decode(CoreAICacheStamp.self, from: data) else {
            return nil
        }
        return decoded
    }

    private func saveToDisk() {
        if CoreAICacheGuard.noCacheMutations { return }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(entries) {
            try? data.write(to: Self.ledgerURL, options: .atomic)
        }
    }

    private func saveStampToDisk() {
        if CoreAICacheGuard.noCacheMutations { return }
        guard let stamp else { return }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(stamp) {
            try? data.write(to: Self.stampURL, options: .atomic)
        }
    }

    private static func currentBondedModeString() -> String {
        if let raw = getenv("MPSGRAPH_ANE_BONDED_COMPILE_MODE") {
            return String(cString: raw)
        }
        return "2"
    }

    /// Lightweight content-stable fingerprint of active CoreAI .aimodel/.aimodelc bundles.
    /// Uses sizes + `main.hash` content (NOT file mtime) so copying weights or selecting an existing folder
    /// never triggers a false cache purge/recompile.
    private static func computeBundleFingerprint(docs: URL) -> String {
        let fm = FileManager.default
        let roots: [String]
        if ModelWeightsManager.usesShExpOnlyAne {
            roots = [
                ModelWeightsManager.universalAneSubdirShExp40,
                ModelWeightsManager.aneSubdirShExp40,
            ]
        } else {
            roots = [
                ModelWeightsManager.universalAneSubdirT6,
                ModelWeightsManager.universalAneSubdirShExp40,
                ModelWeightsManager.universalAneSubdirP128,
                ModelWeightsManager.aneSubdirT6,
                ModelWeightsManager.aneSubdirShExp40,
                ModelWeightsManager.aneSubdirP128,
            ]
        }
        var parts: [String] = []
        for sub in roots {
            let dir = docs.appendingPathComponent(sub)
            guard let items = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            for name in items.sorted() where name.hasSuffix(".aimodel") || name.hasSuffix(".aimodelc") {
                let bundle = dir.appendingPathComponent(name)
                for leaf in ["manifest.plist", "metadata.json", "main.hash"] {
                    let f = bundle.appendingPathComponent(leaf)
                    if let attrs = try? fm.attributesOfItem(atPath: f.path) {
                        let sz = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                        if leaf == "main.hash", let hashData = try? Data(contentsOf: f), !hashData.isEmpty {
                            let hex = hashData.prefix(64).map { String(format: "%02x", $0) }.joined()
                            parts.append("\(sub)/\(name)/\(leaf):\(sz):\(hex)")
                        } else {
                            parts.append("\(sub)/\(name)/\(leaf):\(sz)")
                        }
                    }
                }
            }
        }
        // Simple FNV-1a 64-bit hash for compact, stable fingerprint string
        var h: UInt64 = 14695981039346656037
        let joined = parts.joined(separator: "|")
        for b in joined.utf8 {
            h ^= UInt64(b)
            h &*= 1099511628211
        }
        return String(format: "%016llx-%d", h, parts.count)
    }

    private static func directorySize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) else { return 0 }
        var sum: Int64 = 0
        for case let f as URL in en {
            if let v = try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                sum += Int64(v)
            }
        }
        return sum
    }

    func allEntries() -> [CoreAICacheEntryRecord] {
        entries
    }

    func currentStatus() -> (schema: String, osVersion: String, mode: String, entryCount: Int) {
        (
            schema: stamp?.schemaVersion ?? Self.currentSchemaVersion,
            osVersion: stamp?.osVersion ?? ProcessInfo.processInfo.operatingSystemVersionString,
            mode: stamp?.bondedCompileMode ?? Self.currentBondedModeString(),
            entryCount: entries.count
        )
    }

    /// Proactive version/OS/bundle audit before loading any CoreAI model.
    /// Automatically purges stale older AIModelCache entries whenever a version/OS/mode/bundle change requires recompilation.
    func auditAndPurgeIfVersionChanged(docs: URL, deviceArch: String) -> CoreAICacheAuditResult {
        if CoreAICacheGuard.noCacheMutations {
            let stub = CoreAICacheStamp(
                schemaVersion: Self.currentSchemaVersion,
                osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                bondedCompileMode: Self.currentBondedModeString(),
                deviceArch: deviceArch,
                bundleFingerprint: "blocked",
                updatedAtISO: ""
            )
            return CoreAICacheAuditResult(
                requiresRecompile: false,
                reason: nil,
                purgedOldCache: false,
                purgedSummary: nil,
                stamp: stub
            )
        }
        let nowISO = ISO8601DateFormatter().string(from: Date())
        let current = CoreAICacheStamp(
            schemaVersion: Self.currentSchemaVersion,
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            bondedCompileMode: Self.currentBondedModeString(),
            deviceArch: deviceArch,
            bundleFingerprint: Self.computeBundleFingerprint(docs: docs),
            updatedAtISO: nowISO
        )

        if let prev = stamp {
            if prev.matchesCompatibility(with: current) {
                if entries.isEmpty {
                    return CoreAICacheAuditResult(
                        requiresRecompile: true,
                        reason: "First-time CoreAI ANE compilation for this device (Mode-\(current.bondedCompileMode) INT8)",
                        purgedOldCache: false,
                        purgedSummary: nil,
                        stamp: current
                    )
                }
                return CoreAICacheAuditResult(
                    requiresRecompile: false,
                    reason: nil,
                    purgedOldCache: false,
                    purgedSummary: nil,
                    stamp: current
                )
            }

            var diffs: [String] = []
            if prev.osVersion != current.osVersion {
                diffs.append("\(PlatformDevice.osPlatformName) updated (\(prev.osVersion) → \(current.osVersion))")
            }
            if prev.schemaVersion != current.schemaVersion {
                diffs.append("ANE cache schema upgraded (\(prev.schemaVersion) → \(current.schemaVersion))")
            }
            if prev.bondedCompileMode != current.bondedCompileMode {
                diffs.append("ANE compile mode changed (mode \(prev.bondedCompileMode) → \(current.bondedCompileMode))")
            }
            if prev.deviceArch != current.deviceArch {
                diffs.append("Device arch changed (\(prev.deviceArch) → \(current.deviceArch))")
            }
            if prev.bundleFingerprint != current.bundleFingerprint {
                diffs.append("CoreAI ANE model bundles on disk were updated")
            }
            let reason = diffs.isEmpty ? "CoreAI cache version mismatch" : diffs.joined(separator: "; ")
            let summary = purgeAllLoggedAndDefault()
            self.stamp = current
            self.verifiedInCurrentProcess = false
            saveStampToDisk()
            CoreAIDebugLog.log("Qwen4CacheLedger", "audit PURGE (\(reason)) — purged old cache & stamped \(current.schemaVersion) (\(summary))")
            return CoreAICacheAuditResult(
                requiresRecompile: true,
                reason: reason,
                purgedOldCache: true,
                purgedSummary: summary,
                stamp: current
            )
        } else {
            // No stamp yet: either fresh install or upgrading from pre-versioned cache
            if !entries.isEmpty {
                let summary = purgeAllLoggedAndDefault()
                self.stamp = current
                saveStampToDisk()
                let reason = "Upgraded CoreAI cache version tracking (\(current.schemaVersion)) — removed legacy ANE cache"
                print("[CoreAICache] \(reason)")
                return CoreAICacheAuditResult(
                    requiresRecompile: true,
                    reason: reason,
                    purgedOldCache: true,
                    purgedSummary: summary,
                    stamp: current
                )
            } else {
                self.stamp = current
                saveStampToDisk()
                return CoreAICacheAuditResult(
                    requiresRecompile: true,
                    reason: "First-time CoreAI ANE compilation for this device (Mode-\(current.bondedCompileMode) INT8)",
                    purgedOldCache: false,
                    purgedSummary: nil,
                    stamp: current
                )
            }
        }
    }

    func record(bundleName: String, modelURL: URL, bookmarkData: Data, deviceArch: String) {
        if CoreAICacheGuard.noCacheMutations { return }
        let bmB64 = bookmarkData.base64EncodedString()
        let bmCanon = Self.canonicalBookmarkKey(bookmarkData)
        let osVer = ProcessInfo.processInfo.operatingSystemVersionString
        let modeStr = Self.currentBondedModeString()
        let schemaVer = Self.currentSchemaVersion
        let logicalKey = Self.logicalBundleKey(for: modelURL.path)
        if let existing = entries.first(where: { Self.logicalBundleKey(for: $0.modelPath) == logicalKey }),
           existing.modelPath == modelURL.path,
           let existingData = Data(base64Encoded: existing.bookmarkBase64),
           Self.canonicalBookmarkKey(existingData) == bmCanon,
           existing.deviceArch == deviceArch,
           existing.schemaVersion == schemaVer,
           existing.osVersion == osVer,
           existing.bondedCompileMode == modeStr {
            return // Already logged identically — avoid redundant disk enumeration/write on warm launches
        }
        let nowISO = ISO8601DateFormatter().string(from: Date())
        let rec = CoreAICacheEntryRecord(
            bundleName: bundleName,
            modelPath: modelURL.path,
            bookmarkBase64: bmB64,
            deviceArch: deviceArch,
            sourceBytes: Self.directorySize(modelURL),
            cachedAtISO: nowISO,
            purgePolicy: "storagePressure+sourceAssetChangedOrDeleted",
            schemaVersion: schemaVer,
            osVersion: osVer,
            bondedCompileMode: modeStr
        )
        entries.removeAll { Self.logicalBundleKey(for: $0.modelPath) == logicalKey }
        entries.append(rec)
        entries.sort { Self.logicalBundleKey(for: $0.modelPath) < Self.logicalBundleKey(for: $1.modelPath) }
        saveToDisk()
        CoreAIDebugLog.log("Qwen4CacheLedger", "Logged \(bundleName) (\(rec.sourceBytes / 1_000_000) MB, arch=\(deviceArch), schema=\(schemaVer), mode=\(modeStr))")
    }

    /// Immediately purge any previously logged CoreAI cache entries whose source path is NOT inside `keepingSubdir`
    /// (e.g. old ane_h19p_lut4 or ane_h19p_p128 entries after upgrading to ane_h19p_t6_p128) without touching active entries!
    func purgeStaleEntries(keepingSubdir: String) -> Int {
        if CoreAICacheGuard.noCacheMutations { return 0 }
        let marker = "/\(keepingSubdir)/"
        let stale = entries.filter { !$0.modelPath.contains(marker) }
        guard !stale.isEmpty else { return 0 }
        var removed = 0
        for rec in stale {
            if let bm = Data(base64Encoded: rec.bookmarkBase64) {
                try? AIModelCache.deleteEntry(referencedBy: bm)
            }
            try? AIModelCache.default.deleteEntries(for: URL(fileURLWithPath: rec.modelPath))
            removed += 1
        }
        entries.removeAll { !$0.modelPath.contains(marker) }
        saveToDisk()
        print("[CoreAICache] Auto-purged \(removed) stale cache entries (keeping \(keepingSubdir))")
        return removed
    }

    /// Removes logged CoreAI cache entries matching `subdir` (e.g., optional Vision adapter removal).
    func removeEntries(inSubdir subdir: String) -> Int {
        if CoreAICacheGuard.noCacheMutations { return 0 }
        let marker = "/\(subdir)/"
        let matching = entries.filter { $0.modelPath.contains(marker) }
        guard !matching.isEmpty else { return 0 }
        for rec in matching {
            if let bm = Data(base64Encoded: rec.bookmarkBase64) {
                try? AIModelCache.deleteEntry(referencedBy: bm)
            }
            try? AIModelCache.default.deleteEntries(for: URL(fileURLWithPath: rec.modelPath))
        }
        entries.removeAll { $0.modelPath.contains(marker) }
        saveToDisk()
        return matching.count
    }

    func purgeAllLoggedAndDefault() -> String {
        if CoreAICacheGuard.noCacheMutations {
            return "Blocked by -no_cache_mutations"
        }
        var bookmarkDeleted = 0
        var urlDeleted = 0
        var errs: [String] = []

        for rec in entries {
            if let bm = Data(base64Encoded: rec.bookmarkBase64) {
                do {
                    try AIModelCache.deleteEntry(referencedBy: bm)
                    bookmarkDeleted += 1
                } catch {
                    // Fallback to URL deletion below
                }
            }
            let u = URL(fileURLWithPath: rec.modelPath)
            do {
                try AIModelCache.default.deleteEntries(for: u)
                urlDeleted += 1
            } catch {
                // Ignore if already deleted by bookmark
            }
        }

        // Also delete any known current or legacy bundle paths even if not in ledger
        let docs = ModelWeightsManager.documentsDir
        for sub in [
            ModelWeightsManager.universalAneSubdirP128, ModelWeightsManager.universalAneSubdirT6,
            ModelWeightsManager.aneSubdirP128, ModelWeightsManager.aneSubdirT6, ModelWeightsManager.aneSubdir,
            "ane_h19p_m2_t6_int8", "ane_h19p_m2_p32", "ane_h19p_m2", "ane_h19p_t6_p128", "ane_h19p_p128", "ane_h19p_lut4"
        ] {
            let d = docs.appendingPathComponent(sub)
            for stem in ModelWeightsManager.aneBundleStems {
                try? AIModelCache.default.deleteEntries(for: d.appendingPathComponent("\(stem).aimodel"))
                try? AIModelCache.default.deleteEntries(for: d.appendingPathComponent("\(stem).aimodelc"))
            }
        }
        for shDirName in [ModelWeightsManager.universalAneSubdirShExp40, ModelWeightsManager.aneSubdirShExp40] {
            for shStem in ["shexp_all40_t6", "shexp_all40_p512", "shexp_all40_p3072"] {
                try? AIModelCache.default.deleteEntries(for: docs.appendingPathComponent("\(shDirName)/\(shStem).aimodel"))
                try? AIModelCache.default.deleteEntries(for: docs.appendingPathComponent("\(shDirName)/\(shStem).aimodelc"))
            }
        }
        let visDir = ModelWeightsManager.activeVisionDir()
        for visName in Qwen4VisionEncoder.chunkFileNames {
            let base = visName.replacingOccurrences(of: ".aimodel", with: "")
            try? AIModelCache.default.deleteEntries(for: visDir.appendingPathComponent("\(base).aimodel"))
            try? AIModelCache.default.deleteEntries(for: visDir.appendingPathComponent("\(base).aimodelc"))
        }
        let legacyDir = docs.appendingPathComponent("ane_h19p_chunks4")
        for name in ["chunk_00_09.aimodelc", "chunk_10_19.aimodelc", "chunk_20_29.aimodelc", "chunk_30_39.aimodelc", "lm_head_int8.aimodelc"] {
            try? AIModelCache.default.deleteEntries(for: legacyDir.appendingPathComponent(name))
        }

        do {
            try AIModelCache.default.deleteAll()
        } catch {
            errs.append("deleteAll: \(error.localizedDescription)")
        }


        let prevCount = entries.count
        entries.removeAll()
        stamp = nil
        verifiedInCurrentProcess = false
        try? FileManager.default.removeItem(at: Self.ledgerURL)
        try? FileManager.default.removeItem(at: Self.stampURL)

        let msg = errs.isEmpty
            ? "Purged CoreAI & Metal caches (\(prevCount) logged entries, \(bookmarkDeleted) bookmarks, \(urlDeleted) URLs + deleteAll OK)"
            : "CoreAI & Metal cache purge finished with warnings: \(errs.joined(separator: "; "))"
        print("[CoreAICache] \(msg)")
        return msg
    }
}
#endif
