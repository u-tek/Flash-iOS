// Z-Image (Turbo): ComfyUI's Lumina 2 NextDiT with z_image_modulation
// (comfy/ldm/lumina/model.py). Sizes come from the weights, so the same code
// runs the real 6B model and the tiny one CI checks against ComfyUI.
import Foundation
import MLX

public final class ZImageDiT {
    struct Block {
        let qkv, out, w1, w2, w3: QLinear
        let qNorm, kNorm, attnNorm1, attnNorm2, ffnNorm1, ffnNorm2: MLXArray
        let adaLN: QLinear?  // nil in the (unmodulated) context refiner
    }

    let xEmbedder, t1, t2, capLinear, finalLinear, finalAdaLN: QLinear
    let capNorm: MLXArray
    let xPad, capPad: MLXArray?
    let noiseRefiner, contextRefiner, layers: [Block]
    public let dim, nHeads, nKV, headDim: Int
    let axesDims: [Int]
    let ropeTheta: Double
    let normEps: Float = 1e-5
    /// q/k norms run through ComfyUI's fused RMSNorm+RoPE with eps = float32 ε.
    let qkEps: Float = Float.ulpOfOne
    let patch = 2
    public let latentChannels: Int
    let timeScale: Float = 1000
    let padMultiple = 32
    public var dtype: DType

    public convenience init(file: URL, dtype: DType) throws {
        try self.init(store: WeightStore(files: [file], dtype: dtype))
    }

    public init(store: WeightStore) throws {
        let p = store.has("model.diffusion_model.x_embedder.weight") ? "model.diffusion_model." : ""
        guard store.has(p + "x_embedder.weight"), store.has(p + "cap_embedder.1.weight") else {
            throw EngineError.badModel("This isn't a Z-Image model file (no x_embedder / cap_embedder).")
        }
        dtype = store.dtype
        func block(_ q: String, modulated: Bool) throws -> Block {
            Block(qkv: try store.linear(q + "attention.qkv"), out: try store.linear(q + "attention.out"),
                  w1: try store.linear(q + "feed_forward.w1"), w2: try store.linear(q + "feed_forward.w2"),
                  w3: try store.linear(q + "feed_forward.w3"),
                  qNorm: try store.tensor(q + "attention.q_norm.weight"),
                  kNorm: try store.tensor(q + "attention.k_norm.weight"),
                  attnNorm1: try store.tensor(q + "attention_norm1.weight"),
                  attnNorm2: try store.tensor(q + "attention_norm2.weight"),
                  ffnNorm1: try store.tensor(q + "ffn_norm1.weight"),
                  ffnNorm2: try store.tensor(q + "ffn_norm2.weight"),
                  adaLN: try (modulated ? store.linear(q + "adaLN_modulation.0") : nil))
        }
        xEmbedder = try store.linear(p + "x_embedder")
        t1 = try store.linear(p + "t_embedder.mlp.0")
        t2 = try store.linear(p + "t_embedder.mlp.2")
        capNorm = try store.tensor(p + "cap_embedder.0.weight")
        capLinear = try store.linear(p + "cap_embedder.1")
        finalLinear = try store.linear(p + "final_layer.linear")
        finalAdaLN = try store.linear(p + "final_layer.adaLN_modulation.1")
        xPad = store.optional(p + "x_pad_token")
        capPad = store.optional(p + "cap_pad_token")
        noiseRefiner = try (0..<store.count(p + "noise_refiner.")).map { try block("\(p)noise_refiner.\($0).", modulated: true) }
        contextRefiner = try (0..<store.count(p + "context_refiner.")).map { try block("\(p)context_refiner.\($0).", modulated: false) }
        layers = try (0..<store.count(p + "layers.")).map { try block("\(p)layers.\($0).", modulated: true) }
        guard !layers.isEmpty else { throw EngineError.badModel("Z-Image model has no layers") }

        dim = xEmbedder.outFeatures
        headDim = layers[0].qNorm.dim(0)
        let qkvOut = layers[0].qkv.outFeatures
        // ComfyUI: Z-Image is 30 heads of 128 (n_heads = n_kv_heads); dims from the weights
        nHeads = dim / headDim
        nKV = (qkvOut - dim) / 2 / headDim
        latentChannels = xEmbedder.inFeatures / (patch * patch)
        if headDim == 128 {
            axesDims = [32, 48, 48]
        } else {
            // tiny test models: same split rule (t gets 1/4, h and w 3/8 each, even sizes)
            let t = (headDim / 4) & ~1
            let hw = ((headDim - t) / 2) & ~1
            axesDims = [headDim - 2 * hw, hw, hw]
        }
        ropeTheta = 256
    }

    public var arrays: [MLXArray] {
        var out: [MLXArray] = [capNorm] + [xPad, capPad].compactMap { $0 }
        for l in [xEmbedder, t1, t2, capLinear, finalLinear, finalAdaLN] { out += l.arrays }
        for b in noiseRefiner + contextRefiner + layers {
            out += [b.qNorm, b.kNorm, b.attnNorm1, b.attnNorm2, b.ffnNorm1, b.ffnNorm2]
            for l in [b.qkv, b.out, b.w1, b.w2, b.w3] + [b.adaLN].compactMap({ $0 }) { out += l.arrays }
        }
        return out
    }

    func attention(_ b: Block, _ x: MLXArray, _ rope: RopeTable) -> MLXArray {
        let n = x.dim(1)
        let qkv = b.qkv(x)
        let parts = qkv.split(indices: [nHeads * headDim, (nHeads + nKV) * headDim], axis: -1)
        var q = parts[0].reshaped([1, n, nHeads, headDim])
        var k = parts[1].reshaped([1, n, nKV, headDim])
        let v = parts[2].reshaped([1, n, nKV, headDim])
        q = applyRopeInterleaved(rmsNorm(q.asType(.float32), b.qNorm.asType(.float32), eps: qkEps), rope).asType(x.dtype)
        k = applyRopeInterleaved(rmsNorm(k.asType(.float32), b.kNorm.asType(.float32), eps: qkEps), rope).asType(x.dtype)
        return b.out(ComfyEngine.attention(q, k, v))
    }

    func feedForward(_ b: Block, _ x: MLXArray) -> MLXArray {
        b.w2(silu(b.w1(x), times: b.w3(x)))
    }

    func run(_ b: Block, _ x: MLXArray, _ rope: RopeTable, adaln: MLXArray?) -> MLXArray {
        guard let adaLN = b.adaLN, let adaln else {
            var x = x + rmsNorm(attention(b, rmsNorm(x, b.attnNorm1, eps: normEps), rope), b.attnNorm2, eps: normEps)
            x = x + rmsNorm(feedForward(b, rmsNorm(x, b.ffnNorm1, eps: normEps)), b.ffnNorm2, eps: normEps)
            return x
        }
        let mod = adaLN(adaln).expandedDimensions(axis: 1).split(parts: 4, axis: -1)
        let (scaleMSA, gateMSA, scaleMLP, gateMLP) = (mod[0], mod[1], mod[2], mod[3])
        var x = x
        let a = attention(b, rmsNorm(x, b.attnNorm1, eps: normEps) * (1 + scaleMSA), rope)
        x = x + tanh(gateMSA) * rmsNorm(a, b.attnNorm2, eps: normEps)
        let f = feedForward(b, rmsNorm(x, b.ffnNorm1, eps: normEps) * (1 + scaleMLP))
        x = x + tanh(gateMLP) * rmsNorm(f, b.ffnNorm2, eps: normEps)
        return x
    }

    func padded(_ x: MLXArray, with token: MLXArray?) -> (MLXArray, Int) {
        let extra = (padMultiple - x.dim(1) % padMultiple) % padMultiple
        guard extra > 0, let token else { return (x, 0) }
        let pad = broadcast(token.reshaped([1, 1, dim]), to: [1, extra, dim]).asType(x.dtype)
        return (concatenated([x, pad], axis: 1), extra)
    }

    /// Prepared caption: embedded, padded, refined. Reused across steps.
    public struct Caption {
        let feats: MLXArray
        let rope: RopeTable
        public var length: Int { feats.dim(1) }
    }

    /// Positions and RoPE for one latent size and caption length.
    struct ImageRope {
        let rope: RopeTable
        let tokens: Int
        let paddedTokens: Int
    }

    var ropeCache: [String: ImageRope] = [:]

    /// The text encoder's hidden states [1, L, capDim] → refined caption tokens.
    public func caption(_ context: MLXArray) -> Caption {
        var c = capLinear(rmsNorm(context.asType(dtype), capNorm, eps: normEps))
        (c, _) = padded(c, with: capPad)
        let n = c.dim(1)
        let rope = RopeTable(positions: (0..<n).map { [Double($0) + 1, 0, 0] }, axesDims: axesDims, theta: ropeTheta)
        for b in contextRefiner { c = run(b, c, rope, adaln: nil) }
        eval(c)
        return Caption(feats: c, rope: rope)
    }

    func imageRope(h: Int, w: Int, capLength: Int) -> ImageRope {
        let key = "\(h)x\(w)@\(capLength)"
        if let r = ropeCache[key] { return r }
        let ht = h / patch, wt = w / patch, n = ht * wt
        let padded = n + (padMultiple - n % padMultiple) % padMultiple
        var pos: [[Double]] = []
        pos.reserveCapacity(padded)
        let t = Double(capLength + 1)
        for i in 0..<ht { for j in 0..<wt { pos.append([t, Double(i), Double(j)]) } }
        for _ in n..<padded { pos.append([0, 0, 0]) }
        let r = ImageRope(rope: RopeTable(positions: pos, axesDims: axesDims, theta: ropeTheta),
                          tokens: n, paddedTokens: padded)
        ropeCache[key] = r
        return r
    }

    /// Model output for latent x [1, C, H, W] at timestep σ (what ComfyUI passes as `timesteps`).
    public func callAsFunction(_ x: MLXArray, timestep: Float, caption: Caption) -> MLXArray {
        forward(x, timestep: timestep, caption: caption, afterBlock: { _ in })
    }

    /// The same, calling `afterBlock` after each main block (progress, cancel).
    public func forward(_ x: MLXArray, timestep: Float, caption: Caption,
                        afterBlock: (Int) throws -> Void) rethrows -> MLXArray {
        let c = x.dim(1), h = x.dim(2), w = x.dim(3)
        let t = 1 - timestep
        let tf = timestepEmbedding([t * timeScale], dim: t1.inFeatures).asType(dtype)
        let adaln = t2(silu(t1(tf)))  // [1, 256]

        // patchify: [1, C, H, W] → [1, H/2·W/2, 2·2·C] in (pH, pW, C) order
        let ht = h / patch, wt = w / patch
        var img = x.asType(dtype).reshaped([1, c, ht, patch, wt, patch]).transposed(0, 2, 4, 3, 5, 1)
            .reshaped([1, ht * wt, patch * patch * c])
        img = xEmbedder(img)
        let ir = imageRope(h: h, w: w, capLength: caption.length)
        (img, _) = padded(img, with: xPad)
        for b in noiseRefiner { img = run(b, img, ir.rope, adaln: adaln) }

        var all = concatenated([caption.feats, img], axis: 1)
        let rope = caption.rope + ir.rope
        for (i, b) in layers.enumerated() {
            all = run(b, all, rope, adaln: adaln)
            eval(all)
            try afterBlock(i)
        }
        let scale = finalAdaLN(silu(adaln)).expandedDimensions(axis: 1)
        all = finalLinear(layerNorm(all, eps: 1e-6) * (1 + scale))
        let tokens = all[0..., caption.length..<(caption.length + ir.tokens), 0...]
        // unpatchify and negate (ComfyUI returns -img)
        let out = tokens.reshaped([1, ht, wt, patch, patch, c]).transposed(0, 5, 1, 3, 2, 4)
            .reshaped([1, c, h, w])
        return -out.asType(.float32)
    }
}
