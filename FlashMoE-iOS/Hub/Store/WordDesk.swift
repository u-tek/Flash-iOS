/*
 * WordDesk.swift — a tapped word of a reply: what else the model nearly wrote there, and the
 * reply going that way instead. The panel itself is WordPanel, over the ask box; the scores
 * come from WordBook, and which token is under which word from HubKit's ReplyWords.
 */

import SwiftUI
import Observation
import HubKit

@MainActor
@Observable
final class WordDesk {
    static let shared = WordDesk()

    struct Open {
        let chat: UUID
        let reply: UUID
        let version: UUID
        /// what wrote it
        let model: ModelRef
        let words: ReplyWords
        var other: OtherWords
    }
    private(set) var open: Open?
    /// How far the page is moved up so that the word isn't under the panel.
    private(set) var lift: CGFloat = 0
    /// How far down the screen the word is.
    @ObservationIgnored private var spot: CGFloat?
    @ObservationIgnored private var isPlaced = false
    /// Counts the panels, so what was begun for one isn't put into the next.
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var isFinishing = false
    /// The panel, and the page that makes room for it.
    private var motion: Animation { UIAccessibility.isReduceMotionEnabled ? Theme.Motion.plain : Theme.Motion.pop }

    /// The word that's open in this version of a reply.
    func word(in version: UUID?) -> Int? { version != nil && open?.version == version ? open?.other.word : nil }

    /// Whether the reply can be written on from here now.
    var canGo: Bool {
        guard let open else { return false }
        let hub = HubServices.shared
        return !hub.runner.isRunning && open.model.providerId == ProviderStore.onDeviceId && hub.providers.localModels.contains { $0.name == open.model.model }
    }

    func tap(_ word: Int, of words: ReplyWords, reply: UUID, version: UUID, chat: UUID, model: ModelRef) {
        if self.word(in: version) == word { close(); return }
        guard let other = words.others(at: word) else { return }
        Feel.tick()
        let keyboard = AskStage.shared.isTyping
        AskStage.shared.takeCursorOut()
        round += 1
        spot = nil
        isPlaced = keyboard
        withAnimation(motion) { open = Open(chat: chat, reply: reply, version: version, model: model, words: words, other: other) }
        AccessibilityNotification.Announcement(other.options.dropFirst().map(\.name).joined(separator: ", ")).post()
        if keyboard {   // where things are is known once it's gone
            let mine = round
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                guard round == mine else { return }
                isPlaced = false
                place()
            }
        }
        finish()
    }

    func close() {
        guard open != nil else { return }
        round += 1
        withAnimation(motion) { open = nil; lift = 0 }
        if isFinishing { Task { await WorkAhead.shared.giveWay() } }
    }

    /// Told by the text with the word in it, whenever it's somewhere else.
    func stands(at y: CGFloat) {
        guard open != nil else { return }
        spot = y
        place()
    }

    /// Once for each word: from there on the page is moved by the finger only.
    private func place() {
        guard let open, let spot, !isPlaced else { return }
        isPlaced = true
        let ask = AskStage.shared
        guard !ask.boxFrame.isNull else { return }
        let chips = ask.model(for: .chat(open.chat)).chips(false).isEmpty ? 0 : Theme.Size.iconButton + Theme.Space.m
        // `spot` can be a line too high
        let under = spot + Theme.Size.iconButton - (ask.boxFrame.minY - chips - Theme.Space.m - WordPanel.height(open.other))
        if under > 0 { withAnimation(motion) { lift += under } }
    }

    // MARK: whole words

    /// Has the model write on from the pieces, when it's loaded and has nothing else to do.
    private func finish() {
        guard let open, canGo, !UIDemo.isOn, open.other.options.contains(where: { !$0.isWhole }) else { return }
        let mine = round, was = isFinishing
        Task {
            if was { await WorkAhead.shared.giveWay() }   // the words of the panel before
            guard round == mine, !WorkAhead.shared.isBusy, WorkAhead.shared.mayRead, let (model, request) = asked(open) else { return }
            isFinishing = true
            WorkAhead.shared.start {
                for o in open.other.begun where !(o.isStart && model.seesReply) && !Task.isCancelled && self.round == mine {
                    guard let whole = await model.wordEnd(o.piece, after: open.other.before, request), self.round == mine else { continue }
                    withAnimation(Theme.Motion.quick) { _ = self.open?.other.finish(o.id, whole) }
                }
                self.isFinishing = false
            }
        }
    }

    /// What the reply was the answer to, for the model that wrote it.
    private func asked(_ open: Open) -> (EndsWords, ChatRequest)? {
        let hub = HubServices.shared
        guard var conv = hub.store.conversation(open.chat), let i = conv.messages.firstIndex(where: { $0.id == open.reply }),
              let made = try? ProviderFactory.make(open.model, providers: hub.providers, engine: hub.engine), let model = made.provider as? EndsWords else { return nil }
        conv.messages = Array(conv.messages[..<i])
        return (model, ChatRunner.request(conv, Message.closingCalls(conv.messages), open.model, made, hub.tools).0)
    }

    // MARK: that way instead

    func pick(_ o: OtherWords.Option) {
        guard let open else { return }
        guard !o.isCurrent else { close(); return }
        let hub = HubServices.shared, store = hub.store
        guard canGo, let conv = store.conversation(open.chat), let i = conv.messages.firstIndex(where: { $0.id == open.reply }),
              conv.messages[i].version == open.version else { return }
        close()
        let start = open.other.before + o.piece
        if let there = conv.messages[i].version(from: start, isWhole: o.isWhole) {   // it went that way before
            store.update(open.chat, touch: false) { $0.messages[i].turn(to: there) }
            return
        }
        let scores = ReplyWords.joined(open.words.tokens, fork: open.other.fork, put: o.piece, share: o.share, then: [])
        var chat = open.chat
        if i < conv.messages.count - 1 {
            // what was said after it stays with the reply it was said to
            guard let new = store.branch(open.chat, at: i), store.conversation(new)?.messages.last?.id == open.reply else { return }
            chat = new
            hub.router.pending = .chat(new)
        }
        AskStage.shared.sent()
        hub.runner.goAnotherWay(chat, from: start, scores: scores, with: open.model)
    }

    func turn(_ reply: UUID, in chat: UUID, back: Bool) {
        close()
        Feel.tick()
        HubServices.shared.store.update(chat, touch: false) { c in
            if let i = c.messages.lastIndex(where: { $0.id == reply }) { c.messages[i].turn(back: back) }
        }
    }
}
