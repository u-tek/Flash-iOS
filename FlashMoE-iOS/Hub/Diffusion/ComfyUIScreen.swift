// ComfyUIScreen — the real ComfyUI web app, on the phone. ComfyKit serves it from
// inside the app (127.0.0.1 only) and ComfyEngine runs its nodes with MLX on the GPU:
// Z-Image Turbo, FLUX.2 klein and MOSS-Image, 4-bit. Models come as packs (diffusion model, text
// encoder, VAE); Create, the chats' image tool and ComfyUI itself all draw with them.

import SwiftUI
import UIKit
import WebKit
import os
import ComfyKit
import ComfyEngine
import LocalEngines
import HubKit
import Forge

// MARK: - Model packs

struct ComfyPack: Identifiable, Sendable {
    struct Source: Sendable { let repo: String; let remote: String; let local: String }
    let id: String
    let name: String
    let note: String
    /// Its usual steps and guidance (CFG).
    let steps: Int
    let guidance: Double
    /// Takes guidance and a list of things to leave out (the others are distilled: they don't).
    var guided = false
    /// Changes a picture by following the prompt, rather than redrawing part of it.
    var followsEdits = false
    var minRAMGB = 7.0
    /// The 4-bit diffusion model's shards (GitHub release assets) and their sizes.
    let shards: [(String, UInt64)]
    /// Text encoder and VAE files, from Hugging Face.
    let sources: [Source]
    /// Lets it draw in a few steps without guidance. Part of the download; a phone that has the
    /// pack from before it fetches it later (DownloadManager.fetchAdditions).
    var quick: Quick? = nil
    /// Lets it draw someone from a picture of their face, in a new place. Fetched like `quick`.
    var people: AddOn? = nil
    let approxBytes: UInt64

    struct AddOn: Sendable {
        /// A LoRA on Hugging Face, kept in the pack's loras/.
        let repo: String; let remote: String; let bytes: UInt64
        var file: String { (remote as NSString).lastPathComponent }
        var asFile: RepoFile { RepoFile(filename: "loras/\(file)", sizeBytes: bytes, url: "https://huggingface.co/\(repo)/resolve/main/\(remote)") }
    }
    /// Its LoRAs that come after the pack itself.
    var addOns: [RepoFile] { [quick?.asFile, people?.asFile].compactMap { $0 } }
    var drawsPeople: Bool { people.map { FileManager.default.fileExists(atPath: folder.appendingPathComponent("loras/\($0.file)").path) } ?? false }

    struct Quick: Sendable {
        /// A LoRA among the release assets, kept in the pack's loras/.
        let file: String; let bytes: UInt64; let steps: Int
        var asFile: RepoFile { RepoFile(filename: "loras/\(file)", sizeBytes: bytes, url: "\(ComfyPacks.releaseBase)/\(file)") }
    }
    var isQuick: Bool { quick.map { FileManager.default.fileExists(atPath: folder.appendingPathComponent("loras/\($0.file)").path) } ?? false }
    /// What it draws with when nothing else is asked for.
    var usual: (steps: Int, guidance: Double, guided: Bool) {
        if let quick, isQuick { return (quick.steps, 1, false) }
        return (steps, guidance, guided)
    }

    var sizeText: String { ByteCountFormatter.string(fromByteCount: Int64(approxBytes), countStyle: .file) }
    var folder: URL { ComfyPacks.docs.appendingPathComponent(id) }
}

enum ComfyPacks {
    static let releaseBase = "https://github.com/u-tek/Flash-iOS/releases/download/models-comfy-4bit"
    static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    static let all: [ComfyPack] = [
        ComfyPack(id: "comfy-zimage-turbo", name: "Z-Image Turbo",
                  note: "6B, 8 steps. Photoreal, good with text in pictures. Needs about 4.5 GB of memory.",
                  steps: 8, guidance: 1,
                  shards: [("z_image_turbo_mlx_4bit-00001-of-00002.safetensors", 1_896_411_624),
                           ("z_image_turbo_mlx_4bit-00002-of-00002.safetensors", 1_765_196_160)],
                  sources: [
                    .init(repo: "mlx-community/Qwen3-4B-4bit", remote: "model.safetensors", local: "text_encoders/qwen_3_4b_mlx_4bit.safetensors"),
                    .init(repo: "mlx-community/Qwen3-4B-4bit", remote: "config.json", local: "text_encoders/qwen_3_4b_mlx_4bit/config.json"),
                    .init(repo: "mlx-community/Qwen3-4B-4bit", remote: "tokenizer.json", local: "text_encoders/qwen_3_4b_mlx_4bit/tokenizer.json"),
                    .init(repo: "mlx-community/Qwen3-4B-4bit", remote: "tokenizer_config.json", local: "text_encoders/qwen_3_4b_mlx_4bit/tokenizer_config.json"),
                    .init(repo: "Comfy-Org/Z-Image-Turbo", remote: "split_files/vae/ae.safetensors", local: "vae/z_image_ae.safetensors"),
                  ],
                  approxBytes: 6_290_000_000),
        ComfyPack(id: "comfy-flux2-klein", name: "FLUX.2 klein 4B",
                  note: "4B, 4 steps: the fastest. Also edits photos you send in chat. Needs about 4 GB of memory.",
                  steps: 4, guidance: 1, followsEdits: true,
                  shards: [("flux2_klein_4b_mlx_4bit-00001-of-00002.safetensors", 1_853_069_408),
                           ("flux2_klein_4b_mlx_4bit-00002-of-00002.safetensors", 607_332_136)],
                  sources: [
                    .init(repo: "mlx-community/Qwen3-4B-4bit", remote: "model.safetensors", local: "text_encoders/qwen_3_4b_mlx_4bit.safetensors"),
                    .init(repo: "mlx-community/Qwen3-4B-4bit", remote: "config.json", local: "text_encoders/qwen_3_4b_mlx_4bit/config.json"),
                    .init(repo: "mlx-community/Qwen3-4B-4bit", remote: "tokenizer.json", local: "text_encoders/qwen_3_4b_mlx_4bit/tokenizer.json"),
                    .init(repo: "mlx-community/Qwen3-4B-4bit", remote: "tokenizer_config.json", local: "text_encoders/qwen_3_4b_mlx_4bit/tokenizer_config.json"),
                    .init(repo: "Comfy-Org/Flux-2-Klein-4B", remote: "split_files/vae/flux2-vae.safetensors", local: "vae/flux2_vae.safetensors"),
                  ],
                  approxBytes: 5_060_000_000),
        ComfyPack(id: "comfy-moss-image", name: "MOSS-Image",
                  note: "5B with a Qwen3.5-9B text encoder: follows long prompts closely. Needs about 4.5 GB of memory.",
                  steps: 28, guidance: 3, guided: true,
                  shards: [("moss_image_sft_mlx_4bit-00001-of-00002.safetensors", 1_896_329_288),
                           ("moss_image_sft_mlx_4bit-00002-of-00002.safetensors", 1_105_539_832)],
                  sources: [
                    .init(repo: "mlx-community/Qwen3.5-9B-4bit", remote: "model-00001-of-00002.safetensors", local: "text_encoders/qwen35_9b_mlx_4bit-00001-of-00002.safetensors"),
                    .init(repo: "mlx-community/Qwen3.5-9B-4bit", remote: "model-00002-of-00002.safetensors", local: "text_encoders/qwen35_9b_mlx_4bit-00002-of-00002.safetensors"),
                    .init(repo: "mlx-community/Qwen3.5-9B-4bit", remote: "config.json", local: "text_encoders/qwen35_9b_mlx_4bit/config.json"),
                    .init(repo: "mlx-community/Qwen3.5-9B-4bit", remote: "tokenizer.json", local: "text_encoders/qwen35_9b_mlx_4bit/tokenizer.json"),
                    .init(repo: "mlx-community/Qwen3.5-9B-4bit", remote: "tokenizer_config.json", local: "text_encoders/qwen35_9b_mlx_4bit/tokenizer_config.json"),
                    .init(repo: "Comfy-Org/MOSS-Image", remote: "vae/flux2-vae.safetensors", local: "vae/flux2_vae.safetensors"),
                  ],
                  // akhaliq/MOSS-Image-SFT-4-steps (Apache 2.0)
                  quick: .init(file: "moss_image_sft_4step_lora_bf16-00001-of-00001.safetensors", bytes: 594_634_336, steps: 4),
                  // Moss-Image-Edit, rank 64
                  people: .init(repo: "Comfy-Org/MOSS-Image", remote: "loras/moss_image_edit_lora_rank_64_bf16.safetensors", bytes: 297_382_216),
                  approxBytes: 10_200_000_000),
    ]

    static func isInstalled(_ p: ComfyPack) -> Bool { LocalModelMarker.read(p.folder.path) != nil }
    static func pack(_ id: String) -> ComfyPack? { all.first { $0.id == id } }
    /// The one that changes pictures when it's asked to.
    static var klein: ComfyPack? { all.first(where: \.followsEdits) }
    static var moss: ComfyPack? { pack("comfy-moss-image") }
    /// The order lists show them in.
    static let listed: [ComfyPack] = ["comfy-zimage-turbo", "comfy-moss-image", "comfy-flux2-klein"]
        .compactMap { id in all.first { $0.id == id } }

    /// The pack's standard text-to-picture workflow (as in ComfyUI's templates), for Create
    /// and chats. The picture comes from node "10".
    /// With `start` (a picture in ComfyUI's input folder) it changes that picture instead
    /// (image to image: the picture is encoded and `strength` of it is redrawn).
    static func workflow(_ p: ComfyPack, prompt: String, width: Int, height: Int, seed: Int,
                         start: String? = nil, strength: Double = 0.6, negative leaveOut: String? = nil,
                         steps: Int? = nil, guidance: Double? = nil, loras: [ComfyPicture.Lora] = [],
                         face: String? = nil) -> ComfyPrompt {
        if p.id == "comfy-flux2-klein" {
            return adding(loras, to: kleinWorkflow(p, prompt: prompt, width: width, height: height, seed: seed, start: start, steps: steps))
        }
        let moss = p.id == "comfy-moss-image"
        let unet = p.shards[0].0
        let usual = p.usual
        let cfg = usual.guided ? (guidance ?? usual.guidance) : usual.guidance
        let loras = (p.isQuick ? [ComfyPicture.Lora(file: p.quick?.file ?? "", strength: 1)] : [])
            + (face == nil ? [] : [ComfyPicture.Lora(file: p.people?.file ?? "", strength: 1)]) + loras
        let clip = moss ? "qwen35_9b_mlx_4bit-00001-of-00002.safetensors" : "qwen_3_4b_mlx_4bit.safetensors"
        let negative: [String: Any] = usual.guided
            ? ["class_type": "CLIPTextEncode", "inputs": ["clip": ["3", 0], "text": leaveOut ?? "nsfw, worst quality, bad anatomy, watermark, jpeg artifact"]]
            : ["class_type": "ConditioningZeroOut", "inputs": ["conditioning": ["4", 0]]]
        var flow: ComfyPrompt = [
            "1": ["class_type": "UNETLoader", "inputs": ["unet_name": unet, "weight_dtype": "default"]],
            "2": ["class_type": "ModelSamplingAuraFlow", "inputs": ["model": ["1", 0], "shift": moss ? 5.0 : 3.0]],
            "3": ["class_type": "CLIPLoader", "inputs": ["clip_name": clip, "type": moss ? "moss_image" : "lumina2", "device": "default"]],
            "4": ["class_type": "CLIPTextEncode", "inputs": ["clip": ["3", 0], "text": prompt]],
            "5": negative,
            "6": ["class_type": moss ? "EmptyFlux2LatentImage" : "EmptySD3LatentImage",
                  "inputs": ["width": width, "height": height, "batch_size": 1]],
            "7": ["class_type": "KSampler",
                  "inputs": ["model": ["2", 0], "seed": seed, "steps": steps ?? usual.steps, "cfg": cfg,
                             "sampler_name": moss ? "euler" : "res_multistep", "scheduler": "simple",
                             "positive": ["4", 0], "negative": ["5", 0], "latent_image": ["6", 0], "denoise": 1.0]],
            "8": ["class_type": "VAELoader", "inputs": ["vae_name": moss ? "flux2_vae.safetensors" : "z_image_ae.safetensors"]],
            "9": ["class_type": "VAEDecode", "inputs": ["samples": ["7", 0], "vae": ["8", 0]]],
            "10": ["class_type": "SaveImage", "inputs": ["images": ["9", 0], "filename_prefix": "chat/\(p.id)"]],
        ]
        func sampler(_ key: String, _ value: Any) {
            guard var k = flow["7"] as? [String: Any], var inputs = k["inputs"] as? [String: Any] else { return }
            inputs[key] = value
            k["inputs"] = inputs
            flow["7"] = k
        }
        if moss, usual.guided {
            // its makers leave layer 22 out of the guidance pass: without that, details fall apart
            flow["12"] = ["class_type": "SkipLayerGuidanceDiTSimple",
                          "inputs": ["model": ["2", 0], "double_layers": "", "single_layers": "22", "start_percent": 0.0, "end_percent": 1.0]]
            sampler("model", ["12", 0] as [Any])
        }
        if let start {
            flow["11"] = ["class_type": "LoadImage", "inputs": ["image": start]]
            flow["6"] = ["class_type": "VAEEncode", "inputs": ["pixels": ["11", 0], "vae": ["8", 0]]]
            sampler("denoise", strength)
        }
        if let face {
            // someone's face, seen by both passes; the picture itself is drawn from nothing
            flow["13"] = ["class_type": "LoadImage", "inputs": ["image": face]]
            flow["14"] = ["class_type": "VAEEncode", "inputs": ["pixels": ["13", 0], "vae": ["8", 0]]]
            for (from, latent, method, input) in [("4", "15", "16", "positive"), ("5", "17", "18", "negative")] {
                flow[latent] = ["class_type": "ReferenceLatent", "inputs": ["conditioning": [from, 0], "latent": ["14", 0]]]
                flow[method] = ["class_type": "FluxKontextMultiReferenceLatentMethod",
                                "inputs": ["conditioning": [latent, 0], "reference_latents_method": "index_timestep_zero_text_start"]]
                sampler(input, [method, 0] as [Any])
            }
        }
        return adding(loras, to: flow)
    }

    /// Puts LoRAs between the model (node "1") and whatever uses it, one after another.
    static func adding(_ loras: [ComfyPicture.Lora], to flow: ComfyPrompt) -> ComfyPrompt {
        guard !loras.isEmpty else { return flow }
        var out = flow
        for (id, node) in flow {
            guard var n = node as? [String: Any], var inputs = n["inputs"] as? [String: Any],
                  (inputs["model"] as? [Any])?.first as? String == "1" else { continue }
            inputs["model"] = ["\(100 + loras.count - 1)", 0] as [Any]
            n["inputs"] = inputs
            out[id] = n
        }
        for (i, l) in loras.enumerated() {
            out["\(100 + i)"] = ["class_type": "LoraLoaderModelOnly",
                                 "inputs": ["model": [i == 0 ? "1" : "\(100 + i - 1)", 0] as [Any], "lora_name": l.file, "strength_model": l.strength]]
        }
        return out
    }

    /// FLUX.2 klein as in ComfyUI's templates: 4 steps of SamplerCustomAdvanced with the
    /// Flux2Scheduler, no CFG. With `start` it's an edit: the picture goes in as a
    /// ReferenceLatent, and the prompt says what to change.
    static func kleinWorkflow(_ p: ComfyPack, prompt: String, width: Int, height: Int, seed: Int,
                              start: String?, steps: Int? = nil) -> ComfyPrompt {
        KleinFlow.prompt(prompt, unet: p.shards[0].0, width: width, height: height, seed: seed, steps: steps ?? p.steps,
                         reference: start, saveAs: "chat/\(p.id)")
    }

    /// "1024x768" → a size the models take, with no more pixels than 1024×1024; 768×768 by
    /// default, which fits the phone's memory with room to spare.
    static func size(_ text: String?) -> PictureSize {
        text.flatMap { PictureSize($0) }.map { PictureSize.allowed($0) } ?? PictureSize(768, 768)
    }

    /// Folders ComfyUI lists models from, besides its own models/ folder.
    static func installedRoots() -> [URL] {
        all.filter(isInstalled).map(\.folder) + PictureLoras.folders() + [Bundle.main.bundleURL.appendingPathComponent("PictureAddOns", isDirectory: true)]
    }

    /// The download: every file of the pack, each from its own URL.
    static func entry(for p: ComfyPack) async throws -> CatalogEntry {
        var files = p.shards.map { RepoFile(filename: "diffusion_models/\($0.0)", sizeBytes: $0.1, url: "\(releaseBase)/\($0.0)") }
        var listings: [String: [RepoFile]] = [:]
        for s in p.sources {
            if listings[s.repo] == nil { listings[s.repo] = try await HuggingFace.files(s.repo) }
            guard let f = listings[s.repo]?.first(where: { $0.filename == s.remote }) else {
                throw DiffusionError("\(s.remote) isn't in \(s.repo) any more.")
            }
            files.append(RepoFile(filename: s.local, sizeBytes: f.sizeBytes, url: "https://huggingface.co/\(s.repo)/resolve/main/\(s.remote)"))
        }
        files += p.addOns
        return CatalogEntry(id: p.id, displayName: p.name, repoId: "comfy/\(p.id)", description: p.note,
                            totalSizeBytes: files.reduce(0) { $0 + $1.sizeBytes }, quantization: "MLX 4-bit",
                            expertLayers: 0, files: files, runtime: "comfy-pack")
    }
}

extension ComfyPack {
    /// The pack as one of Create's models.
    var model: DiffusionModel {
        DiffusionModel(id: id, name: name, repo: "", path: "", layout: .compiled, bytes: approxBytes, xl: false,
                       steps: usual.steps, guidance: Float(usual.guidance), neuralEngine: false, minRAMGB: minRAMGB,
                       side: 768, canEdit: true)
    }
}

// MARK: - The in-app server

/// What to draw with a pack; anything left out is the pack's own default.
struct ComfyPicture {
    var prompt: String
    var negative: String? = nil
    /// "1024x768"
    var size: String? = nil
    var steps: Int? = nil
    var guidance: Double? = nil
    var seed: Int? = nil
    /// The picture to change (any format), and how much of it to redraw.
    var start: Data? = nil
    var strength = 0.6
    /// The result has the start picture's shape, at about `size` (else exactly `size`).
    var keepsShape = true
    var loras: [Lora] = []
    /// A small square PNG of someone's face: the picture is of them. Only for packs that draw people.
    var face: Data? = nil

    struct Lora: Equatable { var file: String; var strength: Double }
}

extension OnDeviceRuntimes {
    /// Frees everything but the picture engine's own models: they're kept from one picture
    /// to the next, and swap among themselves.
    static func makeRoomForPictures() async {
        await WorkAhead.shared.giveWay()
        await SongMaker.shared.giveWay()
        LocalDiffusion.shared.unload()
        await MLXRunner.shared.unload()
        await LlamaRunner.shared.unload()
        await ForgeRunner.shared.unload()
        let engine = HubServices.shared.engine
        if engine.state == .ready || engine.modelInfo != nil { engine.unloadModel() }
    }
}

@MainActor
final class ComfyHost {
    static let shared = ComfyHost()
    private var server: ComfyServer?
    /// Who wants to know how each of the app's own pictures is coming along, by prompt id.
    private var followers: [String: Follower] = [:]
    private struct Follower {
        var step: @MainActor (Int, Int) -> Void
        var preview: @MainActor (CGImage) -> Void
    }

    static var dataRoot: URL { ComfyPacks.docs.appendingPathComponent("ComfyUI") }

    /// Starts the server (once), or restarts it if iOS closed its socket while the app
    /// was in the background. Returns the page to load.
    func ensureRunning() async throws -> URL {
        if let s = server {
            if await Self.responds(s.url) { return s.url }
            s.stop()
            server = nil
        }
        guard let web = Bundle.main.url(forResource: "ComfyUIWeb", withExtension: nil) else {
            throw DiffusionError("This build doesn't include the ComfyUI web app.")
        }
        let s = ComfyServer(frontend: web, dataRoot: Self.dataRoot)
        s.files.extraModelRoots = { ComfyPacks.installedRoots() }
        s.deviceName = "iPhone GPU (MLX)"
        s.freeMemory = { Int64(MemoryRoom.free) }
        s.onFree = { EngineModels.shared.unloadAll() }
        // follow runs: keep the phone awake, show progress in the system, keep going in the background
        s.onEvent = { event, data in
            let value = (data["value"] as? Int) ?? 0, max = (data["max"] as? Int) ?? 0
            let finished = (event == "executing" && data["node"] is NSNull)
                || event == "execution_error" || event == "execution_interrupted"
            let id = data["prompt_id"] as? String
            DispatchQueue.main.async {
                if event == "progress", max > 0, let id {
                    MainActor.assumeIsolated { ComfyHost.shared.tell(id, step: value, of: max) }
                }
                switch event {
                case "execution_start": BackgroundWork.shared.begin("comfy", title: "Making a picture")
                case "progress" where max > 0: BackgroundWork.shared.progress(Double(value) / Double(max), subtitle: "Step \(value) of \(max)")
                default: if finished { BackgroundWork.shared.end("comfy", success: event == "executing") }
                }
            }
        }
        s.onPreview = { id, picture in
            guard let cg = ImageCodec.cgImage(picture) else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { ComfyHost.shared.tell(id, picture: cg) }
            }
        }
        EngineNodes.register(on: s.registry)
        // second copies of the app's own pictures, from before they were cleaned up as they're made
        try? FileManager.default.removeItem(at: Self.dataRoot.appendingPathComponent("output/chat"))
        do { _ = try s.start(host: "127.0.0.1", port: 8188) } catch { _ = try s.start(host: "127.0.0.1", port: 0) }
        server = s
        return s.url
    }

    private func tell(_ id: String, step: Int, of count: Int) { followers[id]?.step(step, count) }
    private func tell(_ id: String, picture: CGImage) { followers[id]?.preview(picture) }

    /// One picture from an installed pack, for the chats' image tool.
    func picture(_ pack: ComfyPack, prompt: String, size: String?, start: Data? = nil) async throws -> Data {
        try await picture(pack, ComfyPicture(prompt: prompt, size: size, start: start))
    }

    /// One picture from an installed pack: runs the pack's workflow on the in-app server, so
    /// ComfyUI's queue, progress and background handling all apply. `stop` is asked while it
    /// runs; saying yes ends the run with a CancellationError.
    func picture(_ pack: ComfyPack, _ ask: ComfyPicture, stop: @MainActor () -> Bool = { false },
                 onStep: @escaping @MainActor (Int, Int) -> Void = { _, _ in },
                 onPreview: @escaping @MainActor (CGImage) -> Void = { _ in }) async throws -> Data {
        var size = ComfyPacks.size(ask.size)
        var startName: String?, files: [String: Data] = [:]
        if let start = ask.start {
            // the picture to change, at a size the model takes, into ComfyUI's input folder
            guard let img = UIImage(data: start), img.size.width > 0, img.size.height > 0 else {
                throw DiffusionError("That picture couldn't be read.")
            }
            let side = ask.size == nil ? 896 : Int(Double(size.width * size.height).squareRoot())
            let own = PictureSize.fitting(width: img.size.width, height: img.size.height, side: side)
            if ask.keepsShape { size = own }
            // a model that follows edits looks at the whole picture; the others draw over it
            let png = pack.followsEdits ? img.filling(own) : img.filling(size)
            let name = "chat-\(UUID().uuidString).png"
            guard let png else { throw DiffusionError("That picture couldn't be read.") }
            files[name] = png
            startName = name
        }
        var faceName: String?
        if let face = ask.face {
            guard pack.drawsPeople else { throw DiffusionError("\(pack.name) is still getting what it needs for this. Try again in a few minutes.") }
            let name = "face-\(UUID().uuidString).png"
            files[name] = face
            faceName = name
        }
        let flow = ComfyPacks.workflow(pack, prompt: ask.prompt, width: size.width, height: size.height,
                                       seed: ask.seed ?? Int.random(in: 0..<1_000_000_000), start: startName,
                                       strength: ask.strength, negative: ask.negative, steps: ask.steps, guidance: ask.guidance,
                                       loras: ask.loras, face: faceName)
        return try await run(flow, with: pack, files: files, stop: stop, onStep: onStep, onPreview: onPreview)
    }

    /// Part of a picture, redrawn by FLUX.2 klein from what `seen` shows: what the model drew.
    func redraw(_ part: PictureRedraw, seen: ComfyImage, prompt: String, lora: (file: String, strength: Double)? = nil, seed: Int? = nil,
                onStep: @escaping @MainActor (Int, Int) -> Void = { _, _ in },
                onPreview: @escaping @MainActor (CGImage) -> Void = { _ in }) async throws -> Data {
        guard let klein = ComfyPacks.klein else { throw DiffusionError("The picture engine didn't start.") }
        let tag = UUID().uuidString
        let files = await Task.detached(priority: .userInitiated) {
            ["seen-\(tag).png": ImageCodec.png(seen), "start-\(tag).png": ImageCodec.png(part.start), "mask-\(tag).png": PictureEdit.maskFile(part.mask)]
        }.value
        let flow = KleinFlow.prompt(prompt, unet: klein.shards[0].0, width: part.width, height: part.height, seed: seed ?? Int.random(in: 0..<1_000_000_000),
                                    steps: klein.steps, reference: "seen-\(tag).png", start: "start-\(tag).png", mask: "mask-\(tag).png", lora: lora, saveAs: "chat/\(klein.id)")
        return try await run(flow, with: klein, files: files, onStep: onStep, onPreview: onPreview)
    }

    /// Runs a workflow of the app's own on the in-app server and returns the picture it saves.
    /// `files` are in ComfyUI's input folder while it runs.
    private func run(_ flow: ComfyPrompt, with pack: ComfyPack, files: [String: Data], stop: @MainActor () -> Bool = { false },
                     onStep: @escaping @MainActor (Int, Int) -> Void, onPreview: @escaping @MainActor (CGImage) -> Void) async throws -> Data {
        guard ComfyPacks.isInstalled(pack) else {
            throw DiffusionError("\(pack.name) isn't on this phone any more. Download it again in Create.")
        }
        // a language model on the phone and an image model won't both fit
        await OnDeviceRuntimes.makeRoomForPictures()

        _ = try await ensureRunning()
        guard let s = server else { throw DiffusionError("The picture engine didn't start.") }
        try FileManager.default.createDirectory(at: s.files.input, withIntermediateDirectories: true)
        defer { for name in files.keys { try? FileManager.default.removeItem(at: s.files.input.appendingPathComponent(name)) } }
        for (name, data) in files { try data.write(to: s.files.input.appendingPathComponent(name)) }
        if Task.isCancelled || stop() { throw CancellationError() }
        let id: String
        switch s.enqueue(prompt: flow) {
        case .success(let i): id = i
        case .failure(let e): throw DiffusionError("The picture engine refused the request: \(e.localizedDescription)")
        }
        followers[id] = Follower(step: onStep, preview: onPreview)
        defer { followers[id] = nil }
        var item: [String: Any]?
        while item == nil {
            if Task.isCancelled || stop() { s.cancel(id); throw CancellationError() }
            try? await Task.sleep(for: .milliseconds(250))
            item = s.historyItem(id)
        }
        let status = item?["status"] as? [String: Any]
        guard (status?["status_str"] as? String) == "success" else {
            throw DiffusionError("\(pack.name) couldn't make the picture: \(Self.failure(status))")
        }
        let outputs = item?["outputs"] as? [String: Any]
        guard let img = ((outputs?["10"] as? [String: Any])?["images"] as? [[String: Any]])?.first,
              let name = img["filename"] as? String else { throw DiffusionError("\(pack.name) returned no picture.") }
        var file = Self.dataRoot.appendingPathComponent("output")
        if let sub = img["subfolder"] as? String, !sub.isEmpty { file.appendPathComponent(sub) }
        file.appendPathComponent(name)
        defer { try? FileManager.default.removeItem(at: file) }   // the app keeps its own copy
        return try Data(contentsOf: file)
    }

    /// The error ComfyUI recorded for a failed run, in a sentence.
    private static func failure(_ status: [String: Any]?) -> String {
        for m in (status?["messages"] as? [[Any]]) ?? [] where (m.first as? String) == "execution_error" {
            if let d = m.last as? [String: Any], let text = d["exception_message"] as? String { return text }
        }
        return "it stopped without saying why."
    }

    private static func responds(_ base: URL) async -> Bool {
        var r = URLRequest(url: base.appendingPathComponent("api/system_stats"))
        r.timeoutInterval = 2
        return ((try? await URLSession.shared.data(for: r))?.1 as? HTTPURLResponse)?.statusCode == 200
    }
}

private extension UIImage {
    /// A PNG of this size, filled in proportion.
    func filling(_ size: PictureSize) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let box = CGSize(width: size.width, height: size.height)
        let k = max(box.width / self.size.width, box.height / self.size.height)
        let drawn = CGSize(width: self.size.width * k, height: self.size.height * k)
        return UIGraphicsImageRenderer(size: box, format: format).pngData { _ in
            draw(in: CGRect(x: (box.width - drawn.width) / 2, y: (box.height - drawn.height) / 2, width: drawn.width, height: drawn.height))
        }
    }
}

// MARK: - Screen

struct ComfyUIScreen: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var url: URL?
    @State private var error: String?
    @State private var showModels = false
    @State private var reloadToken = 0

    var body: some View {
        Group {
            if let url {
                ComfyWebView(url: url, reloadToken: reloadToken).ignoresSafeArea(edges: .bottom)
            } else if let error {
                ErrorNotice(text: error).padding()
            } else {
                ProgressView("Starting ComfyUI…")
            }
        }
        .navigationTitle("ComfyUI")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showModels = true } label: { Label("Models", systemImage: "square.and.arrow.down") }
            }
        }
        .sheet(isPresented: $showModels, onDismiss: { reloadToken += 1 }) { ComfyPacksView() }
        .task { await start() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await start() } } }
    }

    private func start() async {
        do {
            let u = try await ComfyHost.shared.ensureRunning()
            if u != url { url = u } else if url != nil { /* same server, page still valid */ }
            error = nil
        } catch {
            self.error = "ComfyUI couldn't start: \(error.localizedDescription)"
        }
    }
}

struct ComfyWebView: UIViewRepresentable {
    let url: URL
    let reloadToken: Int

    final class Coordinator { var token = 0; var url: URL? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()   // keeps ComfyUI's settings and open workflows
        let v = WKWebView(frame: .zero, configuration: config)
        v.isInspectable = true
        v.scrollView.contentInsetAdjustmentBehavior = .never
        v.load(URLRequest(url: url))
        context.coordinator.url = url
        context.coordinator.token = reloadToken
        return v
    }

    func updateUIView(_ v: WKWebView, context: Context) {
        if context.coordinator.url != url {
            context.coordinator.url = url
            v.load(URLRequest(url: url))
        } else if context.coordinator.token != reloadToken {
            context.coordinator.token = reloadToken
            v.reload()   // new models show up in the loaders' lists
        }
    }
}

// MARK: - Models sheet

struct ComfyPacksView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                SettingsGroup {
                    ForEach(ComfyPacks.listed) { ImageModelRow(model: $0.model, problem: $problem) }
                    if let problem { ErrorNotice(text: problem) }
                }
            }
            .settingsPage()
            .navigationTitle("Models")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
