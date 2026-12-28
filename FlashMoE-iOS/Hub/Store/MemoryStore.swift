/*
 * MemoryStore.swift — what chats remember about the user. Once a chat has been quiet for a
 * moment, what was written in it is read for what's worth keeping, by Apple's model on the
 * phone, or else by the chat's own model if that's a private one. Never by a cloud model. What's
 * kept from a sealed chat is never told to one either.
 */

import Foundation
import Observation
import HubKit

@MainActor
@Observable
final class MemoryStore {
    static let shared = MemoryStore()
    static var enabled: Bool { UserDefaults.standard.object(forKey: "hub.memoryEnabled") as? Bool ?? true }

    private struct Kept: Codable {
        var memories = Memories()
        /// chat → the last message in it that was read
        var read: [String: Date] = [:]
    }
    private struct Waiting { let model: ModelRef; let isPrivate: Bool }

    private(set) var memories = Memories()
    @ObservationIgnored private var readTo: [String: Date] = [:]
    @ObservationIgnored private var waiting: [UUID: Waiting] = [:]
    @ObservationIgnored private var pause: Task<Void, Never>?
    /// The file is there and can't be read (a locked phone): nothing is written over it.
    @ObservationIgnored private var isShut = false
    private static let file = HubPaths.root.appendingPathComponent("memory.plist")
    private static let oldKey = "hub.memories"

    private init() {
        if FileManager.default.fileExists(atPath: Self.file.path) {
            if let d = try? Data(contentsOf: Self.file), let k = try? PropertyListDecoder().decode(Kept.self, from: d) { memories = k.memories; readTo = k.read }
            else { isShut = true }
        } else if let old = UserDefaults.standard.stringArray(forKey: Self.oldKey) {
            memories.open = old.map { Remembered(text: $0, learned: Date(timeIntervalSince1970: 0), weight: 3) }
            save()
        }
    }

    private func save() {
        guard !isShut else { return }
        do {
            try PropertyListEncoder().encode(Kept(memories: memories, read: readTo)).write(to: Self.file, options: .atomic)
            UserDefaults.standard.removeObject(forKey: Self.oldKey)
        } catch { DiagnosticsCenter.shared.recordError("memory", "saving failed (\((error as NSError).code))") }
    }

    func change(_ how: (inout Memories) -> Void) {
        how(&memories)
        save()
    }

    /// Asked to forget in this chat: what was written there up to now isn't read for more.
    func forget(_ what: String, in chat: UUID) -> [String] {
        let gone = memories.forget(what)
        readTo[chat.uuidString] = Date()
        save()
        return gone
    }

    /// What this chat's model is told. `stays`: the same for as long as the chat goes on, and `more` brings the rest.
    func section(for conv: Conversation, model: ModelRef?, onPhone: Bool, stays: Bool = false) -> String? {
        guard Self.enabled, !PhoneLock.isShut(conv.id) else { return nil }
        let own = model.map { JournalMind.isPrivate($0) } ?? false
        if onPhone || stays { return memories.section(isPrivate: own, at: conv.createdAt, most: onPhone ? 14 : 40) }
        return memories.section(isPrivate: own, about: conv.messages.last { $0.role == .user }?.text ?? "", at: Date(), most: 40)
    }

    /// Put right by hand. A password or the number of a card isn't taken.
    func correct(_ id: UUID, to text: String) {
        guard let m = Remembering.told(text) else { return }
        change { $0.correct(id, to: m.text) }
    }

    /// The chat something was said in, to show its name and to open it. Nil when it's gone, and
    /// for a companion's, a widget's or a profile's: those aren't listed anywhere either. Nor for one that's
    /// After dark: nothing is remembered or learned from it.
    static func chat(_ id: UUID?) -> Conversation? {
        guard let c = HubServices.shared.store.conversation(id), c.companionId == nil, c.widgetId == nil, c.profileId == nil, !c.isDark else { return nil }
        return c
    }

    // MARK: what replies lean on

    /// A reply ended. `before`: what was learned after that it can't have had. It's waited for: the
    /// next reply in the chat is written over the messages as they are when that begins.
    func leaned(_ chat: UUID, on request: ChatRequest, before: Date? = nil) async {
        guard let c = Self.chat(chat), let reply = c.messages.last, reply.role == .assistant,
              let ids = await leans(c.messages, on: request, before: before) else { return }
        HubServices.shared.store.update(chat, touch: false) { c in
            if let i = c.messages.firstIndex(where: { $0.id == reply.id }) { c.messages[i].memories = ids }
        }
    }

    /// The memories the last reply leans on, of those in the prompt. Nil: none that it shows.
    func leans(_ messages: [Message], on request: ChatRequest, before: Date? = nil) async -> [UUID]? {
        // what its provider's own search found isn't there to compare with
        guard let system = request.system, !request.nativeWebSearch else { return nil }
        let prompt = system + "\n" + request.messages.allTold
        let given = memories.given(in: prompt).filter { m in before.map { m.learned < $0 } ?? true }
        guard !given.isEmpty else { return nil }
        return await Task.detached(priority: .utility) { () -> [UUID]? in
            guard let files = MemoryStore.files(messages) else { return nil }
            let ids = Memories.used(given, in: messages, prompt: prompt, also: files)
            return ids.isEmpty ? nil : ids
        }.value
    }

    /// The words in the files of a chat. Nil when there's one, like a photo a model looked at
    /// itself, that the app hasn't the words of: what a reply says may be from there.
    private nonisolated static func files(_ messages: [Message]) -> [String]? {
        var out: [String] = []
        for m in messages where m.role == .user || m.role == .tool {
            // a page or a photo a tool showed it (one it had made shows what was asked for)
            let shown = m.parts.contains { if case .generatedImage = $0 { return true }; return false }
            if shown, m.toolResults.contains(where: { $0.name != "generate_image" }) { return nil }
            for a in m.attachments {
                if a.kind == .text, let d = AttachmentStore.data(a) { out.append(String(decoding: d, as: UTF8.self)) }
                else if let t = AttachmentText.cached(a) { out.append(t) } else { return nil }
            }
        }
        return out
    }

    // MARK: picking up

    /// A reply ended.
    func replied(_ chat: UUID, model: ModelRef) {
        guard Self.enabled, !UIDemo.isOn, !isShut, Self.chat(chat) != nil else { return }
        let hasApple = AppleIntelligence.unavailableReason == nil
        let isPrivate = JournalMind.isPrivate(model) || Self.keepsClosed(chat)
        guard hasApple || isPrivate else { return }
        waiting[chat] = Waiting(model: model, isPrivate: isPrivate || waiting[chat]?.isPrivate == true)
        pause?.cancel()
        pause = Task {
            // the chat's own model has to put the chat aside for it: only once it's really quiet
            try? await Task.sleep(for: .seconds(hasApple ? 6 : 45))
            for _ in 0..<30 {
                if Task.isCancelled { return }
                if self.isFree {
                    WorkAhead.shared.start { for (id, w) in self.waiting where !Task.isCancelled { await self.read(id, w) } }
                    return
                }
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    /// What's kept from this chat is for private models only.
    fileprivate static func keepsClosed(_ chat: UUID) -> Bool {
        !Sealing.may(HubServices.shared.store.conversation(chat)?.sealed ?? false, .remember(open: true))
    }

    /// The user's own words at the user's own wish: kept, for private models only when the chat is sealed.
    func told(_ m: Remembered) {
        let closed = m.chat.map { Self.keepsClosed($0) } ?? false
        change { if closed { $0.learn([m], isPrivate: true) } else { $0.tell(m) } }
    }

    /// A chat was sealed until now: what's in it isn't read for more.
    func passOver(_ chat: UUID) {
        waiting[chat] = nil
        readTo[chat.uuidString] = Date()
        save()
    }

    private var isFree: Bool {
        let s = PhoneState.now
        return s.heat < .hot && !s.lowPower && !HubServices.shared.runner.isRunning && !WorkAhead.shared.isBusy
            && !PhoneWork.isMaking && !Tonight.shared.isRunning
    }

    private func read(_ id: UUID, _ w: Waiting) async {
        let hub = HubServices.shared, key = id.uuidString
        guard let chat = Self.chat(id), let last = chat.messages.last?.createdAt else {
            waiting[id] = nil
            return
        }
        let from = readTo[key], said = Memories.said(CompanionVoice.calm(chat.messages), after: from)
        guard said.count > 40 else { waiting[id] = nil; return }
        let isPrivate = w.isPrivate || Self.keepsClosed(id)
        let ref = (AppleIntelligence.unavailableReason == nil ? hub.providers.appleModel : nil) ?? w.model
        guard JournalMind.isPrivate(ref), let r = try? ProviderFactory.make(ref, providers: hub.providers, engine: hub.engine) else { waiting[id] = nil; return }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEEE yyyy-MM-dd"
        let reply = try? await OneShot(provider: Seal.asked(by: id, r.provider), model: ref.model)
            .ask(memories.prompt(today: f.string(from: Date()), said: said, isPrivate: isPrivate), system: "You keep notes. Reply with the list only.", maxTokens: 300)
        // something of the user's came first: next time. Asked to forget meanwhile: not this.
        guard !Task.isCancelled else { return }
        waiting[id] = nil
        guard readTo[key] == from, Self.enabled else { return }
        let new = Memories.found(reply ?? "", in: said, chat: id)
        readTo[key] = last
        if !new.isEmpty { memories.learn(new, isPrivate: isPrivate) }
        save()
        DiagnosticsCenter.shared.log("memory: \(reply == nil ? "the model didn't answer" : "\(new.count) found"), \(memories.all.count) kept")
    }
}

// MARK: - the tools

struct RememberTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "remember", description: "Save a short fact or preference about the user for future chats, when they ask you to remember something.",
                 parameters: ["type": "object",
                              "properties": ["fact": ["type": "string", "description": "One short sentence"]],
                              "required": ["fact"]])
    }

    func asksFirst(_ arguments: JSONValue, after: [String]) -> Bool { AppTools.hasReadOutside(after) }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let f = arguments["fact"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !f.isEmpty else { return .error("Missing fact") }
        guard var m = Remembering.told(f, day: nil) else { return .error("Not kept: no passwords or numbers of cards or IDs.") }
        m.chat = context.conversationId
        let new = m
        await MainActor.run { MemoryStore.shared.told(new) }
        return ToolOutput("Saved to memory.")
    }
}

struct ForgetTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "forget", description: "Forget something you know about the user, when they ask you to.",
                 parameters: ["type": "object",
                              "properties": ["what": ["type": "string", "description": "What to forget, in a few words"]],
                              "required": ["what"]])
    }

    func asksFirst(_ arguments: JSONValue, after: [String]) -> Bool { AppTools.hasReadOutside(after) }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let w = arguments["what"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !w.isEmpty else { return .error("Missing what") }
        let chat = context.conversationId
        let gone = await MainActor.run { MemoryStore.shared.forget(w, in: chat) }
        return ToolOutput(gone.isEmpty ? "Nothing was known about that." : "Forgotten: \(gone.joined(separator: "; ")).")
    }
}
