/*
 * ImageServers.swift — make images on your computer's graphics card:
 * Stable Diffusion WebUI / Forge / SD.Next (the /sdapi API, started with
 * --api --listen) or ComfyUI (--listen 0.0.0.0), on your own network.
 * Picked like any image generator (Settings → Tools → Images); editing uses
 * img2img.
 */

import Foundation
import UIKit
import HubKit

struct ImageServer: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case webui, comfy }
    var id = UUID()
    var name: String
    var kind: Kind
    /// e.g. http://192.168.1.20:7860
    var baseURL: String
    /// ComfyUI: the checkpoint to load (nil: the first one).
    var checkpoint: String?
    /// ComfyUI: your own workflow in API format, with %prompt% (and %seed%, %image%).
    var workflow: String?
    var steps = 25
    var width = 1024
    var height = 1024
    /// How much an edit may change the picture (img2img denoise), 0…1.
    var editStrength = 0.6

    var source: String { "server:\(id.uuidString)" }
    var kindName: String { kind == .webui ? "Stable Diffusion WebUI" : "ComfyUI" }
}

enum ImageServers {
    private static let key = "hub.imageServers"

    static var all: [ImageServer] {
        get { (UserDefaults.standard.data(forKey: key)).flatMap { try? JSONDecoder().decode([ImageServer].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    static func server(source: String) -> ImageServer? {
        guard source.hasPrefix("server:"), let id = UUID(uuidString: String(source.dropFirst(7))) else { return nil }
        return all.first { $0.id == id }
    }

    static func update(_ s: ImageServer) {
        var list = all
        if let i = list.firstIndex(where: { $0.id == s.id }) { list[i] = s } else { list.append(s) }
        all = list
    }

    static func remove(_ id: UUID) { all.removeAll { $0.id == id } }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 600
        return URLSession(configuration: c)
    }()

    // MARK: finding

    /// Looks for WebUI (7860) and ComfyUI (8188) on a computer; adds what answers.
    static func find(host: String, computer: String) async -> [String] {
        let h = host.trimmingCharacters(in: .whitespaces)
        let quick = URLSessionConfiguration.ephemeral
        quick.timeoutIntervalForRequest = 4
        let probe = URLSession(configuration: quick)
        var lines: [String] = []
        let candidates: [(ImageServer.Kind, Int, String)] = [(.webui, 7860, "/sdapi/v1/sd-models"), (.comfy, 8188, "/system_stats")]
        for (kind, port, path) in candidates {
            let base = "http://\(h):\(port)"
            let label = kind == .webui ? "Stable Diffusion WebUI" : "ComfyUI"
            if all.contains(where: { $0.baseURL == base }) { lines.append("\(label): already added"); continue }
            guard let url = URL(string: base + path) else { continue }
            let answer = try? await probe.data(from: url)
            guard (answer?.1 as? HTTPURLResponse)?.statusCode == 200 else {
                lines.append("\(label): not found. Start it with \(kind == .webui ? "--api --listen" : "--listen")."); continue
            }
            update(ImageServer(name: "\(computer) · \(label)", kind: kind, baseURL: base))
            lines.append("\(label): added")
        }
        return lines
    }

    /// ComfyUI checkpoints it can load.
    static func checkpoints(_ s: ImageServer) async throws -> [String] {
        guard let url = URL(string: s.baseURL + "/object_info/CheckpointLoaderSimple") else { throw ProviderError("Bad address") }
        let (d, resp) = try await session.data(from: url)
        try check(resp, d)
        let j = JSONValue.parse(d)
        return j?["CheckpointLoaderSimple"]?["input"]?["required"]?["ckpt_name"]?[0]?.arrayValue?.compactMap(\.stringValue) ?? []
    }

    // MARK: making images

    static func generate(_ s: ImageServer, prompt: String, size: String?, inputs: [ImageGen.Input]) async throws -> (Data, String) {
        var w = s.width, h = s.height
        if let size, let wh = parse(size) { w = wh.0; h = wh.1 }
        switch s.kind {
        case .webui: return try await webui(s, prompt: prompt, width: w, height: h, input: inputs.first)
        case .comfy: return try await comfy(s, prompt: prompt, width: w, height: h, input: inputs.first)
        }
    }

    static func parse(_ size: String) -> (Int, Int)? {
        let p = size.lowercased().split(separator: "x").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard p.count == 2, p[0] >= 256, p[1] >= 256, p[0] <= 2048, p[1] <= 2048 else { return nil }
        return (p[0] / 8 * 8, p[1] / 8 * 8)
    }

    private static func webui(_ s: ImageServer, prompt: String, width: Int, height: Int, input: ImageGen.Input?) async throws -> (Data, String) {
        var body: [String: Any] = ["prompt": prompt, "negative_prompt": "blurry, low quality, watermark",
                                   "steps": s.steps, "width": width, "height": height, "cfg_scale": 7]
        var path = "/sdapi/v1/txt2img"
        if let input {
            path = "/sdapi/v1/img2img"
            body["init_images"] = [input.data.base64EncodedString()]
            body["denoising_strength"] = s.editStrength
            if let img = UIImage(data: input.data) {
                body["width"] = Int(img.size.width) / 8 * 8
                body["height"] = Int(img.size.height) / 8 * 8
            }
        }
        let d = try await post(s, path, json: body)
        guard let b64 = JSONValue.parse(d)?["images"]?[0]?.stringValue,
              let img = Data(base64Encoded: b64.components(separatedBy: ",").last ?? b64) else {
            throw ProviderError("\(s.name) returned no image.")
        }
        return (img, "image/png")
    }

    private static func comfy(_ s: ImageServer, prompt: String, width: Int, height: Int, input: ImageGen.Input?) async throws -> (Data, String) {
        var uploaded: String?
        if let input { uploaded = try await comfyUpload(s, input) }
        let seed = Int.random(in: 0..<Int(Int32.max))
        var template = s.workflow ?? ""
        if template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var ckpt = s.checkpoint
            if ckpt == nil { ckpt = try await checkpoints(s).first }
            guard let ckpt else { throw ProviderError("ComfyUI has no checkpoints in models/checkpoints.") }
            template = defaultGraph(checkpoint: ckpt, steps: s.steps, width: width, height: height,
                                    edit: uploaded != nil, denoise: s.editStrength)
        }
        var text = template.replacingOccurrences(of: "%prompt%", with: escape(prompt))
        text = text.replacingOccurrences(of: "%seed%", with: String(seed))
        if let uploaded { text = text.replacingOccurrences(of: "%image%", with: escape(uploaded)) }
        guard let data = text.data(using: .utf8), let graph = try? JSONSerialization.jsonObject(with: data) else {
            throw ProviderError("The custom ComfyUI workflow isn't valid JSON. Export it with \"Save (API Format)\".")
        }
        let queued = try await post(s, "/prompt", json: ["prompt": graph, "client_id": UUID().uuidString])
        let qj = JSONValue.parse(queued)
        guard let promptId = qj?["prompt_id"]?.stringValue else {
            throw ProviderError("ComfyUI refused the workflow: \(String(data: queued, encoding: .utf8)?.prefix(300) ?? "")")
        }
        let deadline = Date().addingTimeInterval(600)
        while Date() < deadline {
            try await Task.sleep(for: .seconds(1))
            guard let url = URL(string: s.baseURL + "/history/\(promptId)") else { break }
            let (d, _) = try await session.data(from: url)
            guard let entry = JSONValue.parse(d)?[promptId] else { continue }
            if entry["status"]?["status_str"]?.stringValue == "error" {
                throw ProviderError("ComfyUI stopped with an error. Check its window on the computer.")
            }
            for (_, node) in entry["outputs"]?.objectValue ?? [:] {
                guard let img = node["images"]?[0], let name = img["filename"]?.stringValue else { continue }
                var c = URLComponents(string: s.baseURL + "/view")!
                c.queryItems = [URLQueryItem(name: "filename", value: name),
                                URLQueryItem(name: "subfolder", value: img["subfolder"]?.stringValue ?? ""),
                                URLQueryItem(name: "type", value: img["type"]?.stringValue ?? "output")]
                let (data, resp) = try await session.data(from: c.url!)
                try check(resp, data)
                return (data, name.lowercased().hasSuffix(".jpg") ? "image/jpeg" : "image/png")
            }
        }
        throw ProviderError("ComfyUI took longer than 10 minutes.")
    }

    /// Checkpoint → text → sampler → image (API-format JSON with %prompt%,
    /// %seed% and, for edits, %image%: img2img from the uploaded picture).
    static func defaultGraph(checkpoint: String, steps: Int, width: Int, height: Int, edit: Bool, denoise: Double) -> String {
        let latent = edit
            ? #""10": {"class_type": "LoadImage", "inputs": {"image": "%image%"}}, "11": {"class_type": "VAEEncode", "inputs": {"pixels": ["10", 0], "vae": ["4", 2]}}"#
            : "\"5\": {\"class_type\": \"EmptyLatentImage\", \"inputs\": {\"width\": \(width), \"height\": \(height), \"batch_size\": 1}}"
        let latentRef = edit ? #"["11", 0]"# : #"["5", 0]"#
        return """
        {
          "4": {"class_type": "CheckpointLoaderSimple", "inputs": {"ckpt_name": "\(escape(checkpoint))"}},
          "6": {"class_type": "CLIPTextEncode", "inputs": {"text": "%prompt%", "clip": ["4", 1]}},
          "7": {"class_type": "CLIPTextEncode", "inputs": {"text": "blurry, low quality, watermark", "clip": ["4", 1]}},
          \(latent),
          "3": {"class_type": "KSampler", "inputs": {"seed": %seed%, "steps": \(steps), "cfg": 7, "sampler_name": "euler",
                "scheduler": "normal", "denoise": \(edit ? denoise : 1.0), "model": ["4", 0], "positive": ["6", 0],
                "negative": ["7", 0], "latent_image": \(latentRef)}},
          "8": {"class_type": "VAEDecode", "inputs": {"samples": ["3", 0], "vae": ["4", 2]}},
          "9": {"class_type": "SaveImage", "inputs": {"filename_prefix": "hub", "images": ["8", 0]}}
        }
        """
    }

    private static func comfyUpload(_ s: ImageServer, _ input: ImageGen.Input) async throws -> String {
        let boundary = "hub-\(UUID().uuidString)"
        var body = Data()
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"hub-\(UUID().uuidString.prefix(8)).jpg\"\r\nContent-Type: \(input.mimeType)\r\n\r\n".data(using: .utf8)!)
        body.append(input.data)
        body.append("\r\n--\(boundary)\r\nContent-Disposition: form-data; name=\"overwrite\"\r\n\r\ntrue\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        guard let url = URL(string: s.baseURL + "/upload/image") else { throw ProviderError("Bad address") }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        r.httpBody = body
        let (d, resp) = try await session.data(for: r)
        try check(resp, d)
        guard let name = JSONValue.parse(d)?["name"]?.stringValue else { throw ProviderError("ComfyUI didn't take the image.") }
        let sub = JSONValue.parse(d)?["subfolder"]?.stringValue ?? ""
        return sub.isEmpty ? name : "\(sub)/\(name)"
    }

    private static func post(_ s: ImageServer, _ path: String, json: [String: Any]) async throws -> Data {
        guard let url = URL(string: s.baseURL + path) else { throw ProviderError("Bad address: \(s.baseURL)") }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: json)
        do {
            let (d, resp) = try await session.data(for: r)
            try check(resp, d)
            return d
        } catch let e as URLError {
            throw ProviderError("Couldn't reach \(s.name) (\(e.localizedDescription)). Is the computer on and the server running?")
        }
    }

    private static func check(_ resp: URLResponse, _ d: Data) throws {
        guard let http = resp as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: d, encoding: .utf8)?.prefix(300) ?? ""
            throw ProviderError(status: http.statusCode, "The image server said \(http.statusCode): \(body)")
        }
    }

    /// The text as it goes inside a JSON string.
    static func escape(_ s: String) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: [s]), var t = String(data: d, encoding: .utf8) else { return s }
        t.removeFirst(2); t.removeLast(2)
        return t
    }
}
