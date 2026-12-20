/*
 * SuggestedModels.swift — a short list of on-device models to start with, shown
 * at the top of the Hugging Face screen. Each family here (Qwen3.5 dense, Gemma 4,
 * Qwen3.5 GGUF) runs through the same engines in CI on a real model
 * (.github/workflows/local-engines-test.yml), so these are known to load and
 * answer, not just guessed from tags. Edit the list here; the screen follows.
 */

import Foundation
import HubKit

struct SuggestedModel: Identifiable {
    let repo: String
    let title: String
    let note: String
    let runtime: ModelRuntime
    let params: Double
    let weightBytes: UInt64
    var vision = false
    var tools = false
    var attention: AttentionLayout? = nil
    /// Shown only on phones with at least this much memory.
    var minRAMBytes: UInt64 = 0
    var id: String { repo }

    var spec: ModelSpec {
        ModelSpec(runtime: runtime, totalParams: params, weightBytes: weightBytes, bitsPerWeight: 4.5, attention: attention)
    }
}

enum SuggestedModels {
    /// The picks this phone has the memory for.
    static var forThisPhone: [SuggestedModel] {
        all.filter { ProcessInfo.processInfo.physicalMemory >= $0.minRAMBytes }
    }

    static let all: [SuggestedModel] = [
        SuggestedModel(repo: "mlx-community/Qwen3.5-4B-4bit", title: "Qwen3.5 4B",
                       note: "The everyday pick: quick, reads photos, uses tools.",
                       runtime: .mlx, params: 4.0e9, weightBytes: 3_030_000_000, vision: true, tools: true),
        SuggestedModel(repo: "mlx-community/Qwen3.5-9B-4bit", title: "Qwen3.5 9B",
                       note: "Noticeably smarter, slower. Reads photos, uses tools.",
                       runtime: .mlx, params: 9.0e9, weightBytes: 5_950_000_000, vision: true, tools: true),
        SuggestedModel(repo: "mlx-community/gemma-4-e4b-it-4bit", title: "Gemma 4 E4B",
                       note: "Google's phone-sized model. Good writing, reads photos.",
                       runtime: .mlx, params: 8.0e9, weightBytes: 5_150_000_000, vision: true),
        SuggestedModel(repo: "mlx-community/Qwen3.5-2B-4bit", title: "Qwen3.5 2B",
                       note: "Fastest useful model: short answers, photos, tools.",
                       runtime: .mlx, params: 2.0e9, weightBytes: 1_720_000_000, vision: true, tools: true),
        SuggestedModel(repo: "unsloth/Qwen3.5-4B-GGUF", title: "Qwen3.5 4B (GGUF)",
                       note: "The llama.cpp build of the 4B, for comparison. Reads photos.",
                       runtime: .gguf, params: 4.0e9, weightBytes: 3_410_000_000, vision: true),
        // dense 30B: every token reads all 8 GB, so it only fits 12 GB phones, at 2-bit, text only.
        // Not CI-tested (no runner has the memory); llama.cpp b13361 and mlx-swift-lm 3.33 know the architecture.
        SuggestedModel(repo: "AtomicChat/Muse-Glimmer-1.5-30B-GGUF", title: "Muse Glimmer 1.5 30B",
                       note: "Meta's new 30B, strong at agents and code. Pick IQ2_XXS · text only (8 GB).",
                       runtime: .gguf, params: 30.0e9, weightBytes: 7_960_000_000,
                       attention: AttentionLayout(fullLayers: 13, windowLayers: 39, window: 2048, kvHeads: 2, headDim: 128),
                       minRAMBytes: 11_000_000_000),
    ]
}
