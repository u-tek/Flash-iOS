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

    /// `folder`: Qwen3-4B weights (safetensors, any of HF / ComfyUI / mlx-community layouts)
    /// with config.json and the tokenizer files.
    public init(folder: URL, dtype: DType) async throws {
        tokenizer = try await QwenTokenizer(folder: folder)
        let store = try WeightStore(files: WeightStore.safetensorsFiles(in: folder), dtype: dtype)
        var config: [String: Any] = [:]
        if let data = try? Data(contentsOf: folder.appendingPathComponent("config.json")),
           let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
            config = json
            store.applyMLXConfig(json)
        }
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
