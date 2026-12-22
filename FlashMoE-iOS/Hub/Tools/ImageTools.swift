/*
 * ImageTools.swift — image generation and editing: OpenAI-style image APIs,
 * Gemini image models, Apple's on-device Image Playground (free, no key,
 * new images only), or models on the phone: Core ML Stable Diffusion ("local:")
 * and the ComfyUI packs, Z-Image Turbo, FLUX.2 klein and MOSS-Image ("comfy:").
 */

import Foundation
import UIKit
import HubKit
#if canImport(ImagePlayground)
import ImagePlayground
#endif

enum ImageGen {
    static let sourceKey = "hub.imageSource"   // "apple" or a provider UUID

    /// An image given to the generator to change (JPEG, at most 1536 px a side).
    struct Input { var data: Data; var mimeType: String }

    /// Generate one image, or edit `inputs` when given; returns PNG/JPEG data and its mime type.
    @MainActor
    static func generate(prompt: String, size: String?, providers: ProviderStore, inputs: [Input] = []) async throws -> (Data, String) {
        let source = UserDefaults.standard.string(forKey: sourceKey) ?? defaultSource(providers)
        if source.hasPrefix("comfy:") {
            guard var pack = ComfyPacks.pack(String(source.dropFirst(6))) else {
                throw ProviderError("That image model isn't available any more. Pick another under Settings → Tools → Images.")
            }
            // edits go to FLUX.2 klein when it's on the phone: it follows "change X" prompts,
            // where the others can only redraw the whole picture
            if !inputs.isEmpty, let klein = ComfyPacks.pack("comfy-flux2-klein"), ComfyPacks.isInstalled(klein) { pack = klein }
            return (try await ComfyHost.shared.picture(pack, prompt: prompt, size: size, start: inputs.first?.data), "image/png")
        }
        if source.hasPrefix("local:") {
            return try await local(String(source.dropFirst(6)), prompt: prompt, inputs: inputs)
        }
        if let server = ImageServers.server(source: source) {
            return try await ImageServers.generate(server, prompt: prompt, size: size, inputs: inputs)
        }
        if source != "apple", let id = UUID(uuidString: source), let p = providers.provider(id), let model = p.imageModel {
            let key = providers.apiKey(id)
            switch p.kind {
            case .gemini: return try await gemini(p, key: key, model: model, prompt: prompt, inputs: inputs)
            default:
                if inputs.isEmpty { return try await openAI(p, key: key, model: model, prompt: prompt, size: size) }
                return try await openAIEdit(p, key: key, model: model, prompt: prompt, size: size, inputs: inputs)
            }
        }
        if !inputs.isEmpty {
            throw ProviderError("Image Playground can only make new images. To edit pictures, add an image model to an OpenAI (gpt-image-1) or Gemini (gemini-2.5-flash-image) provider in Settings, and pick it under Settings → Tools.")
        }
        return try await apple(prompt)
    }

    /// A Stable Diffusion model on the phone (Create tab), with its own default settings.
    @MainActor
    private static func local(_ id: String, prompt: String, inputs: [Input]) async throws -> (Data, String) {
        guard let m = DiffusionCatalog.installed().first(where: { $0.id == id }) else {
            throw ProviderError("That image model isn't on this phone any more. Pick another under Settings → Tools → Images, or download one in the Create tab.")
        }
        var req = DiffusionRequest(prompt: prompt, steps: m.steps, guidance: m.guidance)
        req.previews = false
        if let first = inputs.first, let img = UIImage(data: first.data) {
            guard m.canEdit else {
                throw ProviderError("\(m.name) can only make new pictures. To change a picture on the phone, download Stable Diffusion 1.5 in the Create tab.")
            }
            req.start = img
            req.strength = 0.6
        }
        let results = try await LocalDiffusion.shared.generate(m, req)
        guard let png = results.first?.image.pngData() else { throw ProviderError("The model returned no picture.") }
        return (png, "image/png")
    }

    /// Prepares attachments for editing: decoded, downscaled, re-encoded as JPEG.
    static func inputs(from attachments: [Attachment], limit: Int = 4) -> [Input] {
        attachments.filter { $0.kind == .image }.suffix(limit).compactMap { a in
            guard let d = AttachmentStore.data(a), let img = UIImage(data: d) else { return nil }
            let side = max(img.size.width, img.size.height)
            let scale = side > 1536 ? 1536 / side : 1
            let size = CGSize(width: (img.size.width * scale).rounded(), height: (img.size.height * scale).rounded())
            let format = UIGraphicsImageRendererFormat.default(); format.scale = 1
            let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
            guard let jpeg = resized.jpegData(compressionQuality: 0.9) else { return nil }
            return Input(data: jpeg, mimeType: "image/jpeg")
        }
    }

    /// Images in the newest message that has any (what the user attached, or one made earlier).
    static func recentImages(in conv: Conversation?) -> [Attachment] {
        for m in (conv?.messages ?? []).reversed() {
            let imgs = m.parts.compactMap { p -> Attachment? in
                switch p {
                case .attachment(let a) where a.kind == .image: return a
                case .generatedImage(let a): return a
                default: return nil
                }
            }
            if !imgs.isEmpty { return imgs }
        }
        return []
    }

    /// The picture maker that's set, and where it runs.
    @MainActor
    static func maker(_ providers: ProviderStore) -> (name: String, place: SendPlan.Place) {
        let source = UserDefaults.standard.string(forKey: sourceKey) ?? defaultSource(providers)
        if source.hasPrefix("comfy:") { return (ComfyPacks.pack(String(source.dropFirst(6)))?.name ?? "ComfyUI", .phone) }
        if source.hasPrefix("local:") { return (DiffusionCatalog.installed().first { $0.id == source.dropFirst(6) }?.name ?? "Stable Diffusion", .phone) }
        if let s = ImageServers.server(source: source) { return (s.name, .computer(s.name)) }
        if let id = UUID(uuidString: source), let p = providers.provider(id) { return (p.imageModel ?? p.name, .cloud(p.name)) }
        return ("Image Playground", .phone)
    }

    @MainActor
    static func defaultSource(_ providers: ProviderStore) -> String {
        if let p = providers.cloudProviders.first(where: { $0.imageModel != nil && providers.apiKey($0.id) != nil }) { return p.id.uuidString }
        // a ComfyUI pack on the phone beats Image Playground for most prompts
        if let pack = ComfyPacks.all.first(where: ComfyPacks.isInstalled) { return "comfy:" + pack.id }
        return "apple"
    }

    static func openAI(_ p: ProviderConfig, key: String?, model: String, prompt: String, size: String?) async throws -> (Data, String) {
        guard let base = URL(string: p.baseURL) else { throw ProviderError("Bad base URL") }
        var body: [String: Any] = ["model": model, "prompt": prompt, "n": 1, "size": size ?? "1024x1024"]
        if model.hasPrefix("dall-e") { body["response_format"] = "b64_json" }
        var r = URLRequest(url: base.appendingPathComponent("images/generations"))
        r.httpMethod = "POST"
        r.timeoutInterval = 180
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key { r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, resp) = try await URLSession.shared.data(for: r)
        try WebSearch.check(resp, d)
        let j = JSONValue.parse(d)
        if let b64 = j?["data"]?[0]?["b64_json"]?.stringValue, let img = Data(base64Encoded: b64) { return (img, "image/png") }
        if let u = j?["data"]?[0]?["url"]?.stringValue, let url = URL(string: u) {
            let (img, _) = try await URLSession.shared.data(from: url)
            return (img, "image/png")
        }
        throw ProviderError("The image API returned no image.")
    }

    /// OpenAI-style edits: the images plus what to change, as a form upload.
    static func openAIEdit(_ p: ProviderConfig, key: String?, model: String, prompt: String, size: String?, inputs: [Input]) async throws -> (Data, String) {
        guard let base = URL(string: p.baseURL) else { throw ProviderError("Bad base URL") }
        if model.hasPrefix("dall-e-3") { throw ProviderError("dall-e-3 can't edit images. Use gpt-image-1 as the image model.") }
        let boundary = "hub-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        field("model", model)
        field("prompt", prompt)
        field("n", "1")
        if let size { field("size", size) }
        let multi = !model.hasPrefix("dall-e")
        for (i, input) in inputs.enumerated() where multi || i == 0 {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(multi ? "image[]" : "image")\"; filename=\"image\(i).jpg\"\r\nContent-Type: \(input.mimeType)\r\n\r\n".data(using: .utf8)!)
            body.append(input.data)
            body.append("\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        var r = URLRequest(url: base.appendingPathComponent("images/edits"))
        r.httpMethod = "POST"
        r.timeoutInterval = 240
        r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if let key { r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        r.httpBody = body
        let (d, resp) = try await URLSession.shared.data(for: r)
        try WebSearch.check(resp, d)
        let j = JSONValue.parse(d)
        if let b64 = j?["data"]?[0]?["b64_json"]?.stringValue, let img = Data(base64Encoded: b64) { return (img, "image/png") }
        if let u = j?["data"]?[0]?["url"]?.stringValue, let url = URL(string: u) {
            let (img, _) = try await URLSession.shared.data(from: url)
            return (img, "image/png")
        }
        throw ProviderError("The image API returned no image.")
    }

    static func gemini(_ p: ProviderConfig, key: String?, model: String, prompt: String, inputs: [Input] = []) async throws -> (Data, String) {
        guard let base = URL(string: p.baseURL) else { throw ProviderError("Bad base URL") }
        let isImagen = model.hasPrefix("imagen")
        if isImagen && !inputs.isEmpty {
            throw ProviderError("Imagen can't edit images. Use gemini-2.5-flash-image as the image model.")
        }
        var parts: [[String: Any]] = inputs.map { ["inline_data": ["mime_type": $0.mimeType, "data": $0.data.base64EncodedString()]] }
        parts.append(["text": prompt])
        var r = URLRequest(url: base.appendingPathComponent("models/\(model):\(isImagen ? "predict" : "generateContent")"))
        r.httpMethod = "POST"
        r.timeoutInterval = 180
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key { r.setValue(key, forHTTPHeaderField: "x-goog-api-key") }
        let body: [String: Any] = isImagen
            ? ["instances": [["prompt": prompt]], "parameters": ["sampleCount": 1]]
            : ["contents": [["role": "user", "parts": parts]],
               "generationConfig": ["responseModalities": ["TEXT", "IMAGE"]]]
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, resp) = try await URLSession.shared.data(for: r)
        try WebSearch.check(resp, d)
        let j = JSONValue.parse(d)
        if isImagen, let b64 = j?["predictions"]?[0]?["bytesBase64Encoded"]?.stringValue, let img = Data(base64Encoded: b64) {
            return (img, j?["predictions"]?[0]?["mimeType"]?.stringValue ?? "image/png")
        }
        for part in j?["candidates"]?[0]?["content"]?["parts"]?.arrayValue ?? [] {
            let inline = part["inlineData"] ?? part["inline_data"]
            if let b64 = inline?["data"]?.stringValue, let img = Data(base64Encoded: b64) {
                return (img, inline?["mimeType"]?.stringValue ?? "image/png")
            }
        }
        throw ProviderError("Gemini returned no image (try another prompt or image model).")
    }

    @MainActor
    static func apple(_ prompt: String) async throws -> (Data, String) {
#if canImport(ImagePlayground)
        do {
            let creator = try await ImageCreator()
            let style = creator.availableStyles.first ?? .illustration
            for try await image in creator.images(for: [.text(prompt)], style: style, limit: 1) {
                if let png = UIImage(cgImage: image.cgImage).pngData() { return (png, "image/png") }
            }
            throw ProviderError("Image Playground returned no image.")
        } catch let e as ImageCreator.Error {
            throw ProviderError("Image Playground: \(e.localizedDescription). Add an image model (OpenAI or Gemini) under Settings → Tools.")
        }
#else
        throw ProviderError("No image generator: add an OpenAI or Gemini provider with an image model.")
#endif
    }
}

struct GenerateImageTool: AgentTool {
    let providers: ProviderStore

    var spec: ToolSpec {
        ToolSpec(name: "generate_image",
                 description: "Create an image from a detailed description, or change an existing one: set edit_recent_image to edit the newest image in the chat (a photo the user attached or one you made) and describe the change. The image is shown to the user.",
                 parameters: ["type": "object",
                              "properties": ["prompt": ["type": "string", "description": "Detailed description of the image, or of the change to make"],
                                             "edit_recent_image": ["type": "boolean", "description": "true to edit the newest image(s) in the chat instead of starting from nothing"],
                                             "size": ["type": "string", "description": "Optional, e.g. 1024x1024, 1536x1024 (landscape), 1024x1536 (portrait)"]],
                              "required": ["prompt"]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let prompt = arguments["prompt"]?.stringValue else { return .error("Missing prompt") }
        var inputs: [ImageGen.Input] = []
        if arguments["edit_recent_image"]?.boolValue == true {
            let recent = await MainActor.run { ImageGen.recentImages(in: HubServices.shared.store.conversation(context.conversationId)) }
            inputs = ImageGen.inputs(from: recent)
            if inputs.isEmpty { return .error("There's no image in this chat to edit. Ask the user to attach one, or make a new image.") }
        }
        let (data, mime) = try await ImageGen.generate(prompt: prompt, size: arguments["size"]?.stringValue, providers: providers, inputs: inputs)
        guard let a = AttachmentStore.save(data, mimeType: mime, displayName: inputs.isEmpty ? "Generated image" : "Edited image") else { return .error("Could not save the image") }
        return ToolOutput(inputs.isEmpty ? "Image created and shown to the user." : "Edited image shown to the user.", images: [a])
    }
}

/// Things the user asked the AI to remember across chats.
enum MemoryStore {
    private static let key = "hub.memories"
    static var items: [String] {
        get { UserDefaults.standard.stringArray(forKey: key) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "hub.memoryEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "hub.memoryEnabled") }
    }

    static var promptSection: String? {
        guard enabled, !items.isEmpty else { return nil }
        return "Things the user asked you to remember:\n" + items.map { "- \($0)" }.joined(separator: "\n")
    }
}

struct RememberTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "remember", description: "Save a short fact or preference about the user for future chats, when they ask you to remember something.",
                 parameters: ["type": "object",
                              "properties": ["fact": ["type": "string", "description": "One short sentence"]],
                              "required": ["fact"]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let f = arguments["fact"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !f.isEmpty else { return .error("Missing fact") }
        await MainActor.run { MemoryStore.items.append(f) }
        return ToolOutput("Saved to memory.")
    }
}
