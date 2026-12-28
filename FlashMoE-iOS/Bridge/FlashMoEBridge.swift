/*
 * FlashMoEBridge.swift — Async Swift wrapper for the FlashMoE C engine
 *
 * Provides a Swift-native interface with:
 * - AsyncStream for token-by-token generation
 * - Observable properties for SwiftUI integration
 * - Automatic background thread management
 */

import Foundation
import HubKit
import Observation
import UIKit

// MARK: - Data Types

/// Generation result with streaming tokens
struct GenerationToken {
    let text: String
    let tokenId: Int
    let tokensGenerated: Int
    let tokensPerSecond: Double
    /// How sure the model was of it (when asked for).
    var score: TokenScore? = nil
}

/// Model information after loading
struct ModelInfo {
    let name: String
    let numLayers: Int
    let numLinearLayers: Int
    let numFullAttnLayers: Int
    let numExperts: Int
    let activeExpertsK: Int
    let hiddenDim: Int
    let vocabSize: Int
    let numAttnHeads: Int
    let numKVHeads: Int
    let headDim: Int
    let moeIntermediate: Int
    let expertQuantBits: Int
    let denseQuantBits: Int
    let denseAvgBits: Float
    let isSmokeTest: Bool
    let weightFileBytes: UInt64
    let expertFileBytes: UInt64
    let metalBufferBytes: UInt64
    let expertSizeEach: UInt64
    /// 0 = Qwen3.5 ChatML, 1 = Qwen4 chat encoding (see QwenPrompt)
    let promptStyle: Int

    var isQwen4: Bool { promptStyle == 1 }

    var weightFileMB: Double { Double(weightFileBytes) / 1_048_576 }
    var expertFileMB: Double { Double(expertFileBytes) / 1_048_576 }
    var totalSizeMB: Double { weightFileMB + expertFileMB }
    var totalSizeGB: Double { totalSizeMB / 1024 }
    var expertSizeEachMB: Double { Double(expertSizeEach) / 1_048_576 }

    /// Estimated total parameters (rough)
    var estimatedParams: String {
        // Qwen3.5-397B-A17B: 397B total, 17B active
        // Qwen3.5-35B-A3B: 35B total, 3B active
        // Use expert count + dense weights as rough indicator
        if isQwen4 && hiddenDim == 2048 {
            return "Qwen4 35B total / 3B active"
        } else if numExperts >= 512 && hiddenDim == 4096 {
            return "397B total / 17B active"
        } else if numExperts >= 128 && hiddenDim == 2048 {
            return "35B total / 3B active"
        } else if numExperts < 512 && hiddenDim == 4096 {
            return "397B (smoke: \(numExperts)/512 experts)"
        }
        return "unknown"
    }

    var quantLabel: String {
        switch expertQuantBits {
        case 2: return "2-bit"
        case 3: return "Q3 (IQ3_XXS/IQ4_XS)"
        case 4: return "4-bit"
        default: return "\(expertQuantBits)-bit"
        }
    }

    var denseQuantLabel: String {
        String(format: "MLX %d-bit (avg %.1f bits/param)", denseQuantBits, denseAvgBits)
    }
}

/// Engine state for UI binding
enum EngineState: Equatable {
    case idle
    case loading
    case ready
    case generating
    case error(String)
}

// MARK: - FlashMoEEngine (Observable)

@Observable
final class FlashMoEEngine: @unchecked Sendable {
    // Observable state for SwiftUI
    private(set) var state: EngineState = .idle
    private(set) var modelInfo: ModelInfo?
    /// Folder of the loaded model (nil when none is loaded).
    private(set) var loadedPath: String?
    /// The context it was loaded with (tokens).
    private(set) var loadedContext = 0
    private(set) var tokensPerSecond: Double = 0
    private(set) var tokensGenerated: Int = 0
    private(set) var timeToFirstToken: Double = 0
    /// Why the last reply couldn't be written, if it wasn't for lack of room.
    private(set) var failure: String?

    // Private engine state
    private var context: OpaquePointer?  // FlashMoEContext*
    private let engineQueue = DispatchQueue(label: "com.flashmoe.engine", qos: .userInitiated)
    private var isGenerating = false

    init() {
        // the experts it keeps in memory: fewer when the phone runs short, none while the app is
        // away, or iOS would close it sooner
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            self?.keepExperts(flashmoe_kept() / 4 * 3)
        }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.keepExperts(self.state == .generating ? 1 << 30 : 0)
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.keepExperts(-1)
        }
    }

    /// At most this many bytes of experts stay in memory; -1: as many as fit.
    private func keepExperts(_ bytes: Int64) {
        flashmoe_limit_kept(bytes)
        guard let ctx = context else { return }
        engineQueue.async { flashmoe_settle(ctx) }
    }

    deinit {
        if let ctx = context {
            flashmoe_destroy(ctx)
        }
    }

    // MARK: - Model Loading

    /// Load a model from the given path. Runs on a background thread.
    func loadModel(at path: String, maxContext: Int = 0, thinkBudget: Int = 2048,
                   useTiered: Bool = false, use2bit: Bool = false,
                   cacheIOSplit: Int = 1, verbose: Bool = false) async throws {
        guard state != .loading && state != .generating else {
            throw FlashMoEError.busy
        }

        await MainActor.run { state = .loading }
        DiagnosticsCenter.shared.setPhase("loading model \((path as NSString).lastPathComponent) (fanout \(cacheIOSplit), ctx \(maxContext))")

        return try await withCheckedThrowingContinuation { continuation in
            engineQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: FlashMoEError.engineDestroyed)
                    return
                }

                // Create context if needed
                if self.context == nil {
                    self.context = flashmoe_create()
                }
                guard let ctx = self.context else {
                    DispatchQueue.main.async { self.state = .error("Failed to create engine context") }
                    continuation.resume(throwing: FlashMoEError.initFailed)
                    return
                }

                // Configure
                var config = FlashMoEConfig()
                let pathCStr = (path as NSString).utf8String
                config.model_path = pathCStr
                config.max_context = Int32(maxContext)
                config.think_budget = Int32(thinkBudget)
                config.use_tiered = useTiered ? 1 : 0
                config.use_2bit = use2bit ? 1 : 0
                config.cache_io_split = Int32(cacheIOSplit)
                config.verbose = verbose ? 1 : 0

                // Load
                let result = flashmoe_load(ctx, &config)
                if result != 0 {
                    let error = String(cString: flashmoe_last_error(ctx))
                    DiagnosticsCenter.shared.recordError("engine.load", error)
                    DiagnosticsCenter.shared.setPhase("idle (load failed)")
                    DispatchQueue.main.async { self.state = .error(error) }
                    continuation.resume(throwing: FlashMoEError.loadFailed(error))
                    return
                }

                // Get stats for model info
                var stats = FlashMoEStats()
                flashmoe_get_stats(ctx, &stats)

                let modelName = withUnsafePointer(to: &stats.model_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) }
                }
                let info = ModelInfo(
                    name: modelName,
                    numLayers: Int(stats.num_layers),
                    numLinearLayers: Int(stats.num_linear_layers),
                    numFullAttnLayers: Int(stats.num_full_attn_layers),
                    numExperts: Int(stats.num_experts),
                    activeExpertsK: Int(stats.active_experts_k),
                    hiddenDim: Int(stats.hidden_dim),
                    vocabSize: Int(stats.vocab_size),
                    numAttnHeads: Int(stats.num_attn_heads),
                    numKVHeads: Int(stats.num_kv_heads),
                    headDim: Int(stats.head_dim),
                    moeIntermediate: Int(stats.moe_intermediate),
                    expertQuantBits: Int(stats.expert_quant_bits),
                    denseQuantBits: Int(stats.dense_quant_bits),
                    denseAvgBits: stats.dense_avg_bits,
                    isSmokeTest: stats.is_smoke_test != 0,
                    weightFileBytes: UInt64(stats.weight_file_bytes),
                    expertFileBytes: UInt64(stats.expert_file_bytes),
                    metalBufferBytes: UInt64(stats.metal_buffer_bytes),
                    expertSizeEach: UInt64(stats.expert_size_each),
                    promptStyle: Int(stats.prompt_style)
                )

                DiagnosticsCenter.shared.setModelSummary("\(info.name) \(info.numLayers) layers, \(info.numExperts) experts K=\(info.activeExpertsK), \(info.quantLabel)")
                DiagnosticsCenter.shared.setPhase("model ready")
                DispatchQueue.main.async {
                    self.modelInfo = info
                    self.loadedPath = path
                    self.loadedContext = maxContext
                    self.state = .ready
                }
                continuation.resume()
            }
        }
    }

    /// Unload the current model
    func unloadModel() {
        guard let ctx = context else { return }
        engineQueue.sync {
            flashmoe_unload(ctx)
        }
        modelInfo = nil
        loadedPath = nil
        state = .idle
        DiagnosticsCenter.shared.setModelSummary(nil)
        DiagnosticsCenter.shared.setPhase("idle")
    }

    // MARK: - Generation

    /// Generate tokens from a prompt, returning an AsyncStream of tokens
    func generate(prompt: String, maxTokens: Int = 200) -> AsyncStream<GenerationToken> {
        AsyncStream { continuation in
            guard let ctx = context, state == .ready else {
                continuation.finish()
                return
            }

            DiagnosticsCenter.shared.setPhase("generating")
            DispatchQueue.main.async {
                self.state = .generating
                self.tokensGenerated = 0
                self.tokensPerSecond = 0
                self.isGenerating = true
                BackgroundWork.shared.begin("chat", title: "Writing a reply")
            }

            // Set up cancellation
            nonisolated(unsafe) let ctxForCancel = ctx
            continuation.onTermination = { @Sendable _ in
                flashmoe_cancel(ctxForCancel)
            }

            engineQueue.async { [weak self] in
                // C callback bridge: userdata points to the Swift continuation
                let userDataPtr = Unmanaged.passRetained(
                    TokenCallbackContext(continuation: continuation, engine: self, ctx: ctx)
                ).toOpaque()

                let callback: FlashMoETokenCallback = { tokenText, tokenId, tokensGenerated, tokensPerSecond, userData -> Int32 in
                        BackgroundWork.pausePoint()
                        guard let userData else { return 1 }
                        let context = Unmanaged<TokenCallbackContext>.fromOpaque(userData)
                            .takeUnretainedValue()

                        guard let text = tokenText else { return 0 }
                        let token = GenerationToken(
                            text: String(cString: text),
                            tokenId: Int(tokenId),
                            tokensGenerated: Int(tokensGenerated),
                            tokensPerSecond: tokensPerSecond,
                            score: context.score(of: String(cString: text))
                        )

                        // Update engine stats on main thread
                        if let engine = context.engine {
                            DispatchQueue.main.async {
                                engine.tokensGenerated = Int(tokensGenerated)
                                engine.tokensPerSecond = tokensPerSecond
                            }
                        }

                        context.continuation.yield(token)
                        return 0
                    }
                // NFC first: the tokenizer's normalizer does this, and the engine's C tokenizer doesn't
                let text = prompt.precomposedStringWithCanonicalMapping
                BackgroundWork.pausePoint()
                var result = flashmoe_generate(ctx, text, Int32(maxTokens), callback, userDataPtr)
                if result == -1 {
                    // most likely iOS took the GPU away as the app was left: once more from the start
                    DiagnosticsCenter.shared.log("[engine] \(String(cString: flashmoe_last_error(ctx))); trying again")
                    BackgroundWork.pausePoint()
                    flashmoe_reset(ctx)
                    result = flashmoe_generate(ctx, text, Int32(maxTokens), callback, userDataPtr)
                }

                // Clean up
                Unmanaged<TokenCallbackContext>.fromOpaque(userDataPtr).release()

                // Get final stats
                var stats = FlashMoEStats()
                flashmoe_get_stats(ctx, &stats)

                let failure = result == -1 ? String(cString: flashmoe_last_error(ctx)) : nil
                DispatchQueue.main.async {
                    self?.failure = failure
                    self?.timeToFirstToken = stats.ttft_ms
                    self?.tokensPerSecond = stats.tokens_per_second
                    self?.tokensGenerated = Int(stats.tokens_generated)
                    self?.state = .ready
                    self?.isGenerating = false
                    BackgroundWork.shared.end("chat")
                }
                if result < 0 {
                    DiagnosticsCenter.shared.recordError("engine.generate", "generate returned \(result): \(String(cString: flashmoe_last_error(ctx)))")
                }
                DiagnosticsCenter.shared.setPhase("model ready")

                continuation.finish()
            }
        }
    }

    /// Generate continuation — reuses KV cache from previous turns.
    /// Returns nil if context is full (caller should reset and use generate instead).
    func generateContinuation(userMessage: String, maxTokens: Int = 200) -> AsyncStream<GenerationToken> {
        generateContinuation(text: userMessage, raw: false, maxTokens: maxTokens)
    }

    /// Continue the cached context with text written by the caller (see
    /// flashmoe_generate_continuation_raw). An empty stream means the context is full.
    /// `aside`: a few words beside a chat, not a reply. iOS isn't told of them.
    func generateContinuation(rawText: String, maxTokens: Int = 200, aside: Bool = false) -> AsyncStream<GenerationToken> {
        generateContinuation(text: rawText, raw: true, maxTokens: maxTokens, aside: aside)
    }

    private func generateContinuation(text userMessage: String, raw: Bool, maxTokens: Int, aside: Bool = false) -> AsyncStream<GenerationToken> {
        AsyncStream { continuation in
            guard let ctx = context, state == .ready else {
                continuation.finish()
                return
            }

            DiagnosticsCenter.shared.setPhase("generating")
            DispatchQueue.main.async {
                self.state = .generating
                self.tokensGenerated = 0
                self.tokensPerSecond = 0
                self.isGenerating = true
                if !aside { BackgroundWork.shared.begin("chat", title: "Writing a reply") }
            }

            nonisolated(unsafe) let ctxForCancel = ctx
            continuation.onTermination = { @Sendable _ in
                flashmoe_cancel(ctxForCancel)
            }

            engineQueue.async { [weak self] in
                let userDataPtr = Unmanaged.passRetained(
                    TokenCallbackContext(continuation: continuation, engine: self, ctx: ctx)
                ).toOpaque()

                let callback: FlashMoETokenCallback = { tokenText, tokenId, tokensGenerated, tokensPerSecond, userData -> Int32 in
                        BackgroundWork.pausePoint()
                        guard let userData else { return 1 }
                        let context = Unmanaged<TokenCallbackContext>.fromOpaque(userData)
                            .takeUnretainedValue()

                        guard let text = tokenText else { return 0 }
                        let token = GenerationToken(
                            text: String(cString: text),
                            tokenId: Int(tokenId),
                            tokensGenerated: Int(tokensGenerated),
                            tokensPerSecond: tokensPerSecond,
                            score: context.score(of: String(cString: text))
                        )

                        if let engine = context.engine {
                            DispatchQueue.main.async {
                                engine.tokensGenerated = Int(tokensGenerated)
                                engine.tokensPerSecond = tokensPerSecond
                            }
                        }

                        context.continuation.yield(token)
                        return 0
                    }
                let text = userMessage.precomposedStringWithCanonicalMapping
                BackgroundWork.pausePoint()
                let result = raw
                    ? flashmoe_generate_continuation_raw(ctx, text, Int32(maxTokens), callback, userDataPtr)
                    : flashmoe_generate_continuation(ctx, text, Int32(maxTokens), callback, userDataPtr)

                Unmanaged<TokenCallbackContext>.fromOpaque(userDataPtr).release()

                // -2 = context full, signal via empty stream (caller handles reset)
                if result == -2 {
                    DispatchQueue.main.async {
                        self?.state = .ready
                        self?.isGenerating = false
                    if !aside { BackgroundWork.shared.end("chat") }
                    }
                    continuation.finish()
                    return
                }

                var stats = FlashMoEStats()
                flashmoe_get_stats(ctx, &stats)

                let failure = result == -1 ? String(cString: flashmoe_last_error(ctx)) : nil
                DispatchQueue.main.async {
                    self?.failure = failure
                    self?.timeToFirstToken = stats.ttft_ms
                    self?.tokensPerSecond = stats.tokens_per_second
                    self?.tokensGenerated = Int(stats.tokens_generated)
                    self?.state = .ready
                    self?.isGenerating = false
                    if !aside { BackgroundWork.shared.end("chat") }
                }
                if result < 0 {
                    DiagnosticsCenter.shared.recordError("engine.generate", "generate returned \(result): \(String(cString: flashmoe_last_error(ctx)))")
                }
                DiagnosticsCenter.shared.setPhase("model ready")

                continuation.finish()
            }
        }
    }

    /// Report how sure the model is of each token it writes.
    func setScores(_ on: Bool) {
        guard let ctx = context else { return }
        engineQueue.async { flashmoe_set_scores(ctx, on ? 1 : 0) }
    }

    /// Freer word choice for talk, and words just used are held back.
    func setLively(_ on: Bool) {
        guard context != nil else { return }
        engineQueue.async { flashmoe_set_lively(on ? 1 : 0) }
    }

    /// Reads text without replying, so the reply to it can start sooner (flashmoe_read).
    /// Returns false when it didn't fit, failed or was cancelled.
    func read(_ text: String, fresh: Bool) async -> Bool {
        guard let ctx = context, state == .ready else { return false }
        nonisolated(unsafe) let c = ctx
        return await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                engineQueue.async {
                    BackgroundWork.pausePoint()
                    let r = flashmoe_read(c, text.precomposedStringWithCanonicalMapping, fresh ? 1 : 0, { _, _, _, _, _ in
                        BackgroundWork.pausePoint()
                        return 0
                    }, nil)
                    // a cancelled read empties the context
                    done.resume(returning: r >= 0 && flashmoe_turn_count(c) > 0)
                }
            }
        } onCancel: { flashmoe_cancel(c) }
    }

    /// Remember this point of the conversation, and go back to it (undoes `read`).
    func mark() async -> Bool { await onEngine { flashmoe_mark($0) == 0 } }
    func rewind() async -> Bool { await onEngine { flashmoe_rewind($0) == 0 } }

    private func onEngine(_ work: @escaping @Sendable (OpaquePointer) -> Bool) async -> Bool {
        guard let ctx = context else { return false }
        nonisolated(unsafe) let c = ctx
        return await withCheckedContinuation { done in engineQueue.async { done.resume(returning: work(c)) } }
    }

    /// How often each expert was used while it wrote the last reply; nil when it wrote nothing.
    func expertsUsed() async -> ExpertUse? {
        guard let ctx = context, let info = modelInfo else { return nil }
        nonisolated(unsafe) let c = ctx
        let layers = info.numLayers, experts = info.numExperts
        return await withCheckedContinuation { done in
            engineQueue.async {
                var counts = [UInt32](repeating: 0, count: layers * experts)
                let words = flashmoe_experts_used(c, &counts, Int32(counts.count))
                done.resume(returning: ExpertUse(layers: layers, experts: experts, words: Int(words), counts: counts))
            }
        }
    }

    /// Whether the engine has conversation state that can be continued
    var canContinue: Bool {
        guard let ctx = context else { return false }
        return flashmoe_turn_count(ctx) > 0
    }

    /// Cancel an in-progress generation
    func cancel() {
        guard let ctx = context, isGenerating else { return }
        flashmoe_cancel(ctx)
    }

    /// Reset conversation state (KV cache, attention state)
    func reset() {
        guard let ctx = context else { return }
        engineQueue.async {
            flashmoe_reset(ctx)
        }
    }

    // MARK: - Model Validation

    /// Check if a model directory contains a valid Flash-MoE model
    static func validateModel(at path: String) -> Bool {
        return flashmoe_validate_model(path) == 0
    }
}

// MARK: - Helper Types

/// Bridging class to pass Swift state through C void* callback
private final class TokenCallbackContext {
    let continuation: AsyncStream<GenerationToken>.Continuation
    weak var engine: FlashMoEEngine?
    let ctx: OpaquePointer

    init(continuation: AsyncStream<GenerationToken>.Continuation, engine: FlashMoEEngine?, ctx: OpaquePointer) {
        self.continuation = continuation
        self.engine = engine
        self.ctx = ctx
    }

    /// The certainty of the token being handed over (call inside its callback).
    func score(of text: String) -> TokenScore? {
        var p: Float = 0
        let n = flashmoe_token_score(ctx, &p)
        guard n >= 0 else { return nil }
        let rivals = (0..<n).compactMap { i -> TokenScore.Rival? in
            var q: Float = 0
            guard let s = flashmoe_rival(ctx, i, &q) else { return nil }
            return .init(String(cString: s), Double(q))
        }
        return TokenScore(text, Double(p), rivals: rivals)
    }
}

/// Errors from the Flash-MoE engine
enum FlashMoEError: LocalizedError {
    case busy
    case engineDestroyed
    case initFailed
    case loadFailed(String)
    case generateFailed(String)
    case notLoaded

    var errorDescription: String? {
        switch self {
        case .busy: return "Engine is busy"
        case .engineDestroyed: return "Engine was destroyed"
        case .initFailed: return "Failed to initialize engine"
        case .loadFailed(let msg): return "Failed to load model: \(msg)"
        case .generateFailed(let msg): return "Generation failed: \(msg)"
        case .notLoaded: return "No model loaded"
        }
    }
}
