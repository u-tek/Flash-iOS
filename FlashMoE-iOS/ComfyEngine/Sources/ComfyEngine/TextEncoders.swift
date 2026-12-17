// Prompt → conditioning, as ComfyUI's CLIPTextEncode does it for each model:
// the model's chat template, Qwen's tokenizer, the text encoder's hidden states.
import Foundation
import MLX
import Tokenizers

/// Qwen's BPE tokenizer from a model folder (tokenizer.json + tokenizer_config.json).
public final class QwenTokenizer {
    let tokenizer: any Tokenizer

    public init(folder: URL) async throws {
        tokenizer = try await AutoTokenizer.from(modelFolder: folder)
    }

    /// Token ids with special tokens (<|im_start|> …) recognised, none added.
    public func encode(_ text: String) -> [Int] {
        tokenizer.encode(text: text, addSpecialTokens: false)
    }
}

/// Z-Image's text encoder: Qwen3-4B, hidden state after the second-to-last layer.
public final class ZImageTextEncoder {
    public static let template = "<|im_start|>user\n{}<|im_end|>\n<|im_start|>assistant\n"
    let tokenizer: QwenTokenizer
    let encoder: Qwen3Encoder

    /// A model folder: Qwen3-4B weights (safetensors in HF / ComfyUI / mlx-community layout)
    /// with config.json and the tokenizer files.
    public convenience init(folder: URL, dtype: DType) async throws {
        try await self.init(weights: WeightStore.safetensorsFiles(in: folder), support: folder, dtype: dtype)
    }

    /// Weights files plus a folder with config.json (optional) and the tokenizer files.
    public init(weights: [URL], support: URL, dtype: DType) async throws {
        tokenizer = try await QwenTokenizer(folder: support)
        let store = try WeightStore(files: weights, dtype: dtype)
        let config = readConfig(support)
        store.applyMLXConfig(config)
        let layers = store.count("model.layers.")
        encoder = try Qwen3Encoder(store: store, prefix: "model.", lastLayer: layers - 2, config: config)
    }

    public var arrays: [MLXArray] { encoder.arrays }

    public func tokens(_ prompt: String) -> [Int] {
        tokenizer.encode(Self.template.replacingOccurrences(of: "{}", with: prompt))
    }

    /// [1, L, 2560] conditioning for a prompt.
    public func encode(_ prompt: String) -> MLXArray {
        encoder(tokens(prompt)).asType(.float32)
    }
}

/// MOSS-Image's text encoder: Qwen3.5-9B, last hidden state after the final norm, with the
/// chat template left open in a think block (ComfyUI's MOSSImageTokenizer).
public final class MOSSImageTextEncoder {
    public static let template = "<|im_start|>user\n{}<|im_end|>\n<|im_start|>assistant\n<think>\n"
    let tokenizer: QwenTokenizer
    let encoder: Qwen35Encoder

    public convenience init(folder: URL, dtype: DType) async throws {
        try await self.init(weights: WeightStore.safetensorsFiles(in: folder), support: folder, dtype: dtype)
    }

    /// Weights files (HF / ComfyUI / mlx-community layout) plus a folder with config.json
    /// (optional) and the tokenizer files.
    public init(weights: [URL], support: URL, dtype: DType) async throws {
        tokenizer = try await QwenTokenizer(folder: support)
        let store = try WeightStore(files: weights, dtype: dtype)
        let config = readConfig(support)
        store.applyMLXConfig(config)
        // the vision tower, LM head and MTP head are never used for conditioning
        for p in ["model.visual.", "visual.", "vision_tower.", "lm_head.", "model.lm_head.",
                  "language_model.lm_head.", "mtp.", "model.mtp."] { store.remove(prefix: p) }
        encoder = try Qwen35Encoder(store: store, config: config)
    }

    public var arrays: [MLXArray] { encoder.arrays }

    /// For checking: the step-by-step recurrence instead of MLX's fused kernel.
    public var useFastKernel: Bool {
        get { encoder.useFastKernel }
        set { encoder.useFastKernel = newValue }
    }

    public func tokens(_ prompt: String) -> [Int] {
        if prompt.hasPrefix("<|im_start|>") { return tokenizer.encode(prompt) }
        // Python's str.strip()
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return tokenizer.encode(Self.template.replacingOccurrences(of: "{}", with: text))
    }

    /// [1, L, 4096] conditioning for a prompt.
    public func encode(_ prompt: String) -> MLXArray {
        encoder(tokens(prompt)).asType(.float32)
    }
}

func readConfig(_ folder: URL) -> [String: Any] {
    guard let data = try? Data(contentsOf: folder.appendingPathComponent("config.json")),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
    return json
}
