// ComfyFiles — ComfyUI's folder layout under one root:
//   models/<kind>/…   checkpoints, loras, vae, embeddings, upscale_models, …
//   input/  output/  temp/
//   user/default/     settings, saved workflows (the frontend's "userdata")

import Foundation

public final class ComfyFiles: @unchecked Sendable {
    public let root: URL
    public var input: URL { root.appendingPathComponent("input") }
    public var output: URL { root.appendingPathComponent("output") }
    public var temp: URL { root.appendingPathComponent("temp") }
    public var models: URL { root.appendingPathComponent("models") }
    public var user: URL { root.appendingPathComponent("user/default") }

    /// Model folders, as ComfyUI names them (its folder_paths), and the file types listed.
    public static let modelKinds = ["checkpoints", "loras", "vae", "embeddings", "upscale_models", "controlnet",
                                    "clip", "text_encoders", "unet", "diffusion_models", "clip_vision", "vae_approx"]
    public static let modelExtensions: Set<String> = ["safetensors", "sft"]

    public init(root: URL) {
        self.root = root
        let fm = FileManager.default
        for d in [input, output, temp, user, user.appendingPathComponent("workflows")] {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        for k in Self.modelKinds {
            try? fm.createDirectory(at: models.appendingPathComponent(k), withIntermediateDirectories: true)
        }
        // previews from the last session aren't needed
        if let items = try? fm.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil) {
            for i in items { try? fm.removeItem(at: i) }
        }
    }

    public func modelFolder(_ kind: String) -> URL { models.appendingPathComponent(kind) }

    /// More folders that hold `<kind>/` model folders (the app's downloaded model packs).
    /// Read on every listing, so a finished download shows up without a restart.
    public var extraModelRoots: () -> [URL] = { [] }

    private func folders(_ kind: String) -> [URL] {
        let names = kind == "text_encoders" ? ["text_encoders", "clip"]
            : kind == "diffusion_models" ? ["diffusion_models", "unet"] : [kind]
        let roots = [models] + extraModelRoots()
        return roots.flatMap { r in names.map { r.appendingPathComponent($0) } }
    }

    /// Model files of a kind, relative paths with "/" (subfolders allowed), sorted.
    /// A model split into shards (`name-00001-of-00003.safetensors`) is listed once, by
    /// its first shard: the loaders read the rest from next to it.
    public func list(_ kind: String) -> [String] {
        var out: [String] = []
        for dir in folders(kind) {
            out += Self.files(in: dir, extensions: Self.modelExtensions).filter { !Self.isLaterShard($0) }
        }
        return Array(Set(out)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func isLaterShard(_ name: String) -> Bool {
        guard let r = name.range(of: #"-\d+-of-\d+\.safetensors$"#, options: .regularExpression) else { return false }
        let n = name[r].split(separator: "-").first.flatMap { Int($0) }
        return n != nil && n != 1
    }

    /// Full path of a model file by its listed name.
    public func modelPath(_ kind: String, _ name: String) -> URL? {
        for dir in folders(kind) {
            let u = safeJoin(dir, name)
            if let u, FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return nil
    }

    public func inputImages() -> [String] {
        Self.files(in: input, extensions: ["png", "jpg", "jpeg", "webp", "heic", "gif", "bmp", "tif", "tiff"])
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The folder for a /view or /upload "type" (input, output, temp).
    public func folder(type: String?) -> URL? {
        switch type ?? "output" {
        case "input": return input
        case "temp": return temp
        case "output": return output
        default: return nil
        }
    }

    /// `base`/`relative`, refusing anything that escapes `base`.
    public func safeJoin(_ base: URL, _ relative: String) -> URL? {
        if relative.hasPrefix("/") || relative.contains("\0") { return nil }
        let joined = base.appendingPathComponent(relative).standardizedFileURL
        let b = base.standardizedFileURL.path
        guard joined.path == b || joined.path.hasPrefix(b + "/") else { return nil }
        return joined
    }

    static func files(in dir: URL, extensions: Set<String>) -> [String] {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey],
                                                     options: [.skipsHiddenFiles]) else { return [] }
        var out: [String] = []
        let base = dir.standardizedFileURL.path
        while let u = e.nextObject() as? URL {
            guard extensions.contains(u.pathExtension.lowercased()) else { continue }
            let p = u.standardizedFileURL.path
            if p.hasPrefix(base + "/") { out.append(String(p.dropFirst(base.count + 1))) }
        }
        return out
    }

    /// Next free "<prefix>_00001_.png" style counter in `dir` (ComfyUI's save naming).
    public func nextCounter(in dir: URL, prefix: String) -> Int {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        var best = 0
        for n in names where n.hasPrefix(prefix + "_") {
            let rest = n.dropFirst(prefix.count + 1)
            let digits = rest.prefix { $0.isNumber }
            if let v = Int(digits) { best = max(best, v) }
        }
        return best + 1
    }
}
