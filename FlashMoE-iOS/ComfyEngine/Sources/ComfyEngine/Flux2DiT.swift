// FLUX.2 (klein): ComfyUI's comfy/ldm/flux/model.py with the Flux2 settings
// (global modulation, SiLU-gated MLPs, no biases, patch size 1, 4-axis
// interleaved RoPE with θ 2000, reference latents placed by index). Double-stream
// blocks keep image and text apart with their own weights, single-stream blocks
// run them together. Sizes come from the weights, so the same code runs the real
// 4B model and the tiny one CI checks against ComfyUI.
import Foundation
import MLX

public final class Flux2DiT {
    struct Stream {
        let qkv, proj, mlpIn, mlpOut: QLinear
        let qNorm, kNorm: MLXArray
    }

    struct DoubleBlock {
        let img, txt: Stream
    }

    struct SingleBlock {
        let linear1, linear2: QLinear
        let qNorm, kNorm: MLXArray
    }

    let imgIn, txtIn, time1, time2, modImg, modTxt, modSingle, finalAdaLN, finalLinear: QLinear
    let doubles: [DoubleBlock]
    let singles: [SingleBlock]
    public let dim, nHeads, headDim, mlpHidden, latentChannels: Int
    let axesDims: [Int]
    let eps: Float = 1e-6
    /// The QK RMSNorms have no eps of their own: torch uses float32's machine epsilon.
    let qkEps: Float = 1.1920929e-7
    let ropeTheta: Double = 2000
    let timeScale: Float = 1000
    /// Reference picture k sits at position 10·k on the first RoPE axis.
    let refIndexScale: Double = 10
    public var dtype: DType

    public convenience init(file: URL, dtype: DType) throws {
        try self.init(store: WeightStore(files: [file], dtype: dtype))
    }

    public init(store: WeightStore) throws {
        let p = store.has("model.diffusion_model.double_stream_modulation_img.lin.weight") ? "model.diffusion_model." : ""
        guard store.has(p + "double_stream_modulation_img.lin.weight") || store.has(p + "double_stream_modulation_img.lin.scales"),
              store.has(p + "img_in.weight") else {
            throw EngineError.badModel("This isn't a FLUX.2 model file (no double_stream_modulation_img / img_in).")
        }
        if store.hasPrefix(p + "guidance_in.") {
            throw EngineError.unsupported("This is a guidance-distilled FLUX.2 (dev). The phone runs FLUX.2 klein.")
        }
        dtype = store.dtype
        // BFL / Comfy-Org files name the QK RMSNorm weights ".scale", diffusers-converted ones ".weight"
        func norm(_ q: String) throws -> MLXArray {
            store.has(q + ".scale") ? try store.tensor(q + ".scale") : try store.tensor(q + ".weight")
        }
        func stream(_ q: String) throws -> Stream {
            Stream(qkv: try store.linear(q + "_attn.qkv"), proj: try store.linear(q + "_attn.proj"),
                   mlpIn: try store.linear(q + "_mlp.0"), mlpOut: try store.linear(q + "_mlp.2"),
                   qNorm: try norm(q + "_attn.norm.query_norm"), kNorm: try norm(q + "_attn.norm.key_norm"))
        }
        imgIn = try store.linear(p + "img_in")
        txtIn = try store.linear(p + "txt_in")
        time1 = try store.linear(p + "time_in.in_layer")
        time2 = try store.linear(p + "time_in.out_layer")
        modImg = try store.linear(p + "double_stream_modulation_img.lin")
        modTxt = try store.linear(p + "double_stream_modulation_txt.lin")
        modSingle = try store.linear(p + "single_stream_modulation.lin")
        finalAdaLN = try store.linear(p + "final_layer.adaLN_modulation.1")
        finalLinear = try store.linear(p + "final_layer.linear")

        doubles = try (0..<store.count(p + "double_blocks.")).map { i in
            let q = "\(p)double_blocks.\(i)."
            return DoubleBlock(img: try stream(q + "img"), txt: try stream(q + "txt"))
        }
        singles = try (0..<store.count(p + "single_blocks.")).map { i in
            let q = "\(p)single_blocks.\(i)."
            return SingleBlock(linear1: try store.linear(q + "linear1"), linear2: try store.linear(q + "linear2"),
                               qNorm: try norm(q + "norm.query_norm"), kNorm: try norm(q + "norm.key_norm"))
        }
        guard !doubles.isEmpty else { throw EngineError.badModel("FLUX.2 model has no double blocks") }
        dim = imgIn.outFeatures
        headDim = doubles[0].img.qNorm.dim(0)
        nHeads = dim / headDim
        mlpHidden = doubles[0].img.mlpOut.inFeatures
        latentChannels = finalLinear.outFeatures
        axesDims = Array(repeating: headDim / 4, count: 4)
    }

    public var arrays: [MLXArray] {
        var out: [MLXArray] = []
        for l in [imgIn, txtIn, time1, time2, modImg, modTxt, modSingle, finalAdaLN, finalLinear] { out += l.arrays }
        for b in doubles {
            for s in [b.img, b.txt] {
                out += [s.qNorm, s.kNorm]
                for l in [s.qkv, s.proj, s.mlpIn, s.mlpOut] { out += l.arrays }
            }
        }
        for b in singles { out += [b.qNorm, b.kNorm] + b.linear1.arrays + b.linear2.arrays }
        return out
    }

    /// Prepared text: the text tokens after txt_in. Reused across steps.
    public struct Text {
        let feats: MLXArray
        public var length: Int { feats.dim(1) }
    }

    /// The text encoder's output [1, L, 3·hidden] → text tokens. ComfyUI's Flux2 pads the
    /// conditioning to 512 tokens on the left when it's shorter (klein's always is 512+).
    public func text(_ context: MLXArray) -> Text {
        var c = context
        if c.dim(1) < 512 {
            c = concatenated([MLXArray.zeros([c.dim(0), 512 - c.dim(1), c.dim(2)], dtype: c.dtype), c], axis: 1)
        }
        let x = txtIn(c.asType(dtype))
        eval(x)
        return Text(feats: x)
    }

    var ropeCache: [String: RopeTable] = [:]

    /// ids: text (0, 0, 0, i); target picture (0, row, col, 0); reference k (10·k, row, col, 0).
    func rope(textLength: Int, h: Int, w: Int, refs: [(Int, Int)]) -> RopeTable {
        let key = "\(textLength)|\(h)x\(w)|" + refs.map { "\($0.0)x\($0.1)" }.joined(separator: ",")
        if let r = ropeCache[key] { return r }
        var pos: [[Double]] = (0..<textLength).map { [0, 0, 0, Double($0)] }
        for i in 0..<h { for j in 0..<w { pos.append([0, Double(i), Double(j), 0]) } }
        for (k, r) in refs.enumerated() {
            let index = refIndexScale * Double(k + 1)
            for i in 0..<r.0 { for j in 0..<r.1 { pos.append([index, Double(i), Double(j), 0]) } }
        }
        let t = RopeTable(positions: pos, axesDims: axesDims, theta: ropeTheta)
        if ropeCache.count > 8 { ropeCache.removeAll() }
        ropeCache[key] = t
        return t
    }

    /// [1, C, H, W] → [1, HW, C] (patch size 1).
    func tokens(_ x: MLXArray) -> MLXArray {
        let c = x.dim(1), hw = x.dim(2) * x.dim(3)
        return x.asType(dtype).reshaped([x.dim(0), c, hw]).transposed(0, 2, 1)
    }

    /// q/k RMSNorm (float32, as ComfyUI's QKNorm runs in the tests' float32) → [B, L, H, D].
    func qk(_ x: MLXArray, _ weight: MLXArray) -> MLXArray {
        rmsNorm(x.reshaped([x.dim(0), x.dim(1), nHeads, headDim]).asType(.float32), weight.asType(.float32), eps: qkEps)
    }

    func heads(_ x: MLXArray) -> MLXArray { x.reshaped([x.dim(0), x.dim(1), nHeads, headDim]) }

    /// LayerNorm (no affine) · (1 + scale) + shift.
    func modulate(_ x: MLXArray, shift: MLXArray, scale: MLXArray) -> MLXArray {
        layerNorm(x, eps: eps) * (1 + scale) + shift
    }

    /// Modulation.lin(silu(vec)) cut into `n` [1, 1, dim] pieces.
    func chunks(_ lin: QLinear, _ vec: MLXArray, _ n: Int) -> [MLXArray] {
        let m = lin(silu(vec)).reshaped([1, n, 1, dim])
        return (0..<n).map { m[0..., $0] }
    }

    /// Model output for latent x [1, C, H, W] at timestep σ, with reference latents
    /// [1, C, h, w] (ReferenceLatent: the pictures an edit starts from).
    public func callAsFunction(_ x: MLXArray, timestep: Float, text: Text, refs: [MLXArray] = []) -> MLXArray {
        forward(x, timestep: timestep, text: text, refs: refs, afterBlock: { _ in })
    }

    /// The same, calling `afterBlock` after each block (progress, cancel).
    public func forward(_ x: MLXArray, timestep: Float, text: Text, refs: [MLXArray] = [],
                        afterBlock: (Int) throws -> Void) rethrows -> MLXArray {
        let h = x.dim(2), w = x.dim(3), hw = h * w, lt = text.length
        let tf = timestepEmbedding([timestep * timeScale], dim: time1.inFeatures).asType(dtype)
        let vec = time2(silu(time1(tf)))  // [1, dim]
        let mi = chunks(modImg, vec, 6), mt = chunks(modTxt, vec, 6), ms = chunks(modSingle, vec, 3)

        let pe = rope(textLength: lt, h: h, w: w, refs: refs.map { ($0.dim(2), $0.dim(3)) })
        var imgTokens = tokens(x)
        if !refs.isEmpty { imgTokens = concatenated([imgTokens] + refs.map { tokens($0) }, axis: 1) }
        var img = imgIn(imgTokens)
        var txt = text.feats

        func attend(_ q: MLXArray, _ k: MLXArray, _ v: MLXArray) -> MLXArray {
            let qr = applyRopeInterleaved(q, pe).asType(dtype), kr = applyRopeInterleaved(k, pe).asType(dtype)
            return ComfyEngine.attention(qr, kr, v)
        }
        func mlp(_ s: Stream, _ y: MLXArray) -> MLXArray {
            let ab = s.mlpIn(y).split(parts: 2, axis: -1)
            return s.mlpOut(silu(ab[0], times: ab[1]))
        }

        var blockIndex = 0
        for b in doubles {
            let iq = b.img.qkv(modulate(img, shift: mi[0], scale: mi[1])).split(parts: 3, axis: -1)
            let tq = b.txt.qkv(modulate(txt, shift: mt[0], scale: mt[1])).split(parts: 3, axis: -1)
            let q = concatenated([qk(tq[0], b.txt.qNorm), qk(iq[0], b.img.qNorm)], axis: 1)
            let k = concatenated([qk(tq[1], b.txt.kNorm), qk(iq[1], b.img.kNorm)], axis: 1)
            let v = concatenated([heads(tq[2]), heads(iq[2])], axis: 1)
            let a = attend(q, k, v)
            let ta = a[0..., 0..<lt, 0...], ia = a[0..., lt..., 0...]
            img = img + mi[2] * b.img.proj(ia)
            img = img + mi[5] * mlp(b.img, modulate(img, shift: mi[3], scale: mi[4]))
            txt = txt + mt[2] * b.txt.proj(ta)
            txt = txt + mt[5] * mlp(b.txt, modulate(txt, shift: mt[3], scale: mt[4]))
            eval(img, txt)
            try afterBlock(blockIndex)
            blockIndex += 1
        }

        var s = concatenated([txt, img], axis: 1)
        for b in singles {
            let y = b.linear1(modulate(s, shift: ms[0], scale: ms[1]))
            let qkv = y[0..., 0..., 0..<(3 * dim)].split(parts: 3, axis: -1)
            let m = y[0..., 0..., (3 * dim)...]
            let a = attend(qk(qkv[0], b.qNorm), qk(qkv[1], b.kNorm), heads(qkv[2]))
            let act = silu(m[0..., 0..., 0..<mlpHidden], times: m[0..., 0..., mlpHidden...])
            s = s + ms[2] * b.linear2(concatenated([a, act], axis: -1))
            eval(s)
            try afterBlock(blockIndex)
            blockIndex += 1
        }

        let fm = finalAdaLN(silu(vec)).reshaped([1, 2, 1, dim])
        let out = finalLinear(modulate(s[0..., lt..<(lt + hw), 0...], shift: fm[0..., 0], scale: fm[0..., 1]))
        return out.transposed(0, 2, 1).reshaped([1, latentChannels, h, w]).asType(.float32)
    }
}
