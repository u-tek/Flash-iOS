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

    private(set) var prompts: [SavedPrompt] = []
    /// The file is there and can't be read (a locked phone): nothing is written over it.
    @ObservationIgnored private var isShut = false
    private static let file = HubPaths.root.appendingPathComponent("prompts.json")

    private init() { load() }

    private func load() {
        guard FileManager.default.fileExists(atPath: Self.file.path) else { isShut = false; return }
        if let d = try? Data(contentsOf: Self.file), let all = try? JSONDecoder().decode([SavedPrompt].self, from: d) { prompts = all; isShut = false } else { isShut = true }
    }

    private func change(_ how: ([SavedPrompt]) -> [SavedPrompt]) {
        if isShut { load() }   // it may be open by now
        prompts = how(prompts)
        guard !isShut else { return }
        do { try JSONEncoder().encode(prompts).write(to: Self.file, options: .atomic) }
        catch { DiagnosticsCenter.shared.recordError("prompts", "saving failed (\((error as NSError).code))") }
    }

    func save(_ p: SavedPrompt) { change { SavedPrompt.saving(p, into: $0) } }
    func delete(_ id: UUID) { change { $0.filter { $0.id != id } } }

    /// The prompt a chat has from the user, and whether it stands in for the app's own.
    static func told(_ c: Conversation) -> (text: String, alone: Bool) {
        SavedPrompt.told(chat: c.systemPrompt, alone: c.promptAlone, every: HubSettings.systemPrompt, everyAlone: HubSettings.promptAlone)
    }
}
