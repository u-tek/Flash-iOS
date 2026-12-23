import Foundation

/// A configured model source: a cloud account, the on-device engine, or Apple's model.
public struct ProviderConfig: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case openAICompatible, anthropic, gemini, onDevice, appleIntelligence
    }

    public var id: UUID
    public var kind: Kind
    public var name: String
    /// API base URL (cloud kinds), e.g. https://api.openai.com/v1
    public var baseURL: String
    /// Model ids, from the provider's model list or typed in.
    public var models: [String]
    /// Models the user pinned to the top of the picker.
    public var favoriteModels: [String]
    public var enabled: Bool
    public var extraHeaders: [String: String]
    public var openAIOptions: OpenAIWire.Options
    /// Model for image generation, if this provider can make images.
    public var imageModel: String?
    /// Whether the account needs an API key (local servers usually don't).
    public var needsKey: Bool
    /// Which models take images, where the account's model list says.
    public var imageInput: [String: Bool]?

    public init(id: UUID = UUID(), kind: Kind, name: String, baseURL: String = "", models: [String] = [],
                favoriteModels: [String] = [], enabled: Bool = true, extraHeaders: [String: String] = [:],
                openAIOptions: OpenAIWire.Options = .init(), imageModel: String? = nil, needsKey: Bool = true) {
        self.id = id; self.kind = kind; self.name = name; self.baseURL = baseURL; self.models = models
        self.favoriteModels = favoriteModels; self.enabled = enabled; self.extraHeaders = extraHeaders
        self.openAIOptions = openAIOptions; self.imageModel = imageModel; self.needsKey = needsKey
    }

    /// Whether a cloud model takes images.
    public func takesImages(_ model: String) -> Bool { imageInput?[model] ?? ImageInput.known(model) }

    public var isCloud: Bool { kind == .openAICompatible || kind == .anthropic || kind == .gemini }

    public var wire: WireFormat? {
        switch kind {
        case .openAICompatible: return OpenAIWire(options: openAIOptions)
        case .anthropic: return AnthropicWire()
        case .gemini: return GeminiWire()
        case .onDevice, .appleIntelligence: return nil
        }
    }

    public func endpoint(apiKey: String?) -> Endpoint? {
        guard let url = URL(string: baseURL.trimmingCharacters(in: .whitespaces)), url.scheme != nil else { return nil }
        return Endpoint(baseURL: url, apiKey: apiKey, extraHeaders: extraHeaders)
    }
}

/// Ready-made cloud providers the user can add with just a key.
public struct ProviderPreset: Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var kind: ProviderConfig.Kind
    public var baseURL: String
    public var options: OpenAIWire.Options
    public var imageModel: String?
    public var keyURL: String?
    public var needsKey: Bool
    public var headers: [String: String]

    public func makeConfig() -> ProviderConfig {
        ProviderConfig(kind: kind, name: name, baseURL: baseURL, extraHeaders: headers, openAIOptions: options,
                       imageModel: imageModel, needsKey: needsKey)
    }

    public static let all: [ProviderPreset] = [
        .init(id: "openai", name: "OpenAI", kind: .openAICompatible, baseURL: "https://api.openai.com/v1",
              options: .init(streamUsage: true, maxTokensField: "max_completion_tokens", supportsReasoningEffort: true),
              imageModel: "gpt-image-1", keyURL: "https://platform.openai.com/api-keys", needsKey: true, headers: [:]),
        .init(id: "anthropic", name: "Anthropic", kind: .anthropic, baseURL: "https://api.anthropic.com/v1",
              options: .init(), imageModel: nil, keyURL: "https://console.anthropic.com/settings/keys", needsKey: true, headers: [:]),
        .init(id: "gemini", name: "Google Gemini", kind: .gemini, baseURL: "https://generativelanguage.googleapis.com/v1beta",
              options: .init(), imageModel: "gemini-2.5-flash-image", keyURL: "https://aistudio.google.com/apikey", needsKey: true, headers: [:]),
        .init(id: "openrouter", name: "OpenRouter", kind: .openAICompatible, baseURL: "https://openrouter.ai/api/v1",
              options: .init(streamUsage: true, maxTokensField: "max_tokens", supportsReasoningEffort: true),
              imageModel: nil, keyURL: "https://openrouter.ai/keys", needsKey: true,
              headers: ["X-Title": "Flash-MoE iOS"]),
        .init(id: "groq", name: "Groq", kind: .openAICompatible, baseURL: "https://api.groq.com/openai/v1",
              options: .init(streamUsage: true), imageModel: nil, keyURL: "https://console.groq.com/keys", needsKey: true, headers: [:]),
        .init(id: "xai", name: "xAI", kind: .openAICompatible, baseURL: "https://api.x.ai/v1",
              options: .init(streamUsage: true), imageModel: nil, keyURL: "https://console.x.ai", needsKey: true, headers: [:]),
        .init(id: "deepseek", name: "DeepSeek", kind: .openAICompatible, baseURL: "https://api.deepseek.com/v1",
              options: .init(streamUsage: true), imageModel: nil, keyURL: "https://platform.deepseek.com/api_keys", needsKey: true, headers: [:]),
        .init(id: "mistral", name: "Mistral", kind: .openAICompatible, baseURL: "https://api.mistral.ai/v1",
              options: .init(), imageModel: nil, keyURL: "https://console.mistral.ai/api-keys", needsKey: true, headers: [:]),
        .init(id: "together", name: "Together", kind: .openAICompatible, baseURL: "https://api.together.xyz/v1",
              options: .init(streamUsage: true), imageModel: nil, keyURL: "https://api.together.ai/settings/api-keys", needsKey: true, headers: [:]),
        .init(id: "local", name: "Server on my network (LM Studio, Ollama...)", kind: .openAICompatible,
              baseURL: "http://192.168.1.10:1234/v1", options: .init(), imageModel: nil, keyURL: nil, needsKey: false, headers: [:]),
        .init(id: "custom", name: "Other OpenAI-compatible API", kind: .openAICompatible, baseURL: "https://",
              options: .init(), imageModel: nil, keyURL: nil, needsKey: true, headers: [:]),
    ]
}

/// Lists the models an account can use.
public enum ModelLister {
    public static func listRequest(_ config: ProviderConfig, apiKey: String?) -> URLRequest? {
        guard let ep = config.endpoint(apiKey: apiKey) else { return nil }
        var r: URLRequest
        switch config.kind {
        case .openAICompatible:
            r = URLRequest(url: ep.baseURL.appendingPathComponent("models"))
            if let k = apiKey, !k.isEmpty { r.setValue("Bearer \(k)", forHTTPHeaderField: "Authorization") }
        case .anthropic:
            var c = URLComponents(url: ep.baseURL.appendingPathComponent("models"), resolvingAgainstBaseURL: false)!
            c.queryItems = [URLQueryItem(name: "limit", value: "1000")]
            r = URLRequest(url: c.url!)
            r.setValue(AnthropicWire.version, forHTTPHeaderField: "anthropic-version")
            if let k = apiKey { r.setValue(k, forHTTPHeaderField: "x-api-key") }
        case .gemini:
            var c = URLComponents(url: ep.baseURL.appendingPathComponent("models"), resolvingAgainstBaseURL: false)!
            c.queryItems = [URLQueryItem(name: "pageSize", value: "1000")]
            r = URLRequest(url: c.url!)
            if let k = apiKey { r.setValue(k, forHTTPHeaderField: "x-goog-api-key") }
        case .onDevice, .appleIntelligence:
            return nil
        }
        for (k, v) in ep.extraHeaders { r.setValue(v, forHTTPHeaderField: k) }
        r.timeoutInterval = 30
        return r
    }

    /// Parse a model-list response body into sorted model ids.
    public static func parse(_ data: Data, kind: ProviderConfig.Kind) -> [String] {
        guard let j = JSONValue.parse(data) else { return [] }
        var ids: [String] = []
        switch kind {
        case .gemini:
            for m in j["models"]?.arrayValue ?? [] {
                let methods = m["supportedGenerationMethods"]?.arrayValue?.compactMap { $0.stringValue } ?? ["generateContent"]
                guard methods.contains("generateContent"), var name = m["name"]?.stringValue else { continue }
                if name.hasPrefix("models/") { name = String(name.dropFirst(7)) }
                ids.append(name)
            }
        default:
            let list = j["data"]?.arrayValue ?? j["models"]?.arrayValue ?? j.arrayValue ?? []
            ids = list.compactMap { $0["id"]?.stringValue ?? $0["name"]?.stringValue }
        }
        return Array(Set(ids)).sorted()
    }

    /// Puts the account's current models in `config`, and which of them take images.
    public static func refresh(_ config: inout ProviderConfig, apiKey: String?, session: URLSession = .shared) async throws {
        guard let r = listRequest(config, apiKey: apiKey) else { throw ProviderError("Invalid base URL") }
        let (data, resp) = try await session.data(for: r)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw ProviderError(status: status, Wire.errorMessage(from: data)) }
        config.models = parse(data, kind: config.kind)
        let says = ImageInput.parse(data)
        config.imageInput = says.isEmpty ? nil : says
    }
}
