// The model nodes of ComfyUI, backed by this engine, for Z-Image, MOSS-Image
// and FLUX.2 klein workflows: UNETLoader, CLIPLoader, VAELoader, CLIPTextEncode,
// ConditioningZeroOut, EmptySD3LatentImage / EmptyFlux2LatentImage /
// EmptyLatentImage, ModelSamplingAuraFlow, KSampler, KSamplerAdvanced,
// VAEDecode, VAEEncode, and the custom-sampling ones FLUX.2 templates use:
// ReferenceLatent, Flux2Scheduler, KSamplerSelect, RandomNoise, DisableNoise,
// BasicGuider, CFGGuider, SamplerCustomAdvanced. Same inputs, outputs and
// behaviour as ComfyUI's.
//
// Loaders hand out light handles; weights load when a node first needs them,
// and only one big model (a text encoder or a diffusion model) stays in memory
// at a time, which is what lets a 12 GB phone run a 6B image model.
import ComfyKit
import Foundation
import MLX
#if os(iOS)
import os
#endif

/// How much memory the engine may still use, and a per-stage log for tests.
public enum EngineMemory {
    /// Bytes the app can still allocate before iOS stops it (no limit on a Mac).
    /// COMFY_MEMORY_LIMIT (bytes) makes a Mac act like a phone with that limit.
    public static func available() -> Int {
        if let limit { return max(0, limit - Memory.activeMemory - Memory.cacheMemory) }
        #if os(iOS)
        return max(0, Int(os_proc_available_memory()) - EngineHooks.heldBack())
        #else
        return Int.max
        #endif
    }

    static let limit = ProcessInfo.processInfo.environment["COMFY_MEMORY_LIMIT"].flatMap(Int.init)
    /// The highest peak of the stages logged so far.
    nonisolated(unsafe) static var highest = 0

    /// Prints the stage's peak memory when COMFY_MEM_LOG is set, then starts a new peak.
    static func log(_ stage: String) {
        EngineHooks.log("\(stage) done, GPU peak \(Memory.peakMemory >> 20) MB")
        guard ProcessInfo.processInfo.environment["COMFY_MEM_LOG"] != nil else { Memory.peakMemory = 0; return }
        print(String(format: "CHECK memory %@: peak %.2f GB, active %.2f GB", stage,
                     Double(Memory.peakMemory) / 1e9, Double(Memory.activeMemory) / 1e9))
        highest = max(highest, Memory.peakMemory)
        Memory.peakMemory = 0
    }

    /// A line for the app's log; tests see it as a CHECK line when COMFY_MEM_LOG is set.
    static func note(_ line: String) {
        EngineHooks.log(line)
        if ProcessInfo.processInfo.environment["COMFY_MEM_LOG"] != nil { print("CHECK \(line)") }
    }

    /// What decoding or encoding a picture of this many pixels needs at most beyond the VAE's
    /// weights: the largest layers' values at full size, and a strip being worked out
    /// (VAEStripTests.testMemory checks it).
    static func vaeBytes(pixels: Int) -> Int { 700_000_000 + pixels * 1_500 }
}

// MARK: - Values passed between nodes

/// MODEL: a diffusion model file and its sampling settings (ModelSampling* nodes change them).
public final class ModelHandle: @unchecked Sendable {
    public let file: URL
    public let arch: ImageModelArch
    public var shift: Float
    public var multiplier: Float
    /// ModelSamplingFlux (FLUX.2's own) rather than discrete flow (ModelSamplingAuraFlow sets that).
    public var fluxSampling: Bool
    /// LoRAs to apply (LoraLoader nodes), in order: file and model strength.
    public var loras: [(file: URL, strength: Float)] = []
    /// Layers left out of the negative pass (SkipLayerGuidanceDiTSimple).
    public var uncondSkip: UncondSkip?

    init(file: URL, arch: ImageModelArch) {
        self.file = file
        self.arch = arch
        shift = arch.defaultShift
        multiplier = 1.0
        fluxSampling = arch == .flux2
    }

    func copy() -> ModelHandle {
        let m = ModelHandle(file: file, arch: arch)
        m.shift = shift; m.multiplier = multiplier; m.fluxSampling = fluxSampling; m.loras = loras; m.uncondSkip = uncondSkip
        return m
    }

    func with(shift: Float, multiplier: Float) -> ModelHandle {
        let m = copy()
        m.shift = shift
        m.multiplier = multiplier
        m.fluxSampling = false
        return m
    }

    func with(lora file: URL, strength: Float) -> ModelHandle {
        let m = copy()
        if strength != 0 { m.loras.append((file, strength)) }
        return m
    }

    func with(skipping layers: Set<Int>, start: Double, end: Double) -> ModelHandle {
        let m = copy()
        if !layers.isEmpty { m.uncondSkip = UncondSkip(layers: layers, start: start, end: end, sampling: modelSampling) }
        return m
    }

    var modelSampling: FlowSampling {
        // the shift as typed (2.02, not the nearest float), like ComfyUI's Python float
        fluxSampling ? FlowSampling(fluxShift: Double(String(shift)) ?? Double(shift))
                     : FlowSampling(shift: shift, multiplier: multiplier)
    }
}

/// Leaves whole layers out of the negative pass while the noise is between two levels
/// (comfy_extras/nodes_slg.py): MOSS-Image's makers skip layer 22, which keeps details whole.
public struct UncondSkip: Sendable {
    let skipped: Set<Int>
    let high, low: Double   // as in ComfyUI: a step's own Float can fall just short of them

    public init(layers: Set<Int>, start: Double, end: Double, sampling: FlowSampling) {
        let shift = Double(sampling.shift)
        func sigma(_ percent: Double) -> Double {   // model_sampling's percent_to_sigma
            let t = 1 - percent
            return percent <= 0 ? 1 : percent >= 1 ? 0 : shift == 1 ? t : shift * t / (1 + (shift - 1) * t)
        }
        skipped = layers
        high = sigma(start); low = sigma(end)
    }

    public func layers(at sigma: Float) -> Set<Int> { Double(sigma) >= low && Double(sigma) <= high ? skipped : [] }
}

/// CLIP: a text encoder file.
public final class TextEncoderHandle: @unchecked Sendable {
    public let file: URL
    public let arch: ImageModelArch
    init(file: URL, arch: ImageModelArch) { self.file = file; self.arch = arch }
}

/// VAE.
public final class VAEHandle: @unchecked Sendable {
    public let file: URL
    init(file: URL) { self.file = file }
}

/// CONDITIONING: ComfyUI's list of (tensor, options); here the text encoder's hidden states.
public struct Conditioning: @unchecked Sendable {
    public var hidden: MLXArray   // [1, L, D] float32
    /// ReferenceLatent: latents [1, C, h, w] the model also sees (the pictures an edit starts from).
    public var refs: [MLXArray] = []
    /// Where MOSS-Image's editing LoRA expects them.
    public var refPlace: MOSSImageDiT.ReferencePlace = .picture
}

/// NOISE (RandomNoise / DisableNoise).
public struct NoiseSource: @unchecked Sendable {
    public var seed: UInt64
    public var enabled: Bool
}

/// GUIDER (BasicGuider: positive only; CFGGuider: positive, negative and cfg).
public struct Guider: @unchecked Sendable {
    public var model: ModelHandle
    public var positive: Conditioning
    public var negative: Conditioning?
    public var cfg: Float
}

/// SAMPLER (KSamplerSelect).
public struct SamplerChoice: @unchecked Sendable {
    public var name: SamplerName
}

/// SIGMAS.
public struct Sigmas: @unchecked Sendable {
    public var values: [Float]
}

/// LATENT: {"samples": [B, C, H, W]}.
public struct Latent: @unchecked Sendable {
    public var samples: MLXArray
    /// Pixels per latent cell of the latent's own format.
    public var downscale: Int
    /// What to redraw (1) and what to keep (0), in pixels; nil redraws everything.
    public var mask: ComfyMask?
}

public enum ImageModelArch: String, Sendable {
    case zImage = "Z-Image"
    case mossImage = "MOSS-Image"
    case flux2 = "FLUX.2 klein"

    var defaultShift: Float {
        switch self {
        case .zImage: return 3.0
        case .mossImage: return 5.0
        case .flux2: return 2.02
        }
    }
    var latentFormat: LatentFormat { self == .zImage ? .flux : .flux2 }
}

// MARK: - Model memory

/// Keeps loaded weights between runs; one big model at a time.
public final class EngineModels: @unchecked Sendable {
    public static let shared = EngineModels()
    public var dtype: DType = .bfloat16
    let lock = NSLock()
    /// Freed memory MLX may hold on to for reuse. iOS counts it as the app's.
    static let cacheLimit = 256 << 20

    private var dit: (URL, AnyObject)?
    private var ditLinears: [String: LinearShape] = [:]
    private var lora: (key: String, set: LoraSet?)?
    private var textEncoder: (URL, AnyObject)?
    private var vae: (URL, LDMVAE)?

    /// Frees everything (memory warning, leaving the ComfyUI screen).
    public func unloadAll() {
        lock.lock(); defer { lock.unlock() }
        dit = nil; textEncoder = nil; vae = nil; lora = nil
        Memory.clearCache()
    }

    func diffusionModel(_ h: ModelHandle) throws -> AnyObject {
        lock.lock(); defer { lock.unlock() }
        if let d = dit, d.0 == h.file { return d.1 }
        dit = nil
        lora = nil
        textEncoder = nil
        Memory.clearCache()
        Memory.cacheLimit = Self.cacheLimit
        let store = try WeightStore(files: Self.shards(of: h.file), dtype: dtype)
        let model: AnyObject
        switch h.arch {
        case .zImage: model = try ZImageDiT(store: store)
        case .mossImage: model = try MOSSImageDiT(store: store)
        case .flux2: model = try Flux2DiT(store: store)
        }
        dit = (h.file, model)
        ditLinears = store.linears
        return model
    }

    /// The handle's LoRAs, read for the loaded diffusion model (kept while they stay the same).
    func loras(for h: ModelHandle) throws -> LoraSet? {
        _ = try diffusionModel(h)
        lock.lock(); defer { lock.unlock() }
        let key = h.file.path + "|" + h.loras.map { "\($0.file.path)@\($0.strength)" }.joined(separator: "|")
        if let l = lora, l.key == key { return l.set }
        lora = nil
        let sets = try h.loras.map {
            try LoraSet.load($0.file, strength: $0.strength, arch: h.arch, linears: ditLinears, dtype: dtype)
        }
        for (s, l) in zip(sets, h.loras) {
            EngineMemory.note("LoRA \(l.file.lastPathComponent): \(s.layerCount) layers, \(s.unused.count) tensors unused")
        }
        let set = LoraSet.merged(sets)
        lora = (key, set)
        return set
    }

    /// Before a picture of this many pixels goes through the VAE: unless there's plenty of room,
    /// the diffusion model and text encoder go (they load again for the next picture).
    func makeRoomForVAE(pixels: Int) throws {
        Memory.cacheLimit = Self.cacheLimit
        Memory.clearCache()
        let free = EngineMemory.available(), need = EngineMemory.vaeBytes(pixels: pixels)
        let release = free < need + 1_500_000_000
        if release {
            locked { dit = nil; textEncoder = nil; lora = nil }
            Memory.clearCache()
        }
        EngineMemory.note("VAE, \(pixels) pixels: needs up to \(need >> 20) MB, \(free == .max ? "no limit" : "\(free >> 20) MB free")" +
                          (release ? ", models released, \(EngineMemory.available() >> 20) MB free now" : ""))
        guard EngineMemory.available() > need else {
            throw NodeError("A picture this big needs more memory than iOS gives the app. Make it smaller.")
        }
    }

    func textEncoder(_ h: TextEncoderHandle) async throws -> AnyObject {
        if let t = locked({ textEncoder }), t.0 == h.file { return t.1 }
        locked { dit = nil; textEncoder = nil; lora = nil }
        Memory.clearCache()
        Memory.cacheLimit = Self.cacheLimit
        let support = try Self.supportFolder(for: h.file)
        let model: AnyObject
        let files = Self.shards(of: h.file)
        switch h.arch {
        case .zImage: model = try await ZImageTextEncoder(weights: files, support: support, dtype: dtype)
        case .mossImage: model = try await MOSSImageTextEncoder(weights: files, support: support, dtype: dtype)
        case .flux2: model = try await KleinTextEncoder(weights: files, support: support, dtype: dtype)
        }
        locked { textEncoder = (h.file, model) }
        return model
    }

    func vaeModel(_ h: VAEHandle) throws -> LDMVAE {
        lock.lock(); defer { lock.unlock() }
        if let v = vae, v.0 == h.file { return v.1 }
        let v = try LDMVAE(file: h.file, dtype: dtype)
        vae = (h.file, v)
        return v
    }

    private func locked<T>(_ f: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return f()
    }

    /// All shards of a sharded checkpoint (`model-00001-of-00002.safetensors` → both files),
    /// or just the file.
    static func shards(of file: URL) -> [URL] {
        let name = file.lastPathComponent
        guard let r = name.range(of: #"-\d+-of-\d+\.safetensors$"#, options: .regularExpression) else { return [file] }
        let stem = String(name[..<r.lowerBound])
        let ofPart = name[r].split(separator: "-").dropFirst(2).joined(separator: "-")  // "00002.safetensors"
        let dir = file.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        let found = names.filter { $0.hasPrefix(stem + "-") && $0.hasSuffix("-of-" + ofPart) }.sorted()
        return found.isEmpty ? [file] : found.map { dir.appendingPathComponent($0) }
    }

    /// Where a text encoder's config.json and tokenizer live: a folder named like the
    /// file (`qwen_3_4b_mlx_4bit/` next to `qwen_3_4b_mlx_4bit.safetensors`), or the
    /// file's own folder.
    static func supportFolder(for file: URL) throws -> URL {
        let fm = FileManager.default
        // `name-00001-of-00002.safetensors` keeps its files in `name/`
        var stem = file.deletingPathExtension().lastPathComponent
        if let r = stem.range(of: #"-\d+-of-\d+$"#, options: .regularExpression) { stem = String(stem[..<r.lowerBound]) }
        let sidecar = file.deletingLastPathComponent().appendingPathComponent(stem)
        for dir in [sidecar, file.deletingLastPathComponent()] {
            if fm.fileExists(atPath: dir.appendingPathComponent("tokenizer.json").path) { return dir }
        }
        throw NodeError("The text encoder \(file.lastPathComponent) has no tokenizer next to it (expected \(sidecar.lastPathComponent)/tokenizer.json). Download it again from the model list.")
    }

    /// Which image model a diffusion model file is, from its tensor names (no weights read).
    static func arch(ofDiffusionModel file: URL) throws -> ImageModelArch {
        // a sharded checkpoint spreads its tensors over all its files
        let keys = try shards(of: file).flatMap { try SafetensorsHeader.keys(of: $0) }
        let strip = { (k: String) in k.hasPrefix("model.diffusion_model.") ? String(k.dropFirst(22)) : k }
        let names = Set(keys.map(strip))
        if names.contains("x_embedder.weight") && names.contains("cap_embedder.1.weight") { return .zImage }
        if names.contains("video_embedder.weight") || names.contains("final_linear_video.weight") { return .mossImage }
        if names.contains("double_stream_modulation_img.lin.weight") { return .flux2 }
        throw NodeError("\(file.lastPathComponent) isn't a model this phone can run yet (Z-Image, MOSS-Image and FLUX.2 klein are supported).")
    }
}

/// Reads tensor names from a safetensors header.
enum SafetensorsHeader {
    static func keys(of file: URL) throws -> [String] {
        let fh = try FileHandle(forReadingFrom: file)
        defer { try? fh.close() }
        guard let lenData = try fh.read(upToCount: 8), lenData.count == 8 else { throw NodeError("\(file.lastPathComponent) is not a safetensors file.") }
        let n = lenData.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }
        guard n < 100_000_000, let header = try fh.read(upToCount: Int(n)),
              let json = try JSONSerialization.jsonObject(with: header) as? [String: Any] else {
            throw NodeError("\(file.lastPathComponent) has a damaged header (incomplete download?).")
        }
        return json.keys.filter { $0 != "__metadata__" }
    }
}

// MARK: - Nodes

/// Set by the app: called between model blocks; it may block (the app pauses GPU work
/// while it's in the background, where iOS doesn't allow it).
public enum EngineHooks {
    nonisolated(unsafe) public static var pausePoint: () -> Void = {}
    /// A line for the app's log (the app points this at its Logs page).
    nonisolated(unsafe) public static var log: (String) -> Void = { _ in }
    /// Bytes iOS allows that pictures leave alone.
    nonisolated(unsafe) public static var heldBack: () -> Int = { 0 }

    /// MLX has been used in this run (asking it for its memory would start it up).
    nonisolated(unsafe) public static var inUse = false

    /// What MLX holds for all engines, for the log.
    public static func gpuMemory() -> String? {
        guard inUse else { return nil }
        let a = Memory.activeMemory, c = Memory.cacheMemory
        return a + c > 1 << 20 ? "GPU \(a >> 20) MB + \(c >> 20) cache" : nil
    }
}

public enum EngineNodes {
    public static let samplers = SamplerName.supported.map(\.rawValue)
    public static let schedulers = Scheduler.supported.map(\.rawValue)

    public static func register(on r: NodeRegistry, models: EngineModels = .shared) {
        r.register("UNETLoader", definition: unetLoaderDef) { run in
            let name = try run.string("unet_name")
            guard let url = run.files.modelPath("diffusion_models", name) else { throw NodeError("Model not found: \(name)") }
            return NodeResult([ModelHandle(file: url, arch: try EngineModels.arch(ofDiffusionModel: url))])
        }
        r.register("CLIPLoader", definition: clipLoaderDef) { run in
            let name = try run.string("clip_name")
            guard let url = run.files.modelPath("text_encoders", name) else { throw NodeError("Text encoder not found: \(name)") }
            let type = try run.string("type")
            let arch: ImageModelArch
            switch type {
            case "lumina2": arch = .zImage
            case "moss_image": arch = .mossImage
            case "flux2": arch = .flux2
            default: throw NodeError("Load CLIP: type \(type) isn't supported on the phone. Use lumina2 (Z-Image), moss_image or flux2 (FLUX.2 klein).")
            }
            return NodeResult([TextEncoderHandle(file: url, arch: arch)])
        }
        r.register("VAELoader") { run in
            let name = try run.string("vae_name")
            guard let url = run.files.modelPath("vae", name) else { throw NodeError("VAE not found: \(name)") }
            return NodeResult([VAEHandle(file: url)])
        }
        r.register("CLIPTextEncode") { run in
            let clip = try run.value("clip", as: TextEncoderHandle.self)
            let text = try run.string("text")
            let te = try await models.textEncoder(clip)
            try run.checkInterrupted()
            let hidden: MLXArray
            if let z = te as? ZImageTextEncoder { hidden = z.encode(text) }
            else if let m = te as? MOSSImageTextEncoder { hidden = m.encode(text) }
            else if let k = te as? KleinTextEncoder { hidden = k.encode(text) }
            else { throw NodeError("Unknown text encoder") }
            eval(hidden)
            EngineMemory.log("text encoder")
            return NodeResult([Conditioning(hidden: hidden)])
        }
        r.register("ConditioningZeroOut") { run in
            let c = try run.value("conditioning", as: Conditioning.self)
            // ComfyUI zeroes the tensor and keeps the options (reference latents included)
            return NodeResult([Conditioning(hidden: MLXArray.zeros(like: c.hidden), refs: c.refs, refPlace: c.refPlace)])
        }
        r.register("ReferenceLatent", definition: referenceLatentDef) { run in
            var c = try run.value("conditioning", as: Conditioning.self)
            if let l = run.optional("latent", as: Latent.self) {
                c.refs.append(l.samples.dim(0) == 1 ? l.samples : l.samples[0..<1])
            }
            return NodeResult([c])
        }
        r.register("FluxKontextMultiReferenceLatentMethod", definition: referenceMethodDef) { run in
            // comfy_extras/nodes_flux.py: where an editing LoRA was trained to find the pictures (MOSS-Image)
            var c = try run.value("conditioning", as: Conditioning.self)
            c.refPlace = try run.string("reference_latents_method") == "index_timestep_zero_text_start" ? .textStart : .picture
            return NodeResult([c])
        }
        r.register("Flux2Scheduler", definition: flux2SchedulerDef) { run in
            let steps = try run.int("steps"), w = try run.int("width"), h = try run.int("height")
            return NodeResult([Sigmas(values: Flux2Schedule.sigmas(steps: steps, width: w, height: h))])
        }
        r.register("BasicScheduler", definition: basicSchedulerDef) { run in
            // comfy_extras/nodes_custom_sampler.py BasicScheduler
            let m = try run.value("model", as: ModelHandle.self)
            let steps = try run.int("steps"), denoise = try run.double("denoise")
            var ks = KSampler(steps: steps, cfg: 1, sampler: .euler, scheduler: try scheduler(run), seed: 0)
            ks.denoise = Float(denoise)
            return NodeResult([Sigmas(values: denoise <= 0 ? [] : try ks.sigmas(m.modelSampling))])
        }
        r.register("KSamplerSelect", definition: kSamplerSelectDef) { run in
            NodeResult([SamplerChoice(name: try sampler(run))])
        }
        r.register("RandomNoise", definition: randomNoiseDef) { run in
            NodeResult([NoiseSource(seed: try run.uint64("noise_seed"), enabled: true)])
        }
        r.register("DisableNoise", definition: disableNoiseDef) { _ in
            NodeResult([NoiseSource(seed: 0, enabled: false)])
        }
        r.register("BasicGuider", definition: basicGuiderDef) { run in
            NodeResult([Guider(model: try run.value("model", as: ModelHandle.self),
                               positive: try run.value("conditioning", as: Conditioning.self), negative: nil, cfg: 1)])
        }
        r.register("CFGGuider", definition: cfgGuiderDef) { run in
            NodeResult([Guider(model: try run.value("model", as: ModelHandle.self),
                               positive: try run.value("positive", as: Conditioning.self),
                               negative: try run.value("negative", as: Conditioning.self),
                               cfg: Float(try run.double("cfg")))])
        }
        r.register("SamplerCustomAdvanced", definition: samplerCustomAdvancedDef) { run in
            let noise = try run.value("noise", as: NoiseSource.self)
            let guider = try run.value("guider", as: Guider.self)
            let choice = try run.value("sampler", as: SamplerChoice.self)
            let sigmas = try run.value("sigmas", as: Sigmas.self)
            var ks = KSampler(steps: max(sigmas.values.count - 1, 0), cfg: guider.cfg, sampler: choice.name,
                              scheduler: .simple, seed: noise.seed)
            ks.addNoise = noise.enabled
            let latent = try run.value("latent_image", as: Latent.self)
            let (out, denoised) = try await sampleCore(run, ks, handle: guider.model, positive: guider.positive,
                                                       negative: guider.negative ?? guider.positive, latent: latent,
                                                       sigmas: sigmas.values, models: models)
            EngineMemory.log("sampling")
            return NodeResult([out, denoised ?? out])
        }
        r.register("EmptySD3LatentImage", definition: emptyLatentDef("EmptySD3LatentImage", "EmptySD3LatentImage", "latent/sd3")) { run in
            NodeResult([try emptyLatent(run, channels: 16, downscale: 8)])
        }
        r.register("EmptyFlux2LatentImage", definition: emptyLatentDef("EmptyFlux2LatentImage", "Empty Flux 2 Latent", "latent/flux")) { run in
            NodeResult([try emptyLatent(run, channels: 128, downscale: 16)])
        }
        r.register("SetLatentNoiseMask") { run in
            var l = try run.value("samples", as: Latent.self)
            l.mask = try run.value("mask", as: [ComfyMask].self).first
            return NodeResult([l])
        }
        r.register("UpscaleModelLoader", definition: upscaleModelLoaderDef) { run in
            let name = try run.string("model_name")
            guard let url = run.files.modelPath("upscale_models", name) else { throw NodeError("Upscale model not found: \(name)") }
            return NodeResult([try PictureUpscaler(file: url)])
        }
        r.register("ImageUpscaleWithModel", definition: imageUpscaleWithModelDef) { run in
            let model = try run.value("upscale_model", as: PictureUpscaler.self)
            let images = try run.images("image")
            var out: [ComfyImage] = []
            for i in images { out.append(try model.upscale(i) { done, all in try run.checkInterrupted(); run.progress(done, all, nil) }) }
            return NodeResult([out])
        }
        r.register("EmptyLatentImage") { run in
            NodeResult([try emptyLatent(run, channels: 4, downscale: 8)])
        }
        // LoRAs: remembered on the model handle, read when sampling starts (the diffusion
        // model's layers decide where they attach), applied while it runs.
        func loraModel(_ run: NodeRun) throws -> ModelHandle {
            let m = try run.value("model", as: ModelHandle.self)
            let name = try run.string("lora_name")
            guard let url = run.files.modelPath("loras", name) else { throw NodeError("LoRA not found: \(name)") }
            return m.with(lora: url, strength: Float(try run.double("strength_model")))
        }
        r.register("LoraLoaderModelOnly", definition: loraLoaderModelOnlyDef) { run in
            NodeResult([try loraModel(run)])
        }
        r.register("LoraLoader", definition: loraLoaderDef) { run in
            // the text encoder part of a LoRA isn't applied (strength_clip is ignored)
            NodeResult([try loraModel(run), try run.value("clip", as: Any.self)])
        }
        r.register("ModelSamplingAuraFlow", definition: modelSamplingAuraFlowDef) { run in
            let m = try run.value("model", as: ModelHandle.self)
            return NodeResult([m.with(shift: Float(try run.double("shift")), multiplier: 1.0)])
        }
        r.register("SkipLayerGuidanceDiTSimple", definition: skipLayerGuidanceDef) { run in
            let m = try run.value("model", as: ModelHandle.self)
            func layers(_ s: String) -> [Int] { s.split { !$0.isNumber }.compactMap { Int($0) } }
            guard layers(try run.string("double_layers")).isEmpty, m.arch == .mossImage else {
                throw NodeError("Skipping layers works with MOSS-Image's single_layers on the phone.")
            }
            return NodeResult([m.with(skipping: Set(layers(try run.string("single_layers"))),
                                      start: try run.double("start_percent"), end: try run.double("end_percent"))])
        }
        r.register("KSampler") { run in
            var ks = KSampler(steps: try run.int("steps"), cfg: Float(try run.double("cfg")),
                              sampler: try sampler(run), scheduler: try scheduler(run), seed: try run.uint64("seed"))
            ks.denoise = Float(try run.double("denoise"))
            let out = try await sample(run, ks, models: models)
            EngineMemory.log("sampling")
            return NodeResult([out])
        }
        r.register("KSamplerAdvanced") { run in
            var ks = KSampler(steps: try run.int("steps"), cfg: Float(try run.double("cfg")),
                              sampler: try sampler(run), scheduler: try scheduler(run), seed: try run.uint64("noise_seed"))
            ks.addNoise = try run.string("add_noise") != "disable"
            ks.startStep = try run.int("start_at_step")
            ks.lastStep = try run.int("end_at_step")
            ks.forceFullDenoise = try run.string("return_with_leftover_noise") != "enable"
            return NodeResult([try await sample(run, ks, models: models)])
        }
        r.register("VAEDecode") { run in
            let latent = try run.value("samples", as: Latent.self)
            eval(latent.samples)
            try models.makeRoomForVAE(pixels: latent.samples.dim(2) * latent.samples.dim(3) * latent.downscale * latent.downscale)
            let vae = try models.vaeModel(try run.value("vae", as: VAEHandle.self))
            var images: [ComfyImage] = []
            for b in 0..<latent.samples.dim(0) {
                let img = try vae.decode(latent.samples[b..<(b + 1)], afterLevel: { _ in try run.checkInterrupted() })
                images.append(comfyImage(img[0]))
            }
            EngineMemory.log("VAE decode")
            return NodeResult([images])
        }
        r.register("VAEEncode") { run in
            let pixels = try run.images("pixels")
            try models.makeRoomForVAE(pixels: pixels.map { $0.width * $0.height }.max() ?? 0)
            let vae = try models.vaeModel(try run.value("vae", as: VAEHandle.self))
            var parts: [MLXArray] = []
            for p in pixels {
                // ComfyUI crops to a multiple of the VAE's downscale
                let w = p.width / vae.downscale * vae.downscale, h = p.height / vae.downscale * vae.downscale
                guard w > 0, h > 0 else { throw NodeError("VAE Encode: the picture is too small.") }
                parts.append(try vae.encode(pixelArray(p, width: w, height: h)))
                eval(parts)
            }
            EngineMemory.log("VAE encode")
            return NodeResult([Latent(samples: concatenated(parts, axis: 0), downscale: vae.downscale)])
        }

        r.setChoices("KSampler", input: "sampler_name", samplers, default: "res_multistep")
        r.setChoices("KSampler", input: "scheduler", schedulers, default: "simple")
        r.setChoices("KSamplerAdvanced", input: "sampler_name", samplers, default: "res_multistep")
        r.setChoices("KSamplerAdvanced", input: "scheduler", schedulers, default: "simple")
        r.setChoices("KSamplerSelect", input: "sampler_name", samplers, default: "euler")
        r.setChoices("BasicScheduler", input: "scheduler", schedulers, default: "simple")
    }

    static func sampler(_ run: NodeRun) throws -> SamplerName {
        let s = try run.string("sampler_name")
        guard let v = SamplerName(rawValue: s) else { throw NodeError("Sampler \(s) isn't available on the phone. Use one of: \(samplers.joined(separator: ", ")).") }
        return v
    }

    static func scheduler(_ run: NodeRun) throws -> Scheduler {
        let s = try run.string("scheduler")
        guard let v = Scheduler(rawValue: s), Scheduler.supported.contains(v) else {
            throw NodeError("Scheduler \(s) isn't available on the phone. Use one of: \(schedulers.joined(separator: ", ")).")
        }
        return v
    }

    static func emptyLatent(_ run: NodeRun, channels: Int, downscale: Int) throws -> Latent {
        let w = try run.int("width"), h = try run.int("height"), b = try run.int("batch_size")
        return Latent(samples: MLXArray.zeros([b, channels, h / downscale, w / downscale]), downscale: downscale)
    }

    static func sample(_ run: NodeRun, _ ks: KSampler, models: EngineModels) async throws -> Latent {
        try await sampleCore(run, ks, handle: try run.value("model", as: ModelHandle.self),
                             positive: try run.value("positive", as: Conditioning.self),
                             negative: try run.value("negative", as: Conditioning.self),
                             latent: try run.value("latent_image", as: Latent.self), sigmas: nil, models: models).0
    }

    /// Samples and returns the result and the last step's denoised prediction (SamplerCustomAdvanced's
    /// denoised_output). `sigmas` replaces the KSampler's scheduler when given.
    static func sampleCore(_ run: NodeRun, _ ks: KSampler, handle: ModelHandle, positive: Conditioning,
                           negative: Conditioning, latent latentIn: Latent, sigmas: [Float]?,
                           models: EngineModels) async throws -> (Latent, Latent?) {
        var latent = latentIn
        let format = handle.arch.latentFormat

        // comfy.sample.fix_empty_latent_channels: an empty latent of another model's shape
        // becomes an empty latent of this model's shape for the same picture size
        if latent.samples.dim(1) != format.channels || latent.downscale != format.downscale {
            guard latent.samples.abs().max().item(Float.self) == 0 else {
                throw NodeError("This latent was made for a different model (\(latent.samples.dim(1)) channels; \(handle.arch.rawValue) uses \(format.channels)).")
            }
            let s = latent.samples.shape
            let h = s[2] * latent.downscale / format.downscale, w = s[3] * latent.downscale / format.downscale
            latent = Latent(samples: MLXArray.zeros([s[0], format.channels, h, w]), downscale: format.downscale, mask: latent.mask)
        }

        let mask = latent.mask.map { latentMask($0, width: latent.samples.dim(3), height: latent.samples.dim(2)) }
        let model = try models.diffusionModel(handle)
        let lora = try models.loras(for: handle)
        let ms = handle.modelSampling
        var lastDenoised: MLXArray?
        let callback: (StepInfo) throws -> Void = { info in
            try run.checkInterrupted()
            lastDenoised = info.denoised
            EngineHooks.log("step \(info.step + 1) of \(info.total)")
            run.progress(info.step + 1, info.total, preview(info.denoised, format: format))
        }
        let cancel: (Int) throws -> Void = { _ in EngineHooks.pausePoint(); try run.checkInterrupted() }
        // The batch is sampled in lockstep like ComfyUI (one noise tensor for the whole batch);
        // the model runs one picture at a time.
        func perImage(_ x: MLXArray, _ f: (MLXArray) throws -> MLXArray) rethrows -> MLXArray {
            if x.dim(0) == 1 { return try f(x) }
            return concatenated(try (0..<x.dim(0)).map { try f(x[$0..<($0 + 1)]) }, axis: 0)
        }
        let out: MLXArray = try LoraSet.$active.withValue(lora) {
        if let z = model as? ZImageDiT {
            let pos = z.caption(positive.hidden), neg = z.caption(negative.hidden)
            return try ks.sample(latent: latent.samples, format: format, ms: ms, sigmas: sigmas, mask: mask, model: { x, t, isPos in
                try perImage(x) { try z.forward($0, timestep: t, caption: isPos ? pos : neg, afterBlock: cancel) }
            }, callback: callback)
        } else if let m = model as? MOSSImageDiT {
            // read once, seen in every step; the negative pass sees the same pictures
            let seen = try m.references(positive.refs.map { format.processIn($0) }, place: positive.refPlace, afterBlock: cancel)
            if let seen { EngineHooks.log("reference pictures read, \(seen.bytes >> 20) MB") }
            let negSeen = negative.refs.isEmpty ? nil : seen
            let pos = m.text(positive.hidden, references: seen?.place), neg = m.text(negative.hidden, references: negSeen?.place)
            return try ks.sample(latent: latent.samples, format: format, ms: ms, sigmas: sigmas, mask: mask, model: { x, t, isPos in
                let skip: Set<Int> = isPos ? [] : handle.uncondSkip?.layers(at: t / ms.multiplier) ?? []
                return try perImage(x) {
                    try m.forward($0, timestep: t, text: isPos ? pos : neg, references: isPos ? seen : negSeen, skipLayers: skip, afterBlock: cancel)
                }
            }, callback: callback)
        } else if let f = model as? Flux2DiT {
            let pos = f.text(positive.hidden), neg = f.text(negative.hidden)
            let posRefs = positive.refs.map { format.processIn($0) }, negRefs = negative.refs.map { format.processIn($0) }
            return try ks.sample(latent: latent.samples, format: format, ms: ms, sigmas: sigmas, mask: mask, model: { x, t, isPos in
                try perImage(x) {
                    try f.forward($0, timestep: t, text: isPos ? pos : neg, refs: isPos ? posRefs : negRefs, afterBlock: cancel)
                }
            }, callback: callback)
        } else {
            throw NodeError("Unknown diffusion model")
        }
        }
        let denoised = lastDenoised.map { Latent(samples: format.processOut($0.asType(.float32)), downscale: format.downscale) }
        return (Latent(samples: out, downscale: format.downscale), denoised)
    }

    /// A mask at the latent's size (torch's bilinear interpolate, as comfy.utils.reshape_mask does it).
    static func latentMask(_ m: ComfyMask, width: Int, height: Int) -> MLXArray {
        let fx = Float(m.width) / Float(width), fy = Float(m.height) / Float(height)
        func at(_ x: Int, _ y: Int) -> Float { m.values[min(m.height - 1, max(0, y)) * m.width + min(m.width - 1, max(0, x))] }
        var v = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            let sy = max(0, (Float(y) + 0.5) * fy - 0.5), y0 = Int(sy), dy = sy - Float(y0)
            for x in 0..<width {
                let sx = max(0, (Float(x) + 0.5) * fx - 0.5), x0 = Int(sx), dx = sx - Float(x0)
                let top = at(x0, y0) * (1 - dx) + at(x0 + 1, y0) * dx, low = at(x0, y0 + 1) * (1 - dx) + at(x0 + 1, y0 + 1) * dx
                v[y * width + x] = top * (1 - dy) + low * dy
            }
        }
        return MLXArray(v, [1, 1, height, width])
    }

    /// Live preview from the denoised latent (ComfyUI's Latent2RGB previewer).
    static func preview(_ denoised: MLXArray, format: LatentFormat) -> ComfyImage? {
        var x = denoised[0].asType(.float32)   // [C, h, w]
        let factors: [Float]
        if format.channels == 128 {
            let c = x.dim(0), h = x.dim(1), w = x.dim(2)
            x = x.reshaped([c / 4, 2, 2, h, w]).transposed(0, 3, 1, 4, 2).reshaped([c / 4, h * 2, w * 2])
            factors = PreviewFactors.flux2
        } else if format.channels == 16 {
            factors = PreviewFactors.flux
        } else {
            return nil
        }
        let c = x.dim(0), h = x.dim(1), w = x.dim(2)
        let m = MLXArray(factors, [c, 3])
        let bias = MLXArray([-0.0329, -0.0718, -0.0851] as [Float])
        let rgb = clip((matmul(x.reshaped([c, h * w]).T, m) + bias + 1) / 2, min: 0, max: 1)
        return ComfyImage(width: w, height: h, pixels: rgb.asArray(Float.self))
    }

    static func comfyImage(_ img: MLXArray) -> ComfyImage {
        let h = img.dim(0), w = img.dim(1)
        return ComfyImage(width: w, height: h, pixels: img.asType(.float32).asArray(Float.self))
    }

    static func pixelArray(_ p: ComfyImage, width: Int, height: Int) -> MLXArray {
        let full = MLXArray(p.pixels, [1, p.height, p.width, 3])
        if width == p.width && height == p.height { return full }
        // center crop like comfy's VAEEncode (crops (x % 8) // 2 from each side)
        let x0 = (p.width - width) / 2, y0 = (p.height - height) / 2
        return full[0..., y0..<(y0 + height), x0..<(x0 + width), 0...]
    }

    // MARK: Definitions ComfyKit doesn't bundle (from ComfyUI's nodes.py / comfy_extras)

    static func def(_ name: String, display: String, category: String, required: [(String, [Any])],
                    optional: [(String, [Any])] = [], outputs: [String], outputNames: [String]? = nil) -> [String: Any] {
        var input: [String: Any] = ["required": Dictionary(uniqueKeysWithValues: required)]
        var order: [String: Any] = ["required": required.map(\.0)]
        if !optional.isEmpty {
            input["optional"] = Dictionary(uniqueKeysWithValues: optional)
            order["optional"] = optional.map(\.0)
        }
        return ["input": input, "input_order": order, "is_input_list": false, "output": outputs,
                "output_is_list": outputs.map { _ in false }, "output_name": outputNames ?? outputs,
                "name": name, "display_name": display, "description": "", "python_module": "nodes",
                "category": category, "output_node": false, "has_intermediate_output": false, "search_aliases": []]
    }

    static let unetLoaderDef = def("UNETLoader", display: "Load Diffusion Model", category: "advanced/loaders",
        required: [("unet_name", [["__LIST__diffusion_models"]]),
                   ("weight_dtype", [["default"], ["advanced": true]])],
        outputs: ["MODEL"])

    static let upscaleModelLoaderDef = def("UpscaleModelLoader", display: "Load Upscale Model", category: "loaders",
        required: [("model_name", [["__LIST__upscale_models"]])], outputs: ["UPSCALE_MODEL"])

    static let imageUpscaleWithModelDef = def("ImageUpscaleWithModel", display: "Upscale Image (using Model)", category: "image/upscaling",
        required: [("upscale_model", ["UPSCALE_MODEL"]), ("image", ["IMAGE"])], outputs: ["IMAGE"])

    static let clipLoaderDef = def("CLIPLoader", display: "Load CLIP", category: "advanced/loaders",
        required: [("clip_name", [["__LIST__text_encoders"]]),
                   ("type", [["lumina2", "moss_image", "flux2"]])],
        optional: [("device", [["default"], ["advanced": true]])],
        outputs: ["CLIP"])

    static func emptyLatentDef(_ name: String, _ display: String, _ category: String) -> [String: Any] {
        def(name, display: display, category: category,
            required: [("width", ["INT", ["default": 1024, "min": 16, "max": 16384, "step": 16]]),
                       ("height", ["INT", ["default": 1024, "min": 16, "max": 16384, "step": 16]]),
                       ("batch_size", ["INT", ["default": 1, "min": 1, "max": 64]])],
            outputs: ["LATENT"])
    }

    static let referenceLatentDef = def("ReferenceLatent", display: "ReferenceLatent", category: "advanced/conditioning/edit_models",
        required: [("conditioning", ["CONDITIONING"])], optional: [("latent", ["LATENT"])],
        outputs: ["CONDITIONING"])

    static let referenceMethodDef = def("FluxKontextMultiReferenceLatentMethod", display: "Edit Model Reference Method", category: "advanced/conditioning/flux",
        required: [("conditioning", ["CONDITIONING"]),
                   ("reference_latents_method", [["index_timestep_zero_isolated", "index_timestep_zero_text_start"]])],
        outputs: ["CONDITIONING"])

    static let flux2SchedulerDef = def("Flux2Scheduler", display: "Flux2Scheduler", category: "sampling/custom_sampling/schedulers",
        required: [("steps", ["INT", ["default": 20, "min": 1, "max": 4096]]),
                   ("width", ["INT", ["default": 1024, "min": 16, "max": 16384, "step": 1]]),
                   ("height", ["INT", ["default": 1024, "min": 16, "max": 16384, "step": 1]])],
        outputs: ["SIGMAS"])

    static let basicSchedulerDef = def("BasicScheduler", display: "BasicScheduler", category: "sampling/custom_sampling/schedulers",
        required: [("model", ["MODEL"]), ("scheduler", [["simple"]]),
                   ("steps", ["INT", ["default": 20, "min": 1, "max": 10000]]),
                   ("denoise", ["FLOAT", ["default": 1.0, "min": 0.0, "max": 1.0, "step": 0.01]])],
        outputs: ["SIGMAS"])

    static let kSamplerSelectDef = def("KSamplerSelect", display: "KSamplerSelect", category: "sampling/custom_sampling/samplers",
        required: [("sampler_name", [["euler"]])], outputs: ["SAMPLER"])

    static let randomNoiseDef = def("RandomNoise", display: "RandomNoise", category: "sampling/custom_sampling/noise",
        required: [("noise_seed", ["INT", ["default": 0, "min": 0, "max": NSNumber(value: UInt64.max), "control_after_generate": true]])],
        outputs: ["NOISE"])

    static let disableNoiseDef = def("DisableNoise", display: "DisableNoise", category: "sampling/custom_sampling/noise",
        required: [], outputs: ["NOISE"])

    static let basicGuiderDef = def("BasicGuider", display: "BasicGuider", category: "sampling/custom_sampling/guiders",
        required: [("model", ["MODEL"]), ("conditioning", ["CONDITIONING"])], outputs: ["GUIDER"])

    static let cfgGuiderDef = def("CFGGuider", display: "CFGGuider", category: "sampling/custom_sampling/guiders",
        required: [("model", ["MODEL"]), ("positive", ["CONDITIONING"]), ("negative", ["CONDITIONING"]),
                   ("cfg", ["FLOAT", ["default": 8.0, "min": 0.0, "max": 100.0, "step": 0.1, "round": 0.01]])],
        outputs: ["GUIDER"])

    static let samplerCustomAdvancedDef = def("SamplerCustomAdvanced", display: "SamplerCustomAdvanced", category: "sampling/custom_sampling",
        required: [("noise", ["NOISE"]), ("guider", ["GUIDER"]), ("sampler", ["SAMPLER"]),
                   ("sigmas", ["SIGMAS"]), ("latent_image", ["LATENT"])],
        outputs: ["LATENT", "LATENT"], outputNames: ["output", "denoised_output"])

    static let loraLoaderModelOnlyDef = def("LoraLoaderModelOnly", display: "LoraLoaderModelOnly", category: "loaders",
        required: [("model", ["MODEL"]),
                   ("lora_name", [["__LIST__loras"]]),
                   ("strength_model", ["FLOAT", ["default": 1.0, "min": -100.0, "max": 100.0, "step": 0.01]])],
        outputs: ["MODEL"])

    static let loraLoaderDef = def("LoraLoader", display: "Load LoRA", category: "loaders",
        required: [("model", ["MODEL", ["tooltip": "The diffusion model the LoRA will be applied to."]]),
                   ("clip", ["CLIP", ["tooltip": "Passed through: the phone applies LoRAs to the diffusion model only."]]),
                   ("lora_name", [["__LIST__loras"], ["tooltip": "The name of the LoRA."]]),
                   ("strength_model", ["FLOAT", ["default": 1.0, "min": -100.0, "max": 100.0, "step": 0.01]]),
                   ("strength_clip", ["FLOAT", ["default": 1.0, "min": -100.0, "max": 100.0, "step": 0.01]])],
        outputs: ["MODEL", "CLIP"])

    static let skipLayerGuidanceDef = def("SkipLayerGuidanceDiTSimple", display: "SkipLayerGuidanceDiTSimple", category: "advanced/guidance",
        required: [("model", ["MODEL"]),
                   ("double_layers", ["STRING", ["default": ""]]),
                   ("single_layers", ["STRING", ["default": "22"]]),
                   ("start_percent", ["FLOAT", ["default": 0.0, "min": 0.0, "max": 1.0, "step": 0.001]]),
                   ("end_percent", ["FLOAT", ["default": 1.0, "min": 0.0, "max": 1.0, "step": 0.001]])],
        outputs: ["MODEL"])

    static let modelSamplingAuraFlowDef = def("ModelSamplingAuraFlow", display: "ModelSamplingAuraFlow", category: "advanced/model",
        required: [("model", ["MODEL"]),
                   ("shift", ["FLOAT", ["default": 1.73, "min": 0.0, "max": 100.0, "step": 0.01]])],
        outputs: ["MODEL"])
}

/// ComfyUI's latent_rgb_factors (latent_formats.py), rows of 3 per latent channel.
enum PreviewFactors {
    static let flux: [Float] = [-0.0346, 0.0244, 0.0681, 0.0034, 0.021, 0.0687, 0.0275, -0.0668, -0.0433, -0.0174, 0.016, 0.0617, 0.0859, 0.0721, 0.0329, 0.0004, 0.0383, 0.0115, 0.0405, 0.0861, 0.0915, -0.0236, -0.0185, -0.0259, -0.0245, 0.025, 0.118, 0.1008, 0.0755, -0.0421, -0.0515, 0.0201, 0.0011, 0.0428, -0.0012, -0.0036, 0.0817, 0.0765, 0.0749, -0.1264, -0.0522, -0.1103, -0.028, -0.0881, -0.0499, -0.1262, -0.0982, -0.0778]
    static let flux2: [Float] = [0.0058, 0.0113, 0.0073, 0.0495, 0.0443, 0.0836, -0.0099, 0.0096, 0.0644, 0.2144, 0.3009, 0.3652, 0.0166, -0.0039, -0.0054, 0.0157, 0.0103, -0.016, -0.0398, 0.0902, -0.0235, -0.0052, 0.0095, 0.0109, -0.3527, -0.2712, -0.1666, -0.0301, -0.0356, -0.018, -0.0107, 0.0078, 0.0013, 0.0746, 0.009, -0.0941, 0.0156, 0.0169, 0.007, -0.0034, -0.004, -0.0114, 0.0032, 0.0181, 0.008, -0.0939, -0.0008, 0.0186, 0.0018, 0.0043, 0.0104, 0.0284, 0.0056, -0.0127, -0.0024, -0.0022, -0.003, 0.1207, -0.0026, 0.0065, 0.0128, 0.0101, 0.0142, 0.0137, -0.0072, -0.0007, 0.0095, 0.0092, -0.0059, 0.0, -0.0077, -0.0049, -0.0465, -0.0204, -0.0312, 0.0095, 0.0012, -0.0066, 0.029, -0.0034, 0.0025, 0.022, 0.0169, -0.0048, -0.0332, -0.0457, -0.0468, -0.0085, 0.0389, 0.0609, -0.0076, 0.0003, -0.0043, -0.0111, -0.046, -0.0614]
}
