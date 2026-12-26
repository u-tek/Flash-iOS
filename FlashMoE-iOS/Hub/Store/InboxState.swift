/*
 * InboxState.swift — what Chats is showing and in the middle of: which of its lists, a
 * search, a row that's swiped open, a chat being snoozed, what can be undone. The page
 * (phones, the Duo's cover) and the list beside a chat (Duo unfolded) each have one.
 * The order of the chats is in HubKit's Inbox; how it looks is in Hub/Views/ChatRows.swift.
 */

import SwiftUI
import HubKit

/// What can be done with a chat from its row.
enum InboxAct {
    case snooze, done, putBack, delete, pin, unpin

    var name: String {
        switch self {
        case .snooze: "Snooze"
        case .done: "Done"
        case .putBack: "Put back"
        case .delete: "Delete"
        case .pin: "Pin"
        case .unpin: "Unpin"
        }
    }
    /// after it's happened, next to Undo; nil: nothing to undo
    var past: String? {
        switch self {
        case .snooze: "Snoozed"
        case .done: "Done"
        case .putBack: "Back in Chats"
        case .delete: "Deleted"
        case .pin, .unpin: nil
        }
    }
}

@MainActor
@Observable
final class InboxState {
    struct OpenRow: Equatable {
        var id: UUID
        var side: HorizontalEdge
    }
    struct Undo: Identifiable {
        let id = UUID()
        let word: String
        let was: Conversation
    }

    var box: InboxBox = .chats { didSet { openRow = nil; search = "" } }
    /// the list shows one project's chats
    var project: UUID? { didSet { openRow = nil } }
    var search = "" { didSet { if search != oldValue { look() } } }
    /// the chats with the searched words in a message, and the words they were found for
    private var hits: (words: String, ids: Set<UUID>) = ("", [])
    @ObservationIgnored private var looking: Task<Void, Never>?
    /// the menu under the title: Chats, Snoozed, Done
    var boxesOpen = false
    var openRow: OpenRow?
    var snoozing: UUID?
    var renaming: Conversation?
    var editingProject: UUID?
    var namingProject = false
    private(set) var undo: Undo?
    /// a new empty chat stays listed until you open another
    private(set) var fresh: UUID?
    /// moves when time alone changed the list: a chat came back, or the day turned
    private(set) var tick = 0

    @ObservationIgnored private var undoEnds: Task<Void, Never>?
    private var store: ConversationStore { HubServices.shared.store }
    private var runner: ChatRunner { HubServices.shared.runner }

    // MARK: what's listed

    func groups(_ now: ChatsNow) -> [InboxGroup] {
        _ = tick
        let time = Date(), q = search.trimmingCharacters(in: .whitespaces)
        let all = store.conversations.filter { !$0.isBlank || $0.id == fresh }
        guard q.isEmpty else {
            // while more letters come in, what the first ones found stands until it's narrowed
            let said = !hits.words.isEmpty && q.hasPrefix(hits.words) ? hits.ids : []
            return Inbox.found(all.filter { said.contains($0.id) || $0.title.localizedCaseInsensitiveContains(q) }.map(now.entry), now: time)
        }
        if let project { return Inbox.groups(all.filter { $0.projectId == project }.map(now.entry), in: .chats, now: time) }
        // a project's chats are in the project, unless something's going on in one or it's put away
        let entries = all.map { (chat: $0, entry: now.entry($0)) }
            .filter { $0.chat.projectId == nil || box != .chats || Inbox.settled($0.entry, now: time).standing != .quiet }
        return Inbox.groups(entries.map(\.entry), in: box, now: time)
    }

    /// Goes through every message for the searched words, away from the main thread.
    private func look() {
        looking?.cancel()
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { hits = ("", []); return }
        let chats = store.conversations
        looking = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))   // the next letter may be on its way
            guard !Task.isCancelled else { return }
            let work = Task.detached(priority: .userInitiated) { () -> Set<UUID> in
                var ids = Set<UUID>()
                for c in chats {
                    if Task.isCancelled { break }
                    if c.messages.contains(where: { $0.text.localizedCaseInsensitiveContains(q) }) { ids.insert(c.id) }
                }
                return ids
            }
            let ids = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            self?.hits = (q, ids)
        }
    }

    func count(_ box: InboxBox, _ now: ChatsNow) -> Int {
        _ = tick
        return store.conversations.filter { !$0.isBlank && Inbox.box(now.entry($0)) == box }.count
    }

    /// Waits for the next moment the list changes by itself, then has it drawn again.
    func keepTime(_ now: ChatsNow) async {
        var from = Date()
        while !Task.isCancelled {
            let next = Inbox.nextChange(store.conversations.map(now.entry), now: from)
            // a minute at most: a snooze set meanwhile may end sooner, and the clock can be changed
            try? await Task.sleep(for: .seconds(min(60, max(0.5, next.timeIntervalSinceNow + 0.2))))
            let time = Date()
            if Inbox.nextChange(store.conversations.map(now.entry), now: from) <= time { tick += 1 }
            from = time
        }
    }
    func refresh() { tick += 1 }

    // MARK: doing something with a chat

    /// The two behind a swipe to the left; the second is also what a full swipe does. A chat
    /// that waits for your answer can't be put off: everything else waits for it.
    func acts(_ e: InboxEntry) -> (quiet: InboxAct?, main: InboxAct) {
        switch Inbox.box(e) {
        case .chats: (e.standing == .asking ? nil : .snooze, .done)
        case .snoozed: (.done, .putBack)
        case .done: (.delete, .putBack)
        }
    }
    /// The one behind a swipe to the right.
    func pinAct(_ e: InboxEntry) -> InboxAct? { Inbox.box(e) == .chats ? (e.pinned ? .unpin : .pin) : nil }

    func perform(_ act: InboxAct, on id: UUID) {
        openRow = nil
        guard let was = store.conversation(id) else { return }
        switch act {
        case .snooze: snoozing = id; return
        case .pin, .unpin: store.update(id, touch: false) { $0.pinned = act == .pin }
        case .done:
            if runner.activeConversation == id, runner.approvalRequest != nil { runner.answerApproval(false) }
            store.finish(id)
        case .putBack: store.putBack(id)
        case .delete:
            if runner.activeConversation == id { runner.stop() }
            if fresh == id { fresh = nil }
            let router = HubServices.shared.router
            if router.path.contains(.chat(id)) { router.path.removeAll { $0 == .chat(id) } }
            store.delete(id)
        }
        if let word = act.past { offerUndo(word, was) }
    }

    func snooze(until date: Date) {
        guard let id = snoozing, let was = store.conversation(id) else { return }
        snoozing = nil
        store.snooze(id, until: date)
        offerUndo("Snoozed", was)
    }

    private func offerUndo(_ word: String, _ was: Conversation) {
        let u = Undo(word: word, was: was)
        undo = u
        AccessibilityNotification.Announcement(word).post()
        undoEnds?.cancel()
        undoEnds = Task {
            try? await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 12 : 4.5))
            if !Task.isCancelled, undo?.id == u.id { undo = nil }
        }
    }

    func undoLast() {
        undoEnds?.cancel()
        if let u = undo { store.restore(u.was) }
        undo = nil
    }

    // MARK: new

    /// A new chat (in the project that's open). An untouched one is used again instead of
    /// piling them up.
    func newChat() -> UUID {
        let s = HubServices.shared, p = s.projects.project(project)
        let id: UUID
        if let empty = store.conversations.first(where: \.isBlank) {
            id = empty.id
            store.update(id, touch: false) {
                if $0.projectId != p?.id { $0.model = p?.model ?? s.providers.resolvedDefault() }
                $0.projectId = p?.id
            }
        } else {
            id = store.create(model: p?.model ?? s.providers.resolvedDefault(), toolsEnabled: s.newChatTools, projectId: p?.id)
        }
        fresh = id
        return id
    }

    func opening(_ id: UUID) { if fresh != id { fresh = nil } }

    /// Screenshot mode: the state a scene shows, once the page is there.
    func demo() async {
        guard let scene = UIDemo.scene, UIDemo.inboxScenes.contains(scene) else { return }
        try? await Task.sleep(for: .seconds(1))
        guard !Task.isCancelled else { return }   // the page made way for the list beside a chat
        switch scene {
        case "swipe": openRow = OpenRow(id: UIDemo.InboxChat.kyoto.id, side: .trailing)
        case "snooze": snoozing = UIDemo.InboxChat.kyoto.id
        case "snoozed": box = .snoozed
        case "done": box = .done
        case "boxes": boxesOpen = true
        case "undone": snoozing = UIDemo.InboxChat.bread.id; snooze(until: Inbox.snoozeChoices().last?.date ?? .distantFuture); undoEnds?.cancel()
        default: break
        }
    }
}

// MARK: - words

extension InboxBox {
    var name: String {
        switch self {
        case .chats: "Chats"
        case .snoozed: "Snoozed"
        case .done: "Done"
        }
    }
    /// what an empty list says
    var nothing: String {
        switch self {
        case .chats: "All done"
        case .snoozed: "Nothing snoozed"
        case .done: "Nothing here yet"
        }
    }
}

extension InboxGroup.Heading {
    /// "Now", "Today", "December", "November 2025"; nil for a list without headings.
    var name: String? {
        switch self {
        case .now: "Now"
        case .pinned: "Pinned"
        case .today: "Today"
        case .thisWeek: "This week"
        case .month(let y, let m):
            Calendar.current.date(from: DateComponents(year: y, month: m)).map {
                y == Calendar.current.component(.year, from: .now) ? $0.formatted(.dateTime.month(.wide)) : $0.formatted(.dateTime.month(.wide).year())
            }
        case .plain: nil
        }
    }
}

extension SnoozeChoice {
    var name: String {
        switch kind {
        case .laterToday: "Later today"
        case .tomorrow: "Tomorrow"
        case .nextWeek: "Next week"
        }
    }
    /// "6:00 pm", "Mon 8:00 am"
    var detail: String {
        let time = date.formatted(date: .omitted, time: .shortened)
        return kind == .nextWeek ? "\(date.formatted(.dateTime.weekday(.abbreviated))) \(time)" : time
    }
}

extension Inbox {
    /// When a snoozed chat is back: "6:00 pm", "Tomorrow 8:00 am", "Mon 8:00 am", "4 Jan 8:00 am".
    static func words(for d: Date) -> String {
        let time = d.formatted(date: .omitted, time: .shortened)
        switch day(of: d) {
        case .today: return time
        case .tomorrow: return "Tomorrow \(time)"
        case .weekday: return "\(d.formatted(.dateTime.weekday(.abbreviated))) \(time)"
        case .date: return "\(d.formatted(.dateTime.day().month(.abbreviated))) \(time)"
        }
    }
}
