/*
 * ConversationStore.swift — chats, saved as one JSON file each.
 */

import Foundation
import Observation
import HubKit

/// Which model a chat uses: a provider plus one of its model ids.
struct ModelRef: Codable, Hashable {
    var providerId: UUID
    var model: String
}

/// A message written while a reply was still coming: it goes when that one is done.
struct WaitingMessage: Codable, Identifiable, Hashable {
    var id = UUID()
    var text: String
    var attachments: [Attachment] = []
    var mode: AskMode = .chat
    var at = Date()

    /// Its line over the ask box.
    var line: String {
        let t = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? attachments.map(\.displayName).joined(separator: ", ") : t
    }
}

struct Conversation: Codable, Identifiable, Hashable {
    var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var messages: [Message]
    var model: ModelRef?
    var systemPrompt: String?
    var toolsEnabled: Bool
    var pinned: Bool
    /// the project this chat belongs to, if any
    var projectId: UUID?
    /// the widget this chat changes, if it's a widget's own chat
    var widgetId: UUID?
    /// the companion this chat is with, if it's one of theirs
    var companionId: UUID?
    /// messages that go once the replies before them are done, oldest first
    var waiting: [WaitingMessage] = []
    /// a reply came while the chat wasn't open
    var isNew = false
    /// put away until then; it's back by itself once that's past
    var snoozedUntil: Date?
    /// put away for good, when
    var doneAt: Date?

    /// Nothing was sent in it yet.
    var isBlank: Bool { messages.isEmpty && waiting.isEmpty }
    /// Snoozed or done: not in Chats right now.
    var isAway: Bool { doneAt != nil || (snoozedUntil ?? .distantPast) > Date() }

    init(id: UUID = UUID(), title: String = "New chat", model: ModelRef? = nil, toolsEnabled: Bool = true, projectId: UUID? = nil) {
        self.id = id; self.title = title; self.createdAt = Date(); self.updatedAt = Date()
        self.messages = []; self.model = model; self.systemPrompt = nil; self.toolsEnabled = toolsEnabled; self.pinned = false
        self.projectId = projectId
    }

    enum CodingKeys: String, CodingKey { case id, title, createdAt, updatedAt, messages, model, systemPrompt, toolsEnabled, pinned, projectId, widgetId, companionId, waiting, isNew, snoozedUntil, doneAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Chat"
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        messages = try c.decodeIfPresent([Message].self, forKey: .messages) ?? []
        model = try c.decodeIfPresent(ModelRef.self, forKey: .model)
        systemPrompt = try c.decodeIfPresent(String.self, forKey: .systemPrompt)
        toolsEnabled = try c.decodeIfPresent(Bool.self, forKey: .toolsEnabled) ?? true
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        projectId = try c.decodeIfPresent(UUID.self, forKey: .projectId)
        widgetId = try c.decodeIfPresent(UUID.self, forKey: .widgetId)
        companionId = try c.decodeIfPresent(UUID.self, forKey: .companionId)
        waiting = try c.decodeIfPresent([WaitingMessage].self, forKey: .waiting) ?? []
        isNew = try c.decodeIfPresent(Bool.self, forKey: .isNew) ?? false
        snoozedUntil = try c.decodeIfPresent(Date.self, forKey: .snoozedUntil)
        doneAt = try c.decodeIfPresent(Date.self, forKey: .doneAt)
    }
}

@MainActor
@Observable
final class ConversationStore {
    /// Every chat there is.
    private var all: [Conversation] = []
    /// The chats the app lists, suggests from and learns from. Chats with companions aren't among
    /// them: those are only ever reached by their id.
    var conversations: [Conversation] { all.filter { $0.companionId == nil } }
    /// Chats with a message waiting its turn, companions' too.
    var queued: [Conversation] { all.filter { !$0.waiting.isEmpty } }
    func chat(with companion: UUID) -> Conversation? { all.first { $0.companionId == companion } }
    private var pendingSaves: Set<UUID> = []
    private var saveTask: Task<Void, Never>?
    /// chats on the screen (one can be there twice while a page slides over another)
    @ObservationIgnored private var onScreen: [UUID] = []
    /// false in screenshot mode's list scenes: their chats stay out of the files
    @ObservationIgnored private var saves = true

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    init() { load() }

    var sorted: [Conversation] {
        conversations.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned }
            return a.updatedAt > b.updatedAt
        }
    }

    func conversation(_ id: UUID?) -> Conversation? {
        guard let id else { return nil }
        return all.first { $0.id == id }
    }

    func load() {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: HubPaths.conversations, includingPropertiesForKeys: nil)) ?? []
        var out: [Conversation] = []
        for f in files where f.pathExtension == "json" {
            guard let d = try? Data(contentsOf: f) else { continue }
            do { out.append(try Self.decoder.decode(Conversation.self, from: d)) }
            catch { NSLog("[chats] could not read \(f.lastPathComponent): \(error)") }
        }
        all = out
    }

    @discardableResult
    func create(model: ModelRef?, toolsEnabled: Bool, projectId: UUID? = nil) -> UUID {
        let c = Conversation(model: model, toolsEnabled: toolsEnabled, projectId: projectId)
        all.append(c)
        return c.id
    }

    /// A copy of the chat up to the end of the turn containing message `index`, as a new chat.
    func branch(_ id: UUID, at index: Int) -> UUID? {
        guard let src = conversation(id), src.messages.indices.contains(index) else { return nil }
        let msgs = src.messages
        let end = msgs[(index + 1)...].firstIndex { $0.role == .user } ?? msgs.count
        var c = Conversation(title: src.title.hasSuffix("(branch)") ? src.title : src.title + " (branch)",
                             model: src.model, toolsEnabled: src.toolsEnabled, projectId: src.projectId)
        c.systemPrompt = src.systemPrompt
        c.messages = Array(msgs[..<end])
        return add(c)
    }

    /// Adds a finished chat (a branch or a compared answer) and saves it.
    @discardableResult
    func add(_ c: Conversation) -> UUID {
        all.append(c)
        scheduleSave(c.id)
        return c.id
    }

    /// Change a chat; saved to disk shortly after (coalesced while text streams in).
    func update(_ id: UUID, touch: Bool = true, _ change: (inout Conversation) -> Void) {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        change(&all[i])
        if touch { all[i].updatedAt = Date() }
        scheduleSave(id)
    }

    // MARK: new, snoozed, done

    /// A chat is on the screen, or leaves it: what came in has been seen.
    func opened(_ id: UUID) { onScreen.append(id); seen(id) }
    func closed(_ id: UUID) {
        if let i = onScreen.firstIndex(of: id) { onScreen.remove(at: i) }
        seen(id)
    }

    func seen(_ id: UUID) {
        guard let c = conversation(id) else { return }
        let back = c.snoozedUntil.map { $0 <= Date() } ?? false
        guard c.isNew || back else { return }
        update(id, touch: false) { $0.isNew = false; if back { $0.snoozedUntil = nil } }
    }

    /// A reply ended: it's new until you see it. In a chat you're done with it stays there,
    /// unless it's one that `returns` by itself (a routine's).
    func arrived(_ id: UUID, returns: Bool = false) {
        guard let c = conversation(id), !onScreen.contains(id), returns || c.doneAt == nil else { return }
        if c.isNew, c.doneAt == nil { return }
        update(id, touch: false) { $0.isNew = true; $0.doneAt = nil }
    }

    /// You wrote in it: it belongs in Chats again.
    func wake(_ id: UUID) {
        guard let c = conversation(id), c.doneAt != nil || c.snoozedUntil != nil else { return }
        update(id, touch: false) { $0.doneAt = nil; $0.snoozedUntil = nil }
    }

    func snooze(_ id: UUID, until: Date) {
        update(id, touch: false) { $0.snoozedUntil = until; $0.doneAt = nil; $0.isNew = false }
    }

    func finish(_ id: UUID) {
        update(id, touch: false) { $0.doneAt = Date(); $0.snoozedUntil = nil; $0.isNew = false }
    }

    /// Back in Chats, on top of today.
    func putBack(_ id: UUID) {
        update(id) { $0.doneAt = nil; $0.snoozedUntil = nil }
    }

    /// Undoes one of these with the chat as it was before (only where it's kept: its messages
    /// may have grown since). A deleted one is added again.
    func restore(_ was: Conversation) {
        guard conversation(was.id) != nil else { add(was); return }
        update(was.id, touch: false) {
            $0.isNew = was.isNew; $0.snoozedUntil = was.snoozedUntil; $0.doneAt = was.doneAt
            if $0.messages.count == was.messages.count { $0.updatedAt = was.updatedAt }
        }
    }

    func delete(_ id: UUID) {
        all.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: file(id))
    }

    /// Screenshot mode: these chats and nothing else, until the app is started again.
    func showOnly(_ chats: [Conversation]) {
        flush()
        saves = false
        all = chats
    }

    func deleteAll() {
        for c in conversations { try? FileManager.default.removeItem(at: file(c.id)) }
        all.removeAll { $0.companionId == nil }
    }

    private func file(_ id: UUID) -> URL { HubPaths.conversations.appendingPathComponent("\(id.uuidString).json") }

    private func scheduleSave(_ id: UUID) {
        pendingSaves.insert(id)
        guard saveTask == nil else { return }
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            self?.flush()
        }
    }

    func flush() {
        saveTask = nil
        let ids = pendingSaves
        pendingSaves = []
        guard saves else { return }
        for id in ids {
            guard let c = all.first(where: { $0.id == id }) else { continue }
            // Empty chats aren't worth a file.
            if c.isBlank { continue }
            do { try Self.encoder.encode(c).write(to: file(id), options: .atomic) }
            catch { NSLog("[chats] save failed: \(error)") }
        }
    }
}
