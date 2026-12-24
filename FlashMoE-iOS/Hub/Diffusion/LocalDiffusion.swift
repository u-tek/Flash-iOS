/*
 * LocalDiffusion.swift — makes Create's pictures on the phone: with a downloaded Core ML
 * Stable Diffusion model (Apple's pipeline, vendored as DiffusionKit), or with Z-Image,
 * MOSS-Image or FLUX.2 klein, which the ComfyUI engine draws (ComfyHost.picture).
 *
 * One model is loaded at a time, and loading it first frees any on-device language
 * model (they would not both fit). The pipeline runs on its own serial queue; progress
 * and step previews come back on the main actor. The first load of a model on the
 * Neural Engine takes a while (iOS prepares it for the chip once and caches that).
 */

import Foundation
import CoreML
import CoreGraphics
import UIKit
import StableDiffusion
import HubKit

/// What to make: the studio's controls.
struct DiffusionRequest {
    var prompt: String
    var negative: String = ""
    var steps: Int
    var guidance: Float
    /// nil: a random seed for each picture.
    var seed: UInt32? = nil
    var count: Int = 1
    var scheduler: Scheduler = .dpm
    /// Image to image: the picture to start from, and how much to change it (0–1).
    var start: UIImage? = nil
    var strength: Float = 0.7
    /// For the models that draw any shape (nil: the model's own square).
    var size: PictureSize? = nil
    var loras: [PictureLora] = []
    /// A small picture of the face of who's in it (MOSS-Image).
    var face: Data? = nil
    /// Show the picture forming every few steps (costs a little time per preview).
    var previews: Bool = true

    enum Scheduler: String, CaseIterable, Identifiable, Codable {
        case dpm = "DPM++ 2M", dpmKarras = "DPM++ 2M Karras", pndm = "PNDM"
        var id: String { rawValue }
    }
}

struct DiffusionResult {
    var image: UIImage
    var seed: UInt32
    var seconds: Double
}

@MainActor @Observable
final class LocalDiffusion {
    static let shared = LocalDiffusion()

    private(set) var loadedId: String?
    private(set) var status: String?
    private(set) var step = 0
    private(set) var stepCount = 0
    private(set) var preview: UIImage?
    private(set) var isBusy = false

    private let worker = DiffusionWorker()

    /// Frees the model (before a language model loads).
    func unload() {
        guard loadedId != nil else { return }
        worker.unload()
        loadedId = nil
    }

    func cancel() { worker.cancelled.set(true) }

    /// Screenshot mode: a picture part of the way there.
    func demo(step: Int, of count: Int, _ image: UIImage) {
        isBusy = true; self.step = step; stepCount = count; preview = image
    }

    /// Makes `request.count` pictures, one after another (seed, seed+1, …).
    func generate(_ model: DiffusionModel, _ request: DiffusionRequest) async throws -> [DiffusionResult] {
        guard !isBusy else { throw DiffusionError("Already making a picture.") }
        isBusy = true
        preview = nil; step = 0; stepCount = request.steps
        DiagnosticsCenter.shared.doing("drawing", "\(model.name), \(request.size?.text ?? "\(model.side)") px, \(request.steps) steps, \(max(1, request.count)) pictures\(request.start == nil ? "" : ", from a photo")\(request.loras.isEmpty ? "" : ", \(request.loras.count) LoRAs")")
        defer { isBusy = false; status = nil; DiagnosticsCenter.shared.doing("drawing", nil) }
        do { return try await make(model, request) } catch {
            if !(error is CancellationError) { DiagnosticsCenter.shared.recordError("drawing", error.localizedDescription) }
            throw error
        }
    }

    private func make(_ model: DiffusionModel, _ request: DiffusionRequest) async throws -> [DiffusionResult] {
        if let pack = model.pack { return try await draw(pack, request, size: request.size ?? PictureSize(model.side, model.side)) }

        var model = model
        model = try await DiffusionCatalog.prepare(model) { s in Task { @MainActor in LocalDiffusion.shared.status = s } }
        guard let res = model.resources else { throw DiffusionError("The model isn't ready.") }
        let dir = DiffusionCatalog.folder(model.id).appendingPathComponent(res)

        if loadedId != model.id {
            // free the language models first: both won't fit
            await OnDeviceRuntimes.unloadAll()
            let engine = HubServices.shared.engine
            if engine.state == .ready || engine.modelInfo != nil { engine.unloadModel() }
            worker.unload()
            loadedId = nil
            status = model.neuralEngine ? "Loading the model (the first time, iOS prepares it for the Neural Engine: a few minutes)…"
                                        : "Loading the model…"
            let lowMemory = model.xl || ProcessInfo.processInfo.physicalMemory < 7 << 30
            try await worker.load(dir: dir, xl: model.xl, neuralEngine: model.neuralEngine, reduceMemory: lowMemory)
            loadedId = model.id
        }

        var start: CGImage?
        if let img = request.start {
            guard model.canEdit else { throw DiffusionError("\(model.name) can only make new pictures (it has no image encoder). Try Stable Diffusion 1.5.") }
            start = img.squareCGImage(side: model.side)
        }

        var results: [DiffusionResult] = []
        let first = request.seed ?? UInt32.random(in: 0..<UInt32.max)
        worker.cancelled.set(false)
        for i in 0..<max(1, request.count) {
            let seed = first &+ UInt32(i)
            status = request.count > 1 ? "Picture \(i + 1) of \(request.count)" : nil
            step = 0
            let began = Date()
            let previewEvery = request.previews ? max(1, request.steps / 5) : 0
            let image = try await worker.run(request: request, seed: seed, start: start, xl: model.xl, side: model.side,
                                             previewEvery: previewEvery) { step, count, img in
                DiagnosticsCenter.shared.trace("drawing: step \(step) of \(count)")
                Task { @MainActor in
                    let me = LocalDiffusion.shared
                    me.step = step; me.stepCount = count
                    if let img { me.preview = UIImage(cgImage: img) }
                }
            }
            let ui = UIImage(cgImage: image)
            preview = ui
            results.append(DiffusionResult(image: ui, seed: seed, seconds: Date().timeIntervalSince(began)))
            if worker.cancelled.get() { break }
        }
        if results.isEmpty { throw CancellationError() }
        return results
    }

    /// Z-Image, MOSS-Image and FLUX.2 klein (the engine frees whatever else is loaded).
    private func draw(_ pack: ComfyPack, _ request: DiffusionRequest, size: PictureSize) async throws -> [DiffusionResult] {
        worker.cancelled.set(false)
        let start = request.start?.jpegData(compressionQuality: 0.95)
        var results: [DiffusionResult] = []
        let first = request.seed ?? UInt32.random(in: 0..<UInt32.max)
        for i in 0..<max(1, request.count) {
            let seed = first &+ UInt32(i)
            status = request.count > 1 ? "Picture \(i + 1) of \(request.count)" : nil
            step = 0
            let began = Date()
            let ask = ComfyPicture(prompt: PictureLoras.prompt(request.prompt, with: request.loras), negative: request.negative.isEmpty ? nil : request.negative,
                                   size: size.name, steps: request.steps, guidance: Double(request.guidance),
                                   seed: Int(seed), start: start, strength: Double(request.strength), keepsShape: false,
                                   loras: request.loras.map { .init(file: $0.file, strength: $0.strength) }, face: request.face)
            do {
                let data = try await ComfyHost.shared.picture(pack, ask, stop: { self.worker.cancelled.get() },
                    onStep: { step, count in self.step = step; self.stepCount = count },
                    onPreview: { picture in if request.previews { self.preview = UIImage(cgImage: picture) } })
                guard let image = UIImage(data: data) else { throw DiffusionError("\(pack.name) returned no picture.") }
                preview = image
                results.append(DiffusionResult(image: image, seed: seed, seconds: Date().timeIntervalSince(began)))
            } catch is CancellationError {
                break
            }
        }
        if results.isEmpty { throw CancellationError() }   // the ones already finished are kept
        return results
    }
}

/// Thread-safe flag.
final class AtomicFlag: @unchecked Sendable {
    private var value = false
    private let lock = NSLock()
    func set(_ v: Bool) { lock.lock(); value = v; lock.unlock() }
    func get() -> Bool { lock.lock(); defer { lock.unlock() }; return value }
}

/// Owns the pipeline; everything runs on one serial queue.
final class DiffusionWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "hub.diffusion", qos: .userInitiated)
    private var pipeline: (any StableDiffusionPipelineProtocol)?
    let cancelled = AtomicFlag()

    func unload() {
        queue.async { [self] in
            pipeline?.unloadResources()
            pipeline = nil
        }
    }

    func load(dir: URL, xl: Bool, neuralEngine: Bool, reduceMemory: Bool) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do {
                    let config = MLModelConfiguration()
                    config.computeUnits = neuralEngine ? .cpuAndNeuralEngine : .cpuAndGPU
                    let p: any StableDiffusionPipelineProtocol
                    if xl {
                        p = try StableDiffusionXLPipeline(resourcesAt: dir, configuration: config, reduceMemory: reduceMemory)
                    } else {
                        p = try StableDiffusionPipeline(resourcesAt: dir, controlNet: [], configuration: config,
                                                        disableSafety: true, reduceMemory: reduceMemory)
                    }
                    try p.loadResources()
                    pipeline = p
                    c.resume()
                } catch {
                    c.resume(throwing: error)
                }
            }
        }
    }

    func run(request: DiffusionRequest, seed: UInt32, start: CGImage?, xl: Bool, side: Int, previewEvery: Int,
             progress: @escaping @Sendable (Int, Int, CGImage?) -> Void) async throws -> CGImage {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<CGImage, Error>) in
            queue.async { [self] in
                guard let pipeline else { c.resume(throwing: DiffusionError("The model isn't loaded.")); return }
                var config = PipelineConfiguration(prompt: request.prompt)
                config.negativePrompt = request.negative
                config.stepCount = request.steps
                config.guidanceScale = request.guidance
                config.seed = seed
                config.imageCount = 1
                config.disableSafety = true
                switch request.scheduler {
                case .dpm: config.schedulerType = .dpmSolverMultistepScheduler
                case .dpmKarras:
                    config.schedulerType = .dpmSolverMultistepScheduler
                    config.schedulerTimestepSpacing = .karras
                case .pndm: config.schedulerType = .pndmScheduler
                }
                if let start {
                    config.startingImage = start
                    config.strength = request.strength
                }
                if xl {
                    // SDXL's VAE scale, and the size it should think it is drawing
                    config.encoderScaleFactor = 0.13025
                    config.decoderScaleFactor = 0.13025
                    config.originalSize = Float32(side)
                    config.targetSize = Float32(side)
                    if request.scheduler == .dpm { config.schedulerTimestepSpacing = .karras }
                }
                do {
                    let images = try pipeline.generateImages(configuration: config) { p in
                        var img: CGImage?
                        if previewEvery > 0, p.step > 0, p.step < p.stepCount - 1, p.step % previewEvery == 0 {
                            img = p.currentImages.first ?? nil
                        }
                        progress(p.step + 1, p.stepCount, img)
                        return !self.cancelled.get()
                    }
                    if self.cancelled.get() { c.resume(throwing: CancellationError()); return }
                    guard let first = images.first, let image = first else {
                        c.resume(throwing: DiffusionError("The model returned no picture."))
                        return
                    }
                    c.resume(returning: image)
                } catch {
                    c.resume(throwing: error)
                }
            }
        }
    }
}

extension UIImage {
    /// Centre-cropped to a square of `side` pixels, for image to image.
    func squareCGImage(side: Int) -> CGImage? {
        let s = CGFloat(side)
        let scale = max(s / size.width, s / size.height)
        let w = size.width * scale, h = size.height * scale
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let img = UIGraphicsImageRenderer(size: CGSize(width: s, height: s), format: format).image { _ in
            draw(in: CGRect(x: (s - w) / 2, y: (s - h) / 2, width: w, height: h))
        }
        return img.cgImage
    }
}
