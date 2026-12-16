import XCTest
@testable import HubKit

final class ModelFitTests: XCTestCase {
    /// An 8 GB phone that lets the app use ~6 GB, at A17 Pro bandwidth.
    let phone = DeviceSpec(name: "test", ramBytes: 8 << 30, appMemoryLimitBytes: 6 << 30,
                           bandwidthGBps: 51.2, freeDiskBytes: 100 << 30)

    func testParamsFromName() {
        XCTAssertEqual(ModelFit.params(fromName: "Qwen/Qwen3-30B-A3B").total, 30e9)
        XCTAssertEqual(ModelFit.params(fromName: "Qwen/Qwen3-30B-A3B").active, 3e9)
        XCTAssertEqual(ModelFit.params(fromName: "mlx-community/Qwen3.5-35B-A3B-4bit").active, 3e9)
        XCTAssertEqual(ModelFit.params(fromName: "meta-llama/Llama-3.2-1B-Instruct").total, 1e9)
        XCTAssertNil(ModelFit.params(fromName: "meta-llama/Llama-3.2-1B-Instruct").active)
        XCTAssertEqual(ModelFit.params(fromName: "Qwen/Qwen3-0.6B").total, 0.6e9)
        XCTAssertEqual(ModelFit.params(fromName: "google/gemma-3-270m-it").total, 270e6)
        XCTAssertEqual(ModelFit.params(fromName: "HuggingFaceTB/SmolLM2-135M-Instruct").total, 135e6)
        XCTAssertNil(ModelFit.params(fromName: "mlx-community/Phi-3.5-mini-instruct-4bit").total)
        let mix = ModelFit.params(fromName: "mistralai/Mixtral-8x7B-v0.1")
        XCTAssertEqual(mix.total!, 44.8e9, accuracy: 1e8)
        XCTAssertNotNil(mix.active)
    }

    func testBits() {
        XCTAssertEqual(ModelFit.bits(name: "x", tags: ["mlx", "4-bit"]), 4.5)
        XCTAssertEqual(ModelFit.bits(name: "mlx-community/Llama-3.2-3B-Instruct-8bit"), 8.5)
        XCTAssertEqual(ModelFit.bits(name: "Qwen3-8B-Q4_K_M.gguf"), 4.85)
        XCTAssertEqual(ModelFit.bits(name: "Qwen3-8B-UD-Q4_K_XL.gguf"), 5)
        XCTAssertEqual(ModelFit.bits(name: "model-bf16"), 16)
        XCTAssertNil(ModelFit.bits(name: "Qwen/Qwen3-8B"))
    }

    func testGGUFQuant() {
        XCTAssertEqual(ModelFit.ggufQuant("Qwen3-8B-Q4_K_M.gguf"), "Q4_K_M")
        XCTAssertEqual(ModelFit.ggufQuant("gemma-3-4b-it-IQ4_XS.gguf"), "IQ4_XS")
        XCTAssertEqual(ModelFit.ggufQuant("Q8_0/Qwen3-30B-A3B-Q8_0-00001-of-00002.gguf"), "Q8_0")
        XCTAssertEqual(ModelFit.ggufQuant("Llama-3.2-1B-Instruct-f16.gguf"), "F16")
        XCTAssertEqual(ModelFit.ggufQuant("Qwen3-8B-UD-Q4_K_XL.gguf"), "UD-Q4_K_XL")
        XCTAssertNil(ModelFit.ggufQuant("mmproj.gguf"))
    }

    func testRuntimeFromTags() {
        XCTAssertEqual(ModelFit.runtime(repo: "unsloth/Qwen3-8B-GGUF", tags: ["gguf"], library: nil), .gguf)
        XCTAssertEqual(ModelFit.runtime(repo: "mlx-community/Qwen3-4B-4bit", tags: ["mlx", "safetensors"], library: "mlx"), .mlx)
        XCTAssertEqual(ModelFit.runtime(repo: "alexintosh/Qwen3.5-35B-A3B-Q4-FlashMoE", tags: [], library: nil), .flashMoE)
        XCTAssertEqual(ModelFit.runtime(repo: "Qwen/Qwen3-0.6B", tags: ["safetensors"], library: "transformers"), .mlx)
        XCTAssertNil(ModelFit.runtime(repo: "openai/whisper-tiny", tags: ["pytorch"], library: "transformers"))
    }

    func testSmallModelRunsWell() {
        let m = ModelSpec(runtime: .gguf, totalParams: 1e9, weightBytes: 800_000_000)
        let e = ModelFit.estimate(m, on: phone)
        XCTAssertEqual(e.verdict, .great)
        // 51.2 GB/s × 0.55 ÷ 0.8 GB ≈ 35 tok/s
        XCTAssertEqual(e.tokensPerSecond!, 35.2, accuracy: 0.5)
        XCTAssertTrue(e.label.hasPrefix("Runs well · ~35"))
    }

    func testEightBillionIsSlowerButRuns() {
        let m = ModelSpec(runtime: .mlx, totalParams: 8e9, bitsPerWeight: 4.5)
        let e = ModelFit.estimate(m, on: phone)
        XCTAssertTrue(e.runs)
        XCTAssertEqual(e.tokensPerSecond!, 6.1, accuracy: 0.3)
    }

    func testTooBig() {
        let m = ModelSpec(runtime: .mlx, totalParams: 27e9, bitsPerWeight: 4.5)
        XCTAssertEqual(ModelFit.estimate(m, on: phone).verdict, .tooBig)
        XCTAssertFalse(ModelFit.estimate(m, on: phone).runs)
    }

    func testTight() {
        // ~4.7 GB of a 6 GB limit
        let m = ModelSpec(runtime: .gguf, totalParams: 7e9, weightBytes: 4_200_000_000)
        XCTAssertEqual(ModelFit.estimate(m, on: phone).verdict, .tight)
    }

    func testMoEIsFasterThanItsSize() {
        let dense = ModelSpec(runtime: .gguf, totalParams: 30e9, weightBytes: 3_000_000_000)
        var moe = dense
        moe.activeParams = 3e9
        let big = DeviceSpec(name: "t", ramBytes: 24 << 30, appMemoryLimitBytes: 20 << 30, bandwidthGBps: 51.2, freeDiskBytes: 100 << 30)
        XCTAssertGreaterThan(ModelFit.tokensPerSecond(moe, on: big)!, ModelFit.tokensPerSecond(dense, on: big)! * 5)
    }

    func testFlashMoEStreamsExperts() {
        // Qwen3.5-35B-A3B: ~19 GB on disk, ~1.8 GB kept in memory
        let m = ModelSpec(runtime: .flashMoE, totalParams: 35e9, activeParams: 3e9,
                          weightBytes: 19_500_000_000, residentBytes: 1_800_000_000, contextTokens: 8192)
        let e = ModelFit.estimate(m, on: phone)
        XCTAssertTrue(e.runs, "\(e)")
        XCTAssertLessThan(e.ramBytes!, 4 << 30)
        XCTAssertGreaterThan(e.tokensPerSecond!, 4)
        XCTAssertLessThan(e.tokensPerSecond!, 30)
        // the same weights in MLX must be held whole: too big
        var mlx = m; mlx.runtime = .mlx; mlx.residentBytes = nil
        XCTAssertEqual(ModelFit.estimate(mlx, on: phone).verdict, .tooBig)
    }

    func testMeasuredSpeedWinsAndCalibrationScales() {
        let m = ModelSpec(runtime: .gguf, totalParams: 1e9, weightBytes: 800_000_000)
        let measured = ModelFit.estimate(m, on: phone, measuredTPS: 20)
        XCTAssertEqual(measured.tokensPerSecond, 20)
        XCTAssertTrue(measured.measured)
        XCTAssertEqual(measured.label, "Runs well · 20 tok/s")
        let half = ModelFit.estimate(m, on: phone, calibration: 0.5)
        XCTAssertEqual(half.tokensPerSecond!, 17.6, accuracy: 0.3)
    }

    func testNoDiskAndUnknown() {
        let tiny = DeviceSpec(name: "t", ramBytes: 8 << 30, appMemoryLimitBytes: 6 << 30, bandwidthGBps: 51.2, freeDiskBytes: 1 << 30)
        let m = ModelSpec(runtime: .gguf, weightBytes: 2_000_000_000)
        XCTAssertEqual(ModelFit.estimate(m, on: tiny).verdict, .noDisk)
        XCTAssertNotEqual(ModelFit.estimate(m, on: tiny, checkDisk: false).verdict, .noDisk)
        XCTAssertEqual(ModelFit.estimate(ModelSpec(runtime: .mlx), on: phone).verdict, .unknown)
    }
}
