// Checks the phone's FLUX.2 klein engine against ComfyUI's own PyTorch code.
// tools/comfy/reference_flux2.py writes tiny random-weight models (float and the
// 4-bit layout the phone downloads) and every intermediate; CI points
// COMFYENGINE_FLUX2_REF at that folder (TEST_RUNNER_ prefix with xcodebuild).
// Without it the tests skip.
import Foundation
import MLX
import XCTest
import ComfyKit
@testable import ComfyEngine

final class Flux2ReferenceTests: XCTestCase {
    var dir: URL!
    var refs: [String: MLXArray] = [:]
    var meta: [String: Any] = [:]

    override func setUpWithError() throws {
        guard let d = ProcessInfo.processInfo.environment["COMFYENGINE_FLUX2_REF"].map({ URL(fileURLWithPath: $0) }) else {
            throw XCTSkip("COMFYENGINE_FLUX2_REF not set")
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

    func assertSigmas(_ got: [Float], _ key: String, file: StaticString = #filePath, line: UInt = #line) {
        let expected = meta[key] as! [Double]
        XCTAssertEqual(got.count, expected.count, key, file: file, line: line)
        let worst = zip(got, expected).map { abs(Double($0) - $1) }.max() ?? 0
        print(String(format: "CHECK %@: max|diff| %.3g", key, worst))
        XCTAssertLessThan(worst, 2e-6, key, file: file, line: line)
    }

    func textEncoder() async throws -> KleinTextEncoder {
        try await KleinTextEncoder(folder: dir.appendingPathComponent("te"), dtype: .float32)
    }

    func dit(_ file: String = "dit.safetensors") throws -> Flux2DiT {
        try Flux2DiT(file: dir.appendingPathComponent(file), dtype: .float32)
    }

    var timestep: Float { Float(meta["dit_timestep"] as! Double) }

    func testTokenizer() async throws {
        let te = try await textEncoder()
        XCTAssertEqual(te.tokens(meta["prompt"] as! String), meta["tokens_pos"] as! [Int])
        XCTAssertEqual(te.tokens(meta["negative"] as! String), meta["tokens_neg"] as! [Int])
    }

    func testTextEncoder() async throws {
        let te = try await textEncoder()
        assertClose(te.encode(meta["prompt"] as! String), ref("cond_pos"), "Qwen3 layers 9/18/27 (prompt)")
        assertClose(te.encode(meta["negative"] as! String), ref("cond_neg"), "Qwen3 layers 9/18/27 (negative)")
    }

    func testSigmas() throws {
        assertSigmas(try Scheduler.simple.sigmas(FlowSampling(fluxShift: 2.02), steps: 6), "sigmas_simple")
        assertSigmas(Flux2Schedule.sigmas(steps: 4, width: 192, height: 128), "sigmas_flux2_4")
        assertSigmas(Flux2Schedule.sigmas(steps: 4, width: 1024, height: 1024), "sigmas_flux2_1024_4")
        assertSigmas(Flux2Schedule.sigmas(steps: 20, width: 768, height: 768), "sigmas_flux2_768_20")
    }

    func testLora() throws {
        let store = try WeightStore(files: [dir.appendingPathComponent("dit.safetensors")], dtype: .float32)
        let model = try Flux2DiT(store: store)
        let lora = try LoraReferenceCheck.load(dir: dir, arch: .flux2, store: store)
        let out = LoraSet.$active.withValue(lora) { model(ref("dit_x"), timestep: timestep, text: model.text(ref("cond_pos"))) }
        assertClose(out, ref("dit_out_lora"), "FLUX.2 forward with LoRA")
    }

    func testDiTForward() throws {
        let model = try dit()
        XCTAssertEqual(model.latentChannels, 128)
        let out = model(ref("dit_x"), timestep: timestep, text: model.text(ref("cond_pos")))
        assertClose(out, ref("dit_out"), "FLUX.2 forward")
    }

    func testDiTForwardWithReference() throws {
        let model = try dit()
        let out = model(ref("dit_x"), timestep: timestep, text: model.text(ref("cond_pos")), refs: [ref("ref_latent")])
        assertClose(out, ref("dit_out_ref"), "FLUX.2 forward with a reference latent")
    }

    func testDiTForward4Bit() throws {
        let model = try dit("dit_q4.safetensors")
        let out = model(ref("dit_x"), timestep: timestep, text: model.text(ref("cond_pos")))
        assertClose(out, ref("dit_out_q4"), "FLUX.2 forward, 4-bit")
    }

    func testSampling() throws {
        let model = try dit()
        let pos = model.text(ref("cond_pos")), neg = model.text(ref("cond_neg"))
        let ms = FlowSampling(fluxShift: 2.02)
        let runs = meta["runs"] as! [[String: Any]]
        for (i, run) in runs.enumerated() {
            let edit = run["edit"] as! Bool
            let refsIn = edit ? [ref("ref_latent")] : []
            let custom = (run["kind"] as! String) == "custom"
            let steps = run["steps"] as! Int
            let ks = KSampler(steps: steps, cfg: Float(run["cfg"] as! Double),
                              sampler: SamplerName(rawValue: run["sampler"] as! String)!,
                              scheduler: Scheduler(rawValue: (run["scheduler"] as? String) ?? "simple")!,
                              seed: UInt64(run["seed"] as! Int))
            let sigmas = custom ? Flux2Schedule.sigmas(steps: steps, width: 192, height: 128) : nil
            let out = try ks.sample(latent: MLXArray.zeros([1, 128, 8, 12]), format: .flux2, ms: ms, sigmas: sigmas,
                                    model: { x, t, positive in model(x, timestep: t, text: positive ? pos : neg, refs: refsIn) },
                                    callback: { _ in })
            assertClose(out, ref("run\(i)_samples"), "\(run["kind"]!) \(run["sampler"]!) cfg \(run["cfg"]!)\(edit ? " edit" : "")",
                        rtol: 3e-4)
        }
    }

    /// Only the masked part is redrawn, the way ComfyUI does it.
    func testMaskedSampling() throws {
        let model = try dit(), pos = model.text(ref("cond_pos")), m = ref("mask")
        let mask = EngineNodes.latentMask(ComfyMask(width: m.dim(2), height: m.dim(1), values: m.asArray(Float.self)), width: 12, height: 8)
        let out = try KSampler(steps: 4, cfg: 1, sampler: .euler, scheduler: .simple, seed: 21)
            .sample(latent: ref("dit_x") * 0.8, format: .flux2, ms: FlowSampling(fluxShift: 2.02),
                    sigmas: Flux2Schedule.sigmas(steps: 4, width: 192, height: 128), mask: mask,
                    model: { x, t, _ in model(x, timestep: t, text: pos, refs: []) }, callback: { _ in })
        assertClose(out, ref("masked_samples"), "masked", rtol: 3e-4)
    }
}
