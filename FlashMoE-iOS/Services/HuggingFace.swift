/*
 * HuggingFace.swift — find and add models from Hugging Face.
 *
 * Search the Hub, list a repo's files with their sizes, and turn a repo in
 * Flash-MoE layout (config.json, model_weights.bin, packed_experts/…) into a
 * download the app's DownloadManager handles like the built-in ones. Added
 * repos are remembered (ModelCatalog.all). A Hugging Face token, if saved,
 * opens gated and private repos.
 */

import Foundation
import HubKit

enum HuggingFace {
    static let tokenAccount = "hf.token"
    static var token: String? { Keychain.get(tokenAccount).flatMap { $0.isEmpty ? nil : $0 } }

    struct ModelInfo: Identifiable, Hashable {
        var id: String
        var downloads: Int
        var likes: Int
        var updated: String?
        var tags: [String] = []
        var pipeline: String? = nil
        var library: String? = nil
        /// Parameter count Hugging Face read from the weights (safetensors or GGUF header).
        var params: Double? = nil

        var runtime: ModelRuntime? { ModelFit.runtime(repo: id, tags: tags, library: library) }
        var vision: Bool { pipeline == "image-text-to-text" || tags.contains("image-text-to-text") }
        /// A model to chat with, not one that only transcribes, speaks, draws or embeds.
        var chats: Bool {
            if let pipeline { return ["text-generation", "image-text-to-text", "any-to-any", "text2text-generation", "image-to-text", "conversational"].contains(pipeline) }
            let n = id.lowercased()
            return !["embed", "rerank", "tts", "asr", "whisper", "parakeet", "transcribe", "encoder", "audio", "vae", "diffusion", "flux", "wan2"].contains { n.contains($0) }
        }
        var name: String { id.split(separator: "/").last.map(String.init) ?? id }
        var owner: String { id.split(separator: "/").first.map(String.init) ?? "" }

        /// A first guess from search data alone; the repo's files refine it.
        var spec: ModelSpec? {
            guard let rt = runtime else { return nil }
            let named = ModelFit.params(fromName: id)
            var bits = ModelFit.bits(name: id, tags: tags)
            switch rt {
            case .gguf: bits = bits ?? 4.85          // Q4_K_M, the usual pick
            case .mlx: bits = bits ?? 16             // unquantized safetensors
            case .flashMoE: bits = bits ?? 4.5
            case .forge: break
            }
            let total = params ?? named.total
            var spec = ModelSpec(runtime: rt, totalParams: total, activeParams: named.active, bitsPerWeight: bits)
            if rt == .flashMoE, let w = ModelFit.weightBytes(spec) { spec.residentBytes = UInt64(w * 0.09) }
            return spec
        }
    }

    static func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url)
        r.timeoutInterval = 30
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return r
    }

    /// One with words in it that were typed: it's in the outbox.
    static func searching(_ url: URL) throws -> URLRequest { try request(url).leaving(.search) }

    /// Whether a repository can be downloaded right now, checked with one small API call.
    enum RepoStatus: Sendable, Equatable { case available, missing, needsAccess, unknown }

    static func repoStatus(_ repo: String) async -> RepoStatus {
        guard let url = URL(string: "https://huggingface.co/api/models/\(repo)") else { return .unknown }
        var r = request(url)
        r.timeoutInterval = 15
        guard let (_, resp) = try? await URLSession.shared.data(for: r),
              let http = resp as? HTTPURLResponse else { return .unknown }
        switch http.statusCode {
        case 200: return .available
        // Hugging Face answers 401 to an anonymous request for a repo that doesn't exist
        // (or is private), and 404 once a token is sent.
        case 401: return token == nil ? .missing : .needsAccess
        case 404: return .missing
        case 403: return .needsAccess
        default: return .unknown
        }
    }

    /// Whether a catalog model can be downloaded: a GitHub-hosted one by fetching the first
    /// byte of its first file, a Hugging Face one with repoStatus. (Not HEAD: GitHub redirects
    /// release files to a link signed for GET only, which answers HEAD with 401.)
    static func availability(of entry: CatalogEntry) async -> RepoStatus {
        guard entry.downloadBase != nil, let first = entry.files.first else { return await repoStatus(entry.repoId) }
        var r = URLRequest(url: entry.downloadURL(for: first))
        r.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        r.timeoutInterval = 15
        guard let (_, resp) = try? await URLSession.shared.data(for: r),
              let http = resp as? HTTPURLResponse else { return .unknown }
        switch http.statusCode {
        case 200...299: return .available
        case 404: return .missing
        default: return .unknown
        }
    }

    /// Plain words for a failed file download.
    static func describe(status: Int, file: String, source: String = "Hugging Face") -> String {
        switch status {
        case 401, 404:
            return "This model isn't on \(source) (\(file) not found). It may not be uploaded yet, or it's private."
        case 403:
            return "Hugging Face wants permission for this model: accept its terms on huggingface.co and save your token in Find on Hugging Face."
        case 429:
            return "Hugging Face is limiting downloads right now. Wait a minute, then tap Retry."
        case 500...599:
            return "Hugging Face is having trouble (error \(status)). Tap Retry in a bit."
        default:
            return "Downloading \(file) failed (HTTP \(status))."
        }
    }

    private static func get(_ url: URL) async throws -> JSONValue {
        let (d, resp) = try await URLSession.shared.data(for: searching(url))
        guard let http = resp as? HTTPURLResponse else { throw ProviderError("No response from Hugging Face.") }
        guard http.statusCode == 200 else {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw ProviderError(status: http.statusCode, "This repository needs a Hugging Face token with access to it (Settings → Models → Hugging Face token).")
            }
            if http.statusCode == 404 { throw ProviderError(status: 404, "No such repository on Hugging Face.") }
            throw ProviderError(status: http.statusCode, "Hugging Face answered \(http.statusCode).")
        }
        return JSONValue.parse(d) ?? .null
    }

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", mlx = "MLX", gguf = "GGUF", flashMoE = "Flash-MoE", vision = "Vision"
        var id: String { rawValue }
    }

    /// One search request; each result carries what the badges need (no per-model calls).
    static func search(_ query: String, filter: Filter = .all, sort: String = "downloads", limit: Int = 40) async throws -> [ModelInfo] {
        var c = URLComponents(string: "https://huggingface.co/api/models")!
        var items = [URLQueryItem(name: "limit", value: String(limit)),
                     URLQueryItem(name: "sort", value: sort), URLQueryItem(name: "direction", value: "-1")]
        var q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        switch filter {
        case .all: break
        case .mlx: items.append(URLQueryItem(name: "filter", value: "mlx"))
        case .gguf: items.append(URLQueryItem(name: "filter", value: "gguf"))
        case .flashMoE: q = q.isEmpty ? "FlashMoE" : q + " FlashMoE"
        case .vision:   // MLX models, and GGUF models with a vision file (mmproj)
            items.append(URLQueryItem(name: "pipeline_tag", value: "image-text-to-text"))
        }
        if !q.isEmpty { items.append(URLQueryItem(name: "search", value: q)) }
        // ("gguf" would add each model's whole chat template: ~15x the bytes; names and file sizes do instead)
        for e in ["downloads", "likes", "lastModified", "tags", "pipeline_tag", "library_name", "safetensors"] {
            items.append(URLQueryItem(name: "expand[]", value: e))
        }
        c.queryItems = items
        let j = try await get(c.url!)
        return (j.arrayValue ?? []).compactMap { m in
            guard let id = m["id"]?.stringValue ?? m["modelId"]?.stringValue else { return nil }
            let params = m["safetensors"]?["total"]?.doubleValue ?? m["gguf"]?["total"]?.doubleValue
            return ModelInfo(id: id, downloads: m["downloads"]?.intValue ?? 0, likes: m["likes"]?.intValue ?? 0,
                             updated: m["lastModified"]?.stringValue,
                             tags: (m["tags"]?.arrayValue ?? []).compactMap(\.stringValue),
                             pipeline: m["pipeline_tag"]?.stringValue, library: m["library_name"]?.stringValue,
                             params: params)
        }
    }

    /// "owner/name" from a repo id or a huggingface.co link.
    static func repoId(_ text: String) -> String? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for p in ["https://huggingface.co/", "http://huggingface.co/", "huggingface.co/", "hf.co/"] where s.hasPrefix(p) {
            s = String(s.dropFirst(p.count))
        }
        let parts = s.split(separator: "/").map(String.init)
        guard parts.count >= 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return parts[0] + "/" + parts[1]
    }

    /// Every file in the repo's main branch, with sizes.
    static func files(_ repo: String) async throws -> [RepoFile] {
        let url = URL(string: "https://huggingface.co/api/models/\(repo)/tree/main?recursive=true")!
        let j = try await get(url)
        return (j.arrayValue ?? []).compactMap { f in
            guard f["type"]?.stringValue == "file", let path = f["path"]?.stringValue else { return nil }
            let size = f["lfs"]?["size"]?.intValue ?? f["size"]?.intValue ?? 0
            return RepoFile(filename: path, sizeBytes: UInt64(max(0, size)))
        }
    }

    /// One thing to download from a repo: the Flash-MoE layout, the MLX folder,
    /// or one GGUF quant.
    struct Variant: Identifiable {
        var id: String { entry.id }
        var title: String
        var entry: CatalogEntry
        var spec: ModelSpec
    }

    struct Options {
        var variants: [Variant]
        /// Why nothing (or not everything) in the repo can run here.
        var problem: String?
    }

    /// A download's id in the catalogue: the repo, and which GGUF of it.
    static func entryID(_ repo: String, _ suffix: String? = nil) -> String {
        "hf-" + repo.replacingOccurrences(of: "/", with: "--") + (suffix.map { "--" + $0.replacingOccurrences(of: "/", with: "-") } ?? "")
    }

    /// The attention layout of the model a repo was made from (its card's base_model).
    static func baseLayout(_ repo: String) async -> AttentionLayout? {
        guard let info = try? await get(URL(string: "https://huggingface.co/api/models/\(repo)")!) else { return nil }
        let base = info["cardData"]?["base_model"]
        guard let b = base?.stringValue ?? base?.arrayValue?.first?.stringValue, b != repo, b.contains("/"),
              let url = URL(string: "https://huggingface.co/\(b)/resolve/main/config.json"),
              let config = try? await get(url) else { return nil }
        return AttentionLayout(config: config)
    }

    /// What the repo offers this phone, with sizes from its file list.
    static func options(_ repo: String, info: ModelInfo? = nil) async throws -> Options {
        let all = try await files(repo)
        let names = Set(all.map(\.filename))
        let named = ModelFit.params(fromName: repo)
        let total = info?.params ?? named.total
        let short = repo.split(separator: "/").last.map(String.init) ?? repo

        // Flash-MoE layout
        let experts = all.filter { $0.filename.hasPrefix("packed_experts/") || $0.filename.hasPrefix("packed_experts_tiered/") }
        if names.contains("config.json"), names.contains("model_weights.bin"), !experts.isEmpty {
            let skip: (String) -> Bool = { p in
                let lower = p.lowercased()
                return lower.hasSuffix(".md") || lower.hasSuffix(".png") || lower.hasSuffix(".jpg") || lower.hasSuffix(".gif")
                    || lower == ".gitattributes" || lower.hasSuffix(".safetensors") || lower.hasSuffix(".safetensors.index.json")
                    || lower.hasPrefix("original/") || lower.hasPrefix(".")
            }
            let wanted = all.filter { !skip($0.filename) }
                .sorted { ($0.filename.hasPrefix("packed_") ? 1 : 0, $0.filename) < ($1.filename.hasPrefix("packed_") ? 1 : 0, $1.filename) }
            let size = wanted.reduce(0) { $0 + $1.sizeBytes }
            let layers = Set(experts.compactMap { $0.filename.split(separator: "/").last.map(String.init) }.filter { $0.hasPrefix("layer_") }).count
            let tiered = experts.contains { $0.filename.hasPrefix("packed_experts_tiered/") }
            let resident = all.first { $0.filename == "model_weights.bin" }?.sizeBytes
            let entry = CatalogEntry(id: entryID(repo), displayName: short, repoId: repo,
                                     description: "Added from Hugging Face (\(repo)).", totalSizeBytes: size,
                                     quantization: tiered ? "tiered" : "from repo", expertLayers: layers, files: wanted)
            let spec = ModelSpec(runtime: .flashMoE, totalParams: total, activeParams: named.active,
                                 weightBytes: size, residentBytes: resident, contextTokens: 8192)
            return Options(variants: [Variant(title: "Flash-MoE (streams experts from storage)", entry: entry, spec: spec)])
        }

        var variants: [Variant] = []
        var problem: String?
        let config = names.contains("config.json")
            ? try? await get(URL(string: "https://huggingface.co/\(repo)/resolve/main/config.json")!) : nil
        // the real KV cache size; GGUF repos rarely carry config.json, so read the model they were made from
        var layout = config.flatMap { AttentionLayout(config: $0) }
        if layout == nil, all.contains(where: { $0.filename.lowercased().hasSuffix(".gguf") }) {
            layout = await baseLayout(repo)
        }

        // GGUF: one variant per quant; split files ("-00001-of-00003") download together
        let ggufs = all.filter { $0.filename.lowercased().hasSuffix(".gguf") }
        let models = ggufs.filter {
            !$0.filename.lowercased().contains("mmproj") && !$0.filename.lowercased().contains("imatrix") && ModelFit.runsAlone(gguf: $0.filename)
        }
        // the vision file (mmproj) that lets the model read photos: the smallest one
        let mmproj = ggufs.filter { $0.filename.lowercased().contains("mmproj") }.min { $0.sizeBytes < $1.sizeBytes }
        if !models.isEmpty {
            let splitRE = try? NSRegularExpression(pattern: "-\\d{5}-of-\\d{5}(?=\\.gguf$)", options: [.caseInsensitive])
            var groups: [String: [RepoFile]] = [:]
            for f in models {
                let key = splitRE?.stringByReplacingMatches(in: f.filename, range: NSRange(f.filename.startIndex..., in: f.filename), withTemplate: "") ?? f.filename
                groups[key, default: []].append(f)
            }
            for (key, parts) in groups {
                let parts = parts.sorted { $0.filename < $1.filename }
                let size = parts.reduce(0) { $0 + $1.sizeBytes }
                let quant = ModelFit.ggufQuant(key)
                let label = quant ?? ((key as NSString).lastPathComponent as NSString).deletingPathExtension
                let files = parts + (mmproj.map { [$0] } ?? [])
                let entry = CatalogEntry(id: entryID(repo, label), displayName: "\(short) · \(label)", repoId: repo,
                                         description: "GGUF \(label) from \(repo).",
                                         totalSizeBytes: files.reduce(0) { $0 + $1.sizeBytes },
                                         quantization: label, expertLayers: 0, files: files,
                                         runtime: ModelRuntime.gguf.rawValue, mainFile: parts[0].filename,
                                         vision: mmproj != nil, visionFile: mmproj?.filename)
                // the vision file stays in memory too
                let bits = quant.flatMap { ModelFit.ggufBits[$0.replacingOccurrences(of: "UD-", with: "")] }
                let spec = ModelSpec(runtime: .gguf, totalParams: total, activeParams: named.active,
                                     weightBytes: size + (mmproj?.sizeBytes ?? 0), bitsPerWeight: bits, attention: layout)
                variants.append(Variant(title: label + (mmproj != nil ? " · reads images" : ""), entry: entry, spec: spec))
                // the vision file can be what stops a big model fitting: offer it without
                if let mm = mmproj, mm.sizeBytes > 1_000_000_000 || size + mm.sizeBytes > 5_000_000_000 {
                    let text = CatalogEntry(id: entryID(repo, label + "-text"), displayName: "\(short) · \(label)", repoId: repo,
                                            description: "GGUF \(label) from \(repo), text only.",
                                            totalSizeBytes: size, quantization: label, expertLayers: 0, files: parts,
                                            runtime: ModelRuntime.gguf.rawValue, mainFile: parts[0].filename)
                    let textSpec = ModelSpec(runtime: .gguf, totalParams: total, activeParams: named.active,
                                             weightBytes: size, bitsPerWeight: bits, attention: layout)
                    variants.append(Variant(title: label + " · text only", entry: text, spec: textSpec))
                }
            }
            variants.sort { $0.entry.totalSizeBytes < $1.entry.totalSizeBytes }
            // the same type twice (once with a draft head built in): the smaller one is the plain model
            var seen = Set<String>()
            variants = variants.filter { seen.insert($0.entry.id).inserted }
            // a recommended model: what is known about it is exact
            for (i, v) in variants.enumerated() {
                guard let pick = SuggestedModels.all.first(where: { $0.entryId == v.entry.id }) else { continue }
                variants[i].spec = pick.spec
            }
        }

        // MLX: config.json + safetensors, if the engine knows the architecture
        let tensors = all.filter { $0.filename.hasSuffix(".safetensors") && !$0.filename.hasPrefix("original/") && !$0.filename.contains("/") }
        if names.contains("config.json"), !tensors.isEmpty {
            let type = config?["model_type"]?.stringValue ?? config?["text_config"]?["model_type"]?.stringValue ?? ""
            let visionType = ModelFit.mlxVisionTypes.contains(type) && (config?["vision_config"] != nil || info?.vision == true)
            if ModelFit.mlxTextTypes.contains(type) || ModelFit.mlxVisionTypes.contains(type) {
                let keep: Set<String> = ["json", "safetensors", "jinja", "txt", "model", "tiktoken"]
                let wanted = all.filter { f in
                    !f.filename.contains("/") && !f.filename.hasPrefix(".")
                        && keep.contains((f.filename as NSString).pathExtension.lowercased())
                }.sorted { ($0.filename.hasSuffix(".safetensors") ? 1 : 0, $0.filename) < ($1.filename.hasSuffix(".safetensors") ? 1 : 0, $1.filename) }
                let size = wanted.reduce(0) { $0 + $1.sizeBytes }
                let weights = tensors.reduce(0) { $0 + $1.sizeBytes }
                let qbits = config?["quantization"]?["bits"]?.doubleValue ?? config?["quantization_config"]?["bits"]?.doubleValue
                let entry = CatalogEntry(id: entryID(repo), displayName: short, repoId: repo,
                                         description: "MLX \(type) from \(repo).", totalSizeBytes: size,
                                         quantization: qbits.map { "\(Int($0))-bit" } ?? "16-bit", expertLayers: 0, files: wanted,
                                         runtime: ModelRuntime.mlx.rawValue, mainFile: nil, vision: visionType)
                let spec = ModelSpec(runtime: .mlx, totalParams: total, activeParams: named.active, weightBytes: weights,
                                     bitsPerWeight: qbits.map { $0 + 0.5 } ?? 16, attention: layout)
                variants.insert(Variant(title: "MLX\(qbits.map { " \(Int($0))-bit" } ?? "")\(visionType ? " · reads images" : "")",
                                        entry: entry, spec: spec), at: 0)
            } else if variants.isEmpty {
                problem = type.isEmpty
                    ? "This repo has no config the MLX engine can read."
                    : "The MLX engine doesn't support the \"\(type)\" architecture yet. Search for a GGUF version of this model."
            }
        }

        if variants.isEmpty && problem == nil {
            problem = "Nothing here runs on a phone: the app runs MLX, GGUF and Flash-MoE models. Search for an MLX or GGUF version (for example \"\(short) GGUF\")."
        }
        return Options(variants: variants, problem: problem)
    }
}

/// Repos the user added from Hugging Face.
enum CustomModels {
    private static let key = "models.custom"

    static var entries: [CatalogEntry] {
        guard let d = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([CatalogEntry].self, from: d)) ?? []
    }

    static func add(_ e: CatalogEntry) {
        var all = entries.filter { $0.id != e.id }
        all.append(e)
        UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: key)
    }

    static func remove(_ id: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(entries.filter { $0.id != id }), forKey: key)
    }
}
