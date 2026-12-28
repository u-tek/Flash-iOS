/*
 * WordBook.swift — how likely each word of a chat's newest replies was, and what else was: from
 * the engine to a small file beside the chat, and back when the chat is open. Only models on
 * this phone say it. A chat's file goes where the chat goes, and is deleted with it.
 */

import Foundation
import Observation
import HubKit

@MainActor
@Observable
final class WordBook {
    static let shared = WordBook()

    /// By chat, the ones that were open last.
    private var shelves: [UUID: WordShelf] = [:]
    @ObservationIgnored private var loading: Set<UUID> = []
    @ObservationIgnored private var order: [UUID] = []

    /// The scores of one version of a reply. Nil as long as they're being read, too.
    func reply(_ version: UUID, in chat: UUID) -> WordShelf.Reply? {
        if let s = shelves[chat] { return s[version] }
        if loading.insert(chat).inserted {
            Task {
                _ = await shelf(chat)
                loading.remove(chat)
            }
        }
        return nil
    }

    private func shelf(_ chat: UUID) async -> WordShelf {
        if let s = shelves[chat] { return s }
        let read = await Task.detached(priority: .userInitiated) { ChatFiles.shelf(of: chat) }.value ?? WordShelf()
        if let s = shelves[chat] { return s }
        put(read, chat)
        return read
    }

    private func put(_ s: WordShelf, _ chat: UUID) {
        shelves[chat] = s
        order.removeAll { $0 == chat }
        order.append(chat)
        if order.count > 6 { shelves[order.removeFirst()] = nil }
    }

    func keep(_ r: WordShelf.Reply, in chat: UUID) async {
        var s = await shelf(chat)
        guard HubServices.shared.store.conversation(chat) != nil else { return }   // deleted by now: no file for it
        s.keep(r)
        put(s, chat)
        ChatFiles.keep(s, for: chat)
    }

    /// A chat was split off: the replies both have keep their scores there.
    func copy(from old: UUID, to new: UUID, _ versions: Set<UUID>) {
        guard !versions.isEmpty else { return }
        Task {
            var s = await shelf(old).only(versions)
            guard !s.replies.isEmpty else { return }
            for r in shelves[new]?.replies ?? [] { s.keep(r) }
            put(s, new)
            ChatFiles.keep(s, for: new)
        }
    }

    /// A deleted chat is back.
    func putBack(_ chat: UUID) {
        ChatFiles.putBack(chat)
        if shelves[chat]?.replies.isEmpty == true { shelves[chat] = nil }   // looked for while it was gone
    }
}

/// A reply that goes another way from one of its words on.
struct OtherWay {
    /// The reply as it was: it's back when nothing comes of the new one.
    let former: Message
    /// What the new one begins with, and the scores of that much.
    let start: String
    let kept: [TokenScore]

    /// The other way ended: when there's no more than its beginning, or only a few words and
    /// an error, it was never there.
    @MainActor
    func settle(in chat: UUID, _ store: ConversationStore, cut: Bool) {
        store.update(chat, touch: false) { c in
            // there's nothing here that would run a tool it asked for
            guard let i = c.messages.lastIndex(where: { $0.id == former.id }), !c.messages[i].toolCalls.isEmpty else { return }
            c.messages[i].parts.removeAll { if case .toolCall = $0 { return true }; return false }
            c.messages.removeSubrange((i + 1)...)
        }
        guard let m = store.conversation(chat)?.messages.last, m.role == .assistant, m.id == former.id else { return }
        let more = m.text.count > start.count
        if m.error != nil ? !(more && m.canGoOn) : cut && !more { back(in: chat, store, saying: m.problem) }
    }

    @MainActor
    func back(in chat: UUID, _ store: ConversationStore, saying why: String? = nil) {
        store.update(chat, touch: false) { c in
            if let i = c.messages.lastIndex(where: { $0.id == former.id }) { c.messages[i] = former }
        }
        if let why { AskStage.shared.say(why) }
    }
}

/// Takes in the scores of the reply that's being written, and keeps them once it's there. The
/// engine tells them when it's done with its last word, which can be a moment after the reply
/// was stopped.
@MainActor
final class ScoreCatch {
    private let model: ModelRef
    /// What was there of the reply before the model wrote on.
    private let before: [TokenScore]
    /// The version it went another way from.
    private let former: UUID?
    private var new: [TokenScore]?
    private var chat: UUID?, version: UUID?

    /// Nil where words can't be tapped: talk with a companion, a widget's or a profile's chat.
    init?(_ conv: Conversation, _ model: ModelRef, half: Message?, way: OtherWay?) {
        guard HubSettings.tapWords, conv.companionId == nil, conv.widgetId == nil, conv.profileId == nil else { return nil }
        let model = PCLink.shared.now(model) ?? model   // this phone may stand in for the PC
        self.model = model
        former = way?.former.version
        if let way { before = way.kept }
        else if let half {
            let old = WordBook.shared.reply(half.version, in: conv.id)
            before = old.flatMap { $0.provider == model.providerId && $0.model == model.model ? ReplyWords.kept($0.tokens, of: half.text) : nil } ?? [ReplyWords.unknown(half.text)]
        } else { before = [] }
    }

    func on(_ request: ChatRequest) -> ChatRequest {
        var r = request
        r.onScores = { [self] t in Task { @MainActor in self.take(t) } }
        return r
    }

    private func take(_ t: [TokenScore]) { new = t; keep() }

    /// The reply is there.
    func wrote(in chat: UUID, _ store: ConversationStore) {
        guard let m = store.conversation(chat)?.messages.last, m.role == .assistant, m.toolCalls.isEmpty, !m.text.isEmpty, m.version != former else { return }
        self.chat = chat
        version = m.version
        keep()
    }

    private func keep() {
        let store = HubServices.shared.store
        guard let new, let chat, let version, let text = store.conversation(chat)?.messages.last(where: { $0.version == version })?.text else { return }
        let tokens = before + new, model = model, doubts = former != nil && HubSettings.showDoubt
        Task {
            let made = await Task.detached(priority: .utility) { () -> (reply: WordShelf.Reply, doubts: [Doubt])? in
                // a step before the reply may have been what was told last
                guard ReplyWords.fits(text, tokens) else { return nil }
                return (WordShelf.Reply(id: version, provider: model.providerId, model: model.model, tokens: tokens),
                        doubts ? DoubtFinder.find(in: text, tokens: tokens) : [])
            }.value
            guard let made, store.conversation(chat) != nil else { return }
            await WordBook.shared.keep(made.reply, in: chat)
            guard !made.doubts.isEmpty else { return }
            store.update(chat, touch: false) { c in
                if let i = c.messages.lastIndex(where: { $0.version == version }) { c.messages[i].doubts = made.doubts }
            }
        }
    }
}
