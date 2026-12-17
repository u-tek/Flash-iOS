// PyTorch's CPU random numbers, bit for bit: ComfyUI makes its starting noise
// with torch.manual_seed(seed) + torch.randn(..., device="cpu"), so the same
// seed gives the same image here as in ComfyUI on a PC.
//
// torch's CPU generator is MT19937 seeded with the low 32 bits of the seed;
// randn on a float tensor of ≥16 elements draws 24-bit uniforms for the whole
// tensor, then Box–Muller transforms them in blocks of 16 (normal_fill), and
// redoes the last 16 when the size isn't a multiple of 16.
import Foundation
import MLX

public final class TorchGenerator {
    private var mt = [UInt32](repeating: 0, count: 624)
    private var index = 624

    public init(seed: UInt64) {
        mt[0] = UInt32(truncatingIfNeeded: seed)
        for i in 1..<624 {
            mt[i] = 1_812_433_253 &* (mt[i - 1] ^ (mt[i - 1] >> 30)) &+ UInt32(i)
        }
        index = 624
    }

    private func twist() {
        for i in 0..<624 {
            let y = (mt[i] & 0x8000_0000) | (mt[(i + 1) % 624] & 0x7fff_ffff)
            var v = mt[(i + 397) % 624] ^ (y >> 1)
            if y & 1 != 0 { v ^= 0x9908_b0df }
            mt[i] = v
        }
        index = 0
    }

    public func nextUInt32() -> UInt32 {
        if index >= 624 { twist() }
        var y = mt[index]
        index += 1
        y ^= y >> 11
        y ^= (y << 7) & 0x9d2c_5680
        y ^= (y << 15) & 0xefc6_0000
        y ^= y >> 18
        return y
    }

    /// at::uniform_real_distribution<float>(0, 1): 24 random bits / 2^24.
    func uniformFloat() -> Float {
        Float(nextUInt32() & 0x00ff_ffff) * (1.0 / 16_777_216.0)
    }

    /// at::normal_distribution<double> (small tensors): 53-bit uniforms, Box–Muller, one value per call.
    private var cachedNormal: Double?
    func normalDouble() -> Double {
        if let c = cachedNormal { cachedNormal = nil; return c }
        func u53() -> Double {
            let hi = UInt64(nextUInt32()), lo = UInt64(nextUInt32())
            let v = ((hi << 32) | lo) & ((1 << 53) - 1)
            return Double(v) / Double(1 << 53)
        }
        let u1 = u53(), u2 = u53()
        let r = (-2 * Foundation.log1p(-u2)).squareRoot()
        let theta = 2 * Double.pi * u1
        cachedNormal = r * Foundation.sin(theta)
        return r * Foundation.cos(theta)
    }

    private static func normalFill16(_ d: inout [Float], _ at: Int) {
        for j in 0..<8 {
            let u1 = 1 - d[at + j]
            let u2 = d[at + j + 8]
            let radius = (-2 * Foundation.log(u1)).squareRoot()
            // x86 PyTorch (AVX2, what most ComfyUI PCs run) multiplies in float; ARM in double.
            // They differ by at most an ulp.
            let theta = Float(2.0 * Double.pi) * u2
            d[at + j] = radius * Foundation.cos(theta)
            d[at + j + 8] = radius * Foundation.sin(theta)
        }
    }

    /// torch.randn(count) as float32, continuing this generator's stream.
    public func randn(_ count: Int) -> [Float] {
        if count < 16 {
            return (0..<count).map { _ in Float(normalDouble()) }
        }
        var d = (0..<count).map { _ in uniformFloat() }
        var i = 0
        while i + 16 <= count { Self.normalFill16(&d, i); i += 16 }
        if count % 16 != 0 {
            let start = count - 16
            for k in 0..<16 { d[start + k] = uniformFloat() }
            Self.normalFill16(&d, start)
        }
        return d
    }

    /// torch.randn(shape) as an MLXArray.
    public func randn(_ shape: [Int]) -> MLXArray {
        MLXArray(randn(shape.reduce(1, *)), shape)
    }
}
