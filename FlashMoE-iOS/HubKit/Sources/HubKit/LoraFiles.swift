/*
 * LoraFiles.swift — LoRAs for the phone's picture models: small add-on files that teach a model
 * a style or a subject. This reads what Hugging Face says about a LoRA (its pictures, the words
 * that call it, its files) and which model a file was made for, from the file's own header.
 */

import Foundation

/// One LoRA repository on Hugging Face.
public struct LoraListing: Identifiable, Hashable, Sendable {
    public var id: String
    public var downloads: Int
    public var likes: Int
    /// An example made with it.
    public var picture: String?
    /// Words its maker trained it on: without them many LoRAs do nothing.
    public var words: String?
    public var license: String?
    /// The .safetensors files, best guess first.
    public var files: [String]
    /// Left out of the list: adult ones (marked or named so), ones that put a real person's face
    /// or body on someone else, speed-ups, and training tools that aren't a style.
    public var adult: Bool

    public init(id: String, downloads: Int = 0, likes: Int = 0, picture: String? = nil, words: String? = nil,
                license: String? = nil, files: [String] = [], adult: Bool = false) {
        self.id = id; self.downloads = downloads; self.likes = likes; self.picture = picture; self.words = words
        self.license = license; self.files = files; self.adult = adult
    }

    public var name: String { Self.readable(id.split(separator: "/").last.map(String.init) ?? id) }
    public var owner: String { id.split(separator: "/").first.map(String.init) ?? "" }

    /// The search that finds LoRAs for `base` ("black-forest-labs/FLUX.2-klein-4B").
    public static func searchURL(base: String, query: String, limit: Int = 60) -> URL? {
        var c = URLComponents(string: "https://huggingface.co/api/models")
        c?.queryItems = [URLQueryItem(name: "filter", value: "base_model:adapter:\(base)")]
            + (query.isEmpty ? [] : [URLQueryItem(name: "search", value: query)])
            + [URLQueryItem(name: "sort", value: "downloads"), URLQueryItem(name: "limit", value: String(limit))]
            + ["cardData", "siblings", "downloads", "likes", "tags"].map { URLQueryItem(name: "expand[]", value: $0) }
        return c?.url
    }

    /// What the search answered: LoRAs with a file to download, adult ones left out, and so are
    /// the stores of hundreds of files with no pictures to choose by.
    public static func read(_ data: Data) -> [LoraListing] {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        return list.compactMap(read).filter { !$0.files.isEmpty && $0.files.count <= 60 && !$0.adult }
    }

    static func read(_ m: [String: Any]) -> LoraListing? {
        guard let id = m["id"] as? String else { return nil }
        let card = m["cardData"] as? [String: Any] ?? [:]
        let tags = m["tags"] as? [String] ?? []
        let siblings = (m["siblings"] as? [[String: Any]] ?? []).compactMap { $0["rfilename"] as? String }
        let widgets = card["widget"] as? [[String: Any]] ?? []
        let picture = widgets.lazy.compactMap { ($0["output"] as? [String: Any])?["url"] as? String }.compactMap { link(repo: id, $0) }.first
            ?? siblings.first { isPicture($0) }.flatMap { link(repo: id, $0) }
        return LoraListing(id: id, downloads: m["downloads"] as? Int ?? 0, likes: m["likes"] as? Int ?? 0, picture: picture,
                           words: words(card["instance_prompt"]), license: card["license"] as? String,
                           files: weights(siblings), adult: isAdult(id: id, tags: tags + (card["tags"] as? [String] ?? [])))
    }

    static func isPicture(_ file: String) -> Bool {
        ["png", "jpg", "jpeg", "webp"].contains((file as NSString).pathExtension.lowercased())
    }

    /// A picture's address, from a full link or a path in the repository. Only from Hugging Face.
    static func link(repo: String, _ s: String) -> String? {
        if s.hasPrefix("https://huggingface.co/") || s.hasPrefix("https://cdn-uploads.huggingface.co/") { return isPicture(s) ? s : nil }
        guard !s.contains("://"), isPicture(s) else { return nil }
        let path = s.hasPrefix("./") ? String(s.dropFirst(2)) : s
        guard let p = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return "https://huggingface.co/\(repo)/resolve/main/\(p)"
    }

    /// The words that call the LoRA, when its maker gave some that can go in front of a prompt.
    static func words(_ v: Any?) -> String? {
        guard var s = (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        while let l = s.last, ".,;:".contains(l) { s.removeLast() }
        guard !s.isEmpty, s.count <= 80, !["none", "null", "-", "n/a"].contains(s.lowercased()), !s.contains("\n") else { return nil }
        return s
    }

    /// The LoRA files of a repository: the ComfyUI version first, training leftovers left out.
    static func weights(_ files: [String]) -> [String] {
        let all = files.filter { $0.lowercased().hasSuffix(".safetensors") }
            .filter { f in !["optimizer", "checkpoint-", "text_encoder", "ema_", "_ema"].contains { f.lowercased().contains($0) } }
            .filter { !isAdult(id: $0, tags: []) }
        return all.sorted { a, b in
            let x = a.lowercased().contains("comfy") ? 0 : 1, y = b.lowercased().contains("comfy") ? 0 : 1
            return x != y ? x < y : a.localizedStandardCompare(b) == .orderedAscending
        }
    }

    static func isAdult(id: String, tags: [String]) -> Bool {
        if tags.contains("not-for-all-audiences") { return true }
        let marks = ["nsfw", "porn", "hentai", "nude", "nudity", "naked", "undress", "uncensored", "erotic", "sex", "xxx",
                     "genital", "vagin", "penis", "boob", "breast", "topless", "cumshot", "closeupcum", "thickcum", "blowjob", "fetish",
                     "faceswap", "headswap", "bodyswap", "characterswap", "tryoff", "tryon", "clothesremov", "removecloth", "trainingadapter"]
        // speed-ups ("4-steps", "dmd"): the phone's models have theirs, and a second one ruins the picture
        if id.range(of: #"(^|\D)\d{1,2}[-_ ]?steps?(?![a-z])|(^|[-_/ ])dmd"#, options: [.regularExpression, .caseInsensitive]) != nil { return true }
        // "Face-Swap" and "face_swap" are the same word
        let text = ([id] + tags.filter { !$0.contains(":") }).joined(separator: " ").lowercased().filter { !"-_".contains($0) }
        return marks.contains { text.contains($0) }
    }

    /// "pixel_art_style_lora_z_image_turbo" → "Pixel art style": the model's own name and the
    /// word LoRA say nothing in a list of that model's LoRAs.
    static func readable(_ repo: String) -> String {
        var s = repo.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        let noise = [#"\bflux\s?\.?2?\b"#, #"\bklein\b"#, #"\bz\s?image\b"#, #"\bqwen\s?image\b"#, #"\bqwen\b"#, #"\bmoss\s?image\b"#,
                     #"\bturbo\b"#, #"\bsft\b"#, #"\bloras?\b"#, #"\b[49]b\b"#, #"\bbase\b"#, #"\b2\.1\b"#]
        for n in noise { s = s.replacingOccurrences(of: n, with: " ", options: [.regularExpression, .caseInsensitive]) }
        let words = s.split(separator: " ").filter { $0 != "." }.map(String.init)
        guard !words.isEmpty else { return repo }
        let out = words.joined(separator: " ")
        return out.prefix(1).uppercased() + out.dropFirst()
    }
}

/// Which of the phone's picture models a LoRA file fits, from its tensors' names and shapes.
public enum LoraFit {
    /// A safetensors file's tensors and their shapes, from its header alone.
    public static func shapes(_ file: URL) throws -> [String: [Int]] {
        let fh = try FileHandle(forReadingFrom: file)
        defer { try? fh.close() }
        guard let head = try fh.read(upToCount: 8), head.count == 8 else { return [:] }
        let n = head.enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << (8 * UInt64($1.offset)) }
        guard n > 1, n < 50_000_000, let json = try fh.read(upToCount: Int(n)),
              let top = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { return [:] }
        return top.compactMapValues { ($0 as? [String: Any])?["shape"] as? [Int] }
    }

    /// The pack a LoRA with these tensors was made for, or nil when it's for something else.
    public static func pack(_ shapes: [String: [Int]]) -> String? {
        // what the small "down" half of each pair reads: the width of the model's layers
        var widths: [Int: Int] = [:]
        var downs = 0
        for (k, s) in shapes where s.count >= 2 && (k.contains("lora_A") || k.contains("lora_down") || k.contains("lora.down") || k.contains("layer.down")) {
            widths[s[1], default: 0] += 1; downs += 1
        }
        guard downs > 0 else { return nil }
        func has(_ parts: String...) -> Bool { shapes.keys.contains { k in parts.contains { k.contains($0) } } }
        func wide(_ w: Int) -> Bool { (widths[w] ?? 0) * 3 >= downs }
        if has("double_blocks", "single_blocks", "single_transformer_blocks") { return wide(3072) ? "comfy-flux2-klein" : nil }
        // the older Qwen-Image also has transformer_blocks, 3072 wide and with a text side of its own
        if has("transformer_blocks") { return wide(4096) && !has("add_q_proj", "txt_mlp") ? "comfy-qwen-image" : nil }
        if has("feed_forward", "attention.to_", "attention_to_", "attention.qkv", "adaLN_modulation"), wide(3840) { return "comfy-zimage-turbo" }
        if has(".proj.q", ".proj.k", ".proj.v", "_proj_q", "_proj_k", "_proj_v") { return "comfy-moss-image" }
        return nil
    }
}
