// The image VAE worked out in strips gives the same picture as in one go, and a real-sized
// one stays within what the engine sets aside for it. Random weights, no downloads.
import Foundation
import MLX
import XCTest
@testable import ComfyEngine

final class VAEStripTests: XCTestCase {
    override func tearDown() { LDMVAE.stripValues = 16 << 20 }

    /// An LDM VAE of the given shape with random weights (`packed`: FLUX.2's kind of latent).
    static func vae(channels: Int, levels: [Int], blocks: Int, z: Int, packed: Bool = false, dtype: DType) throws -> LDMVAE {
        var t: [String: MLXArray] = [:]
        func conv(_ p: String, _ i: Int, _ o: Int, _ k: Int) {
            t[p + ".weight"] = MLXRandom.normal([o, i, k, k]) * (1 / Float(i * k * k).squareRoot())
            t[p + ".bias"] = MLXRandom.normal([o]) * 0.1
        }
        func norm(_ p: String, _ c: Int) {
            t[p + ".weight"] = 1 + 0.1 * MLXRandom.normal([c])
            t[p + ".bias"] = 0.1 * MLXRandom.normal([c])
        }
        func res(_ p: String, _ i: Int, _ o: Int) {
            norm(p + ".norm1", i); conv(p + ".conv1", i, o, 3); norm(p + ".norm2", o); conv(p + ".conv2", o, o, 3)
            if i != o { conv(p + ".nin_shortcut", i, o, 1) }
        }
        func mid(_ p: String, _ c: Int) {
            res(p + ".block_1", c, c); res(p + ".block_2", c, c)
            norm(p + ".attn_1.norm", c)
            for n in ["q", "k", "v", "proj_out"] { conv(p + ".attn_1." + n, c, c, 1) }
        }
        let n = levels.count, top = channels * levels[n - 1]
        conv("decoder.conv_in", z, top, 3); mid("decoder.mid", top)
        var c = top
        for l in stride(from: n - 1, through: 0, by: -1) {
            for b in 0...blocks { res("decoder.up.\(l).block.\(b)", c, channels * levels[l]); c = channels * levels[l] }
            if l > 0 { conv("decoder.up.\(l).upsample.conv", c, c, 3) }
        }
        norm("decoder.norm_out", c); conv("decoder.conv_out", c, 3, 3)
        conv("encoder.conv_in", 3, channels, 3)
        c = channels
        for l in 0..<n {
            for b in 0..<blocks { res("encoder.down.\(l).block.\(b)", c, channels * levels[l]); c = channels * levels[l] }
            if l < n - 1 { conv("encoder.down.\(l).downsample.conv", c, c, 3) }
        }
        mid("encoder.mid", c); norm("encoder.norm_out", c); conv("encoder.conv_out", c, 2 * z, 3)
        if packed {
            t["bn.running_mean"] = 0.1 * MLXRandom.normal([4 * z])
            t["bn.running_var"] = 1 + 0.1 * abs(MLXRandom.normal([4 * z]))
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("vae-\(UUID().uuidString).safetensors")
        try save(arrays: t, url: file)
        let v = try LDMVAE(file: file, dtype: dtype)
        eval(v.arrays)
        try FileManager.default.removeItem(at: file)
        return v
    }

    private func far(_ a: MLXArray, _ b: MLXArray) -> Float {
        XCTAssertEqual(a.shape, b.shape)
        return (abs(a - b).max() / abs(b).max()).item(Float.self)
    }

    /// One go against strips of 8 rows (the least), at sizes that don't divide evenly.
    func testSamePicture() throws {
        MLXRandom.seed(7)
        for packed in [false, true] {
            let vae = try Self.vae(channels: 32, levels: [1, 2, 2], blocks: 1, z: 4, packed: packed, dtype: .float32)
            let cell = packed ? 2 : 1
            let latent = MLXRandom.normal([1, vae.latentChannels, 26 / cell, 18 / cell])
            let picture = MLXRandom.uniform(low: 0, high: 1, [1, 104, 72, 3])
            LDMVAE.stripValues = .max
            let whole = try vae.decode(latent), code = try vae.encode(picture)
            eval(whole, code)
            LDMVAE.stripValues = 1
            let d = far(try vae.decode(latent), whole), e = far(try vae.encode(picture), code)
            print("CHECK VAE in strips, packed \(packed): decode off by \(d), encode by \(e)")
            XCTAssertLessThan(d, 1e-4)
            XCTAssertLessThan(e, 1e-4)
        }
    }

    /// Flux's VAE at full size: what a decode and an encode need at most, beyond the weights.
    func testMemory() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["VAE_MEMORY"] == nil, "VAE_MEMORY not set")
        let vae = try Self.vae(channels: 128, levels: [1, 2, 4, 4], blocks: 2, z: 16, dtype: .bfloat16)
        Memory.cacheLimit = EngineModels.cacheLimit
        for side in [768, 1024, 1536] {
            let latent = MLXRandom.normal([1, 16, side / 8, side / 8]), picture = MLXRandom.uniform(low: 0, high: 1, [1, side, side, 3])
            eval(latent, picture)
            for (name, run) in [("decode", { try vae.decode(latent) }), ("encode", { try vae.encode(picture) })] {
                Memory.clearCache()
                let before = Memory.activeMemory
                Memory.peakMemory = 0
                let t = Date()
                eval(try run())
                let used = Memory.peakMemory - before, allowed = EngineMemory.vaeBytes(pixels: side * side)
                print(String(format: "CHECK VAE %@ %dx%d: %.2f GB at most, %.2f GB set aside, cache %.2f GB, %.1f s", name, side, side,
                             Double(used) / 1e9, Double(allowed) / 1e9, Double(Memory.cacheMemory) / 1e9, Date().timeIntervalSince(t)))
                XCTAssertLessThan(used, allowed, "\(name) \(side)")
            }
        }
    }
}
