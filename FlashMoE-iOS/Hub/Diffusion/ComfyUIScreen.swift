// ComfyUIScreen — the real ComfyUI web app, on the phone. ComfyKit serves it from
// inside the app (127.0.0.1 only) and ComfyEngine runs its nodes with MLX on the GPU:
// Z-Image Turbo and MOSS-Image, 4-bit. Models come as packs (diffusion model, text
// encoder, VAE) downloaded from Settings-free buttons in the Models sheet.

import SwiftUI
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
                  note: "6B, 8 steps. Photoreal, good with text in pictures. Needs about 6.5 GB of memory.",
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
        ComfyPack(id: "comfy-moss-image", name: "MOSS-Image",
                  note: "5B with a Qwen3.5-9B text encoder: follows long prompts closely. Needs about 9.5 GB of memory, so it may not fit.",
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
