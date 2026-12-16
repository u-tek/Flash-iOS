/*
 * TitleMaker.swift — names a chat after its first exchange ("Paris weather this
 * week" instead of the first 48 characters of the question).
 *
 * Uses Apple Intelligence when it is on (free, on the phone); otherwise the chat's
 * own cloud model with a tiny request. On-device Qwen chats without Apple
 * Intelligence keep the plain title: running the engine for it would throw away
 * the chat's cached context.
 */

import Foundation
import HubKit
#if canImport(FoundationModels)
import FoundationModels
#endif

@MainActor
enum TitleMaker {
    static let enabledKey = "hub.autoTitles"
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    static let instruction = "Write a short title (2 to 6 words) for this chat. Reply with the title only, with no quotes and no final period."

    /// The plain title a chat gets from its first message.
    static func plainTitle(_ text: String) -> String {
        String(text.replacingOccurrences(of: "\n", with: " ").prefix(48))
    }

    /// After the first reply, replace the plain title with a generated one.
    static func titleIfNeeded(_ convId: UUID, store: ConversationStore, provider: ChatProvider, model: String) {
        guard enabled, let c = store.conversation(convId) else { return }
        let users = c.messages.filter { $0.role == .user }
        guard users.count == 1, let first = users.first,
              let reply = c.messages.last(where: { $0.role == .assistant && !$0.text.isEmpty }) else { return }
        let plain = plainTitle(first.text.isEmpty ? (first.attachments.first?.displayName ?? "Attachment") : first.text)
        guard c.title == plain else { return }   // the user renamed it
        let excerpt = "User: \(first.text.prefix(600))\n\nAssistant: \(reply.text.prefix(600))"
        Task {
            guard let raw = await generate(excerpt, provider: provider, model: model) else { return }
            let title = clean(raw)
            guard !title.isEmpty else { return }
            store.update(convId, touch: false) { c in if c.title == plain { c.title = title } }
        }
    }

    static func clean(_ raw: String) -> String {
        var t = raw.components(separatedBy: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        t = t.trimmingCharacters(in: .whitespaces)
        if t.lowercased().hasPrefix("title:") { t = String(t.dropFirst(6)) }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " \"'“”‘’*#.`"))
        return String(t.prefix(60))
    }

    private static func generate(_ excerpt: String, provider: ChatProvider, model: String) async -> String? {
#if canImport(FoundationModels)
        if AppleIntelligence.unavailableReason == nil {
            let session = LanguageModelSession(instructions: instruction)
            if let r = try? await session.respond(to: excerpt) { return r.content }
        }
#endif
        // cloud models only (a shielded one hides personal details in the excerpt too)
        guard provider is HTTPChatProvider || provider is ShieldedChatProvider || provider is MeteredChatProvider else { return nil }
        // Ask with thinking off first; some models refuse that setting, so retry with their default.
        for (reasoning, limit) in [(ReasoningEffort?.some(.off), 400), (nil, 1500)] {
            let request = ChatRequest(model: model, system: instruction, messages: [.user(excerpt)], maxTokens: limit, reasoning: reasoning)
            var text = ""
            do {
                for try await ev in provider.stream(request) {
                    if case .text(let t) = ev { text += t }
                }
            } catch { continue }
            if !clean(text).isEmpty { return text }
        }
        return nil
    }
}
