// Checks the phone's MOSS-Image engine against ComfyUI's own PyTorch code.
// tools/comfy/reference_moss.py writes tiny random-weight models (float and the
// 4-bit layouts the phone downloads) and every intermediate; CI points
// COMFYENGINE_MOSS_REF at that folder (TEST_RUNNER_ prefix with xcodebuild).
// Without it the tests skip.
import Foundation
import MLX
import XCTest
@testable import ComfyEngine

final class MOSSImageReferenceTests: XCTestCase {
    var dir: URL!
    var refs: [String: MLXArray] = [:]
    var meta: [String: Any] = [:]

    override func setUpWithError() throws {
        guard let d = ProcessInfo.processInfo.environment["COMFYENGINE_MOSS_REF"].map({ URL(fileURLWithPath: $0) }) else {
            throw XCTSkip("COMFYENGINE_MOSS_REF not set")
        }
        dir = d
        refs = try loadArrays(url: d.appendingPathComponent("ref.safetensors"))
        meta = try JSONSerialization.jsonObject(with: Data(contentsOf: d.appendingPathComponent("ref.json"))) as! [String: Any]
    }

    func ref(_ k: String) -> MLXArray { refs[k]!.asType(.float32) }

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

    func textEncoder(_ folder: String = "te") async throws -> MOSSImageTextEncoder {
        try await MOSSImageTextEncoder(folder: dir.appendingPathComponent(folder), dtype: .float32)
    }

    func dit(_ file: String = "dit.safetensors") throws -> MOSSImageDiT {
        try MOSSImageDiT(file: dir.appendingPathComponent(file), dtype: .float32)
    }

    func testTokenizer() async throws {
        let te = try await textEncoder()
        XCTAssertEqual(te.tokens(meta["prompt"] as! String), meta["tokens_pos"] as! [Int])
        XCTAssertEqual(te.tokens(meta["negative"] as! String), meta["tokens_neg"] as! [Int])
    }

    func testTextEncoder() async throws {
        let te = try await textEncoder()
        assertClose(te.encode(meta["prompt"] as! String), ref("cond_pos"), "Qwen3.5 encoder, fused kernel (prompt)")
        assertClose(te.encode(meta["negative"] as! String), ref("cond_neg"), "Qwen3.5 encoder, fused kernel (negative)")
        te.useFastKernel = false
        assertClose(te.encode(meta["prompt"] as! String), ref("cond_pos"), "Qwen3.5 encoder, step recurrence (prompt)")
    }

    func testTextEncoderMLX4Bit() async throws {
        let te = try await textEncoder("te_mlx")
        assertClose(te.encode(meta["prompt"] as! String), ref("cond_pos_q4"), "Qwen3.5 encoder, mlx-community 4-bit layout")
    }

    func testSigmas() throws {
        let expected = meta["sigmas_simple"] as! [Double]
        let got = try Scheduler.simple.sigmas(FlowSampling(shift: 5, multiplier: 1), steps: 6)
        let worst = zip(got, expected).map { abs(Double($0) - $1) }.max() ?? 0
        print(String(format: "CHECK sigmas simple shift 5: max|diff| %.3g", worst))
        XCTAssertEqual(got.count, expected.count)
        XCTAssertLessThan(worst, 2e-6)
    }

    func testLora() throws {
        let store = try WeightStore(files: [dir.appendingPathComponent("dit.safetensors")], dtype: .float32)
        let model = try MOSSImageDiT(store: store)
        let lora = try LoraReferenceCheck.load(dir: dir, arch: .mossImage, store: store)
        let out = LoraSet.$active.withValue(lora) {
            model(ref("dit_x"), timestep: Float(meta["dit_timestep"] as! Double), text: model.text(ref("cond_pos")))
        }
        assertClose(out, ref("dit_out_lora"), "MOSS-Image forward with LoRA")
    }

    func testDiTForward() throws {
        let model = try dit()
        XCTAssertEqual(model.latentChannels, 128)
        let out = model(ref("dit_x"), timestep: Float(meta["dit_timestep"] as! Double), text: model.text(ref("cond_pos")))
        assertClose(out, ref("dit_out"), "MOSS-Image forward")
    }

    func testDiTForward4Bit() throws {
        let model = try dit("dit_q4.safetensors")
        let out = model(ref("dit_x"), timestep: Float(meta["dit_timestep"] as! Double), text: model.text(ref("cond_pos")))
        assertClose(out, ref("dit_out_q4"), "MOSS-Image forward, 4-bit")
    }

    func testReferencePictures() throws {
        let model = try dit(), t = Float(meta["dit_timestep"] as! Double)
        for (place, key) in [(MOSSImageDiT.ReferencePlace.picture, "picture"), (.textStart, "text")] {
            let seen = model.references([ref("dit_ref0"), ref("dit_ref1")], place: place, afterBlock: { _ in })
            let out = model(ref("dit_x"), timestep: t, text: model.text(ref("cond_pos"), references: place), references: seen)
            assertClose(out, ref("dit_out_refs_\(key)"), "MOSS-Image with reference pictures, \(key)")
            XCTAssertGreaterThan((out - ref("dit_out")).abs().max().item(Float.self), 0.01, "the pictures change nothing")
        }
    }

    func testKSampler() throws {
        let model = try dit()
        let pos = model.text(ref("cond_pos")), neg = model.text(ref("cond_neg"))
        let ms = FlowSampling(shift: 5, multiplier: 1)
        let runs = meta["runs"] as! [[String: Any]]
        for (i, run) in runs.enumerated() {
            let ks = KSampler(steps: run["steps"] as! Int, cfg: Float(run["cfg"] as! Double),
                              sampler: SamplerName(rawValue: run["sampler"] as! String)!,
                              scheduler: Scheduler(rawValue: run["scheduler"] as! String)!,
                              seed: UInt64(run["seed"] as! Int))
            let out = try ks.sample(latent: MLXArray.zeros([1, 128, 8, 12]), format: .flux2, ms: ms,
                                    model: { x, t, positive in model(x, timestep: t, text: positive ? pos : neg) },
                                    callback: { _ in })
            assertClose(out, ref("run\(i)_samples"), "KSampler \(run["sampler"]!) cfg \(run["cfg"]!)", rtol: 3e-4)
        }
    }

    func testSkippedLayers() throws {
        let model = try dit()
        let pos = model.text(ref("cond_pos")), neg = model.text(ref("cond_neg"))
        let ms = FlowSampling(shift: 5, multiplier: 1)
        let skip = UncondSkip(layers: [1], start: 0, end: 0.5, sampling: ms)
        let ks = KSampler(steps: 4, cfg: 3, sampler: .euler, scheduler: .simple, seed: 42)
        func run(_ skip: UncondSkip?) throws -> MLXArray {
            try ks.sample(latent: MLXArray.zeros([1, 128, 8, 12]), format: .flux2, ms: ms, model: { x, t, positive in
                model.forward(x, timestep: t, text: positive ? pos : neg,
                              skipLayers: positive ? [] : skip?.layers(at: t) ?? [], afterBlock: { _ in })
            }, callback: { _ in })
        }
        assertClose(try run(skip), ref("skip_samples"), "KSampler with a layer left out of the negative pass", rtol: 3e-4)
        XCTAssertGreaterThan((try run(nil) - ref("skip_samples")).abs().max().item(Float.self), 0.01, "leaving it out changes nothing")
    }

    func testVAE() throws {
        let vae = try LDMVAE(file: dir.appendingPathComponent("vae.safetensors"), dtype: .float32)
        XCTAssertEqual(vae.latentChannels, 128)
        XCTAssertEqual(vae.downscale, 8)
        assertClose(try vae.decode(ref("run0_samples")), ref("vae_image"), "Flux2 VAE decode")
        assertClose(try vae.encode(ref("vae_pixels")), ref("vae_latent"), "Flux2 VAE encode")
    }
}
