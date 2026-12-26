// Qwen3 as a text encoder (ComfyUI's Qwen3_4B for Z-Image): the hidden state
// after a chosen layer, no final norm, causal attention. Reads Hugging Face
// layouts (ComfyUI's qwen_3_4b.safetensors, Qwen/Qwen3-4B) and mlx-community's
// quantized versions (Qwen3-4B-4bit, -8bit).
import Foundation
import MLX

public final class Qwen3Encoder {
    struct Layer {
        let inputNorm, postNorm, qNorm, kNorm: MLXArray
        let q, k, v, o, gate, up, down: QLinear
    }

    let embed: QEmbedding
    let layers: [Layer]
    let nHeads, nKV, headDim: Int
    let eps: Float
    let ropeTheta: Float

    /// Builds layers 0…`lastLayer` (later ones are dropped from the store, so never read).
    /// `config` is the model's config.json (for eps and RoPE θ); defaults are Qwen3's.
    public init(store: WeightStore, prefix: String = "model.", lastLayer: Int? = nil,
                config: [String: Any] = [:]) throws {
        let total = store.count(prefix + "layers.")
        guard total > 0 else { throw EngineError.badModel("Not a Qwen3 text encoder (no \(prefix)layers.*)") }
        let last = min(lastLayer ?? total - 1, total - 1)
        for i in (last + 1)..<max(last + 1, total) { store.remove(prefix: "\(prefix)layers.\(i).") }

        eps = Float((config["rms_norm_eps"] as? Double) ?? 1e-6)
        ropeTheta = Float((config["rope_theta"] as? Double) ?? 1_000_000)
        embed = try store.embedding(prefix + "embed_tokens")

        var layers: [Layer] = []
        for i in 0...last {
            let p = "\(prefix)layers.\(i)."
            layers.append(Layer(
                inputNorm: try store.tensor(p + "input_layernorm.weight"),
                postNorm: try store.tensor(p + "post_attention_layernorm.weight"),
                qNorm: try store.tensor(p + "self_attn.q_norm.weight"),
                kNorm: try store.tensor(p + "self_attn.k_norm.weight"),
                q: try store.linear(p + "self_attn.q_proj"),
                k: try store.linear(p + "self_attn.k_proj"),
                v: try store.linear(p + "self_attn.v_proj"),
                o: try store.linear(p + "self_attn.o_proj"),
                gate: try store.linear(p + "mlp.gate_proj"),
                up: try store.linear(p + "mlp.up_proj"),
                down: try store.linear(p + "mlp.down_proj")))
        }
        self.layers = layers
        headDim = layers[0].qNorm.dim(0)
        nHeads = layers[0].q.outFeatures / headDim
        nKV = layers[0].k.outFeatures / headDim
    }

    public var arrays: [MLXArray] {
        var out = embed.table.arrays
        for l in layers {
            out += [l.inputNorm, l.postNorm, l.qNorm, l.kNorm]
            for lin in [l.q, l.k, l.v, l.o, l.gate, l.up, l.down] { out += lin.arrays }
        }
        return out
    }

    /// Hidden states [1, L, hidden] after the last loaded layer.
    public func callAsFunction(_ tokens: [Int]) -> MLXArray {
        hiddenStates(tokens, taps: [layers.count])[0]
    }

    /// The hidden states entering each layer in `taps` (raw, no norm; `layers.count` is the
    /// last layer's output), as ComfyUI's `intermediate_output` list gives them.
    /// `realTokens`: only the first that many tokens can be attended to (ComfyUI's
    /// attention mask for right padding); nil attends to all (causal only).
    public func hiddenStates(_ tokens: [Int], taps: [Int], realTokens: Int? = nil) -> [MLXArray] {
        let n = tokens.count
        var x = embed(MLXArray(tokens.map { Int32($0) }))[.newAxis]
        let rope = RopeTable(positions: Array(0..<n), dims: headDim, theta: ropeTheta)
        var mask: MLXFast.ScaledDotProductAttentionMaskMode = .causal
        if let real = realTokens, real < n {
            // causal plus key padding: query i sees keys j ≤ i with j < real
            let idx = (0..<n).map { Int32($0) }
            let i = MLXArray(idx, [n, 1]), j = MLXArray(idx, [1, n])
            let keep = logicalAnd(j .<= i, j .< MLXArray(Int32(real)))
            mask = .array(which(keep, MLXArray(Float(0)), MLXArray(Float(-1e9))).asType(x.dtype))
        }
        var out: [MLXArray] = []
        for (li, layer) in layers.enumerated() {
            if taps.contains(li) { out.append(x) }
            let h = rmsNorm(x, layer.inputNorm, eps: eps)
            var q = layer.q(h).reshaped([1, n, nHeads, headDim])
            var k = layer.k(h).reshaped([1, n, nKV, headDim])
            let v = layer.v(h).reshaped([1, n, nKV, headDim])
            q = applyRopeSplitHalf(rmsNorm(q, layer.qNorm, eps: eps), rope)
            k = applyRopeSplitHalf(rmsNorm(k, layer.kNorm, eps: eps), rope)
            x = x + layer.o(attention(q, k, v, mask: mask))
            let m = rmsNorm(x, layer.postNorm, eps: eps)
            x = x + layer.down(silu(layer.gate(m), times: layer.up(m)))
            eval(x)
        }
        if taps.contains(layers.count) { out.append(x) }
        return out
    }
}
