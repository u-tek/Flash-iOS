/*
 * HubServices.swift — the app's shared objects, made once per process so the UI
 * and Siri/Shortcuts intents (which can run without any window) use the same ones.
 */

import Foundation
import Observation
import HubKit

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
    /// A file shared to the app, waiting for the user to say what to do with it.
    var incoming: IncomingFile?
    /// Attachments to put in a chat's message box when it opens.
    var attachmentsForChat: [UUID: [Attachment]] = [:]
    /// Ask the Library tab to show a section (3 = Recordings).
    var librarySection: Int?
    /// Screenshot mode's sample chat (UIDemo).
    var demoChat: UUID?
    /// Last time the user typed or sent in a chat (watchers wait for a quiet moment).
    var lastInteraction = Date()

    func takeAttachments(for chat: UUID) -> [Attachment] {
        attachmentsForChat.removeValue(forKey: chat) ?? []
    }
}
