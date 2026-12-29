/*
 * LocalDiffusion.swift — makes Create's and the companions' pictures on the phone, with
 * Z-Image, MOSS-Image or FLUX.2 klein, which the ComfyUI engine draws (ComfyHost.picture).
 * That frees any language model first: they would not both fit. Tells how far a picture is.
 */

import UIKit
import Observation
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
    /// Image to image: the picture to start from, and how much to change it (0–1).
    var start: UIImage? = nil
    var strength: Float = 0.7
    var size: PictureSize
    var loras: [PictureLora] = []
    /// A small picture of the face of who's in it (MOSS-Image).
    var face: Data? = nil
    /// Show the picture forming every few steps (costs a little time per preview).
    var previews: Bool = true
}

struct DiffusionResult {
    var image: UIImage
    var seed: UInt32
    var seconds: Double
}

@MainActor @Observable
final class LocalDiffusion {
    static let shared = LocalDiffusion()

    private(set) var step = 0
    private(set) var stepCount = 0
    private(set) var preview: UIImage?
    private(set) var isBusy = false

    private let cancelled = AtomicFlag()

    func cancel() { cancelled.set(true) }

    /// Makes `request.count` pictures, one after another (seed, seed+1, …).
    func generate(_ pack: ComfyPack, _ request: DiffusionRequest) async throws -> [DiffusionResult] {
        guard !isBusy else { throw DiffusionError("Already making a picture.") }
        isBusy = true
        preview = nil; step = 0; stepCount = request.steps
        DiagnosticsCenter.shared.doing("drawing", "\(pack.name), \(request.size.text) px, \(request.steps) steps, \(max(1, request.count)) pictures\(request.start == nil ? "" : ", from a photo")\(request.loras.isEmpty ? "" : ", \(request.loras.count) LoRAs")")
        defer { isBusy = false; DiagnosticsCenter.shared.doing("drawing", nil) }
        do { return try await draw(pack, request) } catch {
            if !(error is CancellationError) { DiagnosticsCenter.shared.recordError("drawing", error.localizedDescription) }
            throw error
        }
    }

    /// The engine frees whatever else is loaded.
    private func draw(_ pack: ComfyPack, _ request: DiffusionRequest) async throws -> [DiffusionResult] {
        cancelled.set(false)
        let start = request.start?.jpegData(compressionQuality: 0.95)
        var results: [DiffusionResult] = []
        let first = request.seed ?? UInt32.random(in: 0..<UInt32.max)
        for i in 0..<max(1, request.count) {
            let seed = first &+ UInt32(i)
            step = 0
            let began = Date()
            let ask = ComfyPicture(prompt: PictureLoras.prompt(request.prompt, with: request.loras), negative: request.negative.isEmpty ? nil : request.negative,
                                   size: request.size.name, steps: request.steps, guidance: Double(request.guidance),
                                   seed: Int(seed), start: start, strength: Double(request.strength), keepsShape: false,
                                   loras: request.loras.map { .init(file: $0.file, strength: $0.strength) }, face: request.face)
            do {
                let data = try await ComfyHost.shared.picture(pack, ask, stop: { self.cancelled.get() },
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
