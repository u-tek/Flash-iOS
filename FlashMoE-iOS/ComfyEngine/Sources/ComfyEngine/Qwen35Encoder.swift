// Qwen3.5 as a text encoder (ComfyUI's comfy/text_encoders/qwen35.py, used by
// MOSS-Image): three Gated DeltaNet (linear attention) layers to every gated
// full-attention layer, last hidden state after the final norm. Reads the
// Hugging Face / ComfyUI layout (qwen3.5_9b_bf16.safetensors, Qwen/Qwen3.5-9B)
// and mlx-community's quantized one (Qwen3.5-9B-4bit), whose norms are stored
// with the +1 already added and whose conv weights are [C, K, 1].
import Foundation
import MLX

public final class Qwen35Encoder {
    struct LinearAttn {
        let inQKV, inZ, inA, inB, out: QLinear
        let conv: MLXArray      // [C, K] depthwise causal conv
        let aLog, dtBias: MLXArray
        let norm: MLXArray      // RMSNormGated, plain weight
    }

    struct FullAttn {
        let q, k, v, o: QLinear
        let qNorm, kNorm: MLXArray
    }

    struct Layer {
        let linear: LinearAttn?
        let full: FullAttn?
        let inputNorm, postNorm: MLXArray
        let gate, up, down: QLinear
    }

    let embed: QEmbedding
    let layers: [Layer]
    let finalNorm: MLXArray?
    let eps: Float
    let ropeTheta: Float
    let rotaryDims: Int
    let nHeads, nKV, headDim: Int
    let nKeyHeads, keyHeadDim, nValueHeads, valueHeadDim: Int
    /// MLX's fused gated-delta kernel; false runs the step-by-step recurrence (for checking).
    public var useFastKernel = true

    /// MLX has two fused kernels for the recurrence and takes the one for the neural
    /// accelerators where there are any (A19 and later). The Macs the tests run on have none, so
    /// that one is untested here, and it reads values other threads of its group have just
    /// written without waiting for them. The other does the same sums on every GPU: always
    /// use it. MLX reads this once, before its first recurrence.
    private static let plainKernel: Void = { setenv("MLX_GATED_DELTA_CHUNK", "8", 1) }()
    /// The fused kernel has been compared with the recurrence on this device.
    nonisolated(unsafe) private static var checked = false

    /// `config` is the model's config.json (top level or `text_config`); sizes it lacks
    /// come from the weights.
    public init(store: WeightStore, config: [String: Any] = [:], finalNorm useFinalNorm: Bool = true) throws {
        _ = Self.plainKernel
        let found = ["model.language_model.", "language_model.model.", "model."]
            .first { store.has($0 + "layers.0.input_layernorm.weight") }
        guard let prefix = found else { throw EngineError.badModel("Not a Qwen3.5 text encoder (no layers.0.input_layernorm)") }
        let text = (config["text_config"] as? [String: Any]) ?? config
        let rope = (text["rope_parameters"] as? [String: Any]) ?? text
        eps = Float((text["rms_norm_eps"] as? Double) ?? 1e-6)
        ropeTheta = Float((rope["rope_theta"] as? Double) ?? 10_000_000)
        let partial = (rope["partial_rotary_factor"] as? Double) ?? (text["partial_rotary_factor"] as? Double) ?? 0.25
        keyHeadDim = (text["linear_key_head_dim"] as? Int) ?? 128

        // Raw checkpoints store conv weights [C, 1, K] and RMSNorm weights w for (1 + w);
        // mlx-community's are [C, K, 1] with the 1 already added (mlx-lm's sanitize).
        let total = store.count(prefix + "layers.")
        let firstConv = (0..<total).lazy.map { "\(prefix)layers.\($0).linear_attn.conv1d.weight" }.first { store.has($0) }
        let shifted = try firstConv.map { try store.raw($0).dim(-1) == 1 } ?? false
        func norm(_ key: String) throws -> MLXArray {
            let w = try store.tensor(key)
            return shifted ? w : w + MLXArray(1, dtype: w.dtype)
        }

        embed = try store.embedding(prefix + "embed_tokens")
        var layers: [Layer] = []
        for i in 0..<total {
            let p = "\(prefix)layers.\(i)."
            var linear: LinearAttn?
            var full: FullAttn?
            if store.has(p + "linear_attn.A_log") {
                let rawConv = try store.tensor(p + "linear_attn.conv1d.weight")
                let conv = rawConv.dim(-1) == 1 ? rawConv.squeezed(axis: -1) : rawConv.squeezed(axis: 1)
                linear = LinearAttn(
                    inQKV: try store.linear(p + "linear_attn.in_proj_qkv"),
                    inZ: try store.linear(p + "linear_attn.in_proj_z"),
                    inA: try store.linear(p + "linear_attn.in_proj_a"),
                    inB: try store.linear(p + "linear_attn.in_proj_b"),
                    out: try store.linear(p + "linear_attn.out_proj"),
                    conv: conv,
                    aLog: try store.raw(p + "linear_attn.A_log").asType(.float32),
                    dtBias: try store.raw(p + "linear_attn.dt_bias").asType(.float32),
                    norm: try store.tensor(p + "linear_attn.norm.weight"))
            } else {
                full = FullAttn(
                    q: try store.linear(p + "self_attn.q_proj"), k: try store.linear(p + "self_attn.k_proj"),
                    v: try store.linear(p + "self_attn.v_proj"), o: try store.linear(p + "self_attn.o_proj"),
                    qNorm: try norm(p + "self_attn.q_norm.weight"), kNorm: try norm(p + "self_attn.k_norm.weight"))
            }
            layers.append(Layer(
                linear: linear, full: full,
                inputNorm: try norm(p + "input_layernorm.weight"),
                postNorm: try norm(p + "post_attention_layernorm.weight"),
                gate: try store.linear(p + "mlp.gate_proj"), up: try store.linear(p + "mlp.up_proj"),
                down: try store.linear(p + "mlp.down_proj")))
        }
        guard !layers.isEmpty else { throw EngineError.badModel("Qwen3.5 text encoder has no layers") }
        self.layers = layers
        finalNorm = try (useFinalNorm ? norm(prefix + "norm.weight") : nil)

        guard let fa = layers.first(where: { $0.full != nil })?.full,
              let la = layers.first(where: { $0.linear != nil })?.linear else {
            throw EngineError.badModel("Qwen3.5 text encoder needs both layer kinds")
        }
        headDim = fa.qNorm.dim(0)
        nHeads = fa.q.outFeatures / (2 * headDim)
        nKV = fa.k.outFeatures / headDim
        rotaryDims = Int(Double(headDim) * partial)
        valueHeadDim = la.norm.dim(0)
        nValueHeads = la.inZ.outFeatures / valueHeadDim
        nKeyHeads = (la.inQKV.outFeatures - la.inZ.outFeatures) / 2 / keyHeadDim
    }

    public var arrays: [MLXArray] {
        var out = embed.table.arrays + [finalNorm].compactMap { $0 }
        for l in layers {
            out += [l.inputNorm, l.postNorm]
            var lins = [l.gate, l.up, l.down]
            if let a = l.linear {
                out += [a.conv, a.aLog, a.dtBias, a.norm]
                lins += [a.inQKV, a.inZ, a.inA, a.inB, a.out]
            }
            if let f = l.full {
                out += [f.qNorm, f.kNorm]
                lins += [f.q, f.k, f.v, f.o]
            }
            for lin in lins { out += lin.arrays }
        }
        return out
    }

    /// x / max(‖x‖, 1e-12) over the last axis (torch F.normalize).
    func l2normalize(_ x: MLXArray) -> MLXArray {
        x / maximum(sqrt((x * x).sum(axis: -1, keepDims: true)), MLXArray(Float(1e-12)))
    }

    func deltaNet(_ a: LinearAttn, _ x: MLXArray) -> MLXArray {
        let t = x.dim(1), kd = nKeyHeads * keyHeadDim, vd = nValueHeads * valueHeadDim
        let proj = a.inQKV(x)  // [1, T, 2·kd + vd]
        let z = a.inZ(x)
        let b = a.inB(x), aa = a.inA(x)

        // depthwise causal conv over time (padding K−1, first T outputs), then SiLU
        let k = a.conv.dim(1)
        let xp = padded(proj, widths: [IntOrPair(0), IntOrPair((k - 1, 0)), IntOrPair(0)])
        var conv = xp[0..., 0..<t, 0...] * a.conv[0..., 0]
        for j in 1..<k { conv = conv + xp[0..., j..<(j + t), 0...] * a.conv[0..., j] }
        let mixed = silu(conv)
        let parts = mixed.split(indices: [kd, 2 * kd], axis: -1)

        let beta = sigmoid(b.asType(.float32))                                   // [1, T, Hv]
        let g = -exp(a.aLog) * softplus(aa.asType(.float32) + a.dtBias)          // log decay
        let q = l2normalize(parts[0].asType(.float32).reshaped([1, t, nKeyHeads, keyHeadDim]))
            * (1 / Float(keyHeadDim).squareRoot())
        let kk = l2normalize(parts[1].asType(.float32).reshaped([1, t, nKeyHeads, keyHeadDim]))
        let v = parts[2].asType(.float32).reshaped([1, t, nValueHeads, valueHeadDim])

        let o: MLXArray
        if useFastKernel {
            let fast = MLXFast.gatedDeltaUpdate(queries: q, keys: kk, values: v, gamma: exp(g), beta: beta).output
            o = isRight(fast, q: q, k: kk, v: v, g: g, beta: beta) ? fast : deltaRecurrence(q: q, k: kk, v: v, g: g, beta: beta)
        } else {
            o = deltaRecurrence(q: q, k: kk, v: v, g: g, beta: beta)
        }
        // RMSNormGated: rms_norm(o)·w · silu(z), per value head
        let zh = z.reshaped([1, t, nValueHeads, valueHeadDim]).asType(.float32)
        let normed = rmsNorm(o, a.norm.asType(.float32), eps: eps) * silu(zh)
        return a.out(normed.reshaped([1, t, vd]).asType(x.dtype))
    }

    /// Compares the fused kernel's output with the recurrence, on the first tokens it's given in
    /// a run of the app. If they differ it isn't used again.
    func isRight(_ fast: MLXArray, q: MLXArray, k: MLXArray, v: MLXArray, g: MLXArray, beta: MLXArray) -> Bool {
        guard !Self.checked else { return true }
        Self.checked = true
        let n = min(40, q.dim(1))
        func head(_ x: MLXArray) -> MLXArray { x[0..., 0..<n] }
        let slow = deltaRecurrence(q: head(q), k: head(k), v: head(v), g: head(g), beta: head(beta))
        let off = (abs(head(fast).asType(.float32) - slow).max() / maximum(abs(slow).max(), MLXArray(Float(1e-12)))).item(Float.self)
        let right = off < 0.01   // not for NaN
        EngineHooks.log(String(format: "text encoder check: %.2g off over %d tokens%@", off, n, right ? "" : ", using the slow way"))
        if !right { useFastKernel = false }
        return right
    }

    /// S ← S·e^g; δ = (v − kᵀS)·β; S ← S + k⊗δ; o = qᵀS, one token at a time (S is [Hv, Dk, Dv]).
    func deltaRecurrence(q: MLXArray, k: MLXArray, v: MLXArray, g: MLXArray, beta: MLXArray) -> MLXArray {
        let t = q.dim(1), rep = nValueHeads / nKeyHeads
        let qh = rep > 1 ? repeated(q, count: rep, axis: 2) : q
        let kh = rep > 1 ? repeated(k, count: rep, axis: 2) : k
        var s = MLXArray.zeros([nValueHeads, keyHeadDim, valueHeadDim], dtype: .float32)
        var outs: [MLXArray] = []
        for i in 0..<t {
            let qi = qh[0, i], ki = kh[0, i], vi = v[0, i]                       // [H, D]
            s = s * exp(g[0, i]).reshaped([nValueHeads, 1, 1])
            let mem = (s * ki.expandedDimensions(axis: -1)).sum(axis: 1)          // [H, Dv]
            let delta = (vi - mem) * beta[0, i].expandedDimensions(axis: -1)
            s = s + ki.expandedDimensions(axis: -1) * delta.expandedDimensions(axis: 1)
            outs.append((s * qi.expandedDimensions(axis: -1)).sum(axis: 1))
        }
        return stacked(outs, axis: 0).expandedDimensions(axis: 0)               // [1, T, H, Dv]
    }

    func fullAttention(_ f: FullAttn, _ x: MLXArray, rope: RopeTable) -> MLXArray {
        let t = x.dim(1)
        let qg = f.q(x).reshaped([1, t, nHeads, 2 * headDim])
        let gate = qg[.ellipsis, headDim...].reshaped([1, t, nHeads * headDim])
        let q = applyRopeSplitHalf(rmsNorm(qg[.ellipsis, 0..<headDim], f.qNorm, eps: eps), rope)
        let k = applyRopeSplitHalf(rmsNorm(f.k(x).reshaped([1, t, nKV, headDim]), f.kNorm, eps: eps), rope)
        let v = f.v(x).reshaped([1, t, nKV, headDim])
        let o = attention(q, k, v, mask: .causal) * sigmoid(gate)
        return f.o(o)
    }

    /// Hidden states [1, L, hidden] after the last layer (and the final norm).
    public func callAsFunction(_ tokens: [Int]) -> MLXArray {
        let n = tokens.count
        var x = embed(MLXArray(tokens.map { Int32($0) }))[.newAxis]
        // text-only M-RoPE: the three position axes agree, so it is plain RoPE on the rotary dims
        let rope = RopeTable(positions: Array(0..<n), dims: rotaryDims, theta: ropeTheta)
        for layer in layers {
            let h = rmsNorm(x, layer.inputNorm, eps: eps)
            if let a = layer.linear { x = x + deltaNet(a, h) } else if let f = layer.full { x = x + fullAttention(f, h, rope: rope) }
            let m = rmsNorm(x, layer.postNorm, eps: eps)
            x = x + layer.down(silu(layer.gate(m), times: layer.up(m)))
            eval(x)
        }
        if let finalNorm { x = rmsNorm(x, finalNorm, eps: eps) }
        return x
    }
}
