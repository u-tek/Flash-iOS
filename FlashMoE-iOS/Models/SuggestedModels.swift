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
    var id: String { repo }

    var spec: ModelSpec {
        ModelSpec(runtime: runtime, totalParams: params, weightBytes: weightBytes, bitsPerWeight: 4.5, attention: attention)
    }
}

enum SuggestedModels {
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
    ]
}
