/*
 * ModelCatalog.swift — Curated registry of downloadable pre-packed Flash-MoE models
 *
 * Each entry maps to a public HuggingFace repo containing pre-packed weights
 * ready for the Flash-MoE engine (config.json, model_weights.bin, packed_experts/),
 * or to a GitHub release of this app's repo (no account or token needed).
 *
 * Download URLs: https://huggingface.co/{repoId}/resolve/main/{filename}, or for a
 * release {downloadBase}/{filename with "/" written as "__"} (release files are flat).
 */

import Foundation
import HubKit
import Forge

// MARK: - Data Types

struct RepoFile: Identifiable, Codable, Sendable {
    var id: String { filename }
    let filename: String
    let sizeBytes: UInt64
    /// Where to fetch it, when it isn't at the entry's usual place (a model pack mixing
    /// files from several repos). `filename` is then just the path it's saved at.
    var url: String? = nil
}

struct CatalogEntry: Identifiable, Codable, Sendable {
    let id: String
    let displayName: String
    let repoId: String
    let description: String
    let totalSizeBytes: UInt64
    let quantization: String
    let expertLayers: Int
    let files: [RepoFile]
    /// Which engine runs it (ModelRuntime raw value); nil means Flash-MoE.
    var runtime: String? = nil
    /// GGUF: the file to load (the first part of a split model).
    var mainFile: String? = nil
    /// Reads images (vision-language model).
    var vision: Bool? = nil
    /// GGUF: the vision file (mmproj) that lets it read images.
    var visionFile: String? = nil
    /// Set for models published as GitHub release assets instead of a Hugging Face repo:
    /// https://github.com/<owner>/<repo>/releases/download/<tag>
    var downloadBase: String? = nil

    var engine: ModelRuntime { runtime.flatMap(ModelRuntime.init(rawValue:)) ?? .flashMoE }

    var totalSizeGB: Double {
        Double(totalSizeBytes) / (1024.0 * 1024.0 * 1024.0)
    }

    func downloadURL(for file: RepoFile) -> URL {
        if let u = file.url, let url = URL(string: u) { return url }
        if let base = downloadBase {
            return URL(string: "\(base)/\(file.filename.replacingOccurrences(of: "/", with: "__"))")!
        }
        return URL(string: "https://huggingface.co/\(repoId)/resolve/main/\(file.filename)")!
    }

    /// Where the files come from, for people: "Hugging Face" or "GitHub".
    var sourceName: String { downloadBase == nil ? "Hugging Face" : "GitHub" }
}

/// Written into a model's folder when its download finishes (Flash-MoE folders
/// are recognised by their files; MLX and GGUF folders by this).
struct LocalModelMarker: Codable {
    static let fileName = ".hub-model.json"
    var repo: String
    var runtime: String
    var displayName: String
    var mainFile: String?
    var vision: Bool?
    var visionFile: String?

    static func read(_ dir: String) -> LocalModelMarker? {
        let url = URL(fileURLWithPath: dir).appendingPathComponent(fileName)
        return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(LocalModelMarker.self, from: $0) }
    }

    func write(_ dir: URL) {
        try? JSONEncoder().encode(self).write(to: dir.appendingPathComponent(Self.fileName))
    }
}

// MARK: - Curated Model Catalog

enum ModelCatalog {

    /// Pre-packed models available for download.
    /// New models are added in app updates.
    static let models: [CatalogEntry] = (ForgeRunner.isSupported ? [fast] : []) + packed

    /// Qwen4 35B as Anemll packed it for its engine: 2.75-bit experts, Core AI parts for the
    /// Neural Engine, a helper that guesses ahead, and the parts that read pictures. From one
    /// fixed version of its repo, so that the sizes stay right.
    static let fast: CatalogEntry = {
        let repo = "anemll/Qwen4-35B-A3B-CoreAI-ANE"
        let base = "https://huggingface.co/\(repo)/resolve/4e544ca8b5eeb3aa7a960d9545de492bbc5549ad/"
        var files: [RepoFile] = []
        func add(_ name: String, _ bytes: UInt64) { files.append(RepoFile(filename: name, sizeBytes: bytes, url: base + name)) }
        /// A Core AI package: a folder of three files.
        func part(_ name: String, _ bytes: UInt64) {
            add("\(name).aimodel/metadata.json", 105)
            add("\(name).aimodel/main.hash", 32)
            add("\(name).aimodel/main.mlirb", bytes)
        }
        for (name, bytes) in [("00_03", 102_040_821), ("04_07", 102_040_824), ("08_11", 102_040_821), ("12_15", 102_040_828), ("16_19", 102_040_829),
                              ("20_23", 102_040_817), ("24_27", 102_040_826), ("28_31", 102_040_825), ("32_35", 102_040_821),
                              ("36_39", 102_040_819)] as [(String, UInt64)] {
            part("ane_universal_p128_int8/chunk_\(name)", bytes)
        }
        part("ane_universal_t6_int8/chunk_00_03", 101_777_146)
        part("ane_universal_t6_int8/chunk_16_19", 101_777_144)
        part("ane_universal_shexp40_int8/shexp_all40_t6", 126_330_956)
        part("ane_universal_vision_int8/vis_blk_00_08", 138_565_595)
        part("ane_universal_vision_int8/vis_blk_09_17", 137_674_779)
        part("ane_universal_vision_int8/vis_blk_18_26_merger", 168_386_240)
        add("ane_universal_vision_int8/vision_manifest.json", 948)
        add("ane_universal_vision_int8/vis_pos_embed.f16", 5_308_416)
        add("ane_h19p_chunks4/small_weights_manifest.json", 50_707)
        add("ane_h19p_chunks4/small_weights.bin", 513_839_744)
        add("mtp-Qwen4-35B-A3B-Q4_K.gguf", 1_578_429_920)
        add("Qwen4-35B-A3B-engram-IQ4_NL.gguf_file", 11_520_258_240)
        add("Qwen4-35B-A3B-GSQ-RCO-IQ2_S-00001-of-00002.gguf", 13_386_391_840)
        return CatalogEntry(id: "qwen4-35b-a3b-fast", displayName: "Qwen4 35B Fast", repoId: repo,
                            description: "Qwen4 MoE, 3B active per token, on the GPU and the Neural Engine. 2.75-bit experts.",
                            totalSizeBytes: files.reduce(0) { $0 + $1.sizeBytes }, quantization: "2.75-bit", expertLayers: 0, files: files,
                            runtime: ModelRuntime.forge.rawValue, vision: true)
    }()

    private static let packed: [CatalogEntry] = [
        // -- Qwen 3.5 35B-A3B 4-bit (full quality) --
        CatalogEntry(
            id: "qwen3.5-35b-a3b-q4",
            displayName: "Qwen 3.5 35B-A3B",
            repoId: "alexintosh/Qwen3.5-35B-A3B-Q4-FlashMoE",
            description: "Compact 35B MoE model. 3B active params per token. Good for 8GB devices.",
            totalSizeBytes: 19_500_000_000,
            quantization: "4-bit",
            expertLayers: 40,
            files: makeFileList(
                configFiles: [
                    ("config.json", 3_809),
                    ("model_weights.json", 251_539),
                    ("model_weights.bin", 1_378_869_376),
                    ("vocab.bin", 3_360_287),
                    ("tokenizer.json", 19_989_343),
                    ("tokenizer.bin", 8_201_040),
                ],
                expertLayers: 40,
                expertLayerSize: 452_984_832
            )
        ),

        // -- Qwen 3.5 35B-A3B Tiered (hot=4-bit, cold=2-bit, ~12GB smaller) --
        CatalogEntry(
            id: "qwen3.5-35b-a3b-tiered",
            displayName: "Qwen 3.5 35B-A3B Tiered",
            repoId: "alexintosh/Qwen3.5-35B-A3B-Q4-Tiered-FlashMoE",
            description: "Tiered quantization: hot experts 4-bit, cold 2-bit. ~12GB experts (vs 18GB full). Faster with slight quality trade-off.",
            totalSizeBytes: 13_424_643_082,
            quantization: "tiered (4-bit/2-bit)",
            expertLayers: 40,
            files: makeTieredFileList()
        ),

        // -- Qwen4 35B-A3B 4-bit (hyper-connections + n-gram embedding, MTP head dropped) --
        CatalogEntry(
            id: "qwen4-35b-a3b-q4",
            displayName: "Qwen4 35B-A3B",
            repoId: qwen4RepoId,
            description: "Qwen4 MoE, 3B active per token. 4-bit experts streamed from storage; "
                + "11.5GB n-gram table is read row-by-row from storage, never loaded into RAM.",
            totalSizeBytes: makeQwen4FileList().reduce(0) { $0 + $1.sizeBytes },
            quantization: "4-bit",
            expertLayers: 40,
            files: makeQwen4FileList(),
            downloadBase: qwen4ReleaseURL
        ),
    ]

    /// Built-in models plus repos the user added from Hugging Face.
    static var all: [CatalogEntry] { models + CustomModels.entries }

    /// The qwen4-convert workflow publishes the files as assets of this GitHub release
    /// (free, and needs no Hugging Face account or token).
    static let qwen4RepoId = "u-tek/Flash-iOS"
    static let qwen4ReleaseURL = "https://github.com/u-tek/Flash-iOS/releases/download/model-qwen4-35b-a3b"

    /// Small files a model gained after it was first offered, by entry id: phones that already
    /// have the rest fetch just these (DownloadManager.fetchAdditions).
    static let additions = ["qwen4-35b-a3b-q4": ["qsa_indexer.bin"]]

    // Rows per n-gram head (config.json flashmoe.ngram.head_vocab_sizes); 72 bytes per row
    // (128 dims, MLX 4-bit, group 64: 64 B packed + 2x2 B scales + 2x2 B biases).
    private static let qwen4NgramRows: [UInt64] = [
        10_000_019, 10_000_079, 10_000_103, 10_000_121, 10_000_139, 10_000_141, 10_000_169, 10_000_189,
        10_000_223, 10_000_229, 10_000_247, 10_000_253, 10_000_261, 10_000_271, 10_000_303, 10_000_339,
    ]

    // MARK: - Helpers

    private static func makeTieredFileList() -> [RepoFile] {
        let configFiles: [(String, UInt64)] = [
            ("config.json", 3_809),
            ("model_weights.json", 251_539),
            ("model_weights.bin", 1_378_869_376),
            ("vocab.bin", 3_360_287),
            ("tokenizer.json", 19_989_343),
            ("tokenizer.bin", 8_201_040),
        ]
        // Variable-size tiered expert layers (hot=4-bit, cold=2-bit)
        let layerSizes: [UInt64] = [
            337_379_328, 349_175_808, 342_097_920, 331_087_872, 320_077_824,
            301_989_888, 301_989_888, 289_406_976, 285_474_816, 294_125_568,
            305_922_048, 306_708_480, 297_271_296, 293_339_136, 282_329_088,
            288_620_544, 287_834_112, 292_552_704, 280_756_224, 287_834_112,
            282_329_088, 283_115_520, 301_989_888, 305_135_616, 294_125_568,
            294_125_568, 281_542_656, 292_552_704, 296_484_864, 298_844_160,
            289_406_976, 291_766_272, 301_989_888, 302_776_320, 305_135_616,
            300_417_024, 298_057_728, 304_349_184, 301_989_888, 309_854_208,
        ]
        var files = configFiles.map { RepoFile(filename: $0.0, sizeBytes: $0.1) }
        files.append(RepoFile(filename: "packed_experts_tiered/tiered_manifest.json", sizeBytes: 1_005_120))
        for (i, size) in layerSizes.enumerated() {
            files.append(RepoFile(
                filename: String(format: "packed_experts_tiered/layer_%02d.bin", i),
                sizeBytes: size
            ))
        }
        return files
    }

    private static func makeQwen4FileList() -> [RepoFile] {
        var files = makeFileList(
            configFiles: [
                ("config.json", 5_883),
                ("model_weights.json", 236_532),
                ("model_weights.bin", 1_767_460_992),
                ("vocab.bin", 2_339_646),
                ("tokenizer.json", 9_833_560),
                ("tokenizer.bin", 8_201_040),
                ("qsa_indexer.bin", 13_940_224),   // which earlier words count in long chats
            ],
            expertLayers: 40,
            expertLayerSize: 452_984_832
        )
        for (i, rows) in qwen4NgramRows.enumerated() {
            files.append(RepoFile(filename: String(format: "ngram/head_%02d.bin", i), sizeBytes: rows * 72))
        }
        return files
    }

    private static func makeFileList(
        configFiles: [(String, UInt64)],
        expertLayers: Int,
        expertLayerSize: UInt64
    ) -> [RepoFile] {
        var files = configFiles.map { RepoFile(filename: $0.0, sizeBytes: $0.1) }
        for i in 0..<expertLayers {
            files.append(RepoFile(
                filename: String(format: "packed_experts/layer_%02d.bin", i),
                sizeBytes: expertLayerSize
            ))
        }
        return files
    }
}
