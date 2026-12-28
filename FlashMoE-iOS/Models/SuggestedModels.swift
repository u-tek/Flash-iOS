/*
 * SuggestedModels.swift — the recommended on-device models, by what they're for: shown in the
 * model picker and on the Models and Hugging Face screens, and offered on first launch.
 * Edit the list here; the screens follow. Within a group the best comes first, and each phone
 * sees the ones that fit in the memory iOS gives the app (6.0 GB on an iPhone Duo).
 *
 * The picks up to December 2026 answered, followed up and called a tool (and named a colour,
 * if they take photos) from the very file named here, through the app's own engines on a Mac
 * in CI (tools/ci/test_picks.sh, .github/workflows/local-engines-test.yml). ZAYA and Dory did
 * so on Linux, with the same llama.cpp on a CPU; Web Coder is the Qwen3.5 the others are.
 * The big one is the app's own Flash-MoE model, tested by qwen4-engine-test.yml.
 * Their published results are in HubKit's ModelScores.swift.
 */

import Foundation
import HubKit

/// The groups, in the order they're shown.
enum ModelPurpose: String, CaseIterable, Identifiable {
    case quick = "Quick", superQuick = "Super quick", small = "Small", photos = "Photos",
         tools = "Tools", code = "Code", heavy = "Heavy"
    var id: String { rawValue }
}

struct SuggestedModel: Identifiable {
    let purpose: ModelPurpose
    /// A few words each: "Everyday chats", "Photos"
    let goodFor: [String]
    let repo: String
    let title: String
    let runtime: ModelRuntime
    /// GGUF: which of the repo's files, by its quant ("Q2_0").
    var quant: String? = nil
    let params: Double
    var activeParams: Double? = nil
    /// The whole download.
    let weightBytes: UInt64
    /// Of that, what is only looked up in the file (ModelSpec.lookedUpBytes).
    var lookedUpBytes: UInt64? = nil
    /// nil when the model was trained at this size, so nothing is lost by it.
    var bits: Double? = nil
    /// ModelSpec.passes
    var passes = 1.0
    var vision = false
    /// The repo has a vision file, but with it the model wouldn't fit.
    var textOnly = false
    var attention: AttentionLayout? = nil
    var id: String { entryId }

    var spec: ModelSpec {
        ModelSpec(runtime: runtime, totalParams: params, activeParams: activeParams, weightBytes: weightBytes,
                  lookedUpBytes: lookedUpBytes, bitsPerWeight: bits, attention: attention, passes: passes)
    }

    /// Its download's id, before the repo has been looked up.
    var entryId: String { HuggingFace.entryID(repo, textOnly ? quant.map { $0 + "-text" } : quant) }

    /// The one to download, of what the repo offers.
    func pick(_ all: [HuggingFace.Variant]) -> HuggingFace.Variant? {
        let mine = all.filter { $0.entry.engine == runtime }
        guard let quant else { return mine.first }
        let same = mine.filter { $0.entry.quantization == quant }
        return same.first { ($0.entry.vision == true) == vision } ?? same.first
    }
}

/// A recommended model as the screens show it: one of the picks, or the app's own big one.
struct RecommendedModel: Identifiable {
    /// Its download's id.
    let id: String
    let repo: String
    let name: String
    let goodFor: [String]
    let bytes: UInt64
    let vision: Bool
    let spec: ModelSpec
    fileprivate let pick: SuggestedModel?
    fileprivate let entry: CatalogEntry?
    /// GGUF: which of the repo's files, by its quant.
    var quant: String? { pick?.quant ?? entry?.quantization }

    init(_ m: SuggestedModel) {
        id = m.entryId; repo = m.repo; name = m.title; goodFor = m.goodFor; bytes = m.weightBytes
        vision = m.vision; spec = m.spec; pick = m; entry = nil
    }

    init(_ e: CatalogEntry, name: String, goodFor: [String]) {
        id = e.id; repo = e.repoId; self.name = name; self.goodFor = goodFor; bytes = e.totalSizeBytes
        vision = e.vision == true; spec = SuggestedModels.spec(e); pick = nil; entry = e
    }

    struct NotOffered: LocalizedError { let errorDescription: String? }

    /// What to download; looks the repo up first when it's on Hugging Face.
    @MainActor func find() async throws -> CatalogEntry {
        if let entry { return entry }
        let found = try await HuggingFace.options(repo)
        guard let v = pick?.pick(found.variants) else { throw NotOffered(errorDescription: found.problem ?? "Couldn’t find \(name)") }
        CustomModels.add(v.entry)
        return v.entry
    }
}

struct RecommendedGroup: Identifiable {
    let purpose: ModelPurpose
    var models: [RecommendedModel]
    var id: ModelPurpose { purpose }
}

/// Layouts that several picks share.
private extension AttentionLayout {
    static let qwen2B = AttentionLayout(fullLayers: 6, kvHeads: 2, headDim: 256, stateBytes: 19_000_000)
    static let qwen9B = AttentionLayout(fullLayers: 8, kvHeads: 4, headDim: 256, stateBytes: 50_000_000)
    static let qwen27B = AttentionLayout(fullLayers: 16, kvHeads: 4, headDim: 256, stateBytes: 151_000_000)
    static let lfm3 = AttentionLayout(fullLayers: 6, windowLayers: 5, window: 256, kvHeads: 4, headDim: 128)
}

enum SuggestedModels {
    /// Dory 2.0: 28 layers, and 24 it can run up to four times over.
    private static let dory = Looping(key: "dory2.num_loops", most: 4, layers: 28, looped: 24, attention: 3, loopedAttention: 3,
                                      kvHeads: 8, headDim: 128, stateBytes: 9_437_184, loopedStateBytes: 8_650_752)

    static let all: [SuggestedModel] = [
        // quick
        SuggestedModel(purpose: .quick, goodFor: ["Everyday chats", "Photos"], repo: "prism-ml/Ternary-Bonsai-2-9B-gguf", title: "Bonsai 2 9B",
                       runtime: .gguf, quant: "Q2_0", params: 9.0e9, weightBytes: 3_180_000_000, vision: true, attention: .qwen9B),
        SuggestedModel(purpose: .quick, goodFor: ["Instructions", "Code"], repo: "ibm-granite/granite-4.2-3b-GGUF", title: "Granite 4.2 3B",
                       runtime: .gguf, quant: "Q4_K_M", params: 3.66e9, weightBytes: 2_244_011_552, lookedUpBytes: 144_506_880, bits: 4.85,
                       attention: AttentionLayout(fullLayers: 40, kvHeads: 8, headDim: 64)),
        SuggestedModel(purpose: .quick, goodFor: ["Everyday chats", "Photos"], repo: "prism-ml/Ternary-Bonsai-2-4B-gguf", title: "Bonsai 2 4B",
                       runtime: .gguf, quant: "Q2_0", params: 4.21e9, weightBytes: 1_578_998_144, vision: true, attention: .qwen9B),
        // super quick
        SuggestedModel(purpose: .superQuick, goodFor: ["Instructions", "Tools"], repo: "LiquidAI/LFM3-1.7B-GGUF", title: "LFM3 1.7B",
                       runtime: .gguf, quant: "Q4_0", params: 1.73e9, weightBytes: 1_050_000_000, bits: 4.5, attention: .lfm3),
        SuggestedModel(purpose: .superQuick, goodFor: ["Maths", "Science"], repo: "openbmb/MiniCPM5-2B-GGUF", title: "MiniCPM5 2B",
                       runtime: .gguf, quant: "Q4_K_M", params: 2.52e9, weightBytes: 1_561_318_368, lookedUpBytes: 150_405_120, bits: 4.85,
                       attention: AttentionLayout(fullLayers: 42, kvHeads: 2, headDim: 128)),
        // small
        SuggestedModel(purpose: .small, goodFor: ["Short questions", "Photos"], repo: "unsloth/Qwen3.5-0.8B-GGUF", title: "Qwen3.5 0.8B",
                       runtime: .gguf, quant: "Q4_K_M", params: 0.85e9, weightBytes: 740_000_000, bits: 5, vision: true, attention: .qwen2B),
        SuggestedModel(purpose: .small, goodFor: ["Short questions", "Photos"], repo: "prism-ml/Ternary-Bonsai-2-2B-gguf", title: "Bonsai 2 2B",
                       runtime: .gguf, quant: "Q2_0", params: 1.88e9, weightBytes: 911_353_856, vision: true, attention: .qwen2B),
        // photos
        SuggestedModel(purpose: .photos, goodFor: ["Photos", "Everyday chats"], repo: "mlx-community/Qwen3.5-4B-4bit", title: "Qwen3.5 4B",
                       runtime: .mlx, params: 4.5e9, weightBytes: 3_030_000_000, bits: 4.5, vision: true,
                       attention: AttentionLayout(fullLayers: 8, kvHeads: 2, headDim: 256, stateBytes: 50_000_000)),
        SuggestedModel(purpose: .photos, goodFor: ["Charts", "Text in photos"], repo: "LiquidAI/LFM3-VL-2B-GGUF", title: "LFM3-VL 2B",
                       runtime: .gguf, quant: "Q4_0", params: 1.73e9, weightBytes: 1_252_647_520, bits: 4.5, vision: true, attention: .lfm3),
        SuggestedModel(purpose: .photos, goodFor: ["Photos", "Short questions"], repo: "unsloth/Qwen3.5-2B-GGUF", title: "Qwen3.5 2B",
                       runtime: .gguf, quant: "Q4_K_M", params: 1.88e9, weightBytes: 1_949_063_104, bits: 4.85, vision: true, attention: .qwen2B),
        // tools
        SuggestedModel(purpose: .tools, goodFor: ["Tools", "Photos"], repo: "nvidia/NVIDIA-Nemotron-3.5-Bolt-E4B-4GB", title: "Nemotron 3.5 Bolt",
                       runtime: .gguf, quant: "Q4_K_M", params: 7.52e9, weightBytes: 7_171_998_464, lookedUpBytes: 2_994_733_056, bits: 4.85,
                       // 18 of its 42 layers share the caches of the others
                       vision: true, attention: AttentionLayout(fullLayers: 4, windowLayers: 20, window: 512, kvHeads: 2, headDim: 512)),
        // code
        SuggestedModel(purpose: .code, goodFor: ["Code", "Fixing code", "Maths"], repo: "maternion/Nemotron-Labs-Dory2.0-4B-GGUF", title: "Dory 2.0 4B",
                       runtime: .gguf, quant: "Q4_K_M", params: 4.12e9, weightBytes: 2_763_124_960, lookedUpBytes: 276_824_064, bits: 4.85,
                       // going round its loop twice, as its makers advise; the phone's own setting comes with the file (LoopChoice)
                       passes: dory.passes(2), attention: dory.attention(2)),
        SuggestedModel(purpose: .code, goodFor: ["Fixing code", "Tools"], repo: "mradermacher/ZAYA1.5-8B-Diffusion-i1-GGUF", title: "ZAYA1.5 8B",
                       runtime: .gguf, quant: "IQ4_XS", params: 8.84e9, activeParams: 1.29e9, weightBytes: 5_010_813_088, bits: 4.3,
                       attention: AttentionLayout(fullLayers: 40, kvHeads: 2, headDim: 128)),
        SuggestedModel(purpose: .code, goodFor: ["Websites", "Slides"], repo: "ccore/CCORE-Web-Coder-4B", title: "Web Coder 4B",
                       runtime: .gguf, quant: "Q4_K_M", params: 4.21e9, weightBytes: 2_708_804_160, bits: 4.85,
                       textOnly: true, attention: .qwen9B),
        SuggestedModel(purpose: .code, goodFor: ["Code"], repo: "JetBrains/Mellum2.1-12B-A2.5B-Instruct-GGUF", title: "Mellum 2.1 12B",
                       runtime: .gguf, quant: "MXFP4", params: 12.0e9, activeParams: 2.5e9, weightBytes: 7_030_000_000, bits: 4.25,
                       attention: AttentionLayout(fullLayers: 7, windowLayers: 21, window: 1024, kvHeads: 4, headDim: 128)),
        SuggestedModel(purpose: .code, goodFor: ["Code", "Maths", "Science"], repo: "Nanbeige/Nanbeige4.3-3B-GGUF", title: "Nanbeige 4.3 3B",
                       runtime: .gguf, quant: "Q4_K_M", params: 4.17e9, weightBytes: 2_793_675_360, lookedUpBytes: 418_682_880, bits: 4.85,
                       // its 22 layers run twice, each time with a cache of their own
                       passes: 2, attention: AttentionLayout(fullLayers: 44, kvHeads: 8, headDim: 128)),
        SuggestedModel(purpose: .code, goodFor: ["Fixing code", "Tools"], repo: "bartowski/Ornith-1.5-9B-GGUF", title: "Ornith 1.5 9B",
                       runtime: .gguf, quant: "IQ4_XS", params: 8.95e9, weightBytes: 5_242_643_328, lookedUpBytes: 540_344_320, bits: 4.3,
                       textOnly: true, attention: .qwen9B),
        // heavy
        SuggestedModel(purpose: .heavy, goodFor: ["Maths", "Science", "Code"], repo: "bartowski/MiniCPM5-15B-A2.5B-GGUF", title: "MiniCPM5 15B",
                       runtime: .gguf, quant: "IQ3_XXS", params: 15.0e9, activeParams: 2.5e9, weightBytes: 6_850_000_000, bits: 3.65,
                       attention: AttentionLayout(fullLayers: 28, kvHeads: 2, headDim: 128)),
        SuggestedModel(purpose: .heavy, goodFor: ["Maths", "Science"], repo: "ISTA-DASLab/Inkling-2-Mini-GSQ-RCO-GGUF", title: "Inkling 2 Mini",
                       runtime: .gguf, quant: "IQ2_S", params: 26.4e9, activeParams: 3.5e9, weightBytes: 8_980_000_000,
                       lookedUpBytes: 926_000_000, bits: 2.75, textOnly: true,
                       // the middle 12 of its 24 layers run three times, each time with a cache of their own
                       attention: AttentionLayout(fullLayers: 8, windowLayers: 40, window: 1024, kvHeads: 8, headDim: 128)),
        SuggestedModel(purpose: .heavy, goodFor: ["Maths", "Knowledge", "Fixing code"], repo: "prism-ml/Ternary-Bonsai-2.5-27B-GGUF",
                       title: "Bonsai 2.5 27B", runtime: .gguf, quant: "Q2_0", params: 26.9e9, weightBytes: 7_673_194_848,
                       textOnly: true, attention: .qwen27B),
        SuggestedModel(purpose: .heavy, goodFor: ["Maths", "Knowledge", "Photos"], repo: "prism-ml/Bonsai-27B-gguf", title: "Bonsai 27B",
                       runtime: .gguf, quant: "Q1_0", params: 26.9e9, weightBytes: 4_432_699_360, lookedUpBytes: 178_790_400,
                       vision: true, attention: .qwen27B),
        SuggestedModel(purpose: .heavy, goodFor: ["Science", "Long documents"], repo: "unsloth/Qwen3.5-9B-GGUF", title: "Qwen3.5 9B",
                       runtime: .gguf, quant: "IQ4_XS", params: 8.95e9, weightBytes: 5_168_653_536, lookedUpBytes: 572_129_280, bits: 4.3,
                       textOnly: true, attention: .qwen9B),
        SuggestedModel(purpose: .heavy, goodFor: ["Instructions", "Knowledge"], repo: "ibm-granite/granite-4.2-8b-GGUF", title: "Granite 4.2 8B",
                       runtime: .gguf, quant: "Q3_K_L", params: 8.79e9, weightBytes: 4_699_897_984, lookedUpBytes: 176_619_520, bits: 4.3,
                       attention: AttentionLayout(fullLayers: 40, kvHeads: 8, headDim: 128)),
    ]

    /// The groups with something that runs on this phone.
    static func groups(for device: DeviceSpec) -> [RecommendedGroup] {
        ModelPurpose.allCases.compactMap { p in
            var repos = Set<String>()   // of one model in two sizes, the first that fits
            var models = all.filter { m in
                m.purpose == p && ModelFit.estimate(m.spec, on: device, checkDisk: false).verdict != .tooBig && repos.insert(m.repo).inserted
            }.map { RecommendedModel($0) }
            if p == .heavy, let e = fastest { models.append(RecommendedModel(e, name: fastestName, goodFor: biggestGoodFor + ["Photos"])) }
            if p == .heavy, let e = biggest { models.append(RecommendedModel(e, name: biggestName, goodFor: biggestGoodFor)) }
            return models.isEmpty ? nil : RecommendedGroup(purpose: p, models: models)
        }
    }

    /// The pick a file of a repo is, if it is one: what is known about it is exact.
    static func of(repo: String?, file: String?) -> SuggestedModel? {
        guard let repo else { return nil }
        return all.first { $0.repo == repo && ($0.quant == nil || $0.quant == file.flatMap(ModelFit.ggufQuant)) }
    }

    /// What first launch offers.
    static var first: SuggestedModel { all[0] }

    /// The app's own big model: its experts stay in storage.
    static let biggestName = "Qwen4 35B", biggestGoodFor = ["Hard questions"]
    static var biggest: CatalogEntry? { ModelCatalog.models.first { $0.repoId == ModelCatalog.qwen4RepoId } }

    /// The same model on the engine that shares the work with the Neural Engine, on phones that can.
    static let fastestName = "Qwen4 35B Fast"
    static var fastest: CatalogEntry? { ModelCatalog.models.first { $0.engine == .forge } }
    /// Its n-gram table (11.5 GB) is only looked up in its file.
    static let forge = ModelSpec(runtime: .forge, totalParams: 35e9, activeParams: 3e9, weightBytes: ModelCatalog.fast.totalSizeBytes,
                                 lookedUpBytes: 11_520_258_240, bitsPerWeight: 2.75, contextTokens: 8192)

    /// What the app calls one of its big models; nil for the others.
    static func bigName(_ id: String) -> String? { id == fastest?.id ? fastestName : id == biggest?.id ? biggestName : nil }

    static func spec(_ e: CatalogEntry) -> ModelSpec {
        if e.engine == .forge { return forge }
        let named = ModelFit.params(fromName: e.displayName)
        return ModelSpec(runtime: .flashMoE, totalParams: named.total, activeParams: named.active, weightBytes: e.totalSizeBytes,
                         residentBytes: e.files.first { $0.filename == "model_weights.bin" }?.sizeBytes, contextTokens: 8192)
    }
}
