/*
 * TitleMaker.swift — what a chat is called. At first the point of its first message (ChatTitle in
 * HubKit), then a name from a model once there's a reply: Apple's on the phone, else the chat's
 * own cloud model or the one on your computer. The phone's own big models aren't asked: that
 * would throw away what they've read of the chat. A chat you named yourself keeps its name.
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

    private static let instruction = "You name chats. You are shown the start of a chat between two other people and write what it is about, like the name of a file: 2 to 6 words. You never answer the chat, never greet, and use no quotes and no full stop."

    /// What a chat is called from its first message on.
    static func plainTitle(_ text: String) -> String { ChatTitle.plain(text) }

    /// After a reply: a name from a model, while the chat still goes by its first words.
    static func titleIfNeeded(_ convId: UUID, store: ConversationStore, provider: ChatProvider, model: String) {
        guard enabled, let c = store.conversation(convId), isOurs(c), asked(c).count <= 3, let about = excerpt(c) else { return }
        let plain = calledPlainly(c, store)
        Task {
            guard let name = await generate(about, provider: provider, model: model) else { return }
            store.update(convId, touch: false) { c in if c.title == plain { c.title = name } }
        }
    }

    /// Once after the app opens, when it's quiet: older chats that go by a cut-off sentence, or by a
    /// model's "Hello! How can I help", get a proper name. A few each time by Apple's model.
    static func tidy() async {
        try? await Task.sleep(for: .seconds(5))
        guard enabled, !UIDemo.isOn, !Task.isCancelled else { return }
        let hub = HubServices.shared, store = hub.store
        for c in store.conversations where isOurs(c) { _ = calledPlainly(c, store) }
#if canImport(FoundationModels)
        guard AppleIntelligence.unavailableReason == nil else { return }
        let triedKey = "hub.titlesTried"
        var tried = UserDefaults.standard.stringArray(forKey: triedKey) ?? []
        let unnamed = store.conversations.filter { isOurs($0) && !tried.contains($0.id.uuidString) }.sorted { $0.updatedAt > $1.updatedAt }
        for c in unnamed.prefix(8) {
            guard !Task.isCancelled, !hub.runner.isRunning, !PhoneWork.isMaking, !WorkAhead.shared.isBusy else { return }
            guard let about = excerpt(c) else { continue }
            tried.append(c.id.uuidString)
            UserDefaults.standard.set(Array(tried.suffix(400)), forKey: triedKey)
            guard let name = await appleName(about) else { continue }
            let plain = c.title
            store.update(c.id, touch: false) { c in if c.title == plain { c.title = name } }
        }
#endif
    }

    // MARK: whose name it is

    private static func asked(_ c: Conversation) -> [Message] { c.messages.filter { $0.role == .user } }

    /// What a message could have named its chat after.
    private static func said(_ m: Message) -> [String] {
        if !m.text.isEmpty { return [m.text] }
        let names = m.attachments.map(\.displayName)
        return [names.first ?? "Attachment", names.joined(separator: ", ")]
    }

    /// The name is the app's own: made from one of the first messages, or an answer where a name
    /// should be. Anything else you chose, or a model did.
    private static func isOurs(_ c: Conversation) -> Bool {
        guard c.widgetId == nil, c.profileId == nil, c.companionId == nil, !c.isPictureStudio, !c.isDark else { return false }
        return isWords(c)
    }

    /// It goes by words that were said in it.
    static func isWords(_ c: Conversation) -> Bool {
        let first = asked(c).prefix(3).flatMap { said($0) }
        guard !first.isEmpty else { return false }
        return first.contains { ChatTitle.plain($0) == c.title || ChatTitle.typed($0) == c.title } || (c.title.count > 20 && ChatTitle.isReply(c.title))
    }

    /// The first message that's about something: not "hi".
    private static func subject(_ c: Conversation) -> String? { asked(c).prefix(3).compactMap { said($0).first }.first { !ChatTitle.isGreeting($0) } }

    /// Gives it its plain name, if it goes by another one, and says what that is.
    private static func calledPlainly(_ c: Conversation, _ store: ConversationStore) -> String {
        guard let s = subject(c) ?? asked(c).first.flatMap({ said($0).first }) else { return c.title }
        let plain = ChatTitle.plain(s)
        guard !plain.isEmpty, plain != c.title else { return c.title }
        store.update(c.id, touch: false) { $0.title = plain }
        return plain
    }

    // MARK: asking a model

    /// The start of the chat, set apart from what's asked about it; nil while there's nothing to name.
    private static func excerpt(_ c: Conversation) -> String? {
        guard let s = subject(c), let reply = c.messages.last(where: { $0.role == .assistant && !$0.text.isEmpty }) else { return nil }
        return "<chat>\nFirst person: \(s.prefix(600))\n\nSecond person: \(reply.text.prefix(600))\n</chat>\n\nName this chat in 2 to 6 words. Write only the name."
    }

#if canImport(FoundationModels)
    private static func appleName(_ about: String) async -> String? {
        let session = LanguageModelSession(instructions: instruction)
        guard let r = try? await session.respond(to: about) else { return nil }
        return ChatTitle.named(r.content)
    }
#endif

    private static func generate(_ about: String, provider: ChatProvider, model: String) async -> String? {
#if canImport(FoundationModels)
        if AppleIntelligence.unavailableReason == nil, let name = await appleName(about) { return name }
#endif
        var provider = provider
        if var pc = provider as? PCProvider {
            pc.job = nil   // a question on the side, not the chat's reply
            provider = pc
        } else {
            // a shielded cloud model hides personal details in the excerpt too
            guard provider is HTTPChatProvider || provider is ShieldedChatProvider || provider is MeteredChatProvider else { return nil }
        }
        // Ask with thinking off first; some models refuse that setting, so retry with their default.
        for (reasoning, limit) in [(ReasoningEffort?.some(.off), 400), (nil, 1500)] {
            let request = ChatRequest(model: model, system: instruction, messages: [.user(about)], maxTokens: limit, reasoning: reasoning)
            var text = ""
            do {
                for try await ev in provider.stream(request) {
                    text.collect(ev)
                }
            } catch { continue }
            if let name = ChatTitle.named(text) { return name }
        }
        return nil
    }
}
