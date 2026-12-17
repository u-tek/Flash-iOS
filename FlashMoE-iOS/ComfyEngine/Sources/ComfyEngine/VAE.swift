// The image VAE: Stable Diffusion's LDM encoder/decoder as ComfyUI runs it
// (comfy/ldm/modules/diffusionmodules/model.py), for Flux's ae.safetensors
// (Z-Image) and Flux 2's VAE with its batch-normed, 2×2-packed latent (MOSS-Image).
// Channels, levels and blocks come from the weights.
import Foundation
import MLX

public final class LDMVAE {
    struct Res {
        let norm1w, norm1b, norm2w, norm2b: MLXArray
        let conv1, conv2: Conv2D
        let shortcut: Conv2D?
    }

    struct Attn {
        let normW, normB: MLXArray
        let q, k, v, proj: Conv2D
    }

    struct Mid {
        let block1: Res
        let attn: Attn
        let block2: Res
    }

    struct Decoder {
        let convIn: Conv2D
        let mid: Mid
        let levels: [[Res]]       // by level, as stored (up.0 … up.n-1)
        let upsample: [Conv2D?]
        let normOutW, normOutB: MLXArray
        let convOut: Conv2D
    }

    struct Encoder {
        let convIn: Conv2D
        let levels: [[Res]]       // down.0 … down.n-1
        let downsample: [Conv2D?]
        let mid: Mid
        let normOutW, normOutB: MLXArray
        let convOut: Conv2D
    }

    let decoder: Decoder?
    let encoder: Encoder?
    let quantConv, postQuantConv: Conv2D?
    /// Flux 2: latent = batchnorm(2×2-packed z).
    let bnMean, bnVar: MLXArray?
    let bnEps: Float = 1e-4
    public let dtype: DType
    /// Channels of the latent the diffusion model works on.
    public let latentChannels: Int
    /// Pixels per latent cell (8, or 16 for Flux 2).
    public let downscale: Int

    public convenience init(file: URL, dtype: DType) throws {
        try self.init(store: WeightStore(files: [file], dtype: dtype))
    }

    public init(store: WeightStore) throws {
        let p = store.has("first_stage_model.decoder.conv_in.weight") ? "first_stage_model." : ""
        guard store.has(p + "decoder.conv_in.weight") || store.has(p + "encoder.conv_in.weight") else {
            throw EngineError.badModel("This isn't an image VAE file (no decoder.conv_in).")
        }
        dtype = store.dtype

        func res(_ q: String) throws -> Res {
            Res(norm1w: try store.tensor(q + "norm1.weight"), norm1b: try store.tensor(q + "norm1.bias"),
                norm2w: try store.tensor(q + "norm2.weight"), norm2b: try store.tensor(q + "norm2.bias"),
                conv1: try store.conv(q + "conv1"), conv2: try store.conv(q + "conv2"),
                shortcut: try (store.has(q + "nin_shortcut.weight") ? store.conv(q + "nin_shortcut") : nil))
        }
        func attn(_ q: String) throws -> Attn {
            Attn(normW: try store.tensor(q + "norm.weight"), normB: try store.tensor(q + "norm.bias"),
                 q: try store.conv(q + "q"), k: try store.conv(q + "k"), v: try store.conv(q + "v"),
                 proj: try store.conv(q + "proj_out"))
        }
        func mid(_ q: String) throws -> Mid {
            Mid(block1: try res(q + "mid.block_1."), attn: try attn(q + "mid.attn_1."), block2: try res(q + "mid.block_2."))
        }

        if store.has(p + "decoder.conv_in.weight") {
            let d = p + "decoder."
            let n = store.count(d + "up.")
            var levels: [[Res]] = [], ups: [Conv2D?] = []
            for i in 0..<n {
                let q = "\(d)up.\(i)."
                levels.append(try (0..<store.count(q + "block.")).map { try res("\(q)block.\($0).") })
                ups.append(try (store.has(q + "upsample.conv.weight") ? store.conv(q + "upsample.conv") : nil))
            }
            decoder = Decoder(convIn: try store.conv(d + "conv_in"), mid: try mid(d), levels: levels, upsample: ups,
                              normOutW: try store.tensor(d + "norm_out.weight"), normOutB: try store.tensor(d + "norm_out.bias"),
                              convOut: try store.conv(d + "conv_out"))
        } else {
            decoder = nil
        }
        if store.has(p + "encoder.conv_in.weight") {
            let e = p + "encoder."
            let n = store.count(e + "down.")
            var levels: [[Res]] = [], downs: [Conv2D?] = []
            for i in 0..<n {
                let q = "\(e)down.\(i)."
                levels.append(try (0..<store.count(q + "block.")).map { try res("\(q)block.\($0).") })
                downs.append(try (store.has(q + "downsample.conv.weight")
                                  ? store.conv(q + "downsample.conv", stride: 2, padding: 0) : nil))
            }
            encoder = Encoder(convIn: try store.conv(e + "conv_in"), levels: levels, downsample: downs, mid: try mid(e),
                              normOutW: try store.tensor(e + "norm_out.weight"), normOutB: try store.tensor(e + "norm_out.bias"),
                              convOut: try store.conv(e + "conv_out"))
        } else {
            encoder = nil
        }
        // top level (ComfyUI's names) or inside encoder/decoder (flux2-vae.safetensors)
        let qc = [p + "quant_conv", p + "encoder.quant_conv"].first { store.has($0 + ".weight") }
        let pqc = [p + "post_quant_conv", p + "decoder.post_quant_conv"].first { store.has($0 + ".weight") }
        quantConv = try qc.map { try store.conv($0) }
        postQuantConv = try pqc.map { try store.conv($0) }
        bnMean = store.optional(p + "bn.running_mean")?.asType(.float32)
        bnVar = store.optional(p + "bn.running_var")?.asType(.float32)

        let z: Int
        if let postQuantConv { z = postQuantConv.weight.dim(3) }
        else if let decoder { z = decoder.convIn.weight.dim(3) }
        else { z = (encoder!.convOut.weight.dim(0)) / 2 }
        let levelCount = decoder?.levels.count ?? encoder!.levels.count
        let base = 1 << (levelCount - 1)
        if let bnMean {
            latentChannels = bnMean.dim(0)
            downscale = base * 2
        } else {
            latentChannels = z
            downscale = base
        }
    }

    public var arrays: [MLXArray] {
        var out: [MLXArray] = [bnMean, bnVar].compactMap { $0 }
        func conv(_ c: Conv2D?) { if let c { out.append(c.weight); if let b = c.bias { out.append(b) } } }
        func res(_ r: Res) { out += [r.norm1w, r.norm1b, r.norm2w, r.norm2b]; conv(r.conv1); conv(r.conv2); conv(r.shortcut) }
        func mid(_ m: Mid) {
            res(m.block1); res(m.block2)
            out += [m.attn.normW, m.attn.normB]
            for c in [m.attn.q, m.attn.k, m.attn.v, m.attn.proj] { conv(c) }
        }
        if let d = decoder {
            conv(d.convIn); mid(d.mid); d.levels.flatMap { $0 }.forEach(res); for c in d.upsample { conv(c) }
            out += [d.normOutW, d.normOutB]; conv(d.convOut)
        }
        if let e = encoder {
            conv(e.convIn); mid(e.mid); e.levels.flatMap { $0 }.forEach(res); for c in e.downsample { conv(c) }
            out += [e.normOutW, e.normOutB]; conv(e.convOut)
        }
        conv(quantConv); conv(postQuantConv)
        return out
    }

    func run(_ r: Res, _ x: MLXArray) -> MLXArray {
        var h = silu(groupNorm(x, groups: 32, weight: r.norm1w, bias: r.norm1b, eps: 1e-6))
        h = r.conv1(h)
        h = silu(groupNorm(h, groups: 32, weight: r.norm2w, bias: r.norm2b, eps: 1e-6))
        h = r.conv2(h)
        return (r.shortcut?(x) ?? x) + h
    }

    func run(_ a: Attn, _ x: MLXArray) -> MLXArray {
        let b = x.dim(0), hh = x.dim(1), ww = x.dim(2), c = x.dim(3)
        let h = groupNorm(x, groups: 32, weight: a.normW, bias: a.normB, eps: 1e-6)
        let q = a.q(h).reshaped([b, hh * ww, c]), k = a.k(h).reshaped([b, hh * ww, c]), v = a.v(h).reshaped([b, hh * ww, c])
        let o = chunkedAttention(q, k, v).reshaped([b, hh, ww, c])
        return x + a.proj(o)
    }

    func run(_ m: Mid, _ x: MLXArray) -> MLXArray {
        run(m.block2, run(m.attn, run(m.block1, x)))
    }

    /// Latent [B, C, h, w] (after the model's latent format `process_out`) → image [B, H, W, 3] in 0…1.
    public func decode(_ latent: MLXArray, afterLevel: (Int) throws -> Void = { _ in }) throws -> MLXArray {
        guard let d = decoder else { throw EngineError.unsupported("This VAE file has no decoder.") }
        var z = latent.asType(.float32)
        if let bnMean, let bnVar {
            z = z * sqrt(bnVar + bnEps).reshaped([1, -1, 1, 1]) + bnMean.reshaped([1, -1, 1, 1])
            let b = z.dim(0), c = z.dim(1) / 4, h = z.dim(2), w = z.dim(3)
            z = z.reshaped([b, c, 2, 2, h, w]).transposed(0, 1, 4, 2, 5, 3).reshaped([b, c, h * 2, w * 2])
        }
        var x = z.transposed(0, 2, 3, 1).asType(dtype)   // NHWC
        if let postQuantConv { x = postQuantConv(x) }
        x = d.convIn(x)
        x = run(d.mid, x)
        eval(x)
        for level in stride(from: d.levels.count - 1, through: 0, by: -1) {
            for block in d.levels[level] { x = run(block, x) }
            if let up = d.upsample[level] { x = up(upsampleNearest2x(x)) }
            eval(x)
            try afterLevel(level)
        }
        x = silu(groupNorm(x, groups: 32, weight: d.normOutW, bias: d.normOutB, eps: 1e-6))
        x = d.convOut(x).asType(.float32)
        return clip((x + 1) / 2, min: 0, max: 1)
    }

    /// Image [B, H, W, 3] in 0…1 → latent [B, C, h, w] (before `process_in`).
    public func encode(_ image: MLXArray) throws -> MLXArray {
        guard let e = encoder else { throw EngineError.unsupported("This VAE file has no encoder.") }
        var x = (image.asType(.float32) * 2 - 1).asType(dtype)
        x = e.convIn(x)
        for level in 0..<e.levels.count {
            for block in e.levels[level] { x = run(block, x) }
            if let down = e.downsample[level] {
                x = down(padded(x, widths: [.init((0, 0)), .init((0, 1)), .init((0, 1)), .init((0, 0))]))
            }
            eval(x)
        }
        x = run(e.mid, x)
        x = silu(groupNorm(x, groups: 32, weight: e.normOutW, bias: e.normOutB, eps: 1e-6))
        x = e.convOut(x)
        if let quantConv { x = quantConv(x) }
        // DiagonalGaussian mode(): the mean half
        let c = x.dim(3) / 2
        var z = x[.ellipsis, 0..<c].asType(.float32).transposed(0, 3, 1, 2)
        if let bnMean, let bnVar {
            let b = z.dim(0), h = z.dim(2) / 2, w = z.dim(3) / 2
            z = z.reshaped([b, c, h, 2, w, 2]).transposed(0, 1, 3, 5, 2, 4).reshaped([b, c * 4, h, w])
            z = (z - bnMean.reshaped([1, -1, 1, 1])) / sqrt(bnVar + bnEps).reshaped([1, -1, 1, 1])
        }
        return z
    }
}
