#if canImport(CoreAI)
import Foundation

@available(iOS 27.0, macOS 27.0, *)
enum ModelPrecisionTier: String, CaseIterable, Identifiable, Sendable {
    case iq2_s   = "iq2_s"
    case iq3_xxs = "iq3_xxs"
    case q4_k_s  = "q4_k_s"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .iq2_s:   return "Compact (IQ2_S)"
        case .iq3_xxs: return "Balanced (IQ3_XXS)"
        case .q4_k_s:  return "4-bit (Q4_K_S)"
        }
    }

    var shortBadge: String {
        switch self {
        case .iq2_s:   return "2.75 bpw"
        case .iq3_xxs: return "3.25 bpw"
        case .q4_k_s:  return "4.50 bpw"
        }
    }

    var qualitySummary: String {
        switch self {
        case .iq2_s:   return "95.3% BF16 · Default · 16–32 GB Macs & iOS"
        case .iq3_xxs: return "100.2% BF16 · Best 32 GB+ Mac upgrade"
        case .q4_k_s:  return "100.6% BF16 · Q8_0 dense · 48 GB+ Macs"
        }
    }

    var fileName: String {
        switch self {
        case .iq2_s:   return "Qwen4-35B-A3B-GSQ-RCO-IQ2_S-00001-of-00002.gguf"
        case .iq3_xxs: return "Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf"
        case .q4_k_s:  return "Qwen4-35B-A3B-GSQ-RCO-Q4_K_S-00001-of-00002.gguf"
        }
    }

    var expectedBytes: Int64 {
        switch self {
        case .iq2_s:   return 13_386_391_840
        case .iq3_xxs: return 15_537_914_144
        case .q4_k_s:  return 20_924_383_520
        }
    }

    var approxGB: Double {
        Double(expectedBytes) / 1e9
    }

    /// Direct Hugging Face URL for higher-precision GSQ-RCO tiers hosted in ISTA-DASLab's repo.
    /// `nil` for `.iq2_s`, which resolves through the app's configured `coreAIRepo` / `ggufURLString`.
    var externalHFURLString: String? {
        switch self {
        case .iq2_s:
            return nil
        case .iq3_xxs, .q4_k_s:
            return "https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF/resolve/main/\(fileName)"
        }
    }

    /// Approximate resident UMA footprint (GiB) with 96K KV8 cache.
    var approxResidentGiB: Double {
        switch self {
        case .iq2_s:   return 12.6
        case .iq3_xxs: return 14.6
        case .q4_k_s:  return 19.6
        }
    }

}

/// Where the engine finds its files: the model's own folder.
@available(iOS 27.0, macOS 27.0, *)
enum ModelWeightsManager {
    private static let place = NSLock()
    nonisolated(unsafe) private static var folder: URL?

    static var documentsDir: URL {
        get { place.withLock { folder } ?? FileManager.default.temporaryDirectory }
        set { place.withLock { folder = newValue } }
    }

    static func fileSize(_ url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    static var resolvedInstalledTier: ModelPrecisionTier? { ModelPrecisionTier.allCases.first { isTierInstalled($0) } }

    static var aneArchTag: String {
        HardwareProfile.current().aneArchTag
    }

    /// Single-ANE A18/A18 Pro (h17*), A19 Pro (h18p), M4 (h16*), and M5 (h17*) use Mode 1 (non-bonded, 1x RAM);
    /// Dual-ANE A20 / A20 Pro (h19*) / M6 (h18g) use Mode 2 (bonded, 1x RAM). Never Mode 0!
    static var aneBondedMode: String {
        HardwareProfile.current().aneBondedMode
    }

    /// True when the chip runs 100% pure Metal 4 GPU and requires zero CoreAI ANE bundles (M3 Macs).
    static var usesZeroAne: Bool {
        HardwareProfile.current().usesZeroAne
    }

    /// True when the engine runs 40/40L Metal GPU GDN+QSA paired with 40L ANE Shared Expert
    /// (single-ANE iOS chips and Apple Silicon Macs).
    static var usesShExpOnlyAne: Bool {
        HardwareProfile.current().usesShExpOnlyAne
    }

    /// Universal OS- & chip-independent CoreAI `.aimodel` source packages (preferred on HF `main`).
    static let universalAneSubdirP128 = "ane_universal_p128_int8"

    static let universalAneSubdirT6 = "ane_universal_t6_int8"

    static let universalAneSubdirShExp40 = "ane_universal_shexp40_int8"

    static let universalAneSubdirVision = "ane_universal_vision_int8"

    /// Legacy precompiled per-chip `.aimodelc` directories (kept as seamless fallback for existing installs).
    static var aneSubdir: String { "ane_\(aneArchTag)_m\(aneBondedMode)_p64_int8" }

    static var aneSubdirP128: String { "ane_\(aneArchTag)_m\(aneBondedMode)_p128_int8" }

    static var aneSubdirT6: String { "ane_\(aneArchTag)_m\(aneBondedMode)_t6_int8" }

    static var aneSubdirShExp40: String { "ane_\(aneArchTag)_m\(aneBondedMode)_shexp40_int8" }

    static func isTierInstalled(_ tier: ModelPrecisionTier) -> Bool {
        fileSize(documentsDir.appendingPathComponent(tier.fileName)) > 10_000_000_000
    }

    static let aneBundleStems = [
        "chunk_00_03",
        "chunk_04_07",
        "chunk_08_11",
        "chunk_12_15",
        "chunk_16_19",
        "chunk_20_23",
        "chunk_24_27",
        "chunk_28_31",
        "chunk_32_35",
        "chunk_36_39",
    ]

    /// Resolves a CoreAI bundle by stem inside `dir`, preferring universal `.aimodel` over legacy `.aimodelc`.
    static func resolveBundleURL(in dir: URL, stem: String) -> URL {
        let fm = FileManager.default
        let uni = dir.appendingPathComponent("\(stem).aimodel")
        if fm.fileExists(atPath: uni.appendingPathComponent("metadata.json").path) {
            return uni
        }
        let compiled = dir.appendingPathComponent("\(stem).aimodelc")
        if fm.fileExists(atPath: compiled.appendingPathComponent("metadata.json").path) {
            return compiled
        }
        return uni
    }

    static func hasBundle(in dir: URL, stem: String) -> Bool {
        let u = resolveBundleURL(in: dir, stem: stem)
        return FileManager.default.fileExists(atPath: u.appendingPathComponent("metadata.json").path)
    }

    static func activeP128Dir() -> URL {
        let docs = documentsDir
        let uni = docs.appendingPathComponent(universalAneSubdirP128)
        if !isIOS27_2OrLater { return uni }
        if hasBundle(in: uni, stem: "chunk_00_03") { return uni }
        let leg = docs.appendingPathComponent(aneSubdirP128)
        if hasBundle(in: leg, stem: "chunk_00_03") { return leg }
        let p64 = docs.appendingPathComponent(aneSubdir)
        if hasBundle(in: p64, stem: "chunk_00_03") { return p64 }
        return uni
    }

    static func activeVisionDir() -> URL {
        let docs = documentsDir
        let uni = docs.appendingPathComponent(universalAneSubdirVision)
        if Qwen4VisionEncoder.isInstalled(at: uni) { return uni }
        return uni
    }

    static func hasVisionAdapter() -> Bool {
        Qwen4VisionEncoder.isInstalled(at: activeVisionDir())
    }

    static func activeT6Dir() -> URL {
        let docs = documentsDir
        let uni = docs.appendingPathComponent(universalAneSubdirT6)
        if !isIOS27_2OrLater { return uni }
        if hasBundle(in: uni, stem: "chunk_00_03") { return uni }
        let leg = docs.appendingPathComponent(aneSubdirT6)
        if hasBundle(in: leg, stem: "chunk_00_03") { return leg }
        return uni
    }

    static func activeShExp40Dir() -> URL {
        let docs = documentsDir
        let uni = docs.appendingPathComponent(universalAneSubdirShExp40)
        if !isIOS27_2OrLater { return uni }
        if hasBundle(in: uni, stem: "shexp_all40_t6") { return uni }
        let leg = docs.appendingPathComponent(aneSubdirShExp40)
        if hasBundle(in: leg, stem: "shexp_all40_t6") { return leg }
        return uni
    }

    static var isIOS27_2OrLater: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0)
        )
    }

    /// Inspects a single `.aimodelc` bundle and returns a reason string if it was compiled with
    /// macOS 27.2+ CoreAI (`coreai-build-3605+` / MPSGraph Package Version `7.1+`), which crashes on iOS 27.0 / 27.1.
    static func bundleRequiresIOS27_2(at bundleURL: URL) -> String? {
        let fm = FileManager.default
        let metaURL = bundleURL.appendingPathComponent("metadata.json")
        if let data = try? Data(contentsOf: metaURL),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let producer = obj["producer"] as? String,
           let range = producer.range(of: "coreai-build-") {
            let verPart = producer[range.upperBound...]
            let majorStr = verPart.split(separator: ".").first.map(String.init) ?? ""
            if let major = Int(majorStr), major >= 3605 {
                return "\(producer)"
            }
        }

        if let entries = try? fm.contentsOfDirectory(at: bundleURL, includingPropertiesForKeys: nil) {
            for child in entries where child.lastPathComponent.hasPrefix("main-") && child.lastPathComponent.hasSuffix("-delegates") {
                let manifestURL = child.appendingPathComponent("MPSGraph/mpsExecutable.mpsgraphpackage/manifest.plist")
                if let data = try? Data(contentsOf: manifestURL),
                   let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                   let pkgVersions = plist["Package Version"] as? [String: Any] {
                    for verKey in pkgVersions.keys {
                        let nums = verKey.split(separator: ".").compactMap { Int($0) }
                        if nums.count >= 2 && (nums[0] > 7 || (nums[0] == 7 && nums[1] >= 1)) {
                            return "MPSGraph \(verKey)"
                        }
                    }
                }
            }
        }
        return nil
    }

    /// On iOS 27.0 / 27.1, flags ANY legacy precompiled `.aimodelc` bundle on disk so old OS-locked bundles are purged
    /// and universal `.aimodel` bundles are downloaded and compiled natively on-device instead.
    static func findIncompatible27_2Bundles() -> [(dirName: String, bundleName: String, detail: String)] {
        guard !isIOS27_2OrLater else {
            return []
        }
        let fm = FileManager.default
        let docs = documentsDir
        let candidateDirs = Array(Set([
            aneSubdirP128, aneSubdirT6, aneSubdirShExp40, aneSubdir,
            "ane_h19p_m2_p128_int8", "ane_h19p_m2_t6_int8", "ane_h19p_m2_shexp40_int8", "ane_h19p_m2_p64_int8",
            "ane_h18p_m1_p128_int8", "ane_h18p_m1_t6_int8", "ane_h18p_m1_shexp40_int8", "ane_h18p_m1_p64_int8",
            "ane_h18p_m2_p128_int8", "ane_h18p_m2_t6_int8", "ane_h18p_m2_shexp40_int8", "ane_h18p_m2_p64_int8",
            "ane_h19p_chunks4",
        ])).sorted()
        var found: [(dirName: String, bundleName: String, detail: String)] = []
        for dirName in candidateDirs {
            let dir = docs.appendingPathComponent(dirName)
            guard let items = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            for item in items.sorted() where item.hasSuffix(".aimodelc") {
                let bundleURL = dir.appendingPathComponent(item)
                let detail = bundleRequiresIOS27_2(at: bundleURL) ?? "legacy precompiled .aimodelc"
                found.append((dirName: dirName, bundleName: item, detail: detail))
            }
        }
        return found
    }

    static var detectedIOSVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return v.patchVersion > 0
            ? "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
            : "\(v.majorVersion).\(v.minorVersion)"
    }
}
#endif
