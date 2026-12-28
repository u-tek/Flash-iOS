import XCTest
@testable import HubKit

final class ContextWindowTests: XCTestCase {
    /// iPhone Duo: 12 GB, of which the app may use ~9.3.
    let duo = DeviceSpec(name: "Duo", ramBytes: 12 << 30, appMemoryLimitBytes: 9_985_798_963, bandwidthGBps: 77, freeDiskBytes: 100 << 30)
    let small = DeviceSpec(name: "small", ramBytes: 6 << 30, appMemoryLimitBytes: 3 << 30, bandwidthGBps: 51, freeDiskBytes: 100 << 30)

    private func model(_ gb: Double, _ layout: AttentionLayout?, _ runtime: ModelRuntime = .mlx) -> ModelSpec {
        ModelSpec(runtime: runtime, totalParams: 4e9, weightBytes: UInt64(gb * 1e9), attention: layout)
    }

    func testBigPhoneGetsMoreThanFourThousand() {
        let qwen = model(2.4, AttentionLayout(fullLayers: 8, kvHeads: 2, headDim: 256, stateBytes: 50_000_000))
        XCTAssertEqual(ContextWindow.automatic(qwen, longest: 262_144, on: duo), 32_768)
        XCTAssertEqual(ContextWindow.options(qwen, longest: 262_144, on: duo).map(\.tokens), ContextWindow.sizes)
        // 8 layers × 2 × 2 heads × 256 × 2 bytes
        XCTAssertEqual(ContextWindow.options(qwen, longest: 262_144, on: duo)[3].bytes, 32_768 * 16_384 + 50_000_000)
    }

    func testOnlyWhatFitsIsOffered() {
        let dense = model(2.0, AttentionLayout(fullLayers: 32, kvHeads: 8, headDim: 128))   // 131 KB a token
        let sizes = ContextWindow.options(dense, longest: 131_072, on: small).map(\.tokens)
        XCTAssertEqual(sizes, [4096])
        XCTAssertEqual(ContextWindow.automatic(dense, longest: 131_072, on: small), 4096)
        XCTAssertEqual(ContextWindow.resolve(65_536, dense, longest: 131_072, on: small), 4096)
        let bigger = ContextWindow.options(dense, longest: 131_072, on: duo).map(\.tokens)
        XCTAssertEqual(bigger, [4096, 8192, 16_384, 32_768])
        XCTAssertEqual(ContextWindow.resolve(16_384, dense, longest: 131_072, on: duo), 16_384)
    }

    func testTheModelsOwnLimitHolds() {
        let m = model(1, AttentionLayout(fullLayers: 6, kvHeads: 2, headDim: 256))
        XCTAssertEqual(ContextWindow.options(m, longest: 8192, on: duo).map(\.tokens), [4096, 8192])
        XCTAssertEqual(ContextWindow.options(m, longest: 2048, on: duo).map(\.tokens), [2048])
        XCTAssertEqual(ContextWindow.options(m, longest: nil, on: duo).last?.tokens, 32_768)
    }

    /// Qwen4 35B: ten full layers at 32-bit, kept twice.
    func testStreamedModels() {
        var q4 = ModelSpec(runtime: .flashMoE, totalParams: 35e9, activeParams: 3e9, weightBytes: 21_000_000_000, residentBytes: 2_500_000_000,
                           attention: AttentionLayout(fullLayers: 10, kvHeads: 2, headDim: 256, stateBytes: 63_000_000))
        XCTAssertEqual(ContextWindow.automatic(q4, longest: 1_048_576, on: duo), 16_384)
        q4.contextTokens = 16_384
        XCTAssertEqual(ModelFit.kvBytes(q4), 16_384 * 81_920 + 63_000_000)
        XCTAssertEqual(ContextWindow.automatic(q4, longest: 1_048_576, on: small), 4096)
    }

    func testWords() {
        XCTAssertEqual(ContextWindow.label(32_768), "32K")
        XCTAssertEqual(ContextWindow.label(262_144), "256K")
        XCTAssertEqual(ContextWindow.replyTokens(4096), 2048)
        XCTAssertEqual(ContextWindow.replyTokens(32_768), 8192)
    }

    // MARK: GGUF

    private struct File {
        var d = Data([0x47, 0x47, 0x55, 0x46])
        var pairs = Data(), n: UInt64 = 0
        static func le<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
        static func str(_ s: String) -> Data { le(UInt64(s.utf8.count)) + Data(s.utf8) }
        mutating func add(_ k: String, _ type: UInt32, _ v: Data) { pairs += Self.str(k) + Self.le(type) + v; n += 1 }
        mutating func text(_ k: String, _ v: String) { add(k, 8, Self.str(v)) }
        mutating func int(_ k: String, _ v: UInt32) { add(k, 4, Self.le(v)) }
        mutating func list(_ k: String, _ v: [Int32]) { add(k, 9, Self.le(UInt32(5)) + Self.le(UInt64(v.count)) + v.map(Self.le).reduce(Data(), +)) }
        mutating func flags(_ k: String, _ v: [Bool]) { add(k, 9, Self.le(UInt32(7)) + Self.le(UInt64(v.count)) + Data(v.map { $0 ? 1 : 0 })) }
        var data: Data { d + Self.le(UInt32(3)) + Self.le(UInt64(100)) + Self.le(n) + pairs }
    }

    func testReadsAHybridModel() throws {
        var f = File()
        f.text("general.architecture", "qwen35")
        for (k, v) in [("block_count", 24), ("context_length", 262_144), ("embedding_length", 1024), ("attention.head_count", 8),
                       ("attention.head_count_kv", 2), ("attention.key_length", 256), ("full_attention_interval", 4)] as [(String, UInt32)] {
            f.int("qwen35." + k, v)
        }
        let h = try XCTUnwrap(GGUFHeader(f.data))
        XCTAssertEqual(h.contextLength, 262_144)
        XCTAssertEqual(AttentionLayout(gguf: h), AttentionLayout(fullLayers: 6, kvHeads: 2, headDim: 256))
    }

    func testReadsLayersThatDiffer() throws {
        var f = File()
        f.text("general.architecture", "lfm3")
        f.int("lfm3.block_count", 6); f.int("lfm3.embedding_length", 2048); f.int("lfm3.attention.head_count", 16)
        f.int("lfm3.attention.key_length", 128); f.int("lfm3.attention.sliding_window", 256)
        f.list("lfm3.attention.head_count_kv", [0, 0, 4, 0, 4, 0])
        f.flags("lfm3.attention.sliding_window_pattern", [false, false, false, false, true, false])
        // the vocabulary runs past what was read
        f.add("tokenizer.ggml.tokens", 9, File.le(UInt32(8)) + File.le(UInt64(65_536)) + File.str("a"))
        let h = try XCTUnwrap(GGUFHeader(f.data))
        XCTAssertNil(h.values["tokenizer.ggml.tokens"])
        XCTAssertEqual(AttentionLayout(gguf: h), AttentionLayout(fullLayers: 1, windowLayers: 1, window: 256, kvHeads: 4, headDim: 128))
        XCTAssertNil(h.contextLength)
    }

    func testReadsALoopedModel() throws {
        var f = File()
        f.text("general.architecture", "nanbeige")
        for (k, v) in [("block_count", 22), ("attention.head_count", 48), ("attention.head_count_kv", 8),
                       ("attention.key_length", 128), ("num_loops", 2)] as [(String, UInt32)] {
            f.int("nanbeige." + k, v)
        }
        XCTAssertEqual(AttentionLayout(gguf: try XCTUnwrap(GGUFHeader(f.data))), AttentionLayout(fullLayers: 44, kvHeads: 8, headDim: 128))
    }

    /// Dory 2.0's own settings: attention in 6 of its 52 layers, half of them in the loop.
    func testReadsAModelThatLoopsAsToldTo() throws {
        var f = File()
        f.text("general.architecture", "dory2")
        for (k, v) in [("block_count", 52), ("attention.head_count", 24), ("attention.head_count_kv", 8), ("attention.key_length", 128),
                       ("input_layer_count", 14), ("recurrent_layer_count", 24), ("output_layer_count", 14), ("num_loops", 4),
                       ("loop_conditioning.max_loops", 4), ("ssm.inner_size", 3072), ("ssm.state_size", 64)] as [(String, UInt32)] {
            f.int("dory2." + k, v)
        }
        f.text("dory2.layer_pattern", "M-M-M*-M-M-M*-M-M-M*-M-M-M*-M-M-M*-M-M-M-M*-M-M-M-M-")
        let h = try XCTUnwrap(GGUFHeader(f.data)), l = try XCTUnwrap(h.looping)
        XCTAssertEqual(l, Looping(key: "dory2.num_loops", most: 4, layers: 28, looped: 24, attention: 3, loopedAttention: 3, kvHeads: 8, headDim: 128,
                                  stateBytes: 9_437_184, loopedStateBytes: 8_650_752))
        XCTAssertEqual(l.usual, 2)
        XCTAssertEqual(l.passes(1), 1)
        XCTAssertEqual(l.passes(4), 124.0 / 52, accuracy: 1e-9)
        // two and a half times the cache at four loops, as its makers say
        XCTAssertEqual(l.attention(1).fullLayers, 6)
        XCTAssertEqual(l.attention(4).fullLayers, 15)
        XCTAssertEqual(AttentionLayout(gguf: h), l.attention(2))
    }

    func testNotGGUF() {
        XCTAssertNil(GGUFHeader(Data("not a model".utf8)))
        XCTAssertNil(GGUFHeader(Data()))
    }

    /// Real downloads, where there are some (GGUF_DIR).
    func testRealFiles() throws {
        guard let dir = ProcessInfo.processInfo.environment["GGUF_DIR"] else { throw XCTSkip("no files") }
        for f in try FileManager.default.contentsOfDirectory(atPath: dir).sorted() where f.hasSuffix(".gguf") && !f.contains("-mm") {
            let h = try XCTUnwrap(GGUFHeader(file: URL(fileURLWithPath: dir).appendingPathComponent(f)), f)
            let a = try XCTUnwrap(AttentionLayout(gguf: h), f)
            print("GGUF", f, h.contextLength ?? 0, a)
        }
    }

    /// Qwen4 35B on the GPU and the Neural Engine: its experts fill what memory there is.
    func testForgeOnADuo() throws {
        let duo = DeviceSpec(name: "iPhone Duo", ramBytes: 12_000_000_000, appMemoryLimitBytes: 6_442_450_944, bandwidthGBps: 96, freeDiskBytes: 179_000_000_000)
        let m = ModelSpec(runtime: .forge, totalParams: 35e9, activeParams: 3e9, weightBytes: 28_800_000_000, lookedUpBytes: 11_520_258_240, bitsPerWeight: 2.75)
        XCTAssertEqual(ContextWindow.automatic(m, longest: 65_536, on: duo), 16_384)
        XCTAssertEqual(ContextWindow.options(m, longest: 65_536, on: duo).map(\.tokens), [8192, 16_384, 32_768, 65_536])
        let fit = ModelFit.estimate(m, on: duo)
        XCTAssertTrue(fit.runs)
        XCTAssertEqual(try XCTUnwrap(fit.tokensPerSecond), 29, accuracy: 3)   // what its makers measured from a cold start
        XCTAssertGreaterThan(try XCTUnwrap(ModelFit.speed(m, at: 400)), 50)
        XCTAssertNil(ModelFit.runtime(repo: "anemll/Qwen4-35B-A3B-CoreAI-ANE", tags: ["gguf"], library: nil))
    }
}
