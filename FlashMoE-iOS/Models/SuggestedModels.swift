/*
 * SuggestedModels.swift — the short list of recommended on-device models: one for each
 * job, shown on the Models and Hugging Face screens and offered on first launch.
 * Edit the list here; the screens follow. A role can have more than one, the best first: each
 * phone sees the first that fits in the memory iOS gives the app (6.0 GB on an iPhone Duo).
 *
 * Every pick answers, follows up and calls a tool through the app's own engines on a Mac
 * in CI, from the very file named here (tools/ci/test_picks.sh; keep the list in
 * .github/workflows/local-engines-test.yml the same). The big one is the app's own
 * Flash-MoE model, tested by qwen4-engine-test.yml.
 */

import Foundation
import HubKit

struct SuggestedModel: Identifiable {
    /// What it's for: "Super quick"
    let role: String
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
    var bits = 4.5
    var vision = false
    /// The repo has a vision file, but with it the model wouldn't fit.
    var textOnly = false
    var tools = true
    var attention: AttentionLayout? = nil
    var id: String { repo }

    var spec: ModelSpec {
        ModelSpec(runtime: runtime, totalParams: params, activeParams: activeParams, weightBytes: weightBytes,
                  lookedUpBytes: lookedUpBytes, bitsPerWeight: bits, attention: attention)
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

enum SuggestedModels {
    static let all: [SuggestedModel] = [
        SuggestedModel(role: "Quick", repo: "prism-ml/Ternary-Bonsai-2-9B-gguf", title: "Bonsai 2 9B",
                       runtime: .gguf, quant: "Q2_0", params: 9.0e9, weightBytes: 3_180_000_000, bits: 2.3, vision: true,
                       attention: AttentionLayout(fullLayers: 8, kvHeads: 4, headDim: 256, stateBytes: 50_000_000)),
        SuggestedModel(role: "Super quick", repo: "LiquidAI/LFM3-1.7B-GGUF", title: "LFM3 1.7B",
                       runtime: .gguf, quant: "Q4_0", params: 1.73e9, weightBytes: 1_050_000_000,
                       attention: AttentionLayout(fullLayers: 6, windowLayers: 5, window: 256, kvHeads: 4, headDim: 128)),
        SuggestedModel(role: "Small", repo: "unsloth/Qwen3.5-0.8B-GGUF", title: "Qwen3.5 0.8B",
                       runtime: .gguf, quant: "Q4_K_M", params: 0.85e9, weightBytes: 740_000_000, bits: 5, vision: true,
                       attention: AttentionLayout(fullLayers: 6, kvHeads: 2, headDim: 256, stateBytes: 19_000_000)),
        SuggestedModel(role: "Heavy", repo: "bartowski/MiniCPM5-15B-A2.5B-GGUF", title: "MiniCPM5 15B",
                       runtime: .gguf, quant: "IQ3_XXS", params: 15.0e9, activeParams: 2.5e9, weightBytes: 6_850_000_000, bits: 3.65,
                       attention: AttentionLayout(fullLayers: 28, kvHeads: 2, headDim: 128)),
        SuggestedModel(role: "Heavier", repo: "ISTA-DASLab/Inkling-2-Mini-GSQ-RCO-GGUF", title: "Inkling 2 Mini",
                       runtime: .gguf, quant: "IQ2_S", params: 26.4e9, activeParams: 3.5e9, weightBytes: 8_980_000_000,
                       lookedUpBytes: 926_000_000, bits: 2.75, textOnly: true,
                       // the middle 12 of its 24 layers run three times, each time with a cache of their own
                       attention: AttentionLayout(fullLayers: 8, windowLayers: 40, window: 1024, kvHeads: 8, headDim: 128)),
        SuggestedModel(role: "Smartest", repo: "prism-ml/Ternary-Bonsai-2.5-27B-GGUF", title: "Bonsai 2.5 27B",
                       runtime: .gguf, quant: "Q2_0", params: 26.9e9, weightBytes: 7_673_194_848, bits: 2.3, textOnly: true,
                       attention: AttentionLayout(fullLayers: 16, kvHeads: 4, headDim: 256, stateBytes: 151_000_000)),
        SuggestedModel(role: "Code", repo: "JetBrains/Mellum2.1-12B-A2.5B-Instruct-GGUF", title: "Mellum 2.1 12B",
                       runtime: .gguf, quant: "MXFP4", params: 12.0e9, activeParams: 2.5e9, weightBytes: 7_030_000_000, bits: 4.25,
                       attention: AttentionLayout(fullLayers: 7, windowLayers: 21, window: 1024, kvHeads: 4, headDim: 128)),
        SuggestedModel(role: "Photos", repo: "mlx-community/Qwen3.5-4B-4bit", title: "Qwen3.5 4B",
                       runtime: .mlx, params: 4.5e9, weightBytes: 3_030_000_000, vision: true,
                       attention: AttentionLayout(fullLayers: 8, kvHeads: 2, headDim: 256, stateBytes: 50_000_000)),
    ]

    /// The ones for this phone.
    static func list(for device: DeviceSpec) -> [SuggestedModel] {
        var out: [SuggestedModel] = []
        for m in all where !out.contains(where: { $0.role == m.role }) {
            if ModelFit.estimate(m.spec, on: device, checkDisk: false).verdict != .tooBig { out.append(m) }
        }
        return out
    }

    /// The pick a file of a repo is, if it is one: what is known about it is exact.
    static func of(repo: String?, file: String?) -> SuggestedModel? {
        guard let repo else { return nil }
        return all.first { $0.repo == repo && ($0.quant == nil || $0.quant == file.flatMap(ModelFit.ggufQuant)) }
    }

    /// What first launch offers.
    static var first: SuggestedModel { all[0] }

    /// The app's own big model: its experts stay in storage.
    static var biggest: CatalogEntry? { ModelCatalog.models.first { $0.repoId == ModelCatalog.qwen4RepoId } }

    static func spec(_ e: CatalogEntry) -> ModelSpec {
        let named = ModelFit.params(fromName: e.displayName)
        return ModelSpec(runtime: .flashMoE, totalParams: named.total, activeParams: named.active, weightBytes: e.totalSizeBytes,
                         residentBytes: e.files.first { $0.filename == "model_weights.bin" }?.sizeBytes, contextTokens: 8192)
    }
}
