// The small building blocks the models share, written to match ComfyUI's
// PyTorch ops (same eps, same order of operations, float32 where it upcasts).
import Foundation
import MLX

// A few small steps over the same numbers, joined into one pass: each on its own would read
// and write the whole array in memory again.
private let siluInOne: @Sendable (MLXArray) -> MLXArray = compile(shapeless: true) { x in x * sigmoid(x) }
private let siluTimesInOne: @Sendable (MLXArray, MLXArray) -> MLXArray = compile(shapeless: true) { a, b in a * sigmoid(a) * b }
private let situInOne: @Sendable (MLXArray, MLXArray) -> MLXArray = compile(shapeless: true) { h, g in
    (4 * tanh(g / 4) * sigmoid(g)) * (25 * tanh(h / 25))
}

func silu(_ x: MLXArray) -> MLXArray { siluInOne(x) }
/// silu(a) · b, for two of the same shape.
func silu(_ a: MLXArray, times b: MLXArray) -> MLXArray { siluTimesInOne(a, b) }
/// ComfyUI's `situ(hidden, gate)` (MOSS-Image).
func situ(_ h: MLXArray, _ g: MLXArray) -> MLXArray { situInOne(h, g) }

/// torch softplus (log(1 + eˣ)), stable for large x.
@inline(__always) func softplus(_ x: MLXArray) -> MLXArray { logAddExp(x, MLXArray.zeros(like: x)) }

@inline(__always) func rmsNorm(_ x: MLXArray, _ weight: MLXArray?, eps: Float) -> MLXArray {
    MLXFast.rmsNorm(x, weight: weight, eps: eps)
}

@inline(__always) func layerNorm(_ x: MLXArray, _ weight: MLXArray? = nil, _ bias: MLXArray? = nil, eps: Float) -> MLXArray {
    MLXFast.layerNorm(x, weight: weight, bias: bias, eps: eps)
}

/// torch.nn.GroupNorm on an NHWC tensor (statistics in float32).
func groupNorm(_ x: MLXArray, groups: Int, weight: MLXArray?, bias: MLXArray?, eps: Float) -> MLXArray {
    let b = x.dim(0), h = x.dim(1), w = x.dim(2), c = x.dim(3)
    let xf = x.asType(.float32).reshaped([b, h * w, groups, c / groups])
    let mean = xf.mean(axes: [1, 3], keepDims: true)
    let centered = xf - mean
    let variance = (centered * centered).mean(axes: [1, 3], keepDims: true)
    var y = (centered * rsqrt(variance + eps)).reshaped([b, h, w, c]).asType(x.dtype)
    if let weight { y = y * weight }
    if let bias { y = y + bias }
    return y
}

/// Nearest-neighbour 2× upsample of an NHWC tensor.
func upsampleNearest2x(_ x: MLXArray) -> MLXArray {
    let b = x.dim(0), h = x.dim(1), w = x.dim(2), c = x.dim(3)
    let y = broadcast(x.reshaped([b, h, 1, w, 1, c]), to: [b, h, 2, w, 2, c])
    return y.reshaped([b, h * 2, w * 2, c])
}

/// Sinusoidal timestep embedding, [cos | sin], as ComfyUI computes it (float32).
/// `t` is already multiplied by any time factor.
func timestepEmbedding(_ t: [Float], dim: Int, maxPeriod: Float = 10000) -> MLXArray {
    let half = dim / 2
    let logMax = Float(log(Double(maxPeriod)))
    var freqs = [Float](repeating: 0, count: half)
    for i in 0..<half { freqs[i] = Foundation.exp(-logMax * Float(i) / Float(half)) }
    var out = [Float](repeating: 0, count: t.count * dim)
    for (n, tv) in t.enumerated() {
        for i in 0..<half {
            let a = tv * freqs[i]
            out[n * dim + i] = Foundation.cos(a)
            out[n * dim + half + i] = Foundation.sin(a)
        }
    }
    return MLXArray(out, [t.count, dim])
}

/// cos and sin of RoPE angles, [L, D/2] float32.
public struct RopeTable {
    public let cos: MLXArray
    public let sin: MLXArray

    /// Flux / Lumina `EmbedND`: one frequency set per position axis
    /// (ω = 1/θ^(2i/d), float64 like ComfyUI), concatenated in axis order.
    /// `positions[l][a]` is token l's position on axis a.
    public init(positions: [[Double]], axesDims: [Int], theta: Double) {
        let half = axesDims.reduce(0, +) / 2
        var c = [Float](repeating: 0, count: positions.count * half)
        var s = c
        var omegas: [Double] = []
        for d in axesDims {
            let n = d / 2
            for i in 0..<n {
                // torch.linspace(0, (d-2)/d, d/2)
                let scale = n == 1 ? 0 : (Double(d - 2) / Double(d)) * Double(i) / Double(n - 1)
                omegas.append(1.0 / Foundation.pow(theta, scale))
            }
        }
        for (l, pos) in positions.enumerated() {
            var j = 0
            for (a, d) in axesDims.enumerated() {
                let p = Double(Float(pos[a]))  // positions are float32 in ComfyUI
                for _ in 0..<(d / 2) {
                    let angle = p * omegas[j]
                    c[l * half + j] = Float(Foundation.cos(angle))
                    s[l * half + j] = Float(Foundation.sin(angle))
                    j += 1
                }
            }
        }
        cos = MLXArray(c, [positions.count, half])
        sin = MLXArray(s, [positions.count, half])
    }

    /// Llama / Qwen RoPE (rotate_half): ω_i = 1/θ^(2i/d) in float32 like ComfyUI's text encoders,
    /// for the first `dims` features of each head.
    public init(positions: [Int], dims: Int, theta: Float) {
        let half = dims / 2
        var c = [Float](repeating: 0, count: positions.count * half)
        var s = c
        var inv = [Float](repeating: 0, count: half)
        for i in 0..<half { inv[i] = 1 / Foundation.pow(theta, Float(2 * i) / Float(dims)) }
        for (l, p) in positions.enumerated() {
            for i in 0..<half {
                let a = Float(p) * inv[i]
                c[l * half + i] = Foundation.cos(a)
                s[l * half + i] = Foundation.sin(a)
            }
        }
        cos = MLXArray(c, [positions.count, half])
        sin = MLXArray(s, [positions.count, half])
    }

    init(cos: MLXArray, sin: MLXArray) {
        self.cos = cos
        self.sin = sin
    }

    /// Rows of two tables one after the other.
    public static func + (a: RopeTable, b: RopeTable) -> RopeTable {
        RopeTable(cos: concatenated([a.cos, b.cos], axis: 0), sin: concatenated([a.sin, b.sin], axis: 0))
    }
}

/// Rotates adjacent pairs (x0, x1) of x [B, L, H, D] (Flux `apply_rope`), in float32.
func applyRopeInterleaved(_ x: MLXArray, _ t: RopeTable) -> MLXArray {
    let shape = x.shape
    let d = shape[shape.count - 1]
    let xr = x.asType(.float32).reshaped(Array(shape.dropLast()) + [d / 2, 2])
    let x0 = xr[.ellipsis, 0], x1 = xr[.ellipsis, 1]
    let c = t.cos.expandedDimensions(axes: [0, 2]), s = t.sin.expandedDimensions(axes: [0, 2])
    let out = stacked([c * x0 - s * x1, s * x0 + c * x1], axis: -1)
    return out.reshaped(shape).asType(x.dtype)
}

/// Rotates the two halves of the first `t.cos.dim(1)·2` features of x [B, L, H, D]
/// (Llama-style rotate_half; the rest pass through), in float32.
func applyRopeSplitHalf(_ x: MLXArray, _ t: RopeTable) -> MLXArray {
    let d = x.dim(-1), half = t.cos.dim(1), rot = half * 2
    let xf = x.asType(.float32)
    let x1 = xf[.ellipsis, 0..<half], x2 = xf[.ellipsis, half..<rot]
    let c = t.cos.expandedDimensions(axes: [0, 2]), s = t.sin.expandedDimensions(axes: [0, 2])
    var parts = [x1 * c - x2 * s, x2 * c + x1 * s]
    if rot < d { parts.append(xf[.ellipsis, rot...]) }
    return concatenated(parts, axis: -1).asType(x.dtype)
}

/// softmax(q·kᵀ/√d)·v for q, k, v [B, L, H, D] → [B, L, H·D].
/// Long sequences run in query chunks so the phone never holds a full score matrix.
func attention(_ q: MLXArray, _ k: MLXArray, _ v: MLXArray,
               mask: MLXFast.ScaledDotProductAttentionMaskMode = .none) -> MLXArray {
    let b = q.dim(0), l = q.dim(1), h = q.dim(2), d = q.dim(3)
    let qt = q.transposed(0, 2, 1, 3), kt = k.transposed(0, 2, 1, 3), vt = v.transposed(0, 2, 1, 3)
    let scale = 1 / Float(d).squareRoot()
    let o = MLXFast.scaledDotProductAttention(queries: qt, keys: kt, values: vt, scale: scale, mask: mask)
    return o.transposed(0, 2, 1, 3).reshaped([b, l, h * d])
}

/// Single-head attention over all pixels for the VAE's middle block. Head size 512 has no
/// fused kernel, so the scores are made in full, for some of the pixels at a time.
func pixelAttention(_ q: MLXArray, _ k: MLXArray, _ v: MLXArray) -> MLXArray {
    // q, k, v: [B, N, C]
    let n = q.dim(1), c = q.dim(2)
    let chunk = max(256, min(4096, (32 << 20) / n))
    let scale = 1 / Float(c).squareRoot()
    let kT = k.transposed(0, 2, 1).asType(.float32)
    var outs: [MLXArray] = []
    for start in stride(from: 0, to: n, by: chunk) {
        let scores = matmul(q[0..., start..<min(n, start + chunk), 0...].asType(.float32) * scale, kT)
        let o = matmul(softmax(scores, axis: -1).asType(v.dtype), v)
        if n > chunk { eval(o) }
        outs.append(o)
    }
    return outs.count == 1 ? outs[0] : concatenated(outs, axis: 1)
}
