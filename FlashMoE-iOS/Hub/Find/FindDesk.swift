/*
 * FindDesk.swift — what the search in Chats has found besides chats' own words: files,
 * recordings, pictures, the journal, and chats that are about the same without saying it.
 *
 * The journal is only looked through while its lock is open. While it's shut its place in the
 * results is a button to open it, whether there's anything in it or not.
 */

import SwiftUI
import HubKit

@MainActor
@Observable
final class FindDesk {
    static let shared = FindDesk()

    /// what the results are for
    private(set) var words = ""
    private(set) var found: [FindGroup: [FoundThing]] = [:]
    private(set) var isLooking = false
    /// there is a journal: it has a place in the results
    private(set) var hasJournal = false
    @ObservationIgnored private var asked = ""
    @ObservationIgnored private var work: Task<Void, Never>?
    /// what there was a moment ago: the next letter doesn't go through every folder again
    @ObservationIgnored private var things: (at: Date, all: [FindThing])?

    /// Called with every letter.
    func look(_ q: String) {
        guard q != asked || q.isEmpty else { return }   // a space more
        asked = q
        work?.cancel()
        HubServices.shared.router.lastInteraction = Date()   // the index is brought up to date later
        guard !q.isEmpty, !UIDemo.isOn else {
            words = UIDemo.isOn ? q : ""; found = [:]; isLooking = false; hasJournal = false; things = nil
            return
        }
        isLooking = true
        hasJournal = JournalStore.isKept
        work = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(220))   // the next letter may be on its way
            guard !Task.isCancelled else { return }
            await self?.go(q)
        }
    }

    /// The journal was just unlocked.
    func again() {
        let q = asked
        asked = ""
        look(q)
    }

    private func go(_ q: String) async {
        let all = await everything()
        guard !Task.isCancelled else { return }
        let model = MeaningModel.shared
        var known: [FoundThing]?
        if await !model.isOpen {
            // it takes a moment to load: until then there's what has the words
            let first = await FindLook.look(q, all, sense: nil, exactChats: false)
            guard !Task.isCancelled else { return }
            known = first
            found = Dictionary(grouping: first, by: \.group)
            words = q
        }
        let sense = await model.sense(q)
        guard !Task.isCancelled else { return }
        if known == nil || sense != nil { known = await FindLook.look(q, all, sense: sense, exactChats: false) }
        guard !Task.isCancelled else { return }
        var now = Dictionary(grouping: known ?? [], by: \.group)
        // photos are found by the text in them, as in Photo search
        let photos = await PhotoTextIndex.shared.search(Finding.telling(q).joined(separator: " "), limit: 40, all: true)
        guard !Task.isCancelled else { return }
        now[.pictures, default: []] += photos.map { p in
            FoundThing(id: p.id, group: .pictures, title: p.snippet, symbol: "photo", opens: .photo(p))
        }
        now[.journal] = await journal(q, sense)
        guard !Task.isCancelled else { return }
        found = now
        words = q
        isLooking = false
    }

    private func everything() async -> [FindThing] {
        if let t = things, -t.at.timeIntervalSinceNow < 15 { return t.all }
        let now = FindThing.Now()
        let all = await Task.detached(priority: .userInitiated) { FindThing.all(now) }.value
        if !asked.isEmpty { things = (Date(), all) }
        return all
    }

    private func journal(_ q: String, _ sense: (kind: MeaningModel.Kind, vector: [Float])?) async -> [FoundThing] {
        guard hasJournal, !JournalLock.shared.isShut else { return [] }
        JournalStore.shared.open()   // when the phone was still locked the last time
        guard JournalStore.shared.isOpen else { return [] }
        let r = await FindLook.look(q, FindThing.entries(JournalStore.shared.entries), in: .journal, sense: sense)
        return JournalLock.shared.isShut ? [] : r
    }

    // MARK: what's shown

    /// What there is stands until more letters have been looked up.
    func isFor(_ q: String) -> Bool { !words.isEmpty && q.hasPrefix(words) }

    /// There's something under the chats, or the lock.
    func shows(_ q: String) -> Bool {
        if hasJournal, JournalLock.shared.isShut { return true }
        return isFor(q) && FindGroup.allCases.contains { $0 != .chats && found[$0]?.isEmpty == false }
    }

    /// The journal has its lock switched on, open now or not.
    var isJournalLocked: Bool { hasJournal && JournalStore.shared.settings.locked }

    /// Something in the results is only for a model on the phone or the PC, whatever page they're beside (TouchSay).
    var showsPrivate: Bool {
        if found[.journal]?.isEmpty == false, !JournalLock.shared.isShut { return true }
        return found.values.contains { $0.contains { f in
            switch f.opens {
            case .chat(let id, _, _): return AppPage.chat(id).staysHere
            case .file(_, _, _, let chat): return chat.map { AppPage.chat($0).staysHere } ?? false
            case .picture(_, let chat): return AppPage.chat(chat).staysHere
            case .recording(let id, _): return AppPage.recording(id).staysHere
            default: return false
            }
        } }
    }

    /// The app is left: with the lock on, nothing of the journal stays behind.
    func leave() { if found[.journal]?.isEmpty == false, JournalStore.shared.settings.locked { found[.journal] = [] } }

    /// The chats, without those that are listed already.
    func chats(_ q: String, but listed: Set<UUID>) -> [UUID] {
        guard isFor(q) else { return [] }
        return (found[.chats] ?? []).compactMap { f in
            guard case .chat(let id, _, _) = f.opens, !listed.contains(id) else { return nil }
            return id
        }
    }
    func chat(_ id: UUID, _ q: String) -> FoundThing? {
        guard isFor(q) else { return nil }
        return found[.chats]?.first { f in if case .chat(id, _, _) = f.opens { return true }; return false }
    }
}

/// A message to go to, once its chat is on the screen (HubChatView).
@MainActor
@Observable
final class ChatStop {
    static let shared = ChatStop()

    struct Stop: Equatable {
        let id = UUID()
        let chat: UUID
        let message: UUID
        /// the sentence in it
        let words: String
        let at = Date()
    }
    private var stop: Stop?

    func go(to message: UUID, in chat: UUID, words: String) { stop = Stop(chat: chat, message: message, words: words) }
    /// It's there.
    func arrived(_ id: UUID?) { if stop?.id == id { stop = nil } }
    /// The one for this chat; nothing from earlier.
    func waits(in chat: UUID) -> Stop? {
        guard let s = stop, s.chat == chat, -s.at.timeIntervalSinceNow < 8 else { return nil }
        return s
    }

    /// Which paragraph of a reply has the words (ReplyText puts the first sentence of some over
    /// the rest). nil: a question, or a report, which starts at its turn.
    static func block(of m: Message, asked: String?, words: String) -> Int? {
        guard m.role == .assistant, m.research == nil else { return nil }
        let text = m.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = asked == nil || !m.toolCalls.isEmpty ? (lead: "", rest: text) : AnswerShape.headline(text, asked: asked)
        let all = [parts.lead] + Markdown.parse(parts.rest).map { $0.words.joined(separator: " ") }
        return max(0, (Finding.best(all, for: words) ?? 0) - 1)
    }
}
