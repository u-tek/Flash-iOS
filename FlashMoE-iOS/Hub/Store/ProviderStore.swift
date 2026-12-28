/*
 * ProviderStore.swift — the model sources the user set up (cloud accounts with
 * keys in the Keychain, the on-device engine, Apple Intelligence) and app settings.
 */

import Foundation
import Observation
import HubKit

@MainActor
@Observable
final class ProviderStore {
    static let onDeviceId = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let appleId = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

    private(set) var providers: [ProviderConfig] = []
    /// On-device models found in the app's Documents folder.
    private(set) var localModels: [LocalModel] = []
    var lastError: String?

    var defaultModel: ModelRef? {
        didSet { saveDefault() }
    }

    private var file: URL { HubPaths.root.appendingPathComponent("providers.json") }

    init() {
        load()
        told()
        if let d = UserDefaults.standard.data(forKey: "hub.defaultModel") {
            defaultModel = try? JSONDecoder().decode(ModelRef.self, from: d)
        }
    }

    private func saveDefault() {
        if let m = defaultModel, let d = try? JSONEncoder().encode(m) {
            UserDefaults.standard.set(d, forKey: "hub.defaultModel")
        } else {
            UserDefaults.standard.removeObject(forKey: "hub.defaultModel")
        }
    }

    private func load() {
        var list: [ProviderConfig] = []
        if let d = try? Data(contentsOf: file), let decoded = try? JSONDecoder().decode([ProviderConfig].self, from: d) {
            list = decoded
        }
        if !list.contains(where: { $0.id == Self.onDeviceId }) {
            list.insert(ProviderConfig(id: Self.onDeviceId, kind: .onDevice, name: "On this iPhone", needsKey: false), at: 0)
        }
        if !list.contains(where: { $0.id == Self.appleId }) {
            list.insert(ProviderConfig(id: Self.appleId, kind: .appleIntelligence, name: "Apple Intelligence",
                                       models: ["Apple on-device model"], needsKey: false), at: 1)
        }
        if UIDemo.isOn, !list.contains(where: { $0.id == UIDemo.cloud.id }) { list.append(UIDemo.cloud) }
        providers = list
    }

    /// The outbox calls them what they're called here.
    private func told() { for p in providers { SentLog.shared.call(URL(string: p.baseURL)?.host() ?? "", p.name) } }

    private func save() {
        told()
        do { try JSONEncoder().encode(providers).write(to: file, options: .atomic) }
        catch { NSLog("[providers] save failed: \(error)") }
    }

    /// Accounts for the screenshots: never written down.
    func demo(_ list: [(service: String, models: Int)]) {
        providers.removeAll { $0.isCloud && $0.id != UIDemo.cloud.id }
        providers += list.compactMap { s in
            var c = (s.service == "chatgpt" ? ProviderPreset.chatGPT : ProviderPreset.all.first { $0.id == s.service })?.makeConfig()
            c?.models = (0..<s.models).map { "model-\($0)" }
            return c
        }
    }

    func provider(_ id: UUID?) -> ProviderConfig? {
        guard let id else { return nil }
        return providers.first { $0.id == id }
    }

    var cloudProviders: [ProviderConfig] { providers.filter(\.isCloud) }

    func apiKey(_ id: UUID) -> String? { Keychain.get(id.uuidString) }

    func setAPIKey(_ key: String?, for id: UUID) { Keychain.set(key?.trimmingCharacters(in: .whitespacesAndNewlines), for: id.uuidString) }

    func add(_ config: ProviderConfig, apiKey: String?) {
        setAPIKey(apiKey, for: config.id)
        providers.append(config)
        save()
        if defaultModel == nil, let m = config.favoriteModels.first ?? config.models.first {
            defaultModel = ModelRef(providerId: config.id, model: m)
        }
    }

    func update(_ config: ProviderConfig) {
        guard let i = providers.firstIndex(where: { $0.id == config.id }) else { return }
        providers[i] = config
        save()
    }

    func remove(_ id: UUID) {
        guard id != Self.onDeviceId, id != Self.appleId else { return }
        providers.removeAll { $0.id == id }
        Keychain.set(nil, for: id.uuidString)
        if PassKeeper.pass(id) != nil { PassKeeper.ends(id) }
        if defaultModel?.providerId == id { defaultModel = nil }
        save()
    }

    /// Fetch the provider's model list and store it.
    func refreshModels(_ id: UUID) async throws {
        guard var p = provider(id), p.isCloud else { return }
        try await ModelLister.refresh(&p, apiKey: p.isPlan ? await PassKeeper.shared.key(id) : apiKey(id))
        guard var now = provider(id) else { return }   // it may have been changed meanwhile
        now.models = p.models; now.imageInput = p.imageInput
        update(now)
    }

    /// Whether a model takes images: the one place that knows, for every kind.
    func takesImages(_ ref: ModelRef?) -> Bool {
        guard let ref = PCLink.shared.now(ref), let p = provider(ref.providerId) else { return false }
        switch p.kind {
        case .onDevice: return localModels.first { $0.name == ref.model }?.takesImages ?? false
        case .appleIntelligence: return false   // it's given the words of a chat only
        case .openAICompatible, .anthropic, .gemini: return p.takesImages(ref.model)
        }
    }

    func refreshLocalModels() async {
        localModels = UIDemo.isOn ? UIDemo.localModels : await ModelScanner.scanLocalModels()
    }

    /// Models to offer for a provider (local ones come from disk).
    func models(for p: ProviderConfig) -> [String] {
        switch p.kind {
        case .onDevice: return localModels.map(\.name)
        default:
            let favs = p.favoriteModels
            return favs + p.models.filter { !favs.contains($0) }
        }
    }

    func label(_ ref: ModelRef?) -> String {
        guard let ref = PCLink.shared.now(ref) else { return localModels.isEmpty ? "Get a model" : "Pick a model" }
        guard let p = provider(ref.providerId) else { return ref.model }
        switch p.kind {
        case .appleIntelligence: return "Apple Intelligence"
        default: return ref.model
        }
    }

    /// A usable default: the saved one, else the first cloud model, else on-device. While
    /// the saved one is still downloading, another one on the phone.
    func resolvedDefault() -> ModelRef? {
        if let d = defaultModel, provider(d.providerId) != nil {
            guard ModelArrival.shared.model?.ref == d else { return d }
            if let m = localModels.first(where: { $0.fit.runs }) { return ModelRef(providerId: Self.onDeviceId, model: m.name) }
            if AppleIntelligence.unavailableReason == nil { return appleModel }
        }
        for p in cloudProviders where p.enabled {
            if let m = models(for: p).first { return ModelRef(providerId: p.id, model: m) }
        }
        if let m = localModels.first { return ModelRef(providerId: Self.onDeviceId, model: m.name) }
        return nil
    }
}

extension ProviderStore {
    /// Apple's own model.
    var appleModel: ModelRef? {
        provider(Self.appleId)?.models.first.map { ModelRef(providerId: Self.appleId, model: $0) }
    }
}

/// App-wide preferences.
enum HubSettings {
    static let systemPromptKey = "hub.systemPrompt"
    static let promptAloneKey = "hub.systemPrompt.alone"
    static let toolsDefaultKey = "hub.toolsDefault"
    static let reasoningKey = "hub.reasoning"
    static let maxTokensKey = "hub.maxTokens"
    static let localToolsKey = "hub.localTools"
    static let showDoubtKey = "hub.showDoubt"
    /// Replies may hold sliders, charts and the like.
    static var touchCards: Bool { UserDefaults.standard.object(forKey: "hub.touchCards") as? Bool ?? true }

    /// Mark the names, dates and numbers an on-device model wasn't sure of.
    static var showDoubt: Bool {
        UserDefaults.standard.object(forKey: showDoubtKey) as? Bool ?? true
    }

    /// A tapped word shows what else the model on the phone nearly wrote there (WordDesk).
    static let tapWordsKey = "hub.tapWords"
    static var tapWords: Bool { UserDefaults.standard.object(forKey: tapWordsKey) as? Bool ?? true }

    /// Whether on-device models get the tools too (costs context and prefill time).
    static var localTools: Bool {
        UserDefaults.standard.object(forKey: localToolsKey) as? Bool ?? true
    }

    static var systemPrompt: String {
        UserDefaults.standard.string(forKey: systemPromptKey) ?? ""
    }
    /// It stands in for the app's own.
    static var promptAlone: Bool { UserDefaults.standard.bool(forKey: promptAloneKey) }

    static var reasoning: ReasoningEffort? {
        guard let s = UserDefaults.standard.string(forKey: reasoningKey), s != "default" else { return nil }
        return ReasoningEffort(rawValue: s)
    }
}
