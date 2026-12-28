/*
 * ProviderFactory.swift — turns a ModelRef into something that can stream a reply.
 */

import Foundation
import HubKit

@MainActor
enum ProviderFactory {
    struct Resolved {
        var provider: ChatProvider
        var label: String
        /// Whether the model can call tools (cloud APIs and the on-device Qwen models can).
        var supportsTools: Bool
        var supportsAttachments: Bool
    }

    static func make(_ ref: ModelRef, providers: ProviderStore, engine: FlashMoEEngine) throws -> Resolved {
        let ref = PCLink.shared.now(ref) ?? ref   // this phone stands in for a PC that's off
        guard let p = providers.provider(ref.providerId) else { throw ProviderError("That model's provider was removed.") }
        switch p.kind {
        case .openAICompatible, .anthropic, .gemini:
            let key = providers.apiKey(p.id)
            if p.needsKey && (key ?? "").isEmpty { throw ProviderError("Add an API key for \(p.name) in Settings.") }
            guard let wire = p.wire, let ep = p.endpoint(apiKey: key) else { throw ProviderError("\(p.name) has an invalid base URL.") }
            if PCLink.shared.isPC(p.id), let pc = PCLink.shared.pc {   // the user's own computer: nothing to hide or to pay
                var wire = OpenAIWire(options: p.openAIOptions)
                wire.switchesThinking = true
                return Resolved(provider: PCProvider(plain: HTTPChatProvider(wire: wire, endpoint: ep, loader: AttachmentStore.loader), base: pc.base),
                                label: ref.model, supportsTools: true, supportsAttachments: false)
            }
            let id = p.id
            let fresh: (@Sendable () async throws -> String)?
            if p.isPlan { fresh = { @Sendable () async throws -> String in try await PassKeeper.shared.key(id) } } else { fresh = nil }
            var provider: ChatProvider = HTTPChatProvider(wire: wire, endpoint: ep, loader: AttachmentStore.loader, freshKey: fresh)
            if PrivacyShieldSettings.applies(to: p) {
                provider = ShieldedChatProvider(
                    kinds: PrivacyShieldSettings.kinds, loader: AttachmentStore.loader,
                    report: { hidden in Task { @MainActor in PrivacyShieldStatus.shared.update(hidden) } },
                    make: { loader in HTTPChatProvider(wire: wire, endpoint: ep, loader: loader, freshKey: fresh) })
            }
            // a plan is paid by the month, not by the word
            if !p.isPlan { provider = SpendLedger.meter(provider, config: p, hasKey: !(key ?? "").isEmpty) }
            return Resolved(provider: provider, label: ref.model, supportsTools: true, supportsAttachments: true)
        case .onDevice:
            guard let m = providers.localModels.first(where: { $0.name == ref.model }) else {
                throw ProviderError("The on-device model \(ref.model) isn't downloaded. Get it under Settings → On-device models.")
            }
            let effort = UserDefaults.standard.string(forKey: QwenPrompt.effortKey) ?? QwenPrompt.defaultEffort
            if m.engine == .forge {
                return Resolved(provider: ForgeProvider(model: m, engine: engine, effort: effort),
                                label: ref.model, supportsTools: HubSettings.localTools, supportsAttachments: false)
            }
            if m.engine != .flashMoE {
                // MLX / GGUF from Hugging Face; images go to vision models, other files as text
                let p = LocalModelProvider(model: m, engine: engine)
                return Resolved(provider: p, label: ref.model,
                                supportsTools: p.supportsTools && HubSettings.localTools,
                                supportsAttachments: false)
            }
            return Resolved(provider: LocalEngineProvider(engine: engine, model: m, effort: effort),
                            label: ref.model, supportsTools: HubSettings.localTools, supportsAttachments: false)
        case .appleIntelligence:
            return Resolved(provider: AppleIntelligenceProvider(), label: "Apple Intelligence",
                            supportsTools: false, supportsAttachments: false)
        }
    }
}
