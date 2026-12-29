/*
 * PromptShelf.swift — the system prompts the user keeps under a name (SavedPrompts.swift in HubKit),
 * and what a chat is told of them.
 */

import Foundation
import Observation
import HubKit

@MainActor
@Observable
final class PromptShelf {
    static let shared = PromptShelf()

    private let kept = KeptFile(HubPaths.root.appendingPathComponent("prompts.json"), "prompts", [SavedPrompt]())
    var prompts: [SavedPrompt] { kept.value }

    private init() {}

    func save(_ p: SavedPrompt) { kept.change { $0 = SavedPrompt.saving(p, into: $0) } }
    func delete(_ id: UUID) { kept.change { $0.removeAll { $0.id == id } } }

    /// The prompt a chat has from the user, and whether it stands in for the app's own.
    static func told(_ c: Conversation) -> (text: String, alone: Bool) {
        SavedPrompt.told(chat: c.systemPrompt, alone: c.promptAlone, every: HubSettings.systemPrompt, everyAlone: HubSettings.promptAlone)
    }
}
