// ComfyUIScreen — the real ComfyUI web app, on the phone. ComfyKit serves it from
// inside the app (127.0.0.1 only) and ComfyEngine runs its nodes with MLX on the GPU:
// Z-Image Turbo, FLUX.2 klein and MOSS-Image, 4-bit. Models come as packs (diffusion model, text
// encoder, VAE) downloaded from Settings-free buttons in the Models sheet.

import SwiftUI
import UIKit
import WebKit
import os
import ComfyKit
import ComfyEngine

// MARK: - Model packs

struct ComfyPack: Identifiable, Sendable {
    struct Source: Sendable { let repo: String; let remote: String; let local: String }
    let id: String
    let name: String
    let note: String
    /// The 4-bit diffusion model's shards (GitHub release assets) and their sizes.
    let shards: [(String, UInt64)]
    /// Text encoder and VAE files, from Hugging Face.
    let sources: [Source]
    let approxBytes: UInt64

    var sizeText: String { ByteCountFormatter.string(fromByteCount: Int64(approxBytes), countStyle: .file) }
    var folder: URL { ComfyPacks.docs.appendingPathComponent(id) }
}

enum ComfyPacks {
    static let releaseBase = "https://github.com/u-tek/Flash-iOS/releases/download/models-comfy-4bit"
    static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    static let all: [ComfyPack] = [
        ComfyPack(id: "comfy-zimage-turbo", name: "Z-Image Turbo",
                  note: "6B, 8 steps. Photoreal, good with text in pictures. Needs about 4.5 GB of memory.",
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
                  approxBytes: 9_300_000_000),
    ]

    static func isInstalled(_ p: ComfyPack) -> Bool { LocalModelMarker.read(p.folder.path) != nil }
    static func pack(_ id: String) -> ComfyPack? { all.first { $0.id == id } }

    /// The pack's standard text-to-picture workflow (as in ComfyUI's templates), for chat.
    /// The picture comes from node "10".
    /// With `start` (a picture in ComfyUI's input folder) it changes that picture instead
    /// (image to image: the picture is encoded and `strength` of it is redrawn).
    static func workflow(_ p: ComfyPack, prompt: String, width: Int, height: Int, seed: Int,
                         start: String? = nil, strength: Double = 0.6) -> ComfyPrompt {
        if p.id == "comfy-flux2-klein" {
            return kleinWorkflow(p, prompt: prompt, width: width, height: height, seed: seed, start: start)
        }
        let moss = p.id == "comfy-moss-image"
        let unet = p.shards[0].0
        let clip = moss ? "qwen35_9b_mlx_4bit-00001-of-00002.safetensors" : "qwen_3_4b_mlx_4bit.safetensors"
        let negative: [String: Any] = moss
            ? ["class_type": "CLIPTextEncode", "inputs": ["clip": ["3", 0], "text": "blurry, low quality, distorted"]]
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
                  "inputs": ["model": ["2", 0], "seed": seed, "steps": moss ? 28 : 8, "cfg": moss ? 4.0 : 1.0,
                             "sampler_name": moss ? "euler" : "res_multistep", "scheduler": "simple",
                             "positive": ["4", 0], "negative": ["5", 0], "latent_image": ["6", 0], "denoise": 1.0]],
            "8": ["class_type": "VAELoader", "inputs": ["vae_name": moss ? "flux2_vae.safetensors" : "z_image_ae.safetensors"]],
            "9": ["class_type": "VAEDecode", "inputs": ["samples": ["7", 0], "vae": ["8", 0]]],
            "10": ["class_type": "SaveImage", "inputs": ["images": ["9", 0], "filename_prefix": "chat/\(p.id)"]],
        ]
        if let start {
            flow["11"] = ["class_type": "LoadImage", "inputs": ["image": start]]
            flow["6"] = ["class_type": "VAEEncode", "inputs": ["pixels": ["11", 0], "vae": ["8", 0]]]
            if var k = flow["7"] as? [String: Any], var inputs = k["inputs"] as? [String: Any] {
                inputs["denoise"] = strength
                k["inputs"] = inputs
                flow["7"] = k
            }
        }
        return flow
    }

    /// FLUX.2 klein as in ComfyUI's templates: 4 steps of SamplerCustomAdvanced with the
    /// Flux2Scheduler, no CFG. With `start` it's an edit: the picture goes in as a
    /// ReferenceLatent, and the prompt says what to change.
    static func kleinWorkflow(_ p: ComfyPack, prompt: String, width: Int, height: Int, seed: Int,
                              start: String?) -> ComfyPrompt {
        var flow: ComfyPrompt = [
            "1": ["class_type": "UNETLoader", "inputs": ["unet_name": p.shards[0].0, "weight_dtype": "default"]],
            "3": ["class_type": "CLIPLoader", "inputs": ["clip_name": "qwen_3_4b_mlx_4bit.safetensors", "type": "flux2", "device": "default"]],
            "4": ["class_type": "CLIPTextEncode", "inputs": ["clip": ["3", 0], "text": prompt]],
            "6": ["class_type": "EmptyFlux2LatentImage", "inputs": ["width": width, "height": height, "batch_size": 1]],
            "12": ["class_type": "Flux2Scheduler", "inputs": ["steps": 4, "width": width, "height": height]],
            "13": ["class_type": "KSamplerSelect", "inputs": ["sampler_name": "euler"]],
            "14": ["class_type": "RandomNoise", "inputs": ["noise_seed": seed]],
            "15": ["class_type": "BasicGuider", "inputs": ["model": ["1", 0], "conditioning": ["4", 0]]],
            "7": ["class_type": "SamplerCustomAdvanced",
                  "inputs": ["noise": ["14", 0], "guider": ["15", 0], "sampler": ["13", 0], "sigmas": ["12", 0], "latent_image": ["6", 0]]],
            "8": ["class_type": "VAELoader", "inputs": ["vae_name": "flux2_vae.safetensors"]],
            "9": ["class_type": "VAEDecode", "inputs": ["samples": ["7", 0], "vae": ["8", 0]]],
            "10": ["class_type": "SaveImage", "inputs": ["images": ["9", 0], "filename_prefix": "chat/\(p.id)"]],
        ]
        if let start {
            flow["11"] = ["class_type": "LoadImage", "inputs": ["image": start]]
            flow["16"] = ["class_type": "VAEEncode", "inputs": ["pixels": ["11", 0], "vae": ["8", 0]]]
            flow["17"] = ["class_type": "ReferenceLatent", "inputs": ["conditioning": ["4", 0], "latent": ["16", 0]]]
            flow["15"] = ["class_type": "BasicGuider", "inputs": ["model": ["1", 0], "conditioning": ["17", 0]]]
        }
        return flow
    }

    /// "1024x768" → a size the models take (multiples of 64, 512–1024 a side); 768×768 by default,
    /// which fits the phone's memory with room to spare.
    static func size(_ text: String?) -> (Int, Int) {
        let parts = (text ?? "").lowercased().split(separator: "x").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 2, parts[0] > 0, parts[1] > 0 else { return (768, 768) }
        let scale = min(1.0, 1024.0 / Double(max(parts[0], parts[1])))
        func fit(_ v: Int) -> Int { min(1024, max(512, Int((Double(v) * scale / 64).rounded()) * 64)) }
        return (fit(parts[0]), fit(parts[1]))
    }

    /// Folders ComfyUI lists models from, besides its own models/ folder.
    static func installedRoots() -> [URL] { all.filter(isInstalled).map(\.folder) }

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
        return CatalogEntry(id: p.id, displayName: p.name, repoId: "comfy/\(p.id)", description: p.note,
                            totalSizeBytes: files.reduce(0) { $0 + $1.sizeBytes }, quantization: "MLX 4-bit",
                            expertLayers: 0, files: files, runtime: "comfy-pack")
    }
}

// MARK: - The in-app server

@MainActor
final class ComfyHost {
    static let shared = ComfyHost()
    private var server: ComfyServer?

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
        s.freeMemory = { Int64(os_proc_available_memory()) }
        s.onFree = { EngineModels.shared.unloadAll() }
        // follow runs: keep the phone awake, show progress in the system, keep going in the background
        s.onEvent = { event, data in
            let value = (data["value"] as? Int) ?? 0, max = (data["max"] as? Int) ?? 0
            let finished = (event == "executing" && data["node"] is NSNull)
                || event == "execution_error" || event == "execution_interrupted"
            DispatchQueue.main.async {
                switch event {
                case "execution_start": BackgroundWork.shared.begin("comfy", title: "Making a picture")
                case "progress" where max > 0: BackgroundWork.shared.progress(Double(value) / Double(max), subtitle: "Step \(value) of \(max)")
                default: if finished { BackgroundWork.shared.end("comfy", success: event == "executing") }
                }
            }
        }
        EngineNodes.register(on: s.registry)
        do { _ = try s.start(host: "127.0.0.1", port: 8188) } catch { _ = try s.start(host: "127.0.0.1", port: 0) }
        server = s
        return s.url
    }

    /// One picture from an installed pack (chat's image tool): runs the pack's workflow on the
    /// in-app server, so the ComfyUI tab's queue, progress and background handling all apply.
    func picture(_ pack: ComfyPack, prompt: String, size: String?, start: Data? = nil) async throws -> Data {
        guard ComfyPacks.isInstalled(pack) else {
            throw DiffusionError("\(pack.name) isn't on this phone any more. Download it again under Create → ComfyUI models.")
        }
        // a language model on the phone and an image model won't both fit
        await OnDeviceRuntimes.unloadAll()
        let engine = HubServices.shared.engine
        if engine.state == .ready || engine.modelInfo != nil { engine.unloadModel() }

        _ = try await ensureRunning()
        guard let s = server else { throw DiffusionError("The picture engine didn't start.") }
        var (w, h) = ComfyPacks.size(size)
        var startName: String?
        if let start {
            // the picture to change, at a size the model takes, into ComfyUI's input folder
            guard let img = UIImage(data: start) else { throw DiffusionError("That picture couldn't be read.") }
            (w, h) = ComfyPacks.size("\(Int(img.size.width * img.scale))x\(Int(img.size.height * img.scale))")
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let resized = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { _ in
                img.draw(in: CGRect(x: 0, y: 0, width: w, height: h))
            }
            let name = "chat-\(UUID().uuidString).png"
            try FileManager.default.createDirectory(at: s.files.input, withIntermediateDirectories: true)
            guard let png = resized.pngData() else { throw DiffusionError("That picture couldn't be read.") }
            try png.write(to: s.files.input.appendingPathComponent(name))
            startName = name
        }
        defer { if let startName { try? FileManager.default.removeItem(at: s.files.input.appendingPathComponent(startName)) } }
        let flow = ComfyPacks.workflow(pack, prompt: prompt, width: w, height: h,
                                       seed: Int.random(in: 0..<1_000_000_000), start: startName)
        let id: String
        switch s.enqueue(prompt: flow) {
        case .success(let i): id = i
        case .failure(let e): throw DiffusionError("The picture engine refused the request: \(e.localizedDescription)")
        }
        var item: [String: Any]?
        while item == nil {
            if Task.isCancelled { s.interrupt(); throw CancellationError() }
            try? await Task.sleep(for: .milliseconds(500))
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
        return try Data(contentsOf: file.appendingPathComponent(name))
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
    @State private var downloads = DownloadManager.shared
    @State private var error: String?
    @State private var tick = 0

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Each pack is the diffusion model, its text encoder and its VAE. Keep the app open on Wi-Fi while it downloads. Pictures you make are in the Files app under Flash-MoE › ComfyUI › output.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(ComfyPacks.all) { p in row(p) }
                if let error { Section { ErrorNotice(text: error) } }
            }
            .navigationTitle("ComfyUI models")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onChange(of: downloads.activeDownload?.status) { tick += 1 }
        }
    }

    @ViewBuilder private func row(_ p: ComfyPack) -> some View {
        let _ = tick
        let active = downloads.activeDownload?.catalogId == p.id ? downloads.activeDownload : nil
        Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(p.name).font(.headline)
                    Spacer()
                    Text(p.sizeText).font(.subheadline).foregroundStyle(.secondary)
                }
                Text(p.note).font(.footnote).foregroundStyle(.secondary)
            }
            if ComfyPacks.isInstalled(p) {
                Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Button("Delete", role: .destructive) { downloads.deleteModel(catalogId: p.id); tick += 1 }
            } else if downloads.isQueued(p.id) {
                HStack {
                    Label("Queued", systemImage: "clock").foregroundStyle(.secondary)
                    Spacer()
                    Button("Remove") { downloads.unqueue(p.id) }.buttonStyle(.borderless)
                }
            } else if let a = active, a.status == .downloading || a.status == .paused {
                ProgressView(value: Double(a.completedBytes), total: Double(max(p.approxBytes, 1))) {
                    Text(a.currentFile.map { ($0 as NSString).lastPathComponent } ?? "Downloading…").font(.caption)
                }
                HStack {
                    if a.status == .paused {
                        Button("Resume") { downloads.resumeDownload() }
                    } else {
                        Button("Pause") { downloads.pauseDownload() }
                    }
                    Spacer()
                    Button("Cancel", role: .destructive) { downloads.cancelDownload() }
                }.buttonStyle(.borderless)
            } else {
                if let msg = active?.errorMessage { Text(msg).font(.footnote).foregroundStyle(.red) }
                Button("Download") { start(p) }
            }
        }
    }

    private func start(_ p: ComfyPack) {
        error = nil
        Task { @MainActor in
            do {
                let e = try await ComfyPacks.entry(for: p)
                downloads.startDownload(entry: e)
                if let err = downloads.error, downloads.activeDownload?.catalogId != p.id { error = err }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
