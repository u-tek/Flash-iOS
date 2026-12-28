/*
 * DiffusionModels.swift — Stable Diffusion models that run on the phone.
 *
 * They are Core ML conversions for Apple's ml-stable-diffusion pipeline (vendored as
 * DiffusionKit). A Hugging Face repo holds them in one of three shapes:
 *   compiled   folders of .mlmodelc (TextEncoder, Unet, VAEDecoder, …) plus vocab.json
 *              and merges.txt: downloaded as they are and ready at once;
 *   zip        the same folders zipped: unpacked once after the download;
 *   packages   .mlpackage sources: compiled on the phone once after the download.
 * Downloads go through the app's DownloadManager like any model. The folder gets the
 * usual marker with runtime "coreml-diffusion" (the chat model lists skip it) and a
 * .diffusion.json describing the model, which the studio reads.
 */

import Foundation
import CoreML
import ZIPFoundation
import ComfyEngine

struct DiffusionModel: Identifiable, Codable {
    static let runtime = "coreml-diffusion"
    static let infoFile = ".diffusion.json"

    enum Layout: String, Codable { case compiled, zip, packages }

    /// The download folder's name in Documents (and the catalog id).
    var id: String
    var name: String
    var repo: String
    /// compiled: the folder holding the .mlmodelc folders; zip: the zip's path;
    /// packages: the folder holding the .mlpackage folders ("" = repo root).
    var path: String
    var layout: Layout
    var bytes: UInt64
    /// Stable Diffusion XL (two text encoders). Unknown for a zip until unpacked.
    var xl: Bool
    var steps: Int
    var guidance: Float
    /// Split-einsum attention: runs on the Neural Engine. Otherwise the GPU.
    var neuralEngine: Bool
    var minRAMGB: Double
    var note: String = ""
    var license: String? = nil
    /// Set once the files are ready: the resources folder, relative to the model's folder.
    var resources: String? = nil
    /// Side of the square picture it makes (from the Unet's input shape once known).
    var side: Int = 512
    /// Has a VAE encoder, so it can start from a picture (image to image).
    var canEdit: Bool = false

    var sizeText: String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }

    /// Z-Image, MOSS-Image or FLUX.2 klein, drawn by the ComfyUI engine; nil for a Core ML model.
    var pack: ComfyPack? { ComfyPacks.pack(id) }
    /// Follows a guidance scale and a list of things to leave out.
    var takesGuidance: Bool { pack?.usual.guided ?? true }
    var takesSampler: Bool { pack == nil }
    /// What steps and guidance set by hand belong to: 28 steps are right for a model with
    /// guidance and wrong for the same one drawing in 4.
    var tuning: String { id + (pack?.isQuick == true ? " quick" : "") }
    /// "How much to change" means something when it starts from a picture.
    var takesStrength: Bool { !(pack?.followsEdits ?? false) }
    /// The sizes it can draw; empty when it has only its own.
    var sides: [Int] { pack == nil ? [] : [512, 768, 1024] }
}

enum DiffusionCatalog {

    /// Hand-picked models that are known to work with Apple's pipeline on iPhone.
    static let featured: [DiffusionModel] = [
        DiffusionModel(id: "sd-sdxl-turbo-6bit", name: "SDXL-Turbo",
                       repo: "darkmaniac7/tokforge-ios-coreml-image-models",
                       path: "TokForge-SDXL-Turbo-CoreML-6bit/Resources", layout: .compiled,
                       bytes: 2_870_000_000, xl: true, steps: 2, guidance: 1.0, neuralEngine: true, minRAMGB: 11,
                       note: "Fast, good-looking pictures in 1–4 steps. 512×512.",
                       license: "Stability AI Community License (free under $1M yearly revenue)"),
        DiffusionModel(id: "sd-rev-animated-6bit", name: "ReV Animated",
                       repo: "darkmaniac7/tokforge-ios-coreml-image-models",
                       path: "TokForge-ReV-Animated-CoreML-6bit/Resources", layout: .compiled,
                       bytes: 886_000_000, xl: false, steps: 20, guidance: 7.0, neuralEngine: true, minRAMGB: 4,
                       note: "Stable Diffusion 1.5 fine-tune for fantasy, stylised and semi-real art. 512×512.",
                       license: "CreativeML Open RAIL-M"),
        DiffusionModel(id: "sd-v1-5-palettized", name: "Stable Diffusion 1.5",
                       repo: "apple/coreml-stable-diffusion-v1-5-palettized",
                       path: "split_einsum_v2/compiled", layout: .compiled,
                       bytes: 1_000_000_000, xl: false, steps: 25, guidance: 7.5, neuralEngine: true, minRAMGB: 4,
                       note: "The classic all-rounder from Apple's conversions. Can also change a picture you give it. 512×512.",
                       license: "CreativeML Open RAIL-M", canEdit: true),
        DiffusionModel(id: "sd-xl-base-ios", name: "SDXL 1.0 (Apple, iOS)",
                       repo: "apple/coreml-stable-diffusion-xl-base-ios",
                       path: "coreml-stable-diffusion-xl-base-ios_split_einsum_compiled", layout: .compiled,
                       bytes: 3_050_000_000, xl: true, steps: 20, guidance: 7.0, neuralEngine: true, minRAMGB: 7,
                       note: "Full SDXL at 768×768: the best detail, but a minute or more per picture.",
                       license: "CreativeML Open RAIL++-M", side: 768),
    ]

    // MARK: - Installed models

    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    static func folder(_ id: String) -> URL { documents.appendingPathComponent(id) }

    static func info(_ id: String) -> DiffusionModel? {
        let url = folder(id).appendingPathComponent(DiffusionModel.infoFile)
        return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(DiffusionModel.self, from: $0) }
    }

    static func save(_ m: DiffusionModel) {
        let dir = folder(m.id)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? JSONEncoder().encode(m).write(to: dir.appendingPathComponent(DiffusionModel.infoFile))
    }

    /// Models whose download finished (prepared or not yet).
    static func installed() -> [DiffusionModel] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: documents.path)) ?? []
        return names.sorted().compactMap { name in
            let dir = documents.appendingPathComponent(name)
            guard let marker = LocalModelMarker.read(dir.path), marker.runtime == DiffusionModel.runtime else { return nil }
            return info(name)
        }
    }

    /// Everything Create can draw with: the packs, then the Core ML models.
    static func onThisPhone() -> [DiffusionModel] {
        if UIDemo.isOn { return [UIDemo.imageModel] }
        return ComfyPacks.listed.filter(ComfyPacks.isInstalled).map(\.model) + installed()
    }

    /// The Core ML models that are downloading or waiting to.
    static func onTheWay(_ downloads: DownloadManager) -> [DiffusionModel] {
        var ids: [String] = []
        if let d = downloads.activeDownload, d.status != .complete { ids.append(d.catalogId) }
        for e in downloads.queue where !ids.contains(e.id) { ids.append(e.id) }
        return ids.filter { ComfyPacks.pack($0) == nil }.compactMap(info)
    }

    static func isInstalled(_ id: String) -> Bool {
        UIDemo.isOn ? id == UIDemo.imageModel.id : LocalModelMarker.read(folder(id).path) != nil
    }

    /// Makes a model Create's model. One that's still downloading takes over once it's ready.
    static func choose(_ m: DiffusionModel) { UserDefaults.standard.set(m.id, forKey: "studio.model") }

    // MARK: - Download

    /// The download for a model: its files (listed from Hugging Face) as a catalog entry.
    static func entry(for m: DiffusionModel) async throws -> CatalogEntry {
        let all = try await HuggingFace.files(m.repo)
        let files: [RepoFile]
        switch m.layout {
        case .zip:
            files = all.filter { $0.filename == m.path }
        case .compiled:
            files = compiledFiles(all, in: m.path)
        case .packages:
            let prefix = m.path.isEmpty ? "" : m.path + "/"
            files = all.filter { f in
                guard f.filename.hasPrefix(prefix) else { return false }
                let rest = String(f.filename.dropFirst(prefix.count))
                if ["vocab.json", "merges.txt"].contains(rest) { return true }
                guard let pkg = rest.components(separatedBy: "/").first, pkg.hasSuffix(".mlpackage") else { return false }
                return canonicalName(pkg) != nil
            }
        }
        guard !files.isEmpty else { throw DiffusionError("The model's files aren't in \(m.repo) any more.") }
        let bytes = files.reduce(0) { $0 + $1.sizeBytes }
        return CatalogEntry(id: m.id, displayName: m.name, repoId: m.repo, description: m.note,
                            totalSizeBytes: bytes, quantization: "Core ML", expertLayers: 0, files: files,
                            runtime: DiffusionModel.runtime)
    }

    /// Starts downloading a model (DownloadManager shows the progress).
    @MainActor
    static func download(_ m: DiffusionModel) async throws {
        let e: CatalogEntry
        if let pack = m.pack {
            e = try await ComfyPacks.entry(for: pack)
        } else {
            e = try await entry(for: m)
            var sized = m
            sized.bytes = e.totalSizeBytes
            save(sized)
        }
        DownloadManager.shared.startDownload(entry: e)
        if let err = DownloadManager.shared.error, DownloadManager.shared.activeDownload?.catalogId != m.id {
            throw DiffusionError(err)
        }
    }

    /// Deletes a model, freeing it first if it's the one loaded.
    @MainActor
    static func delete(_ id: String) {
        if ComfyPacks.pack(id) != nil { EngineModels.shared.unloadAll() }
        else if LocalDiffusion.shared.loadedId == id { LocalDiffusion.shared.unload() }
        DownloadManager.shared.deleteModel(catalogId: id)
    }

    /// The files of a compiled resources folder the pipeline reads.
    static func compiledFiles(_ all: [RepoFile], in dir: String) -> [RepoFile] {
        let prefix = dir.isEmpty ? "" : dir + "/"
        return all.filter { f in
            guard f.filename.hasPrefix(prefix) else { return false }
            let rest = String(f.filename.dropFirst(prefix.count))
            guard wanted(rest) else { return false }
            // .mlmodelc folders directly in `dir`
            if let r = rest.range(of: ".mlmodelc/") { return !rest[..<r.lowerBound].contains("/") }
            return ["vocab.json", "merges.txt"].contains(rest)
        }
    }

    /// Files a compiled resources folder needs (the safety checker and ControlNet
    /// variants are left out: they're large and unused here).
    private static func wanted(_ rest: String) -> Bool {
        let first = rest.components(separatedBy: "/").first ?? rest
        if first.hasPrefix(".") || first.hasPrefix("SafetyChecker") || first.hasPrefix("Controlled") || first.hasPrefix("controlnet") { return false }
        if first.hasPrefix("MultilingualTextEncoder") || first.hasPrefix("UnetRefiner") { return false }
        return !rest.hasSuffix(".DS_Store")
    }

    /// The pipeline's name for an .mlpackage from Apple's converter, or nil to skip it.
    static func canonicalName(_ package: String) -> String? {
        let n = package.lowercased().replacingOccurrences(of: "-", with: "_")
        if n.contains("safety") || n.contains("controlled") || n.contains("controlnet") || n.contains("refiner") { return nil }
        if n.contains("text_encoder_2") || n.contains("textencoder2") { return "TextEncoder2" }
        if n.contains("text_encoder") || n.contains("textencoder") { return "TextEncoder" }
        if n.contains("unet_chunk1") || n.contains("unetchunk1") { return "UnetChunk1" }
        if n.contains("unet_chunk2") || n.contains("unetchunk2") { return "UnetChunk2" }
        if n.contains("unet") { return "Unet" }
        if n.contains("vae_decoder") || n.contains("vaedecoder") { return "VAEDecoder" }
        if n.contains("vae_encoder") || n.contains("vaeencoder") { return "VAEEncoder" }
        return nil
    }

    // MARK: - Any Hugging Face repo

    /// The Core ML image models a repo offers, best first.
    static func detect(repo: String) async throws -> [DiffusionModel] {
        let all = try await HuggingFace.files(repo)
        let short = repo.split(separator: "/").last.map(String.init) ?? repo
        let lower = repo.lowercased()
        let few = ["turbo", "lightning", "lcm", "hyper"].contains { lower.contains($0) }
        var found: [DiffusionModel] = []

        func dirOf(_ p: String) -> String { p.contains("/") ? String(p[..<p.lastIndex(of: "/")!]) : "" }
        func make(_ path: String, _ layout: DiffusionModel.Layout, xl: Bool, bytes: UInt64, edit: Bool, label: String) -> DiffusionModel {
            // split-einsum attention is what runs on the Neural Engine; "original" is for the GPU
            let p = path.lowercased()
            let ane = p.contains("split") || p.contains("einsum") || !p.contains("original")
            let id = "sd-hf-" + (repo + "-" + path).lowercased()
                .map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
                .replacingOccurrences(of: "--", with: "-").prefix(90)
            return DiffusionModel(id: String(id), name: short + (label.isEmpty ? "" : " · " + label), repo: repo, path: path,
                                  layout: layout, bytes: bytes, xl: xl,
                                  steps: few ? (xl ? 2 : 4) : (xl ? 20 : 25), guidance: few ? 1.0 : (xl ? 7.0 : 7.5),
                                  neuralEngine: ane, minRAMGB: xl ? 8 : 4, note: "Added from Hugging Face (\(repo)).",
                                  side: xl ? 768 : 512, canEdit: edit)
        }

        // 1. compiled folders: a directory with TextEncoder.mlmodelc, a Unet and a VAEDecoder
        var models: [String: Set<String>] = [:]
        for f in all where f.filename.contains(".mlmodelc/") {
            let head = f.filename.components(separatedBy: ".mlmodelc/")[0]
            models[dirOf(head), default: []].insert(head.components(separatedBy: "/").last ?? head)
        }
        for (dir, names) in models where names.contains("TextEncoder") && names.contains("VAEDecoder")
            && (names.contains("Unet") || names.contains("UnetChunk1")) {
            let size = compiledFiles(all, in: dir).reduce(0) { $0 + $1.sizeBytes }
            let ane = dir.lowercased().contains("split") || dir.lowercased().contains("einsum")
            found.append(make(dir, .compiled, xl: names.contains("TextEncoder2"), bytes: size, edit: names.contains("VAEEncoder"),
                              label: ane ? "Neural Engine" : (dir.lowercased().contains("original") ? "GPU" : "")))
        }

        // 2. zips of compiled folders
        if found.isEmpty {
            for f in all where f.filename.lowercased().hasSuffix(".zip") {
                let n = f.filename.lowercased()
                guard !n.contains("controlnet"), !n.contains("mlpackage") else { continue }
                // other aspect ratios ("512x768") need a different size: keep the square one
                if n.range(of: #"\d{3,4}x\d{3,4}"#, options: .regularExpression) != nil { continue }
                let ane = n.contains("split") || n.contains("einsum")
                found.append(make(f.filename, .zip, xl: n.contains("xl"), bytes: f.sizeBytes, edit: true,
                                  label: ane ? "Neural Engine" : "GPU"))
            }
        }

        // 3. .mlpackage sources
        if found.isEmpty {
            var pkgs: [String: [String: UInt64]] = [:]   // dir -> canonical -> bytes
            for f in all where f.filename.contains(".mlpackage/") {
                let head = f.filename.components(separatedBy: ".mlpackage/")[0] + ".mlpackage"
                guard let name = canonicalName(head.components(separatedBy: "/").last ?? head) else { continue }
                pkgs[dirOf(head), default: [:]][name, default: 0] += f.sizeBytes
            }
            for (dir, names) in pkgs where names["TextEncoder"] != nil && names["VAEDecoder"] != nil
                && (names["Unet"] != nil || names["UnetChunk1"] != nil) {
                let size = names.values.reduce(0, +)
                found.append(make(dir, .packages, xl: names["TextEncoder2"] != nil, bytes: size, edit: names["VAEEncoder"] != nil,
                                  label: "compiled on the phone"))
            }
        }

        // Neural Engine first, then smaller
        return found.sorted { ($0.neuralEngine ? 0 : 1, $0.bytes) < ($1.neuralEngine ? 0 : 1, $1.bytes) }
    }

    /// Search Hugging Face for Core ML image models.
    static func search(_ query: String) async throws -> [HuggingFace.ModelInfo] {
        var c = URLComponents(string: "https://huggingface.co/api/models")!
        var q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { q = "coreml stable diffusion" }
        else if !q.lowercased().contains("coreml") { q = "coreml " + q }
        c.queryItems = [URLQueryItem(name: "search", value: q), URLQueryItem(name: "limit", value: "40"),
                        URLQueryItem(name: "sort", value: "downloads"), URLQueryItem(name: "direction", value: "-1"),
                        URLQueryItem(name: "expand[]", value: "downloads"), URLQueryItem(name: "expand[]", value: "likes"),
                        URLQueryItem(name: "expand[]", value: "tags"), URLQueryItem(name: "expand[]", value: "lastModified")]
        let (d, resp) = try await URLSession.shared.data(for: HuggingFace.searching(c.url!))
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw DiffusionError("Hugging Face search failed.") }
        let arr = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] ?? []
        return arr.compactMap { m in
            guard let id = m["id"] as? String else { return nil }
            let tags = m["tags"] as? [String] ?? []
            // skip LLMs and others that merely mention Core ML
            let l = id.lowercased()
            let looksLikeImage = tags.contains("text-to-image") || tags.contains("diffusers") || l.contains("diffusion")
                || l.contains("sdxl") || l.contains("sd-") || l.contains("-sd") || l.contains("coreml-community")
            guard looksLikeImage else { return nil }
            return HuggingFace.ModelInfo(id: id, downloads: m["downloads"] as? Int ?? 0, likes: m["likes"] as? Int ?? 0,
                                         updated: m["lastModified"] as? String, tags: tags)
        }
    }

    // MARK: - Getting a download ready

    /// Unpacks or compiles a finished download once; returns the model with `resources` set.
    static func prepare(_ m: DiffusionModel, status: @escaping @Sendable (String) -> Void) async throws -> DiffusionModel {
        if let r = m.resources, FileManager.default.fileExists(atPath: folder(m.id).appendingPathComponent(r).path) { return m }
        var m = m
        let base = folder(m.id)
        let fm = FileManager.default
        switch m.layout {
        case .compiled:
            m.resources = m.path
        case .zip:
            status("Unpacking the model (one time)…")
            let zip = base.appendingPathComponent(m.path)
            let out = base.appendingPathComponent("unpacked")
            try? fm.removeItem(at: out)
            try fm.createDirectory(at: out, withIntermediateDirectories: true)
            try await Task.detached(priority: .userInitiated) { try fm.unzipItem(at: zip, to: out) }.value
            try? fm.removeItem(at: zip)
            guard let found = findResources(in: out) else {
                throw DiffusionError("The zip doesn't hold Core ML Stable Diffusion files Apple's pipeline can read.")
            }
            m.resources = relative(found, to: base)
        case .packages:
            let src = m.path.isEmpty ? base : base.appendingPathComponent(m.path)
            let out = base.appendingPathComponent("compiled")
            try fm.createDirectory(at: out, withIntermediateDirectories: true)
            let pkgs = ((try? fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "mlpackage" }
            for (i, pkg) in pkgs.enumerated() {
                guard let name = canonicalName(pkg.lastPathComponent) else { continue }
                let dest = out.appendingPathComponent(name + ".mlmodelc")
                if fm.fileExists(atPath: dest.path) { continue }
                status("Compiling the model for this phone (\(i + 1) of \(pkgs.count), one time)…")
                let compiled = try await MLModel.compileModel(at: pkg)
                try? fm.removeItem(at: dest)
                try fm.moveItem(at: compiled, to: dest)
                try? fm.removeItem(at: pkg)
            }
            for f in ["vocab.json", "merges.txt"] {
                let dest = out.appendingPathComponent(f)
                if fm.fileExists(atPath: dest.path) { continue }
                if fm.fileExists(atPath: src.appendingPathComponent(f).path) {
                    try fm.copyItem(at: src.appendingPathComponent(f), to: dest)
                } else {
                    // Apple's converter leaves the tokenizer out of .mlpackage repos: every SD/SDXL text
                    // encoder uses CLIP's vocabulary, so fetch that.
                    status("Getting the tokenizer…")
                    let url = URL(string: "https://huggingface.co/openai/clip-vit-large-patch14/resolve/main/\(f)")!
                    let (d, resp) = try await URLSession.shared.data(from: url)
                    guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw DiffusionError("Couldn't download the tokenizer (\(f)).") }
                    try d.write(to: dest)
                }
            }
            m.resources = "compiled"
        }
        let dir = base.appendingPathComponent(m.resources ?? "")
        let names = Set((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
        m.xl = names.contains("TextEncoder2.mlmodelc")
        m.canEdit = names.contains("VAEEncoder.mlmodelc")
        m.side = imageSide(dir) ?? m.side
        save(m)
        return m
    }

    /// The first folder (breadth first) holding the pipeline's files.
    static func findResources(in root: URL) -> URL? {
        let fm = FileManager.default
        var queue = [root]
        while !queue.isEmpty {
            let dir = queue.removeFirst()
            let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
            if names.contains("TextEncoder.mlmodelc"), names.contains("VAEDecoder.mlmodelc"),
               names.contains("Unet.mlmodelc") || names.contains("UnetChunk1.mlmodelc") { return dir }
            for n in names.sorted() where !n.hasSuffix(".mlmodelc") && !n.hasPrefix(".") {
                var isDir: ObjCBool = false
                let u = dir.appendingPathComponent(n)
                if fm.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue { queue.append(u) }
            }
        }
        return nil
    }

    private static func relative(_ url: URL, to base: URL) -> String {
        let p = url.standardizedFileURL.path, b = base.standardizedFileURL.path
        return p.hasPrefix(b + "/") ? String(p.dropFirst(b.count + 1)) : p
    }

    /// The picture size, from the Unet's latent input ("sample" [2, 4, 64, 64] → 512).
    static func imageSide(_ resources: URL) -> Int? {
        for unet in ["Unet.mlmodelc", "UnetChunk1.mlmodelc"] {
            let meta = resources.appendingPathComponent(unet).appendingPathComponent("metadata.json")
            guard let d = try? Data(contentsOf: meta),
                  let arr = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]],
                  let inputs = arr.first?["inputSchema"] as? [[String: Any]] else { continue }
            for i in inputs where (i["name"] as? String) == "sample" {
                let shape = (i["shape"] as? String ?? "").filter { $0.isNumber || $0 == "," }.split(separator: ",").compactMap { Int($0) }
                if shape.count == 4 { return shape[3] * 8 }
            }
        }
        return nil
    }
}

struct DiffusionError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
