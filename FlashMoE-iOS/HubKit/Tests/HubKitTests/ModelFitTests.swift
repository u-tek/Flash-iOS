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

    /// Files llama.cpp can't run as a model aren't offered: draft models and PrismML's own types.
    func testRunsAlone() {
        for f in ["Ternary-Bonsai-2-9B-Q2_0.gguf", "MiniCPM5-15B-A2.5B-IQ3_XXS.gguf", "Qwen3-8B-UD-Q4_K_XL.gguf",
                  "gemma-4-E4B-it-Q4_0.gguf", "Q8_0/Qwen3-30B-A3B-Q8_0-00001-of-00002.gguf", "bitnet-b1.58-2B-TQ1_0.gguf",
                  "Ternary-Bonsai-2.5-27B-Q2_0-mtp.gguf"] {
            XCTAssertTrue(ModelFit.runsAlone(gguf: f), f)
        }
        for f in ["Ternary-Bonsai-2-9B-PQ2_0.gguf", "Ternary-Bonsai-2-9B-PTQ1_0.gguf", "Ternary-Bonsai-2-9B-PQ2_0-MTP-Q8_0.gguf",
                  "Ternary-Bonsai-2-9B-DFlash2-Q8_0.gguf", "dflash-NVIDIA-Nemotron-3.5-Bolt-E4B-Q8_0.gguf",
                  "mtp-gemma-4-E4B-it-BF16.gguf", "LFM3-1.7B-DSpark-Q8_0.gguf"] {
            XCTAssertFalse(ModelFit.runsAlone(gguf: f), f)
        }
        XCTAssertEqual(ModelFit.ggufQuant("Ternary-Bonsai-2-9B-Q2_0.gguf"), "Q2_0")
        XCTAssertEqual(ModelFit.ggufQuant("MiniCPM5-15B-A2.5B-IQ3_XXS.gguf"), "IQ3_XXS")
        XCTAssertEqual(ModelFit.ggufQuant("LFM3-1.7B-QAD-Q4_0.gguf"), "Q4_0")
    }

    /// Inkling 2 Mini at 2.75 bits: its word embedding is looked up in the file, not held.
    func testLookedUpPartIsNotHeld() {
        let duo = DeviceSpec(name: "Duo", ramBytes: 12_000_000_000, appMemoryLimitBytes: 9_985_798_963, bandwidthGBps: 77, freeDiskBytes: 200_000_000_000)
        let layout = AttentionLayout(fullLayers: 8, windowLayers: 40, window: 1024, kvHeads: 8, headDim: 128)
        var m = ModelSpec(runtime: .gguf, totalParams: 26.4e9, activeParams: 3.5e9, weightBytes: 8_976_000_000, bitsPerWeight: 2.75, attention: layout)
        XCTAssertEqual(ModelFit.estimate(m, on: duo).verdict, .tooBig)
        m.lookedUpBytes = 926_000_000
        XCTAssertEqual(ModelFit.estimate(m, on: duo).verdict, .tight)
        XCTAssertEqual(ContextWindow.automatic(m, longest: 1_048_576, on: duo), 4096)
    }

    /// LFM3's convolution layers keep no KV cache.
    func testConvolutionLayers() throws {
        let types = Array(repeating: "\"conv\"", count: 13) + Array(repeating: "\"sliding_attention\"", count: 5) + Array(repeating: "\"full_attention\"", count: 6)
        let json = "{\"num_hidden_layers\":24,\"num_attention_heads\":16,\"num_key_value_heads\":4,\"head_dim\":128,\"sliding_window\":256,\"layer_types\":[\(types.joined(separator: ","))]}"
        let a = try XCTUnwrap(AttentionLayout(config: try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))))
        XCTAssertEqual(a.fullLayers, 6)
        XCTAssertEqual(a.windowLayers, 5)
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

    /// Muse Glimmer 1.5 30B: 2 KV heads, 39 of 52 layers windowed at 2048.
    func testAttentionLayoutFromConfig() throws {
        let types = (0..<52).map { $0 % 4 == 3 ? "\"full_attention\"" : "\"sliding_attention\"" }.joined(separator: ",")
        let json = """
        {"model_type":"muse_glimmer","text_config":{"num_hidden_layers":52,"num_attention_heads":32,
         "num_key_value_heads":2,"head_dim":128,"hidden_size":6656,"sliding_window":2048,"layer_types":[\(types)]}}
        """
        let config = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        let a = try XCTUnwrap(AttentionLayout(config: config))
        XCTAssertEqual(a.fullLayers, 13); XCTAssertEqual(a.windowLayers, 39); XCTAssertEqual(a.kvHeads, 2)
        // 1 KB per token per layer: 13 × 4096 + 39 × 2048 tokens ≈ 0.13 GB, not the ~1.8 GB a 30B guess gives
        XCTAssertEqual(a.kvBytes(context: 4096), 1024 * Double(13 * 4096 + 39 * 2048), accuracy: 1)

        // the 8 GB 2-bit file fits a 12 GB phone that gives the app ~9.5 GB, and runs at a few tok/s
        let duo = DeviceSpec(name: "duo", ramBytes: 12 << 30, appMemoryLimitBytes: 9_500_000_000,
                             bandwidthGBps: 77, freeDiskBytes: 100 << 30)
        let m = ModelSpec(runtime: .gguf, totalParams: 30e9, weightBytes: 7_960_000_000, attention: a)
        let e = ModelFit.estimate(m, on: duo)
        XCTAssertTrue(e.runs, "\(e.verdict)")
        XCTAssertEqual(e.tokensPerSecond!, 5.3, accuracy: 0.3)
        // without the layout it would be called too big
        XCTAssertEqual(ModelFit.estimate(ModelSpec(runtime: .gguf, totalParams: 30e9, weightBytes: 7_960_000_000), on: duo).verdict, .tooBig)
    }

    /// A GGUF is read in place: with room for that, mixtures of experts over the app's limit fit.
    func testReadInPlace() {
        let ram = 11_570.0 * 1_048_576
        let six = DeviceSpec(name: "duo", ramBytes: UInt64(ram), appMemoryLimitBytes: 6_442_450_944, bandwidthGBps: 96, freeDiskBytes: 100 << 30)
        var more = six
        more.appMemoryLimitBytes = UInt64(ram * 0.66); more.inPlaceLimitBytes = UInt64(ram * 0.63)
        let mini = ModelSpec(runtime: .gguf, totalParams: 15e9, activeParams: 2.5e9, weightBytes: 6_850_000_000,
                             attention: AttentionLayout(fullLayers: 28, kvHeads: 2, headDim: 128))
        XCTAssertEqual(ModelFit.estimate(mini, on: six).verdict, .tooBig)
        XCTAssertEqual(ModelFit.estimate(mini, on: more).verdict, .tight)
        XCTAssertEqual(ContextWindow.options(mini, longest: 131_072, on: more).map(\.tokens), [4096, 8192])
        XCTAssertEqual(ContextWindow.automatic(mini, longest: 131_072, on: more), 4096)
        // MLX copies its weights into the app's own memory
        var copied = mini; copied.runtime = .mlx
        XCTAssertEqual(ModelFit.estimate(copied, on: more).verdict, .tooBig)
        var bigger = mini; bigger.weightBytes = 7_673_194_848
        XCTAssertEqual(ModelFit.estimate(bigger, on: more).verdict, .tooBig)
    }

    /// Hybrid linear-attention models (Qwen3.5) keep KV only in their full layers.
    func testHybridLinearLayout() throws {
        let types = (0..<40).map { $0 % 4 == 3 ? "\"full_attention\"" : "\"linear_attention\"" }.joined(separator: ",")
        let json = """
        {"num_hidden_layers":40,"num_attention_heads":16,"num_key_value_heads":2,"head_dim":256,
         "linear_num_value_heads":32,"linear_key_head_dim":128,"linear_value_head_dim":128,"layer_types":[\(types)]}
        """
        let a = try XCTUnwrap(AttentionLayout(config: try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))))
        XCTAssertEqual(a.fullLayers, 10); XCTAssertEqual(a.windowLayers, 0)
        XCTAssertEqual(a.stateBytes, 30 * 32 * 128 * 128 * 4)
        XCTAssertNil(AttentionLayout(config: try JSONDecoder().decode(JSONValue.self, from: Data(#"{"num_hidden_layers":4,"num_attention_heads":8,"kv_lora_rank":512,"hidden_size":512}"#.utf8))))
    }

    func testQuantQuality() {
        func q(_ quant: String, params: Double = 30e9) -> QuantQuality? {
            ModelFit.quality(ModelSpec(runtime: .gguf, totalParams: params, bitsPerWeight: ModelFit.ggufBits[quant]))
        }
        XCTAssertEqual(q("Q8_0"), .full)
        XCTAssertEqual(q("Q6_K"), .nearFull)
        XCTAssertEqual(q("Q4_K_M"), .good)
        XCTAssertEqual(q("IQ4_XS"), .good)
        XCTAssertEqual(q("IQ3_XXS"), .someLoss)
        XCTAssertEqual(q("Q2_K"), .bigLoss)
        XCTAssertEqual(q("IQ2_M"), .bigLoss)
        XCTAssertEqual(q("IQ2_XXS"), .heavyLoss)
        XCTAssertEqual(q("BF16"), .full)
        // small models rank a step lower below 5 bits
        XCTAssertEqual(q("Q4_K_M", params: 1e9), .someLoss)
        XCTAssertEqual(q("Q8_0", params: 1e9), .full)
        XCTAssertNil(ModelFit.quality(ModelSpec(runtime: .flashMoE)))
    }
}
