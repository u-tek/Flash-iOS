/*
 * ConversationStore.swift — chats, saved as one JSON file each.
 */

import UIKit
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
    /// its prompt stands in for the app's own (PromptShelf)
    var promptAlone = false
    var toolsEnabled: Bool
    var pinned: Bool
    /// the project this chat belongs to, if any
    var projectId: UUID?
    /// the widget this chat changes, if it's a widget's own chat
    var widgetId: UUID?
    /// The profile this chat changes (ProfileChat).
    var profileId: UUID?
    /// the companion this chat is with, if it's one of theirs
    var companionId: UUID?
    /// the app picks the model for each question (AutoPick)
    var auto = false
    /// where its mood sliders stand (MoodPanel); nil: all in the middle
    var mood: MoodLevels?
    /// what's in it has been with a cloud model since its first reply
    var wentOut: Bool?
    /// the chat this one was split from, and the last message they share
    var splitFrom: Split?
    struct Split: Codable, Hashable { var chat: UUID; var message: UUID }
    /// messages that go once the replies before them are done, oldest first
    var waiting: [WaitingMessage] = []
    /// a reply came while the chat wasn't open
    var isNew = false
    /// put away until then; it's back by itself once that's past
    var snoozedUntil: Date?
    /// put away for good, when
    var doneAt: Date?
    /// Nothing leaves it but to the user's own PC (Seal). Only the store can write this: the
    /// switch in the chat's menu is the one thing that opens a chat again.
    fileprivate(set) var sealed = false
    /// where its slider from Reserved to Flirty stands (AfterDark), 0 at Reserved
    fileprivate(set) var flirt = 0.0
    /// something was written in it off Reserved, or it came out of such a chat
    fileprivate(set) var dark = false
    /// Sealed for good, and nothing in it shows, is kept or goes anywhere else.
    var isDark: Bool { dark || flirt > 0 }
    /// a random number by which a cloud service finds what it has read of the chat already
    var reuseKey: String?

    /// Nothing was sent in it yet.
    var isBlank: Bool { messages.isEmpty && waiting.isEmpty }
    /// Snoozed or done: not in Chats right now.
    var isAway: Bool { doneAt != nil || (snoozedUntil ?? .distantPast) > Date() }

    init(id: UUID = UUID(), title: String = "New chat", model: ModelRef? = nil, toolsEnabled: Bool = true, projectId: UUID? = nil) {
        self.id = id; self.title = title; self.createdAt = Date(); self.updatedAt = Date()
        self.messages = []; self.model = model; self.systemPrompt = nil; self.toolsEnabled = toolsEnabled; self.pinned = false
        self.projectId = projectId
    }

    enum CodingKeys: String, CodingKey { case id, title, createdAt, updatedAt, messages, model, systemPrompt, promptAlone, toolsEnabled, pinned, projectId, widgetId, profileId, companionId, auto, wentOut, splitFrom, waiting, isNew, snoozedUntil, doneAt, sealed, flirt, dark, reuseKey, mood }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Chat"
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        messages = try c.decodeIfPresent([Message].self, forKey: .messages) ?? []
        model = try c.decodeIfPresent(ModelRef.self, forKey: .model)
        systemPrompt = try c.decodeIfPresent(String.self, forKey: .systemPrompt)
        promptAlone = try c.decodeIfPresent(Bool.self, forKey: .promptAlone) ?? false
        toolsEnabled = try c.decodeIfPresent(Bool.self, forKey: .toolsEnabled) ?? true
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        projectId = try c.decodeIfPresent(UUID.self, forKey: .projectId)
        widgetId = try c.decodeIfPresent(UUID.self, forKey: .widgetId)
        profileId = try c.decodeIfPresent(UUID.self, forKey: .profileId)
        companionId = try c.decodeIfPresent(UUID.self, forKey: .companionId)
        auto = try c.decodeIfPresent(Bool.self, forKey: .auto) ?? false
        wentOut = try c.decodeIfPresent(Bool.self, forKey: .wentOut)
        splitFrom = try c.decodeIfPresent(Split.self, forKey: .splitFrom)
        waiting = try c.decodeIfPresent([WaitingMessage].self, forKey: .waiting) ?? []
        isNew = try c.decodeIfPresent(Bool.self, forKey: .isNew) ?? false
        snoozedUntil = try c.decodeIfPresent(Date.self, forKey: .snoozedUntil)
        doneAt = try c.decodeIfPresent(Date.self, forKey: .doneAt)
        flirt = AfterDark.level(try c.decodeIfPresent(Double.self, forKey: .flirt) ?? 0)
        dark = try c.decodeIfPresent(Bool.self, forKey: .dark) ?? false
        sealed = (try c.decodeIfPresent(Bool.self, forKey: .sealed) ?? false) || dark || flirt > 0
        reuseKey = try c.decodeIfPresent(String.self, forKey: .reuseKey)
        mood = try? c.decodeIfPresent(MoodLevels.self, forKey: .mood)
    }
}

/// One chat. Each is watched by itself: a reply that's being written has only what shows that
/// chat drawn again.
@MainActor
@Observable
final class ChatBox {
    private(set) var c: Conversation
    private(set) var companion: UUID?

    init(_ c: Conversation) { self.c = c; companion = c.companionId }

    func change(_ f: (inout Conversation) -> Void) {
        f(&c)
        if companion != c.companionId { companion = c.companionId }
    }
}

@MainActor
@Observable
final class ConversationStore {
    /// Every chat there is, in the order they were made or read.
    private var all: [ChatBox] = []
    @ObservationIgnored private var byId: [UUID: ChatBox] = [:]
    /// The chats the app lists, suggests from and learns from. Chats with companions aren't among
    /// them: those are only ever reached by their id. The words of a reply that's being written
    /// come in here once a second.
    private(set) var conversations: [Conversation] = []
    /// Chats with a message waiting its turn, companions' too.
    var queued: [Conversation] { all.map { $0.c }.filter { !$0.waiting.isEmpty } }
    func chat(with companion: UUID) -> Conversation? { all.first { $0.companion == companion }?.c }
    @ObservationIgnored private var pendingSaves: Set<UUID> = []
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var saveDue = Date.distantFuture
    /// chats whose newest words aren't in `conversations` yet
    @ObservationIgnored private var unlisted: Set<UUID> = []
    /// chats on the screen (one can be there twice while a page slides over another)
    @ObservationIgnored private var onScreen: [UUID] = []
    /// false in screenshot mode's list scenes: their chats stay out of the files
    @ObservationIgnored private var saves = true

    init() { fill(ChatFiles.all()) }

    func conversation(_ id: UUID?) -> Conversation? {
        guard let id else { return nil }
        // a chat that isn't there yet, or goes, is news too
        return all.isEmpty ? nil : byId[id]?.c
    }

    private func fill(_ chats: [Conversation]) {
        all = chats.map { ChatBox($0) }
        byId = Dictionary(all.map { ($0.c.id, $0) }, uniquingKeysWith: { a, _ in a })
        conversations = chats.filter { $0.companionId == nil }
        SentLog.shared.seal(Set(chats.filter(\.sealed).map(\.id)))
        noteSplits()
    }

    private func put(_ c: Conversation) {
        let b = ChatBox(c)
        if c.sealed { SentLog.shared.seal(c.id, true) }
        byId[c.id] = b
        all.append(b)
        if c.companionId == nil { conversations.append(c) }
        if c.splitFrom != nil { noteSplits() }
    }

    /// Has the lists hear of a chat as it is now.
    private func list(_ b: ChatBox) {
        unlisted.remove(b.c.id)
        if let i = conversations.firstIndex(where: { $0.id == b.c.id }) {
            if b.companion == nil { conversations[i] = b.c } else { conversations.remove(at: i) }
        } else if b.companion == nil {
            conversations = all.map { $0.c }.filter { $0.companionId == nil }
        }
    }

    @discardableResult
    func create(model: ModelRef?, toolsEnabled: Bool, projectId: UUID? = nil, auto: Bool = false) -> UUID {
        var c = Conversation(model: model, toolsEnabled: toolsEnabled, projectId: projectId)
        c.auto = auto
        put(c)
        return c.id
    }

    /// A copy of the chat up to the end of the turn containing message `index`, as a new chat.
    func branch(_ id: UUID, at index: Int) -> UUID? {
        guard let src = conversation(id), src.messages.indices.contains(index) else { return nil }
        let msgs = src.messages
        return split(src, before: msgs[(index + 1)...].firstIndex { $0.role == .user } ?? msgs.count)
    }

    /// The chat up to just before a question of yours, to ask it another way.
    func split(_ id: UUID, before message: UUID) -> UUID? {
        guard let src = conversation(id), let i = src.messages.firstIndex(where: { $0.id == message }) else { return nil }
        return split(src, before: i)
    }

    private func split(_ src: Conversation, before end: Int) -> UUID {
        var c = Conversation(title: src.title, model: src.model, toolsEnabled: src.toolsEnabled, projectId: src.projectId)
        c.systemPrompt = src.systemPrompt; c.promptAlone = src.promptAlone; c.auto = src.auto; c.wentOut = src.wentOut; c.sealed = src.sealed; c.mood = src.mood; c.flirt = src.flirt; c.dark = src.dark
        c.messages = Array(src.messages[..<end])
        if let m = c.messages.last { c.splitFrom = .init(chat: src.id, message: m.id) }
        WordBook.shared.copy(from: src.id, to: c.id, Set(c.messages.filter { $0.role == .assistant }.flatMap(\.versions)))
        return add(c)
    }

    /// The chats that were split off from one, by the last message they share.
    private(set) var splits: [UUID: [UUID: [UUID]]] = [:]
    private func noteSplits() {
        var out: [UUID: [UUID: [UUID]]] = [:]
        for b in all { if let s = b.c.splitFrom { out[s.chat, default: [:]][s.message, default: []].append(b.c.id) } }
        if out != splits { splits = out }
    }

    /// Adds a finished chat (a branch or a compared answer) and saves it.
    @discardableResult
    func add(_ c: Conversation) -> UUID {
        put(c)
        scheduleSave(c.id)
        return c.id
    }

    /// Change a chat; saved to disk shortly after.
    func update(_ id: UUID, touch: Bool = true, _ change: (inout Conversation) -> Void) {
        guard let b = byId[id] else { return }
        b.change { c in
            let was = c.model, count = c.messages.count, waits = c.waiting.count
            change(&c)
            if c.flirt > 0, c.messages.count != count || c.waiting.count > waits { c.dark = true }
            if c.model != was, !Seal.may(c, c.model) { c.model = was }   // whoever asked for it
            if touch { c.updatedAt = Date() }
        }
        list(b)
        scheduleSave(id)
    }

    /// The switch in a chat's menu (Seal has what goes with it). `model`: the one that answers from now on.
    func seal(_ id: UUID, model: ModelRef?) {
        SentLog.shared.seal(id, true)
        update(id, touch: false) { $0.sealed = true; $0.model = model }
    }

    /// Its slider from Reserved to Flirty was moved (DarkDesk). Off Reserved it's sealed, and has a plain name.
    func flirt(_ id: UUID, _ level: Double) {
        guard let c = conversation(id), Seal.fits(c) else { return }
        if level > 0 { SentLog.shared.seal(id, true) }
        update(id, touch: false) { c in
            let wasOpen = !c.isDark
            c.flirt = AfterDark.level(level)
            guard c.flirt > 0 else {
                // back again before anything was written
                if !c.isDark, c.title == AfterDark.title, let t = named[id] { c.title = t }
                return
            }
            c.sealed = true
            // whoever named it: the name is on the Lock Screen and in widgets. One it's given from now on stays
            if wasOpen { named[id] = c.title; c.title = AfterDark.title }
        }
    }
    /// What chats were called before that.
    @ObservationIgnored private var named: [UUID: String] = [:]

    /// It's made of what was said in such a chat.
    func darken(_ id: UUID) {
        update(id, touch: false) { $0.dark = true; $0.title = AfterDark.title }
    }

    /// Only ever from that switch.
    func openAgain(_ id: UUID) {
        guard conversation(id)?.isDark != true else { return }
        update(id, touch: false) { $0.sealed = false }
        SentLog.shared.seal(id, false)
    }

    /// Words of a reply came in: the page of that chat has them at once, the lists within a
    /// second, the file within a few. `update` ends it.
    func stream(_ id: UUID, _ change: (inout Conversation) -> Void) {
        guard let b = byId[id] else { return }
        b.change { c in
            change(&c)
            if c.flirt > 0 { c.dark = true }
            c.updatedAt = Date()
        }
        // away from the screen, iOS can end the app at any moment
        scheduleSave(id, within: UIApplication.shared.applicationState == .active ? 4 : 0.7)
        guard b.companion == nil, unlisted.insert(id).inserted else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, self.unlisted.contains(id), let b = self.byId[id] else { return }
            self.list(b)
        }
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
        guard conversation(was.id) != nil else { add(was); ExpertShelf.shared.back(was.id); TrialDesk.shared.back(was.id); WordBook.shared.putBack(was.id); return }
        update(was.id, touch: false) {
            $0.isNew = was.isNew; $0.snoozedUntil = was.snoozedUntil; $0.doneAt = was.doneAt
            if $0.messages.count == was.messages.count { $0.updatedAt = was.updatedAt }
        }
    }

    func delete(_ id: UUID) {
        byId[id] = nil
        all.removeAll { $0.c.id == id }
        conversations.removeAll { $0.id == id }
        noteSplits()
        ChatFiles.remove([id])
        TrialDesk.shared.forget([id], undo: true)
        ExpertShelf.shared.deleted([id], undo: true)
    }

    /// Screenshot mode: these chats and nothing else, until the app is started again.
    func showOnly(_ chats: [Conversation]) {
        flush()
        saves = false
        fill(chats)
    }

    func deleteAll() {
        let gone = conversations.map(\.id)
        for id in gone { byId[id] = nil }
        all.removeAll { $0.companion == nil }
        conversations = []
        noteSplits()
        ChatFiles.remove(gone)
        TrialDesk.shared.forget(gone)
        ExpertShelf.shared.deleted(gone)
    }

    private func scheduleSave(_ id: UUID, within seconds: Double = 0.7) {
        pendingSaves.insert(id)
        let due = Date().addingTimeInterval(seconds)
        guard saveTask == nil || due < saveDue else { return }
        saveDue = due
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.flush() }
        }
    }

    /// Writes what has changed. It's done off the main thread; once the app is on its way out,
    /// this waits until it's written.
    func flush() {
        saveTask?.cancel()
        saveTask = nil
        let ids = pendingSaves
        pendingSaves = []
        guard saves else { return }
        // empty chats aren't worth a file
        ChatFiles.write(ids.compactMap { byId[$0]?.c }.filter { !$0.isBlank })
        if UIApplication.shared.applicationState != .active { ChatFiles.finish() }
    }
}

/// The chats' files: all read at once when the app starts, and written one after another away
/// from the main thread.
enum ChatFiles {
    private static let queue = DispatchQueue(label: "chat files", qos: .utility)
    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static func file(_ id: UUID) -> URL { HubPaths.conversations.appendingPathComponent("\(id.uuidString).json") }

    /// Chats read ahead, while the rest of the app was still starting.
    private final class Early: @unchecked Sendable {
        let done = DispatchSemaphore(value: 0)
        var chats: [Conversation] = []
    }
    nonisolated(unsafe) private static var early: Early?

    /// The first thing the app does.
    static func readAhead() {
        let e = Early()
        early = e
        DispatchQueue.global(qos: .userInteractive).async {
            e.chats = read()
            e.done.signal()
        }
    }

    static func all() -> [Conversation] {
        guard let e = early else { return read() }
        early = nil
        e.done.wait()
        return e.chats
    }

    private static func read() -> [Conversation] {
        let began = Date()
        let files = ((try? FileManager.default.contentsOfDirectory(at: HubPaths.conversations, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
        let lock = NSLock()
        var out: [(place: Int, chat: Conversation)] = []
        DispatchQueue.concurrentPerform(iterations: files.count) { i in
            guard let d = try? Data(contentsOf: files[i]) else { return }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            do {
                let c = try decoder.decode(Conversation.self, from: d)
                lock.withLock { out.append((place: i, chat: c)) }
            } catch { NSLog("[chats] could not read \(files[i].lastPathComponent): \(error)") }
        }
        readIn = Date().timeIntervalSince(began)
        return out.sorted { $0.place < $1.place }.map(\.chat)
    }
    /// Seconds reading them took, for the logs.
    nonisolated(unsafe) private(set) static var readIn = 0.0

    static func write(_ chats: [Conversation]) {
        guard !chats.isEmpty else { return }
        queue.async {
            for c in chats {
                do { try encoder.encode(c).write(to: file(c.id), options: .atomic) }
                catch { NSLog("[chats] save failed: \(error)") }
            }
        }
    }

    static func remove(_ ids: [UUID]) {
        queue.async {
            gone = [:]
            var left = 4 << 20
            for id in ids {
                if let d = try? Data(contentsOf: words(id)), d.count <= left { gone[id] = d; left -= d.count }
                for f in [file(id), words(id)] { try? FileManager.default.removeItem(at: f) }
            }
        }
    }

    /// What else was likely in a chat's newest replies (WordBook).
    private static func words(_ id: UUID) -> URL { file(id).deletingPathExtension().appendingPathExtension("words") }

    static func keep(_ s: WordShelf, for id: UUID) {
        queue.async { try? JSONEncoder().encode(s).write(to: words(id), options: .atomic) }
    }

    /// What was deleted with the chats that went last, in case one comes back.
    nonisolated(unsafe) private static var gone: [UUID: Data] = [:]
    static func putBack(_ id: UUID) {
        queue.async { if let d = gone.removeValue(forKey: id) { try? d.write(to: words(id), options: .atomic) } }
    }

    /// Not from the main thread: it waits its turn.
    static func shelf(of id: UUID) -> WordShelf? {
        queue.sync { (try? Data(contentsOf: words(id))).flatMap { try? JSONDecoder().decode(WordShelf.self, from: $0) } }
    }

    /// Waits until everything asked for so far is in its file.
    static func finish() { queue.sync {} }
}
