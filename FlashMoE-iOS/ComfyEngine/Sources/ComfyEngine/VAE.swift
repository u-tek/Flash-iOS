// The image VAE: Stable Diffusion's LDM encoder/decoder as ComfyUI runs it
// (comfy/ldm/modules/diffusionmodules/model.py), for Flux's ae.safetensors
// (Z-Image) and Flux 2's VAE with its batch-normed, 2×2-packed latent (MOSS-Image).
// Channels, levels and blocks come from the weights.
//
// The full-size layers are worked out a strip of rows at a time. At 1024x1024 the plain way
// needs over 6 GB for a moment, more than iOS gives an app; in strips it stays under 2 GB, and
// the picture is the same: the group norms still use the whole picture's statistics, and each
// strip reads the rows its convolution needs from its neighbours.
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

    /// Values (rows x width x channels) worked on at once.
    nonisolated(unsafe) static var stripValues = 16 << 20

    /// How many rows of `x` make a strip, or nil when all of it is small enough.
    private func stripRows(_ x: MLXArray, stride: Int = 1) -> Int? {
        let row = x.dim(0) * x.dim(2) * x.dim(3)
        guard row * x.dim(1) > Self.stripValues else { return nil }
        return max(8, Self.stripValues / row / stride)
    }

    /// conv(silu(groupNorm(x))), plus `add` of the same rows.
    func normConv(_ x: MLXArray, _ w: MLXArray, _ b: MLXArray, _ conv: Conv2D,
                  add: ((Range<Int>) -> MLXArray)? = nil) -> MLXArray {
        EngineHooks.pausePoint()
        guard let rows = stripRows(x) else {
            let y = conv(silu(groupNorm(x, groups: 32, weight: w, bias: b, eps: 1e-6)))
            return add.map { $0(0..<y.dim(1)) + y } ?? y
        }
        let norm = GroupStats(x, groups: 32, eps: 1e-6, rows: rows)
        return conv.inStrips(height: x.dim(1), rows: rows, add: add) { silu(norm.apply(x[0..., $0], weight: w, bias: b)) }
    }

    func run(_ r: Res, _ x: MLXArray) -> MLXArray {
        let h = normConv(x, r.norm1w, r.norm1b, r.conv1)
        return normConv(h, r.norm2w, r.norm2b, r.conv2) { rows in
            let part = x[0..., rows]
            return r.shortcut?(part) ?? part
        }
    }

    /// Twice the size (nearest), then the convolution.
    func upsample(_ x: MLXArray, _ conv: Conv2D) -> MLXArray {
        guard let rows = stripRows(x) else { return conv(upsampleNearest2x(x)) }
        return conv.inStrips(height: x.dim(1) * 2, rows: rows) { r in
            let from = r.lowerBound / 2, to = (r.upperBound + 1) / 2
            return upsampleNearest2x(x[0..., from..<to])[0..., (r.lowerBound - 2 * from)..<(r.upperBound - 2 * from)]
        }
    }

    /// Half the size: ComfyUI pads one row and column at the end only.
    func downsample(_ x: MLXArray, _ conv: Conv2D) -> MLXArray {
        guard let rows = stripRows(x, stride: conv.stride) else {
            return conv(padded(x, widths: [.init((0, 0)), .init((0, 1)), .init((0, 1)), .init((0, 0))]))
        }
        return conv.inStrips(height: x.dim(1), rows: rows, before: 0, after: 1) { x[0..., $0] }
    }

    func run(_ a: Attn, _ x: MLXArray) -> MLXArray {
        let b = x.dim(0), hh = x.dim(1), ww = x.dim(2), c = x.dim(3)
        let h = groupNorm(x, groups: 32, weight: a.normW, bias: a.normB, eps: 1e-6)
        let q = a.q(h).reshaped([b, hh * ww, c]), k = a.k(h).reshaped([b, hh * ww, c]), v = a.v(h).reshaped([b, hh * ww, c])
        let o = pixelAttention(q, k, v).reshaped([b, hh, ww, c])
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
            for block in d.levels[level] { x = run(block, x); eval(x) }
            if let up = d.upsample[level] { x = upsample(x, up) }
            eval(x)
            try afterLevel(level)
        }
        x = normConv(x, d.normOutW, d.normOutB, d.convOut).asType(.float32)
        return clip((x + 1) / 2, min: 0, max: 1)
    }

    /// Image [B, H, W, 3] in 0…1 → latent [B, C, h, w] (before `process_in`).
    public func encode(_ image: MLXArray) throws -> MLXArray {
        guard let e = encoder else { throw EngineError.unsupported("This VAE file has no encoder.") }
        var x = (image.asType(.float32) * 2 - 1).asType(dtype)
        x = e.convIn(x)
        for level in 0..<e.levels.count {
            for block in e.levels[level] { x = run(block, x); eval(x) }
            if let down = e.downsample[level] { x = downsample(x, down) }
            eval(x)
        }
        x = run(e.mid, x)
        x = normConv(x, e.normOutW, e.normOutB, e.convOut)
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

/// A group norm's statistics over the whole of an NHWC tensor (float32), gathered a strip at a time.
struct GroupStats {
    let groups: Int
    let mean, scale: MLXArray   // [B, 1, groups, 1]

    init(_ x: MLXArray, groups: Int, eps: Float, rows: Int) {
        let b = x.dim(0), h = x.dim(1), w = x.dim(2), c = x.dim(3)
        func average(_ f: (MLXArray) -> MLXArray) -> MLXArray {
            var sum = MLXArray.zeros([b, 1, groups, 1], dtype: .float32)
            for a in Swift.stride(from: 0, to: h, by: rows) {
                let n = min(h, a + rows) - a
                let part = x[0..., a..<(a + n)].asType(.float32).reshaped([b, n * w, groups, c / groups])
                sum = sum + f(part).mean(axes: [1, 3], keepDims: true) * (Float(n) / Float(h))
                eval(sum)
            }
            return sum
        }
        let m = average { $0 }
        let variance = average { let d = $0 - m; return d * d }
        self.groups = groups
        mean = m
        scale = rsqrt(variance + eps)
    }

    func apply(_ part: MLXArray, weight: MLXArray, bias: MLXArray) -> MLXArray {
        let s = part.shape
        let y = (part.asType(.float32).reshaped([s[0], s[1] * s[2], groups, s[3] / groups]) - mean) * scale
        return y.reshaped(s).asType(part.dtype) * weight + bias
    }
}

extension Conv2D {
    /// The convolution of an input `height` rows high, `rows` rows of the result at a time.
    /// `input` makes the rows it's asked for; `add` gives what's added to those of the result.
    /// Zeros go around the input: `before` and `after` it, `padding` unless given.
    func inStrips(height: Int, rows: Int, before: Int? = nil, after: Int? = nil,
                  add: ((Range<Int>) -> MLXArray)? = nil, _ input: (Range<Int>) -> MLXArray) -> MLXArray {
        let k = weight.dim(1), before = before ?? padding, after = after ?? padding
        let count = (height + before + after - k) / stride + 1
        var strips: [MLXArray] = []
        for a in Swift.stride(from: 0, to: count, by: rows) {
            let b = min(count, a + rows)
            let from = a * stride - before, to = (b - 1) * stride - before + k
            var x = input(max(0, from)..<min(height, to))
            x = padded(x, widths: [.init((0, 0)), .init((max(0, -from), max(0, to - height))), .init((before, after)), .init((0, 0))])
            var y = conv2d(x, weight, stride: .init(stride), padding: .init(0))
            if let bias { y = y + bias }
            if let add { y = add(a..<b) + y }
            eval(y)
            strips.append(y)
        }
        return strips.count == 1 ? strips[0] : concatenated(strips, axis: 1)
    }
}
