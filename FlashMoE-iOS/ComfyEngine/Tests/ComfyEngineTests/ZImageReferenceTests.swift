// Checks the phone's Z-Image engine against ComfyUI's own PyTorch code.
// tools/comfy/reference_zimage.py writes tiny random-weight models and every
// intermediate; CI points COMFYENGINE_REF at that folder (TEST_RUNNER_ prefix
// with xcodebuild). Without it the tests skip.
import Foundation
import MLX
import XCTest
@testable import ComfyEngine

final class ZImageReferenceTests: XCTestCase {
    static var dir: URL? {
        ProcessInfo.processInfo.environment["COMFYENGINE_REF"].map { URL(fileURLWithPath: $0) }
    }

    var dir: URL!
    var refs: [String: MLXArray] = [:]
    var meta: [String: Any] = [:]

    override func setUpWithError() throws {
        guard let d = Self.dir else { throw XCTSkip("COMFYENGINE_REF not set") }
        dir = d
        refs = try loadArrays(url: d.appendingPathComponent("ref.safetensors"))
        meta = try JSONSerialization.jsonObject(with: Data(contentsOf: d.appendingPathComponent("ref.json"))) as! [String: Any]
    }

    func ref(_ k: String) -> MLXArray { refs[k]!.asType(.float32) }

    /// Max |a − b| relative to max |b|; prints it so CI logs show how close we are.
    func assertClose(_ a: MLXArray, _ b: MLXArray, _ name: String, rtol: Float = 1e-4,
                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.shape, b.shape, "\(name): shape", file: file, line: line)
        guard a.shape == b.shape else { return }
        let diff = (a.asType(.float32) - b).abs().max().item(Float.self)
        let scale = max(b.abs().max().item(Float.self), 1e-6)
        let rel = diff / scale
        print(String(format: "CHECK %@: max|diff| %.3g, max|ref| %.3g, rel %.3g %@", name, diff, scale, rel, rel <= rtol ? "OK" : "FAIL"))
        XCTAssertLessThanOrEqual(rel, rtol, name, file: file, line: line)
    }

    func textEncoder() async throws -> ZImageTextEncoder {
        try await ZImageTextEncoder(folder: dir.appendingPathComponent("te"), dtype: .float32)
    }

    func dit() throws -> ZImageDiT {
        try ZImageDiT(file: dir.appendingPathComponent("dit.safetensors"), dtype: .float32)
    }

    func testTokenizer() async throws {
        let te = try await textEncoder()
        XCTAssertEqual(te.tokens(meta["prompt"] as! String), meta["tokens_pos"] as! [Int])
        XCTAssertEqual(te.tokens(meta["negative"] as! String), meta["tokens_neg"] as! [Int])
    }

    func testTextEncoder() async throws {
        let te = try await textEncoder()
        assertClose(te.encode(meta["prompt"] as! String), ref("cond_pos"), "text encoder (prompt)")
        assertClose(te.encode(meta["negative"] as! String), ref("cond_neg"), "text encoder (negative)")
    }

    func testSigmas() throws {
        let ms = FlowSampling(shift: 3, multiplier: 1)
        let all = meta["sigmas"] as! [String: [Double]]
        for (name, expected) in all.sorted(by: { $0.key < $1.key }) {
            let got = try Scheduler(rawValue: name)!.sigmas(ms, steps: 8)
            XCTAssertEqual(got.count, expected.count, name)
            let worst = zip(got, expected).map { abs(Double($0) - $1) }.max() ?? 0
            print(String(format: "CHECK sigmas %@: max|diff| %.3g", name, worst))
            XCTAssertLessThan(worst, 2e-6, "\(name): \(got) vs \(expected)")
        }
    }

    func testNoiseMatchesTorch() throws {
        let runs = meta["runs"] as! [[String: Any]]
        for (i, run) in runs.enumerated() {
            let seed = UInt64(run["seed"] as! Int)
            let noise = TorchGenerator(seed: seed).randn([1, 16, 8, 12])
            assertClose(noise, ref("run\(i)_noise"), "noise seed \(seed)", rtol: 1e-6)
        }
    }

    func testDiTForward() throws {
        let model = try dit()
        let cap = model.caption(ref("cond_pos"))
        let out = model(ref("dit_x"), timestep: Float(meta["dit_timestep"] as! Double), caption: cap)
        assertClose(out, ref("dit_out"), "Z-Image forward")
    }

    func testLora() throws {
        let store = try WeightStore(files: [dir.appendingPathComponent("dit.safetensors")], dtype: .float32)
        let model = try ZImageDiT(store: store)
        let lora = try LoraReferenceCheck.load(dir: dir, arch: .zImage, store: store)
        let out = LoraSet.$active.withValue(lora) {
            model(ref("dit_x"), timestep: Float(meta["dit_timestep"] as! Double), caption: model.caption(ref("cond_pos")))
        }
        assertClose(out, ref("dit_out_lora"), "Z-Image forward with LoRA")
        // and nothing leaks once the LoRA is off
        assertClose(model(ref("dit_x"), timestep: Float(meta["dit_timestep"] as! Double), caption: model.caption(ref("cond_pos"))),
                    ref("dit_out"), "Z-Image forward after LoRA")
    }

    func testKSampler() throws {
        let model = try dit()
        let pos = model.caption(ref("cond_pos")), neg = model.caption(ref("cond_neg"))
        let ms = FlowSampling(shift: 3, multiplier: 1)
        let runs = meta["runs"] as! [[String: Any]]
        for (i, run) in runs.enumerated() {
            let ks = KSampler(steps: run["steps"] as! Int, cfg: Float(run["cfg"] as! Double),
                              sampler: SamplerName(rawValue: run["sampler"] as! String)!,
                              scheduler: Scheduler(rawValue: run["scheduler"] as! String)!,
                              seed: UInt64(run["seed"] as! Int))
            let out = try ks.sample(latent: MLXArray.zeros([1, 16, 8, 12]), format: .flux, ms: ms,
                                    model: { x, t, positive in model(x, timestep: t, caption: positive ? pos : neg) },
                                    callback: { _ in })
            assertClose(out, ref("run\(i)_samples"), "KSampler \(run["sampler"]!) / \(run["scheduler"]!) cfg \(run["cfg"]!)", rtol: 3e-4)
        }
    }

    func testImg2Img() throws {
        let model = try dit()
        let pos = model.caption(ref("cond_pos"))
        var ks = KSampler(steps: 4, cfg: 1, sampler: .euler, scheduler: .simple, seed: 99)
        ks.denoise = 0.6
        let out = try ks.sample(latent: ref("img2img_start"), format: .flux, ms: FlowSampling(shift: 3, multiplier: 1),
                                model: { x, t, _ in model(x, timestep: t, caption: pos) }, callback: { _ in })
        assertClose(out, ref("img2img_samples"), "img2img denoise 0.6", rtol: 3e-4)
    }

    func testVAE() throws {
        let vae = try LDMVAE(file: dir.appendingPathComponent("vae.safetensors"), dtype: .float32)
        XCTAssertEqual(vae.latentChannels, 16)
        XCTAssertEqual(vae.downscale, 4)
        assertClose(try vae.decode(ref("run0_samples")), ref("vae_image"), "VAE decode")
        assertClose(try vae.encode(ref("vae_pixels")), ref("vae_latent"), "VAE encode")
    }
}
