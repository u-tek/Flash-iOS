// MOSS-Image: ComfyUI's comfy/ldm/moss_image/model.py. A single-stream DiT over
// [image tokens, text tokens] with one shared modulation for every block, a
// two-block text embedder, split-half RoPE on four axes and the "situ" MLP.
// Sizes come from the weights, so the same code runs the real 5B model and the
// tiny one CI checks against ComfyUI.
import Foundation
import MLX

public final class MOSSImageDiT {
    struct TextBlock {
        let norm1, norm2, qNorm, kNorm: MLXArray
        let qkv, proj, ffnGate, ffnUp, ffnDown: QLinear
    }

    struct Block {
        let norm1, norm2, qNorm, kNorm: MLXArray
        let qkv: QLinear?          // fused checkpoints
        let q, k, v: QLinear?      // split checkpoints
        let o, ffnUpGate, ffnDown: QLinear
    }

    let videoEmbedder, textProj, time1, time2, modulation, headModulation, finalLinear: QLinear
    let finalNorm: MLXArray
    let textBlocks: [TextBlock]
    let layers: [Block]
    public let dim, nHeads, headDim: Int
    public let latentChannels: Int
    let axesDims: [Int]
    let eps: Float = 1e-6
    let ropeTheta: Double = 10000
    let timeScale: Float = 1000
    public var dtype: DType

    public convenience init(file: URL, dtype: DType) throws {
        try self.init(store: WeightStore(files: [file], dtype: dtype))
    }

    public init(store: WeightStore) throws {
        let p = store.has("model.diffusion_model.shared_block_modulation.weight") ? "model.diffusion_model." : ""
        guard store.has(p + "shared_block_modulation.weight"), store.has(p + "video_embedder.weight") else {
            throw EngineError.badModel("This isn't a MOSS-Image model file (no shared_block_modulation / video_embedder).")
        }
        dtype = store.dtype
        videoEmbedder = try store.linear(p + "video_embedder")
        textProj = try store.linear(p + "text_embedder.proj")
        time1 = try store.linear(p + "time_embedding.0")
        time2 = try store.linear(p + "time_embedding.2")
        modulation = try store.linear(p + "shared_block_modulation")
        headModulation = try store.linear(p + "video_head_modulation")
        finalLinear = try store.linear(p + "final_linear_video")
        finalNorm = try store.tensor(p + "final_norm_video.weight")

        textBlocks = try (0..<store.count(p + "text_embedder.blocks.")).map { i in
            let q = "\(p)text_embedder.blocks.\(i)."
            return TextBlock(
                norm1: try store.tensor(q + "norm1.weight"), norm2: try store.tensor(q + "norm2.weight"),
                qNorm: try store.tensor(q + "q_norm.weight"), kNorm: try store.tensor(q + "k_norm.weight"),
                qkv: try store.linear(q + "qkv"), proj: try store.linear(q + "proj"),
                ffnGate: try store.linear(q + "ffn_gate"), ffnUp: try store.linear(q + "ffn_up"),
                ffnDown: try store.linear(q + "ffn_down"))
        }
        layers = try (0..<store.count(p + "layers.")).map { i in
            let q = "\(p)layers.\(i)."
            let fused = store.has(q + "proj.qkv.weight")
            return Block(
                norm1: try store.tensor(q + "norm1.weight"), norm2: try store.tensor(q + "norm2.weight"),
                qNorm: try store.tensor(q + "q_norm.weight"), kNorm: try store.tensor(q + "k_norm.weight"),
                qkv: try (fused ? store.linear(q + "proj.qkv") : nil),
                q: try (fused ? nil : store.linear(q + "proj.q")),
                k: try (fused ? nil : store.linear(q + "proj.k")),
                v: try (fused ? nil : store.linear(q + "proj.v")),
                o: try store.linear(q + "proj.o"),
                ffnUpGate: try store.linear(q + "proj.ffn_up_gate"),
                ffnDown: try store.linear(q + "proj.ffn_down"))
        }
        guard !layers.isEmpty else { throw EngineError.badModel("MOSS-Image model has no layers") }
        dim = videoEmbedder.outFeatures
        headDim = layers[0].qNorm.dim(0)
        nHeads = dim / headDim
        latentChannels = finalLinear.outFeatures
        axesDims = Array(repeating: headDim / 4, count: 4)
    }

    public var arrays: [MLXArray] {
        var out: [MLXArray] = [finalNorm]
        for l in [videoEmbedder, textProj, time1, time2, modulation, headModulation, finalLinear] { out += l.arrays }
        for b in textBlocks {
            out += [b.norm1, b.norm2, b.qNorm, b.kNorm]
            for l in [b.qkv, b.proj, b.ffnGate, b.ffnUp, b.ffnDown] { out += l.arrays }
        }
        for b in layers {
            out += [b.norm1, b.norm2, b.qNorm, b.kNorm]
            for l in [b.qkv, b.q, b.k, b.v].compactMap({ $0 }) + [b.o, b.ffnUpGate, b.ffnDown] { out += l.arrays }
        }
        return out
    }

    /// ComfyUI's `situ(hidden, gate)`.
    func situ(_ h: MLXArray, _ g: MLXArray) -> MLXArray {
        (4 * tanh(g / 4) * sigmoid(g)) * (25 * tanh(h / 25))
    }

    /// q/k RMSNorm + split-half RoPE in float32 (ComfyUI's fused rms_rope_split_half), then attention.
    /// `seen`: keys and values of the reference pictures, looked at besides its own; `keep` is handed its own.
    func attend(_ q: MLXArray, _ k: MLXArray, _ v: MLXArray, qNorm: MLXArray, kNorm: MLXArray,
                rope: RopeTable, seen: References.Block? = nil, keep: ((References.Block) -> Void)? = nil) -> MLXArray {
        let n = q.dim(1), dt = q.dtype
        let shape = [q.dim(0), n, nHeads, headDim]
        let qh = applyRopeSplitHalf(rmsNorm(q.reshaped(shape).asType(.float32), qNorm.asType(.float32), eps: eps), rope)
        let kh = applyRopeSplitHalf(rmsNorm(k.reshaped(shape).asType(.float32), kNorm.asType(.float32), eps: eps), rope)
        var keys = kh.asType(dt), values = v.reshaped(shape)
        keep?(References.Block(keys: keys, values: values))
        if let seen {
            keys = concatenated([keys, seen.keys], axis: 1)
            values = concatenated([values, seen.values], axis: 1)
        }
        return ComfyEngine.attention(qh.asType(dt), keys, values)
    }

    /// Where an editing LoRA was trained to find the reference pictures (ComfyUI's
    /// `reference_latents_method`): on the new picture's own position, or at the start of the text.
    public enum ReferencePlace: Sendable { case picture, textStart }

    /// The reference pictures as every block sees them. They look only at each other, at t = 0,
    /// so one pass is enough for all the steps.
    public struct References {
        struct Block { let keys, values: MLXArray }   // [1, N, heads, headDim], positions applied
        let blocks: [Block]
        public let place: ReferencePlace
        public var bytes: Int { blocks.reduce(0) { $0 + $1.keys.nbytes + $1.values.nbytes } }
    }

    /// `latents`: [1, C, h, w] each, in the model's own scale.
    public func references(_ latents: [MLXArray], place: ReferencePlace, afterBlock: (Int) throws -> Void) rethrows -> References? {
        guard !latents.isEmpty else { return nil }
        var pos: [[Double]] = []
        for (n, l) in latents.enumerated() {
            let h = l.dim(2), w = l.dim(3), ch = Double(Float(h - 1) / 2), cw = Double(Float(w - 1) / 2)
            for i in 0..<h { for j in 0..<w { pos.append([Double(n + 1), 0, Double(i) - ch, Double(j) - cw]) } }
        }
        let rope = RopeTable(positions: pos, axesDims: axesDims, theta: ropeTheta)
        let m = blockModulation(timeVector(0))
        var s = concatenated(latents.map(embedded), axis: 1)
        var kept: [References.Block] = []
        for (i, b) in layers.enumerated() {
            s = run(b, s, m, rope: rope, keep: { kept.append($0) })
            eval([s, kept[i].keys, kept[i].values])
            try afterBlock(i)
        }
        return References(blocks: kept, place: place)
    }

    /// Prepared text: the text embedder's output and the text RoPE. Reused across steps.
    public struct Text {
        let feats: MLXArray
        let rope: RopeTable
        /// The first token's position. The picture sits right after the last.
        let start: Int
        public var length: Int { feats.dim(1) }
    }

    /// The text encoder's hidden states [1, L, textDim] → embedded text tokens. With reference
    /// pictures `on` the new picture's position (0, where they were read), the text ends there.
    public func text(_ context: MLXArray, references place: ReferencePlace? = nil) -> Text {
        let n = context.dim(1), start = place == .picture ? -n : 0
        // text ids: (0, i, 0, 0)
        let rope = RopeTable(positions: (0..<n).map { [0, Double(start + $0), 0, 0] }, axesDims: axesDims, theta: ropeTheta)
        var x = textProj(context.asType(dtype))
        for b in textBlocks {
            let parts = b.qkv(rmsNorm(x, b.norm1, eps: eps)).split(parts: 3, axis: -1)
            x = x + b.proj(attend(parts[0], parts[1], parts[2], qNorm: b.qNorm, kNorm: b.kNorm, rope: rope))
            let y = rmsNorm(x, b.norm2, eps: eps)
            x = x + b.ffnDown(situ(b.ffnUp(y), b.ffnGate(y)))
        }
        eval(x)
        return Text(feats: x, rope: rope, start: start)
    }

    var ropeCache: [String: RopeTable] = [:]

    /// Image ids (0, textLen, i − (h−1)/2, j − (w−1)/2) followed by the text's.
    func imageRope(h: Int, w: Int, text: Text) -> RopeTable {
        let key = "\(h)x\(w)@\(text.length)+\(text.start)"
        if let r = ropeCache[key] { return r }
        var pos: [[Double]] = []
        pos.reserveCapacity(h * w)
        let f = Double(text.start + text.length)
        let ch = Double(Float(h - 1) / 2), cw = Double(Float(w - 1) / 2)
        for i in 0..<h { for j in 0..<w { pos.append([0, f, Double(i) - ch, Double(j) - cw]) } }
        let r = RopeTable(positions: pos, axesDims: axesDims, theta: ropeTheta) + text.rope
        ropeCache[key] = r
        return r
    }

    /// Model output for latent x [1, C, H, W] at timestep σ (what ComfyUI passes as `timesteps`).
    public func callAsFunction(_ x: MLXArray, timestep: Float, text: Text, references: References? = nil) -> MLXArray {
        forward(x, timestep: timestep, text: text, references: references, afterBlock: { _ in })
    }

    func timeVector(_ timestep: Float) -> MLXArray {
        let tf = timestepEmbedding([timestep * timeScale], dim: time1.inFeatures).asType(dtype)
        return time2(silu(time1(tf)))  // [1, dim]
    }

    /// Shared modulation: (shift, scale, gate) for attention, then for the MLP, each [1, 1, dim].
    func blockModulation(_ vec: MLXArray) -> [MLXArray] {
        let mod = modulation(vec).reshaped([1, 6, 1, dim])
        return (0..<6).map { mod[0..., $0] }
    }

    /// A latent [1, C, h, w] as the model's tokens.
    func embedded(_ x: MLXArray) -> MLXArray {
        let c = x.dim(1), hw = x.dim(2) * x.dim(3)
        var tokens = x.asType(dtype).reshaped([1, c, hw]).transposed(0, 2, 1)
        if videoEmbedder.inFeatures > c {
            // control-widened embedder with no control image: ComfyUI concatenates zeros
            tokens = concatenated([tokens, MLXArray.zeros([1, hw, videoEmbedder.inFeatures - c], dtype: dtype)], axis: -1)
        }
        return videoEmbedder(tokens)
    }

    func run(_ b: Block, _ x: MLXArray, _ m: [MLXArray], rope: RopeTable,
             seen: References.Block? = nil, keep: ((References.Block) -> Void)? = nil) -> MLXArray {
        let y = rmsNorm(x, b.norm1, eps: eps) * (1 + m[1]) + m[0]
        let qkv: [MLXArray] = b.qkv.map { $0(y).split(parts: 3, axis: -1) } ?? [b.q!(y), b.k!(y), b.v!(y)]
        let s = x + b.o(attend(qkv[0], qkv[1], qkv[2], qNorm: b.qNorm, kNorm: b.kNorm, rope: rope, seen: seen, keep: keep)) * m[2]
        let y2 = rmsNorm(s, b.norm2, eps: eps) * (1 + m[4]) + m[3]
        let hg = b.ffnUpGate(y2).split(parts: 2, axis: -1)
        return s + b.ffnDown(situ(hg[0], hg[1])) * m[5]
    }

    /// The same, leaving out the layers in `skipLayers` and calling `afterBlock` after each
    /// block (progress, cancel).
    public func forward(_ x: MLXArray, timestep: Float, text: Text, references: References? = nil, skipLayers: Set<Int> = [],
                        afterBlock: (Int) throws -> Void) rethrows -> MLXArray {
        let h = x.dim(2), w = x.dim(3), hw = h * w
        let vec = timeVector(timestep), m = blockModulation(vec)
        let head = headModulation(vec).reshaped([1, 2, 1, dim])
        let headShift = head[0..., 0], headScale = head[0..., 1]

        let rope = imageRope(h: h, w: w, text: text)
        var s = concatenated([embedded(x), text.feats], axis: 1)
        for (i, b) in layers.enumerated() where !skipLayers.contains(i) {
            s = run(b, s, m, rope: rope, seen: references?.blocks[i])
            eval(s)
            try afterBlock(i)
        }
        let out = finalLinear(rmsNorm(s[0..., 0..<hw, 0...], finalNorm, eps: eps) * (1 + headScale) + headShift)
        return out.transposed(0, 2, 1).reshaped([1, latentChannels, h, w]).asType(.float32)
    }
}
