/*
 * ForgeRunner.swift — how the app uses the engine: load a model's folder, write a reply,
 * let go of the memory. One thing at a time, in the order asked.
 *
 * The engine keeps what it has read: a prompt that starts like the last one is only read
 * from where it differs.
 */

import Foundation
import os
#if canImport(CoreAI)
import ForgeCore
#endif

/// Set by the app at launch.
public enum ForgeHooks {
    /// Waits while the GPU may not be used (the app is in the background).
    nonisolated(unsafe) public static var pausePoint: @Sendable () -> Void = {}
    nonisolated(unsafe) public static var log: @Sendable (String) -> Void = { _ in }
    /// Bytes iOS allows that the engine leaves alone.
    nonisolated(unsafe) public static var heldBack: @Sendable () -> Double = { 0 }
}

public enum ForgeStage: Sendable {
    /// Its Neural Engine parts are made ready for this phone: the first time, and after an iOS update.
    case preparing(Int, of: Int)
    case loading(Double?)
}

public struct ForgeResult: Sendable {
    public var promptTokens = 0
    /// Of those, the ones it still had from before.
    public var reusedTokens = 0
    public var written = 0
    public var tokensPerSecond = 0.0
    public var full = false
    /// It said the same again and again, and was stopped.
    public var circled = false
    /// When asked for: how often each expert of each layer was used for the words it wrote.
    public var expertCounts: [UInt32] = []
    public var countedWords = 0
    public static let expertLayers = 40, expertsPerLayer = 256
    /// For the log: numbers only.
    public var note = ""
}

public enum ForgeError: LocalizedError {
    case unsupported, tooLong, failed(String)
    public var errorDescription: String? {
        switch self {
        case .unsupported: "This model needs iOS 27 and an iPhone with an A17 Pro or later."
        case .tooLong: "This chat is longer than the model’s context window."
        case .failed(let why): why
        }
    }
}

public actor ForgeRunner {
    public static let shared = ForgeRunner()

    /// This phone can run it.
    public static var isSupported: Bool {
        #if canImport(CoreAI)
        #if !targetEnvironment(simulator)
        if #available(iOS 27.0, macOS 27.0, *) { return HardwareProfile.current().isSupported }
        #endif
        #endif
        return false
    }

    public private(set) var loadedPath: String?
    public private(set) var loadedContext = 0
    private var session: AnyObject?
    private let stop = OSAllocatedUnfairLock(initialState: false)

    // MARK: one at a time

    private var taken = false
    private var line: [CheckedContinuation<Void, Never>] = []

    private func enter() async {
        if !taken { taken = true; return }
        await withCheckedContinuation { line.append($0) }
    }

    private func leave() {
        if line.isEmpty { taken = false } else { line.removeFirst().resume() }
    }

    // MARK: loading

    /// Loads the model in `folder`, unless it's there already.
    public func load(_ folder: URL, contextTokens: Int, stage: @escaping @Sendable (ForgeStage) -> Void) async throws {
        await enter()
        defer { leave() }
        if session != nil, loadedPath == folder.path, loadedContext == contextTokens { return }
        #if canImport(CoreAI)
        guard #available(iOS 27.0, macOS 27.0, *), Self.isSupported else { throw ForgeError.unsupported }
        letGo()
        stop.withLock { $0 = false }
        q4h_set_init_cancel(false)
        ModelWeightsManager.documentsDir = folder
        let cache = Self.cacheMiB()
        let start = Date()
        let phone = HardwareProfile.current()
        let shared: HybridDecodeSharedMode = phone.family == .a20 ? .adaptive : phone.defaultGpuDecodeShared ? .gpu : .ane
        ForgeHooks.log("forge: loading, \(cache) MiB for the experts, \(contextTokens) tokens of context, \(Int(PlatformMemory.availableMemoryMB())) MB free")
        let preparing = OSAllocatedUnfairLock(initialState: false)
        let watch = Task.detached {
            while !Task.isCancelled {
                var done: Int32 = 0, all: Int32 = 0
                var bytes = 0.0, total = 0.0
                q4h_get_preload_progress(&done, &all, &bytes, &total)
                if !preparing.withLock({ $0 }) { stage(.loading(all > 0 && total > 0 ? min(1, bytes / total) : nil)) }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        defer { watch.cancel() }
        do {
            let s = try await Qwen4HybridSession(
                moeCacheMiB: cache, maxCtx: contextTokens, longPrefill: .automatic, kvCacheFormat: .fp16,
                gpuDecodeShared: shared == .gpu, decodeSharedMode: shared,
                pinExpertCache: false, preemptPrefetchMode: phone.defaultPreemptPrefetchMode, naxInt8Prefill: true,
                onProgress: { ForgeHooks.log("forge: \($0)") },
                onCacheRecompileNotice: { ForgeHooks.log("forge: \($0)") },
                onCacheStageProgress: { done, total, _ in
                    preparing.withLock { $0 = total > 0 }
                    if total > 0 { stage(.preparing(done, of: total)) }
                })
            if stop.withLock({ $0 }) { throw CancellationError() }   // let go of while it loaded
            session = s
        } catch {
            if !(error is CancellationError) { ForgeHooks.log("forge: couldn't load: \(error.localizedDescription)") }
            throw error
        }
        loadedPath = folder.path
        loadedContext = contextTokens
        HybridMemoryPressureMonitor.shared.setHandler { level in Task { await ForgeRunner.shared.makeRoom(level) } }
        ForgeHooks.log(String(format: "forge: ready in %.1f s, %d MB left", Date().timeIntervalSince(start), Int(PlatformMemory.availableMemoryMB())))
        #else
        throw ForgeError.unsupported
        #endif
    }

    /// Frees its memory; ends a reply that's being written, or a load.
    public func unload() async {
        guard session != nil || taken else { return }
        stop.withLock { $0 = true }
        #if canImport(CoreAI)
        q4h_set_init_cancel(true)
        #endif
        await enter()
        letGo()
        stop.withLock { $0 = false }
        leave()
    }

    /// The model in `folder` is deleted: what iOS made ready for it goes too.
    public func forget(_ folder: URL) async {
        if loadedPath == folder.path { await unload() }
        #if canImport(CoreAI)
        guard #available(iOS 27.0, macOS 27.0, *) else { return }
        ModelWeightsManager.documentsDir = folder
        _ = await CoreAICacheLedger.shared.purgeAllLoggedAndDefault()
        #endif
    }

    private func letGo() {
        #if canImport(CoreAI)
        if #available(iOS 27.0, macOS 27.0, *) { HybridMemoryPressureMonitor.shared.setHandler(nil) }
        #endif
        if session != nil { ForgeHooks.log("forge: unloaded") }
        session = nil
        loadedPath = nil
        loadedContext = 0
    }

    // MARK: memory

    /// iOS is short of memory. While it writes, the engine sees to that itself.
    private func makeRoom(_ level: Int) async {
        await trim(to: level >= 3 ? 1850 : level == 2 ? 1600 : 1400, keeping: level >= 3 ? 0.55 : level == 2 ? 0.75 : 0.8, level: level)
    }

    /// The app is out of sight: keep less, so that iOS lets it stay.
    public func rest() async { await trim(to: 2600, keeping: 0.45, level: 0) }

    private func trim(to free: Double, keeping share: Double, level: Int) async {
        #if canImport(CoreAI)
        guard #available(iOS 27.0, macOS 27.0, *), !taken, let s = session as? Qwen4HybridSession else { return }
        await enter()
        defer { leave() }
        await s.unlockSlab()
        let mb = await s.trimColdSlru(targetAvailMB: free, minKeepFrac: share, pressureLevel: level)
        if mb > 0 { ForgeHooks.log("forge: gave back \(Int(mb)) MB") }
        #endif
    }

    #if canImport(CoreAI)
    /// Memory for the experts: what the engine's makers recommend for this phone, less when the
    /// app has less to give. The rest of the model takes about 0.74 GB.
    @available(iOS 27.0, macOS 27.0, *)
    private static func cacheMiB() -> Int {
        let rest = 740.0, spare = 800.0, mib = 1.048576
        let most = (HardwareProfile.current().ramBudget.recommendedGB * 1000 - rest) / mib
        let room = (PlatformMemory.availableMemoryMB() - ForgeHooks.heldBack() / 1e6 - rest - spare) / mib
        return max(1280, Int(min(most, room)) / 64 * 64)
    }
    #endif

    // MARK: writing

    /// Writes on from `prompt`. `images` go where the prompt says `imageMark`, in order.
    /// `opening`: the end of the prompt that the next one won't have there (the start of the reply).
    /// `temperature` 0 always takes the likeliest word, which is also the quickest.
    /// `countsExperts`: from the first word it writes, not while it reads the prompt.
    public func generate(_ prompt: String, images: [Data] = [], maxTokens: Int, opening: String?, temperature: Double, countsExperts: Bool = false,
                         reading: @escaping @Sendable (Int, Int) -> Void,
                         piece: @escaping @Sendable (_ text: String, _ tokensPerSecond: Double, _ written: Int) -> Void) async throws -> ForgeResult {
        await enter()
        defer { leave() }
        #if canImport(CoreAI)
        guard #available(iOS 27.0, macOS 27.0, *), let s = session as? Qwen4HybridSession else { throw ForgeError.failed("The model isn’t loaded.") }
        var pick = SamplingParams()
        if temperature > 0 {
            pick.temperature = Float(temperature)
            pick.topP = 0.95
            pick.topK = 20
            pick.seed = .random(in: .min ... .max)
        }
        let stop = self.stop
        let settings = pick
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        defer { q4h_expert_use_stop() }
        do {
            let r = try await withTaskCancellationHandler {
                try await s.generateServerTurn(
                    promptText: prompt, images: images, maxNewTokens: maxTokens,
                    loopGuardReps: 40,   // the app has its own (HubKit's Circles), which knows code from talk
                    snapshotTrimSuffix: opening, sampling: settings,
                    shouldStop: {
                        ForgeHooks.pausePoint()
                        return cancelled.withLock { $0 } || stop.withLock { $0 }
                    },
                    onPrefillProgress: { p, _ in
                        ForgeHooks.pausePoint()
                        reading(p.doneTokens, p.totalTokens)
                    },
                    onPrefillDone: { _, _, _, _, _, _ in if countsExperts { q4h_expert_use_start() } },
                    onChunk: { text, tps, _, _, _, count in piece(text, tps, count) })
            } onCancel: {
                cancelled.withLock { $0 = true }
            }
            var out = ForgeResult()
            out.promptTokens = r.promptTokens
            out.reusedTokens = r.reusedTokens
            out.written = r.completionTokens
            out.tokensPerSecond = r.decodeTps
            out.full = r.ctxUsed >= loadedContext - 16
            out.note = String(format: "read %d of %d in %.1f s, wrote %d at %.1f a second, %.1f a step, %.0f%% of experts in memory, %d MB left",
                              r.prefilledTokens, r.promptTokens, r.prefillSeconds, r.completionTokens, r.decodeTps, r.mtpTokPerCyc, r.slruHitPct,
                              Int(PlatformMemory.availableMemoryMB()))
            if let c = r.cycleProfile {
                out.note += String(format: "; a step %.0f ms: gpu %.0f, experts %.0f, storage %.0f, guesses %.0f, neural engine %.0f",
                                   c.cycleMs, c.trunkGpuMs, c.moeGpuMs, c.moeIoMs, c.mtpMs, c.aneMs)
            }
            if countsExperts, r.completionTokens > 0 {
                q4h_expert_use_stop()
                var counts = [UInt32](repeating: 0, count: ForgeResult.expertLayers * ForgeResult.expertsPerLayer)
                out.countedWords = Int(q4h_expert_use_copy(&counts, Int32(counts.count)))
                if out.countedWords > 0 { out.expertCounts = counts }
            }
            out.circled = r.loopStoppedPeriod > 0
            if out.circled { out.note += "; stopped repeating itself" }
            ForgeHooks.log("forge: \(out.note)")
            return out
        } catch is Qwen4HybridSession.ServerContextLengthExceededError {
            throw ForgeError.tooLong
        } catch {
            await s.resetConversation()   // what it holds is no longer sure
            throw error
        }
        #else
        throw ForgeError.unsupported
        #endif
    }

    /// Where a picture goes in a prompt.
    public static let imageMark = "<|vision_start|><|image_pad|><|vision_end|>"
}
