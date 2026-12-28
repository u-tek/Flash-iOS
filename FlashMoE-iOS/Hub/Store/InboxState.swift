/*
 * InboxState.swift — what the list of chats is showing and in the middle of: a search, what's
 * folded open, a row that's swiped open, a chat being put off, what can be undone. The panel
 * (phones, the Duo's cover) and the list beside a page (Duo unfolded) share one.
 * The order of the chats is in HubKit's Inbox; how it looks is in Hub/Views/ChatRows.swift.
 */

import SwiftUI
import HubKit

/// What can be done with a chat from its row.
enum InboxAct {
    case later, archive, putBack, delete, pin, unpin

    var name: String {
        switch self {
        case .later: "Later"
        case .archive: "Archive"
        case .putBack: "Put back"
        case .delete: "Delete"
        case .pin: "Pin"
        case .unpin: "Unpin"
        }
    }
    /// after it's happened, next to Undo; nil: nothing to undo
    var past: String? {
        switch self {
        case .later: "Put off"
        case .archive: "Archived"
        case .putBack: "Put back"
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

    /// what's folded open: Later, Archive, a project
    enum Fold: Hashable { case later, archive, project(UUID) }
    var open: Set<Fold> = []
    var search = "" { didSet { if search != oldValue { look() } } }
    /// the chats with the searched words in a message, the part of it they're in, and the words
    /// they were found for
    private var hits: (words: String, parts: [UUID: Said]) = ("", [:])
    private struct Said { var message: UUID; var part: String }
    @ObservationIgnored private var looking: Task<Void, Never>?
    var openRow: OpenRow?
    /// a chat that's waiting for the moment it should be back
    var picking: UUID?
    var renaming: Conversation?
    var editingProject: UUID?
    /// a new project that needs a name, and the chat it's made for
    struct Naming: Equatable { var chat: UUID? }
    var naming: Naming?
    private(set) var undo: Undo?
    /// a new empty chat stays listed until you open another
    private(set) var fresh: UUID?
    /// moves when time alone changed the list: a chat came back, or the day turned
    private(set) var tick = 0

    @ObservationIgnored private var undoEnds: Task<Void, Never>?
    private var store: ConversationStore { HubServices.shared.store }
    private var runner: ChatRunner { HubServices.shared.runner }

    // MARK: what's listed

    /// What's searched for, without the spaces around it.
    var words: String { search.trimmingCharacters(in: .whitespaces) }

    /// The list itself, or what was found.
    func groups(_ now: ChatsNow) -> [InboxGroup] {
        _ = tick
        let time = Date(), q = words
        let all = store.conversations.filter { (!$0.isBlank || $0.id == fresh) && Self.isListed($0, now) }
        guard q.isEmpty else {
            // while more letters come in, what the first ones found stands until it's narrowed
            let said = !hits.words.isEmpty && q.hasPrefix(hits.words) ? hits.parts : [:]
            let exact = Inbox.found(all.filter { said[$0.id] != nil || $0.title.localizedCaseInsensitiveContains(q) }.map(now.entry), now: time)
            // then those that are about it in other words, the nearest first
            let near = FindDesk.shared.chats(q, but: Set(exact.flatMap(\.entries).map(\.id))).compactMap { id in all.first { $0.id == id } }
            guard !near.isEmpty else { return exact }
            let rest = near.map { Inbox.settled(now.entry($0), now: time) }
            var one = exact.isEmpty ? Inbox.found(rest, now: time) : exact
            one[0].entries = exact.flatMap(\.entries) + rest
            return one
        }
        let entries = all.map { (chat: $0, entry: now.entry($0)) }.filter { !Self.isInProject($0.chat, $0.entry, time) }
        return Inbox.groups(entries.map(\.entry), in: .chats, now: time)
    }

    /// The part of a message the searched words are in; nil when it's the title that has them.
    func part(_ id: UUID) -> String? { words.isEmpty ? nil : said(id)?.part ?? FindDesk.shared.chat(id, words)?.line }
    private func said(_ id: UUID) -> Said? { !hits.words.isEmpty && words.hasPrefix(hits.words) ? hits.parts[id] : nil }

    /// A chat that was found opens at the message with the words.
    func goes(to id: UUID) {
        guard !words.isEmpty else { return }
        if let s = said(id) { ChatStop.shared.go(to: s.message, in: id, words: words); return }
        guard let f = FindDesk.shared.chat(id, words), case .chat(_, let message, let sentence) = f.opens, let message else { return }
        ChatStop.shared.go(to: message, in: id, words: sentence)
    }

    /// Everything has been looked through.
    var isDone: Bool { hits.words == words && !FindDesk.shared.isLooking && FindDesk.shared.words == words }

    /// A project's quiet chats, newest first.
    func chats(in project: UUID, _ now: ChatsNow) -> [InboxEntry] {
        _ = tick
        let time = Date()
        return store.conversations.filter { $0.projectId == project && (!$0.isBlank || $0.id == fresh) }
            .map { (chat: $0, entry: now.entry($0)) }
            .filter { Self.isInProject($0.chat, $0.entry, time) && Inbox.box($0.entry, now: time) == .chats }
            .map(\.entry).sorted { $0.updated > $1.updated }
    }

    /// Put off, the next one to come back first; or put away.
    func away(_ box: InboxBox, _ now: ChatsNow) -> [InboxEntry] {
        _ = tick
        return Inbox.groups(store.conversations.filter { !$0.isBlank && Self.isListed($0, now) }.map(now.entry), in: box).flatMap(\.entries)
    }

    /// Create keeps its pictures in a chat of its own. That one is only here while something is
    /// going on in it: the rest of the time it's the Create page.
    private static func isListed(_ c: Conversation, _ now: ChatsNow) -> Bool { !c.isPictureStudio || c.pinned || now.standing(c) != .quiet }

    /// A project's chats are under the project, unless something's going on in one or it's pinned.
    private static func isInProject(_ c: Conversation, _ e: InboxEntry, _ time: Date) -> Bool {
        guard let p = c.projectId, ProjectStore.shared.project(p) != nil else { return false }
        return !e.pinned && Inbox.settled(e, now: time).standing == .quiet
    }

    /// Goes through every message for the searched words, away from the main thread.
    private func look() {
        looking?.cancel()
        let q = search.trimmingCharacters(in: .whitespaces)
        FindDesk.shared.look(q)
        guard !q.isEmpty else { hits = ("", [:]); return }
        let chats = store.conversations
        looking = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))   // the next letter may be on its way
            guard !Task.isCancelled else { return }
            let work = Task.detached(priority: .userInitiated) { () -> [UUID: Said] in
                var parts: [UUID: Said] = [:]
                for c in chats {
                    if Task.isCancelled { break }
                    for m in c.messages.reversed() where m.text.localizedCaseInsensitiveContains(q) {
                        let words = InReply.plain(m.text)   // not what's only in a drawing's code
                        guard words.localizedCaseInsensitiveContains(q) else { continue }
                        parts[c.id] = Said(message: m.id, part: Inbox.snippet(words, around: q) ?? "")
                        break
                    }
                }
                return parts
            }
            let parts = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            self?.hits = (q, parts)
        }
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

    /// The two behind a swipe to the left; the second is also what a full swipe does.
    func acts(_ e: InboxEntry) -> (quiet: InboxAct, main: InboxAct) { (.delete, Inbox.box(e) == .chats ? .archive : .putBack) }
    /// The one behind a swipe to the right.
    func pinAct(_ e: InboxEntry) -> InboxAct? { Inbox.box(e) == .chats ? (e.pinned ? .unpin : .pin) : nil }

    func perform(_ act: InboxAct, on id: UUID) {
        openRow = nil
        guard let was = store.conversation(id) else { return }
        switch act {
        case .later: picking = id; return
        case .pin, .unpin: store.update(id, touch: false) { $0.pinned = act == .pin }
        case .archive:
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

    func putOff(_ id: UUID, until date: Date) {
        picking = nil
        guard let was = store.conversation(id) else { return }
        store.snooze(id, until: date)
        offerUndo("Back \(Inbox.words(for: date))", was)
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

    /// A new chat in a project. An untouched one is used again instead of
    /// piling them up.
    func newChat(in project: UUID) -> UUID {
        let s = HubServices.shared, p = s.projects.project(project)
        let id: UUID
        if let empty = store.conversations.first(where: { $0.isBlank && !$0.sealed }) {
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
        case "snooze": picking = UIDemo.InboxChat.kyoto.id
        case "snoozed": open = [.later]
        case "done": open = [.archive]
        case "undone": putOff(UIDemo.InboxChat.bread.id, until: Inbox.snoozeChoices().last?.date ?? .distantFuture); undoEnds?.cancel()
        default: break
        }
    }
}

// MARK: - words

extension InboxGroup.Heading {
    /// "Now", "Today", "December", "November 2025"; nil for a list without headings.
    var name: String? {
        switch self {
        case .now: "Now"
        case .pinned: "Pinned"
        case .today: "Today"
        case .yesterday: "Yesterday"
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
    /// "14:02" today, "Mon" this week, "12 Dec" before.
    static func when(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
        if let days = cal.dateComponents([.day], from: d, to: .now).day, days < 7 { return d.formatted(.dateTime.weekday(.abbreviated)) }
        return d.formatted(.dateTime.day().month(.abbreviated))
    }

    /// A line of markdown as plain text: no **, #, `, [n] or link syntax.
    static func plain(_ md: String) -> String {
        var t = String(InReply.plain(String(md.prefix(4000))).prefix(400))
        t = t.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s*\[\d+\]"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(\*\*|__|`|^#+\s*|(?<=\n)#+\s*|^\s*[-*]\s+|(?<=\n)\s*[-*]\s+)"#, with: "",
                                   options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }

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
