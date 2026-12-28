/*
 * AnswerEngine.swift — Perplexity-style answers: search, read the top pages,
 * answer with numbered citations, suggest follow-ups.
 *
 * What Perplexity gets right, and what this copies: sources first (shown while the
 * answer is written), every claim tied to a numbered source you can open, a short
 * direct answer instead of a chat essay, focus modes that narrow where it looks,
 * and follow-up questions that keep the thread. It works with any model the app
 * has (cloud keys or on-device); on-device models get what fits their context and
 * their speed, picked out of the pages by a lighter model when there is one
 * (SourceReader). A search ends in an answer or in an error that says why not.
 *
 * Speed: pages are fetched in parallel as plain HTML (no browser), with the
 * in-app headless browser only for pages that need JavaScript.
 */

import Foundation
import HubKit
import Observation
import UIKit
import ZimKit

enum AnswerFocus: String, CaseIterable, Identifiable {
    case web = "Web", news = "News", academic = "Academic", reddit = "Reddit", youtube = "YouTube", code = "Code"
    case offline = "Offline"
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .web: return "globe"
        case .news: return "newspaper"
        case .academic: return "graduationcap"
        case .reddit: return "bubble.left.and.text.bubble.right"
        case .youtube: return "play.rectangle"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .offline: return "books.vertical"
        }
    }

    func searchQuery(_ q: String) -> String {
        switch self {
        case .web: return q
        case .news: return q + " news"
        case .academic: return q + " (site:arxiv.org OR site:pubmed.ncbi.nlm.nih.gov OR site:semanticscholar.org OR site:nature.com OR site:science.org)"
        case .reddit: return q + " site:reddit.com"
        case .youtube: return q + " site:youtube.com"
        case .code: return q + " (site:stackoverflow.com OR site:github.com OR site:developer.apple.com OR site:docs.python.org)"
        case .offline: return q
        }
    }
}

struct AnswerSource: Identifiable, Hashable {
    let id: Int          // the [n] it is cited as
    var title: String
    var url: String
    var snippet: String
    var read = false
    /// Shown in place of the web site's name (the offline library's title).
    var label: String? = nil
    /// The words on the page that back what it was cited for.
    var quote: String? = nil
    var isOffline: Bool { url.hasPrefix("zim://") }
    var domain: String { label ?? URL(string: url)?.host()?.replacingOccurrences(of: "www.", with: "") ?? url }
}

@MainActor
@Observable
final class AnswerSession {
    enum Phase: Equatable { case searching, reading, writing, done }

    struct Turn: Identifiable {
        let id = UUID()
        var question: String
        var focus: AnswerFocus
        var sources: [AnswerSource] = []
        /// pages opened, and how many of them are read so far
        var pages = 0
        var pagesRead = 0
        var answer = ""
        /// names and numbers a model on this phone wasn't sure of
        var doubts: [Doubt] = []
        var related: [String] = []
        var phase: Phase = .searching
        var error: String?
        var trouble: Trouble?
        var model: String = ""
        /// Its search's name in the chat this is kept as, when it was read back from there.
        var call: String?
        var callId: String { call ?? "answer-\(id.uuidString.prefix(8))" }
        /// What it was written from, until that's on disk (SourceTrials).
        var origin: TrialStart?
    }

    var turns: [Turn] = []
    /// Follow-ups answered before they're tapped (WorkAhead), with the turn they follow.
    private var ready: [Turn] = []
    private var readyAfter: UUID?
    private var task: Task<Void, Never>?

    /// The chat this is kept as, from the first question on: closing the app loses nothing.
    private(set) var chat: UUID?
    /// How many messages that had when they were last written. With more, it went on as a chat.
    private var kept = 0

    init() {}

    /// Goes on with a search the app was closed in the middle of.
    init?(goingOn conv: Conversation, focus: AnswerFocus, model: ModelRef) {
        guard let last = conv.messages.lastIndex(where: { $0.role == .user }) else { return nil }
        var i = 0
        while i < last {
            defer { i += 1 }
            guard conv.messages[i].role == .user else { continue }
            let end = conv.messages[(i + 1)...].firstIndex { $0.role == .user } ?? last
            guard let r = conv.messages[i..<end].lastIndex(where: { $0.role == .assistant && !$0.text.isEmpty }) else { continue }
            var t = Turn(question: conv.messages[i].text, focus: focus)
            t.answer = conv.messages[r].text
            t.sources = ChatSources.sources(before: r, in: conv.messages)
            t.model = conv.messages[r].modelLabel ?? ""
            t.call = conv.messages[i..<r].flatMap(\.toolCalls).first { $0.id.hasPrefix("answer-") }?.id
            t.phase = .done
            turns.append(t)
        }
        chat = conv.id
        kept = conv.messages.count
        let hub = HubServices.shared
        ask(conv.messages[last].text, focus: focus, model: model, providers: hub.providers, engine: hub.engine)
    }

    var isRunning: Bool { task != nil }

    /// Writes the thread as it is now into its chat: question, the search and what it found, the answer.
    func keep(_ model: ModelRef? = nil) {
        guard !UIDemo.isOn, let first = turns.first else { return }
        let store = HubServices.shared.store, now = AnswerThreadView.messages(for: turns)
        guard !now.isEmpty else { return }
        if let chat, let c = store.conversation(chat), c.messages.count == kept {
            store.update(chat) { $0.messages = now }
        } else {
            var c = Conversation(title: TitleMaker.plainTitle(first.question), model: model ?? HubServices.shared.providers.resolvedDefault(),
                                 toolsEnabled: true, projectId: nil)
            c.messages = now
            let from = store.conversation(chat), new = store.add(c)
            chat = new
            if from?.sealed == true { Seal.close(new, like: from) }
        }
        kept = now.count
        guard let chat else { return }
        for k in turns.indices {
            guard let o = turns[k].origin else { continue }
            TrialDesk.shared.keep(o, as: turns[k].callId, chat: chat)
            turns[k].origin = nil
        }
    }

    /// The question is answered, or it was stopped.
    private func settled() {
        keep()
        if let chat { LeftOff.shared.ended(chat) }
        HubServices.shared.store.flush()
        guard let t = turns.last, !Task.isCancelled, UIApplication.shared.applicationState != .active else { return }
        BackgroundRun.notifyDone(t.error ?? t.answer, chat: chat, well: t.error == nil)
    }

    /// Follow-ups sent while an answer was still coming, oldest first.
    private(set) var waiting: [WaitingMessage] = []
    @ObservationIgnored private var asks: [UUID: () -> Void] = [:]

    /// Asks a follow-up, or has it wait for the answer that's coming.
    func submit(_ question: String, focus: AnswerFocus, model: ModelRef, providers: ProviderStore, engine: FlashMoEEngine) {
        guard isRunning else { ask(question, focus: focus, model: model, providers: providers, engine: engine); return }
        let m = WaitingMessage(text: question.trimmingCharacters(in: .whitespacesAndNewlines), mode: .search)
        guard !m.text.isEmpty else { return }
        waiting.append(m)
        asks[m.id] = { [weak self] in self?.ask(m.text, focus: focus, model: model, providers: providers, engine: engine) }
    }

    /// Stops the answer that's coming and asks this instead.
    func sendNow(_ id: UUID) {
        let go = asks[id]
        drop(id)
        go?()
    }

    func drop(_ id: UUID) {
        waiting.removeAll { $0.id == id }
        asks[id] = nil
    }

    /// This follow-up is answered already.
    func isReady(_ question: String) -> Bool {
        readyAfter == turns.last?.id && ready.contains { $0.question == question && $0.phase == .done && $0.error == nil && !$0.answer.isEmpty }
    }

    /// Screenshot mode: follow-ups that are answered already.
    func demoReady(_ questions: [String]) {
        readyAfter = turns.last?.id
        ready = questions.map { var t = Turn(question: $0, focus: .web); t.answer = "…"; t.phase = .done; return t }
    }

    /// A doubted word was checked online and holds.
    func settle(_ turn: UUID, _ k: Int) {
        edit(turn) { if $0.doubts.indices.contains(k) { $0.doubts[k].settled = true } }
    }

    func stop() {
        task?.cancel()
        task = nil
        if let i = turns.indices.last, turns[i].phase != .done {
            turns[i].phase = .done
            keep()
            if let chat { LeftOff.shared.ended(chat) }
        }
    }

    func clear() { stop(); turns = []; waiting = []; asks = [:]; chat = nil; kept = 0 }

    /// The button next to what went wrong with the last question.
    func fix(_ t: Turn) -> Fix? {
        guard !isRunning, t.id == turns.last?.id, t.error != nil else { return nil }
        guard t.trouble?.kind == .noInternet else { return Fix(word: "Try again") { self.again() } }
        let hub = HubServices.shared, model = modelAsked(), phone = PCLink.shared.phone
        let isHere = model.flatMap { hub.providers.provider($0.providerId)?.kind } == .onDevice
        guard isHere || phone != nil else { return Fix(word: "Try again") { self.again() } }
        if !OfflineLibrary.shared.enabledBooks.isEmpty { return Fix(word: "Use the offline library") { self.again(focus: .offline, with: isHere ? nil : phone) } }
        return Fix(word: "Answer without searching") { self.again(searches: false, with: isHere ? nil : phone) }
    }

    private func modelAsked() -> ModelRef? { Seal.model(of: HubServices.shared.store.conversation(chat)) }

    private func again(focus: AnswerFocus? = nil, searches: Bool = true, with model: ModelRef? = nil) {
        let hub = HubServices.shared
        guard let t = turns.last, let m = model ?? modelAsked() else { return }
        turns.removeLast()
        ask(t.question, focus: focus ?? t.focus, searches: searches, model: m, providers: hub.providers, engine: hub.engine)
    }

    func ask(_ question: String, focus: AnswerFocus, searches: Bool = true, model: ModelRef, providers: ProviderStore, engine: FlashMoEEngine) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        stop()
        // answered already, or being answered right now
        if let k = ready.firstIndex(where: { $0.question == q && $0.focus == focus && $0.error == nil }), readyAfter == turns.last?.id {
            let turn = ready[k]
            let running = turn.phase != .done
            turns.append(turn)
            ready = []
            keep(model)
            if running {
                task = aheadTask.map { t in Task { [weak self] in await t.value; if !Task.isCancelled { self?.settled() }; self?.ended() } }
                WorkAhead.shared.handOver()
            } else {
                prepareFollowUps(focus: focus, model: model, providers: providers, engine: engine)
            }
            return
        }
        ready = []
        let turn = Turn(question: q, focus: focus)
        let history = Self.history(turns)
        turns.append(turn)
        keep(model)
        if let chat { LeftOff.shared.began(chat, model: model, focus: focus.rawValue) }
        HubServices.shared.store.flush()
        let time = BackgroundRun.moreTime("search")
        task = Seal.work(chat) { [weak self] in
            defer { time() }
            await WorkAhead.shared.sending(in: nil)
            for k in 0..<3 {
                let began = Date()
                await self?.run(turn.id, q, focus, searches: searches, history: history, model: model, providers: providers, engine: engine)
                // the app was left, and its connections broke: once more, now that it's back
                guard k < 2, !Task.isCancelled, let self, LeftOff.shared.wasLeft(since: began), self.turns.first(where: { $0.id == turn.id })?.error != nil else { break }
                await LeftOff.shared.front()
                guard !Task.isCancelled else { break }
                self.edit(turn.id) { $0.error = nil; $0.trouble = nil; $0.answer = ""; $0.sources = []; $0.pages = 0; $0.pagesRead = 0; $0.phase = .searching }
            }
            if !Task.isCancelled { self?.settled() }
            if self?.ended() == false { self?.prepareFollowUps(focus: focus, model: model, providers: providers, engine: engine) }
        }
    }

    /// An answer is done: the next question in line goes, unless this one failed. True when
    /// something else runs now, or this one was stopped.
    @discardableResult
    private func ended() -> Bool {
        if Task.isCancelled { return true }
        task = nil
        guard turns.last?.error == nil, let next = waiting.first else { return false }
        sendNow(next.id)
        return true
    }

    private static func history(_ turns: [Turn]) -> [Turn] { Array(turns.suffix(2).filter { !$0.answer.isEmpty }) }

    // MARK: Ahead of the question

    private var aheadTask: Task<Void, Never>?

    /// Answers the suggested follow-ups while the user reads, on a model that runs on this
    /// phone, if the phone is cool and has the power for it.
    private func prepareFollowUps(focus: AnswerFocus, model: ModelRef, providers: ProviderStore, engine: FlashMoEEngine) {
        guard WorkAhead.answersFollowUps, providers.provider(model.providerId)?.kind == .onDevice, let last = turns.last,
              last.error == nil, !last.related.isEmpty, NightRules.canWorkAhead(.now), !HubServices.shared.runner.isRunning else { return }
        ready = []
        readyAfter = last.id
        let history = Self.history(turns)
        WorkAhead.shared.start { [weak self] in
            for q in last.related.prefix(3) {
                guard let self, !Task.isCancelled, self.readyAfter == self.turns.last?.id, NightRules.canWorkAhead(.now) else { return }
                let turn = Turn(question: q, focus: focus)
                self.ready.append(turn)
                let t = Seal.work(self.chat) { await self.run(turn.id, q, focus, history: history, model: model, providers: providers, engine: engine) }
                self.aheadTask = t
                await withTaskCancellationHandler { await t.value } onCancel: { t.cancel() }
                self.aheadTask = nil
                // stopped halfway for something else: not an answer
                if Task.isCancelled { self.ready.removeAll { $0.id == turn.id } }
            }
        }
    }

    /// A question is being typed: a model on this phone can start on it. Nothing is searched
    /// for until it's sent.
    static func typing(_ text: String, after turns: [Turn], focus: AnswerFocus, model: ModelRef, providers: ProviderStore, engine: FlashMoEEngine,
                       cursor: Bool = false) {
        WorkAhead.shared.typed(text, in: nil, cursor: cursor) {
            guard let model = PCLink.shared.now(model), providers.provider(model.providerId)?.kind == .onDevice,
                  let resolved = try? ProviderFactory.make(model, providers: providers, engine: engine) else { return nil }
            let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let phone = PhoneModel(resolved.provider)
            let earlier = room(q, history: history(turns), focus: focus, model: model, phone: phone).history
            return (resolved.provider, request("Question: \(q)", history: earlier, focus: focus, model: model, phone: phone))
        }
    }

    /// Tokens the sources get, and the earlier turns that leave enough room for them.
    private static func room(_ question: String, history: [Turn], focus: AnswerFocus, model: ModelRef, phone: PhoneModel?) -> (tokens: Int, history: [Turn]) {
        var history = history
        while true {
            let r = request("Question: \(question)", history: history, focus: focus, model: model, phone: phone)
            let left = SourceReading.room(context: phone?.context ?? 100_000, used: TokenCount.fixed(r) + TokenCount.estimate(r.messages))
            if left >= 900 || history.isEmpty { return (SourceReading.allowance(room: left, pace: phone?.pace), history) }
            history.removeFirst()
        }
    }

    /// The model's instructions, the last answers, and the new question with its sources.
    /// Models on this phone answer without thinking first, which could take the whole reply.
    private static func request(_ question: String, history: [Turn], focus: AnswerFocus, model: ModelRef, phone: PhoneModel?) -> ChatRequest {
        let today = Date().formatted(date: .long, time: .omitted)
        let system = """
        You answer questions from \(focus == .offline ? "encyclopedia articles stored on this phone" : "web search results"). Today is \(today).
        - The first sentence is the direct answer on its own, 12 words at most. Then add only the detail that helps.
        - Give figures that compare in a table: the name, then the amount with its unit.
        - Use only the numbered sources below. After each claim, cite its source like [1] or [2][4].
        - If the sources disagree, say so. If they don't answer the question, say what is missing.
        - Use short paragraphs or a short list. No heading at the start.
        - Finish with a line that says exactly RELATED: followed by three short follow-up questions, one per line.
        """
        var messages: [Message] = []
        for h in history {
            messages.append(.user(h.question))
            messages.append(Message(role: .assistant, parts: [.text(h.answer)]))
        }
        messages.append(.user(question))
        return ChatRequest(model: model.model, system: system, messages: messages,
                           maxTokens: phone.map { SourceReading.reply(context: $0.context) }, temperature: 0.3,
                           reasoning: phone == nil ? nil : .off)
    }

    /// "Hi", "what can you do?": answered without a search.
    private func chat(_ tid: UUID, _ q: String, plain: Bool = false, history: [Turn], provider: ChatProvider, label: String, model: ModelRef, phone: PhoneModel?) async throws {
        edit(tid) { $0.phase = .writing }
        var messages: [Message] = []
        for h in history.suffix(1) {
            messages.append(.user(h.question))
            messages.append(Message(role: .assistant, parts: [.text(h.answer)]))
        }
        messages.append(.user(q))
        var request = ChatRequest(model: model.model, system: plain ? """
            The phone has no internet, so nothing can be looked up. Answer the question from what you know, starting with the answer itself. \
            Write a few short paragraphs, and a list where it helps. Where something may have changed since you learned it, or you aren't sure, say so in place.
            """ : """
            You are the assistant in an AI app on the user's iPhone. The app searches the web and answers with sources, chats, reads photos and files, \
            researches a topic in depth, builds websites, apps and games and shows them live, makes and edits pictures, writes and runs code, \
            and can use the calendar, reminders, alarms, timers, maps, weather, messages, email and files. The user only has to ask for it here. \
            Reply in one to three short sentences, without a heading, list or table.
            """, messages: messages, maxTokens: phone.map { SourceReading.reply(context: $0.context) }, temperature: 0.4,
            reasoning: phone == nil ? nil : .off)
        if !WorkAhead.isAhead { request.draws = self.chat }
        var raw = "", thinking = ""
        for try await ev in provider.stream(request) {
            try Task.checkCancellation()
            switch ev {
            case .text, .startOver:
                raw.collect(ev)
                let shown = Self.answerPart(raw)
                edit(tid) { $0.answer = shown }
            case .reasoning(let s): thinking += s
            default: break
            }
        }
        try Task.checkCancellation()
        let answer = Self.answerPart(raw)
        if answer.isEmpty { throw ProviderError(Agent.silence(Message(role: .assistant, parts: [.reasoning(thinking, signature: nil)]), label)) }
        edit(tid) { $0.answer = answer; $0.phase = .done }
    }

    private func pageRead(_ id: UUID) { edit(id) { $0.pagesRead += 1 } }

    private func edit(_ id: UUID, _ f: (inout Turn) -> Void) {
        if let k = turns.firstIndex(where: { $0.id == id }) {
            let before = turns[k].phase
            f(&turns[k])
            if turns[k].phase != before || turns[k].error != nil {
                let t = turns[k]
                DiagnosticsCenter.shared.doing("answer", t.phase == .done ? nil : "\(t.phase), \(t.sources.count) sources")
                if let e = t.error { DiagnosticsCenter.shared.log("answer: \(e)") }
            }
        } else if let k = ready.firstIndex(where: { $0.id == id }) { f(&ready[k]) }
    }

    private func run(_ tid: UUID, _ q: String, _ focus: AnswerFocus, searches: Bool = true, history: [Turn], model: ModelRef,
                     providers: ProviderStore, engine: FlashMoEEngine) async {
        do {
            // right after the app was opened, neither may be there yet
            if !LeftOff.shared.isSettled {
                if PCLink.shared.runs(model) { _ = await PCLink.shared.comesBack() }
                if providers.localModels.isEmpty { await providers.refreshLocalModels() }
            }
            let resolved = try ProviderFactory.make(model, providers: providers, engine: engine)
            edit(tid) { $0.model = resolved.label }
            let phone = PhoneModel(resolved.provider)
            if !searches || SmallTalk.isSmallTalk(q) {
                try await chat(tid, q, plain: !searches, history: history, provider: resolved.provider, label: resolved.label, model: model, phone: phone)
                return
            }
            let fits = Self.room(q, history: history, focus: focus, model: model, phone: phone), room = fits.tokens
            // a follow-up is searched with the previous question for context
            let searchText = history.last.map { $0.sources.isEmpty ? q : "\($0.question) \(q)" } ?? q
            var sources: [AnswerSource]
            var texts: [Int: String]
            var picked: [Int: [Int]] = [:]
            if focus == .offline {
                let found = try await offlineSources(q, searchText: searchText, onDevice: phone != nil,
                                                     provider: resolved.provider, model: model.model, turn: tid)
                sources = found.0
                texts = found.1
            } else {
                let results = try await WebSearch.search(focus.searchQuery(searchText), count: 8)
                try Task.checkCancellation()
                sources = results.enumerated().map {
                    AnswerSource(id: $0.offset + 1, title: $0.element.title, url: $0.element.url, snippet: $0.element.snippet)
                }
                if sources.isEmpty { throw ProviderError("The search found nothing. Try other words, or another focus.") }
                let readCount = min(phone != nil && room < 2_500 ? 3 : 5, sources.count)
                edit(tid) { $0.sources = sources; $0.pages = readCount; $0.phase = .reading }
                var reader: LightReader?
                if let phone { reader = await LightReader.find(for: resolved.provider, phone, tokens: room, models: providers.localModels, engine: engine) }
                let titles = sources.map(\.title), share = room / readCount
                texts = await Self.readPages(Array(sources.prefix(readCount)), limit: 40_000) { [weak self, reader] id, text in
                    if let text { await reader?.read(id, text, title: titles[id - 1], question: q, share: share) }
                    await self?.pageRead(tid)
                }
                if let reader {
                    picked = await reader.picked
                    await reader.close()   // before the chosen model needs the memory
                }
            }
            try Task.checkCancellation()
            for k in sources.indices where texts[sources[k].id] != nil { sources[k].read = true }
            edit(tid) { $0.sources = sources; $0.phase = .writing }

            let pages = sources.map { SourcePage(id: $0.id, title: $0.title, site: $0.domain, snippet: $0.snippet, text: texts[$0.id]) }
            var raw = "", thinking = "", doubts: [Doubt] = []
            var given: [(id: Int, text: String)] = [], spent: Int?, asked: ChatRequest?
            for again in [false, true] {
                // the second time with half as much to read, and no thinking
                let tokens = again ? room / 2 : room, chosen = picked
                given = await Task.detached(priority: .userInitiated) {
                    SourceReading.pieces(pages, question: q, tokens: tokens, picked: chosen)
                }.value
                let block = given.map(\.text).joined(separator: "\n\n")
                var request = Self.request("Question: \(q)\n\nSources:\n\(block)", history: fits.history, focus: focus, model: model, phone: phone)
                if again { request.reasoning = .off }
                asked = request
                if !WorkAhead.isAhead { request.draws = self.chat }   // one that's asked, not one that may be
                raw = ""
                do {
                    for try await ev in resolved.provider.stream(request) {
                        try Task.checkCancellation()
                        switch ev {
                        case .text, .startOver:
                            raw.collect(ev)
                            let shown = Self.answerPart(raw)
                            edit(tid) { $0.answer = shown }
                        case .reasoning(let s): thinking += s
                        case .doubts(let d): doubts = d
                        case .usage(let u) where u.outputTokens > 0: spent = u.outputTokens
                        default: break
                        }
                    }
                } catch where !again && raw.isEmpty && SourceReading.isTooLong(error) {
                    DiagnosticsCenter.shared.log("search: \(room) tokens of sources were too long, trying \(room / 2)")
                } catch let e as ProviderError where again && e.status == 400 {
                    // its thinking can't be switched off: say why there was no answer
                }
                try Task.checkCancellation()
                if !Self.answerPart(raw).isEmpty { break }
                DiagnosticsCenter.shared.log("search: no answer from \(resolved.label), \(thinking.count) characters of thinking")
                if again {
                    throw ProviderError(Agent.silence(Message(role: .assistant, parts: [.reasoning(thinking, signature: nil)]), resolved.label))
                }
            }
            let answer = Self.answerPart(raw), related = Self.relatedPart(raw)
            let quoted = await Self.withQuotes(sources, for: answer, texts: texts)
            let origin = asked.map { Self.origin(q, answer, by: resolved.label, model, $0, given, sources, spent: spent) }
            edit(tid) { $0.answer = answer; $0.doubts = doubts; $0.sources = quoted; $0.related = related; $0.origin = origin; $0.phase = .done }
        } catch is CancellationError {
            edit(tid) { $0.phase = .done }
        } catch {
            let message = error.localizedDescription, trouble = Trouble.from(error)
            edit(tid) { $0.error = message; $0.trouble = trouble; $0.phase = .done }
        }
    }

    /// What an answer was written from and with, for "What made it say that".
    private static func origin(_ q: String, _ answer: String, by label: String, _ model: ModelRef, _ asked: ChatRequest, _ given: [(id: Int, text: String)],
                               _ sources: [AnswerSource], spent: Int?) -> TrialStart {
        let before = asked.messages.dropLast().map { TrialMaterial.Turn(asked: $0.role == .user, text: $0.text) }
        let from = given.compactMap { g in
            sources.first { $0.id == g.id }.map { TrialSource(id: g.id, title: $0.title, url: $0.url, place: $0.domain, text: g.text) }
        }
        return TrialStart(model: PCLink.shared.now(model) ?? model, label: label, question: q, answer: answer,
                          material: TrialMaterial(system: asked.system ?? "", before: before, opening: "Question: \(q)\n\nSources:\n", sources: from),
                          reply: spent, thinks: asked.reasoning, limit: asked.maxTokens)
    }

    /// Finds the sentence on each page that backs what it's cited for.
    nonisolated private static func withQuotes(_ sources: [AnswerSource], for answer: String, texts: [Int: String]) async -> [AnswerSource] {
        await Task.detached(priority: .userInitiated) {
            var out = sources
            for c in ReplyMarkup.link(answer, known: Set(sources.map(\.id))).cites {
                guard let k = out.firstIndex(where: { $0.id == c.number }), out[k].quote == nil, let page = texts[c.number],
                      let found = QuoteFinder.best(for: c.claim, in: page), found.quote.count <= 400 else { continue }
                out[k].quote = found.quote
            }
            return out
        }.value
    }

    // MARK: Offline library

    /// Articles from the offline libraries: phrases of the question looked up as titles,
    /// or, when none match, titles the model suggests. Only the paragraphs that best
    /// match the question are passed on.
    private func offlineSources(_ q: String, searchText: String, onDevice: Bool, provider: ChatProvider,
                                model: String, turn tid: UUID) async throws -> ([AnswerSource], [Int: String]) {
        let books = ZimShelf.shared.books
        if books.isEmpty {
            throw ProviderError("There's no offline library on this phone yet. Get Wikipedia in Settings → Offline library, then ask again.")
        }
        let limit = onDevice ? 3 : 5
        var hits = await Task.detached(priority: .userInitiated) { OfflineSearch.find(q, books: books, limit: limit) }.value
        if hits.isEmpty, searchText != q {
            hits = await Task.detached(priority: .userInitiated) { OfflineSearch.find(searchText, books: books, limit: limit) }.value
        }
        if hits.count < 2 {
            let titles = (try? await Self.suggestTitles(q, provider: provider, model: model)) ?? []
            if !titles.isEmpty {
                let more = await Task.detached(priority: .userInitiated) { OfflineSearch.find("", extra: titles, books: books, limit: limit) }.value
                for h in more where !hits.contains(h) && hits.count < limit { hits.append(h) }
            }
        }
        try Task.checkCancellation()
        if hits.isEmpty {
            throw ProviderError("Nothing in your offline library matched. Try naming the topic, like “black hole” or “French Revolution”.")
        }
        let sources = hits.enumerated().map { i, h in
            AnswerSource(id: i + 1, title: h.title, url: h.url, snippet: "", label: h.book.title)
        }
        edit(tid) { $0.sources = sources; $0.pages = sources.count; $0.phase = .reading }
        let found = hits
        let texts = await Task.detached(priority: .userInitiated) { () -> [Int: String] in
            var t: [Int: String] = [:]
            for (i, h) in found.enumerated() {
                let p = OfflineSearch.passages(h, question: q, count: 4, maxCharacters: 4_000)
                if !p.isEmpty { t[i + 1] = p }
            }
            return t
        }.value
        return (sources, texts)
    }

    /// Up to four article titles the model thinks would answer the question.
    nonisolated static func suggestTitles(_ q: String, provider: ChatProvider, model: String) async throws -> [String] {
        let raw = try await OneShot(provider: provider, model: model).ask(
            "Which Wikipedia articles would answer this question? Reply with up to 4 exact article titles, one per line, nothing else.\n\nQuestion: \(q)",
            system: "You name encyclopedia articles. Reply with titles only.", maxTokens: 80)
        let quotes = CharacterSet(charactersIn: "\"'“”[]*").union(.whitespaces)
        return raw.split(separator: "\n")
            .map { line -> String in
                // drop list markers ("1.", "-", "•") but keep titles that start with a year
                let s = String(line).replacingOccurrences(of: "^\\s*(?:[-*•]|\\d{1,2}[.)])\\s+", with: "", options: .regularExpression)
                return s.trimmingCharacters(in: quotes)
            }
            .filter { !$0.isEmpty && $0.count < 120 }
            .prefix(4).map { $0 }
    }

    // MARK: Reading pages

    /// Page text for each source id, read in parallel (plain fetch first, browser fallback).
    /// `onRead`: told of each page as it arrives, one at a time.
    nonisolated static func readPages(_ sources: [AnswerSource], limit: Int,
                                      onRead: @escaping @Sendable (Int, String?) async -> Void = { _, _ in }) async -> [Int: String] {
        await withTaskGroup(of: (Int, String?).self) { group in
            for s in sources {
                group.addTask {
                    guard let url = URL(string: s.url) else { return (s.id, nil) }
                    if let t = await fetchText(url), t.count > 600 { return (s.id, String(t.prefix(limit))) }
                    let rendered = try? await withTimeout(10) { try await HeadlessWeb.readPage(url).text }
                    return (s.id, rendered.map { String($0.prefix(limit)) })
                }
            }
            var out: [Int: String] = [:]
            for await (id, text) in group {
                let text = text.flatMap { $0.isEmpty ? nil : $0 }
                out[id] = text
                await onRead(id, text)
            }
            return out
        }
    }

    nonisolated static func fetchText(_ url: URL) async -> String? {
        var r = URLRequest(url: url)
        r.timeoutInterval = 6
        r.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
                   forHTTPHeaderField: "User-Agent")
        guard let (d, resp) = try? await URLSession.shared.data(for: r.leaving(.page)),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              (http.value(forHTTPHeaderField: "Content-Type") ?? "text/html").contains("html") else { return nil }
        return htmlText(String(decoding: d.prefix(1_500_000), as: UTF8.self))
    }

    /// Readable text from HTML: drops scripts, styles and navigation, then tags.
    nonisolated static func htmlText(_ html: String) -> String {
        var s = html
        for tag in ["script", "style", "noscript", "svg", "nav", "header", "footer", "form", "aside"] {
            s = s.replacingOccurrences(of: "<\(tag)[^>]*>[\\s\\S]*?</\(tag)>", with: " ", options: [.regularExpression, .caseInsensitive])
        }
        s = s.replacingOccurrences(of: "<(br|/p|/div|/li|/h[1-6]|/tr)[^>]*>", with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        for (e, c) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'")] {
            s = s.replacingOccurrences(of: e, with: c)
        }
        s = s.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s*\\n\\s*", with: "\n", options: .regularExpression)
        // keep lines that read like text, not menus
        return s.split(separator: "\n").filter { $0.count > 40 }.joined(separator: "\n")
    }

    nonisolated static func withTimeout<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { g in
            g.addTask { try await work() }
            g.addTask { try await Task.sleep(for: .seconds(seconds)); throw CancellationError() }
            let first = try await g.next()!
            g.cancelAll()
            return first
        }
    }

    // MARK: Parsing the reply

    nonisolated static func answerPart(_ raw: String) -> String {
        guard let r = raw.range(of: "RELATED:") else {
            // hide a marker that is still arriving
            if let tail = raw.range(of: "\nRELA", options: .backwards), raw[tail.lowerBound...].count < 9 {
                return String(raw[..<tail.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return String(raw[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated static func relatedPart(_ raw: String) -> [String] {
        guard let r = raw.range(of: "RELATED:") else { return [] }
        let bullets = CharacterSet(charactersIn: "-*•0123456789. )")
        var out: [String] = []
        for line in raw[r.upperBound...].split(separator: "\n") {
            let trimmed: String = line.trimmingCharacters(in: .whitespaces)
            let q: String = trimmed.trimmingCharacters(in: bullets)
            if q.count > 3 { out.append(q) }
            if out.count == 3 { break }
        }
        return out
    }
}
