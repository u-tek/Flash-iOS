/*
 * HubServices.swift — the app's shared objects, made once per process so the UI
 * and Siri/Shortcuts intents (which can run without any window) use the same ones.
 */

import Foundation
import Observation

@MainActor
final class HubServices {
    static let shared = HubServices()

    let engine: FlashMoEEngine
    let store: ConversationStore
    let providers: ProviderStore
    let tools: ToolRegistry
    let runner: ChatRunner
    let mcp: MCPStore
    let projects = ProjectStore.shared
    let router = AppRouter()

    private init() {
        engine = FlashMoEEngine()
        store = ConversationStore()
        providers = ProviderStore()
        tools = ToolRegistry()
        BuiltinTools.registerAll(in: tools, providers: providers)
        runner = ChatRunner(store: store, providers: providers, engine: engine, tools: tools)
        mcp = MCPStore(registry: tools)
    }

    /// The model for a new chat, as the chat list would pick it.
    var newChatTools: Bool { UserDefaults.standard.object(forKey: HubSettings.toolsDefaultKey) as? Bool ?? true }
}

/// Where an intent (or a link) asks the UI to go.
@MainActor
@Observable
final class AppRouter {
    enum Route: Equatable {
        case newChat(prompt: String?)
        case voice
        case chat(UUID)
    }
    var pending: Route?
}
