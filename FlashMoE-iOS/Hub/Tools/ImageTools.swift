/*
 * ImageTools.swift — image generation: OpenAI-style image APIs, Gemini image
 * models, or Apple's on-device Image Playground (free, no key).
 */

import Foundation
import UIKit
import HubKit
#if canImport(ImagePlayground)
import ImagePlayground
#endif

enum ImageGen {
    static let sourceKey = "hub.imageSource"   // "apple" or a provider UUID

    /// Generate one image; returns PNG/JPEG data and its mime type.
    @MainActor
    static func generate(prompt: String, size: String?, providers: ProviderStore) async throws -> (Data, String) {
        let source = UserDefaults.standard.string(forKey: sourceKey) ?? defaultSource(providers)
        if source != "apple", let id = UUID(uuidString: source), let p = providers.provider(id), let model = p.imageModel {
            let key = providers.apiKey(id)
            switch p.kind {
            case .gemini: return try await gemini(p, key: key, model: model, prompt: prompt)
            default: return try await openAI(p, key: key, model: model, prompt: prompt, size: size)
            }
        }
        return try await apple(prompt)
    }

    @MainActor
    static func defaultSource(_ providers: ProviderStore) -> String {
        providers.cloudProviders.first(where: { $0.imageModel != nil && providers.apiKey($0.id) != nil })?.id.uuidString ?? "apple"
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

    static func gemini(_ p: ProviderConfig, key: String?, model: String, prompt: String) async throws -> (Data, String) {
        guard let base = URL(string: p.baseURL) else { throw ProviderError("Bad base URL") }
        let isImagen = model.hasPrefix("imagen")
        var r = URLRequest(url: base.appendingPathComponent("models/\(model):\(isImagen ? "predict" : "generateContent")"))
        r.httpMethod = "POST"
        r.timeoutInterval = 180
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key { r.setValue(key, forHTTPHeaderField: "x-goog-api-key") }
        let body: [String: Any] = isImagen
            ? ["instances": [["prompt": prompt]], "parameters": ["sampleCount": 1]]
            : ["contents": [["role": "user", "parts": [["text": prompt]]]],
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
        ToolSpec(name: "generate_image", description: "Create an image from a detailed description. The image is shown to the user.",
                 parameters: ["type": "object",
                              "properties": ["prompt": ["type": "string", "description": "Detailed description of the image"],
                                             "size": ["type": "string", "description": "Optional, e.g. 1024x1024, 1536x1024 (landscape), 1024x1536 (portrait)"]],
                              "required": ["prompt"]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let prompt = arguments["prompt"]?.stringValue else { return .error("Missing prompt") }
        let (data, mime) = try await ImageGen.generate(prompt: prompt, size: arguments["size"]?.stringValue, providers: providers)
        guard let a = AttachmentStore.save(data, mimeType: mime, displayName: "Generated image") else { return .error("Could not save the image") }
        return ToolOutput("Image created and shown to the user.", images: [a])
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
