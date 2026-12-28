/*
 * ChatRunner.swift — sends a chat turn to the chosen model, runs tools, and
 * streams the reply into the conversation store. One reply is written at a time, for the
 * whole app; messages sent meanwhile wait in their chats and go in the order they came.
 */

import Foundation
import Observation
import UIKit
import HubKit

@MainActor
@Observable
final class ChatRunner {
    /// Chat currently generating (one at a time).
    private(set) var activeConversation: UUID?
    /// Short status line ("Searching the web…").
    private(set) var status: String?
    private var task: Task<Void, Never>?

    /// Pending approval request for a tool with side effects.
    var approvalRequest: ToolCall?
    private var approvalContinuation: CheckedContinuation<Bool, Never>?
    /// The message that takes over from the reply being stopped.
    private var takeover: (chat: UUID, message: UUID)?
    /// Results of the tools the reply has called so far.
    private var finished: [ToolResult] = []
    /// Chats whose waiting messages stay put: the reply before them was stopped or failed, or
    /// they were left over when the app last closed.
    private var held: Set<UUID> = []
    /// A reply that was cut off is gone on with. `job`: the PC has it. `way`: it wasn't cut off,
    /// another word was put into it.
    struct Going { var job: String?; var way: OtherWay? }

    let store: ConversationStore
    let providers: ProviderStore
    let engine: FlashMoEEngine
    let tools: ToolRegistry

    init(store: ConversationStore, providers: ProviderStore, engine: FlashMoEEngine, tools: ToolRegistry) {
        self.store = store; self.providers = providers; self.engine = engine; self.tools = tools
        held = Set(store.queued.map(\.id))
    }

    var isRunning: Bool { activeConversation != nil }

    // MARK: Waiting messages

    /// Sends a message, or has it wait its turn when a reply is being written.
    func submit(_ text: String, attachments: [Attachment], mode: AskMode, in chat: UUID) {
        let m = WaitingMessage(text: text.trimmingCharacters(in: .whitespacesAndNewlines), attachments: attachments, mode: mode)
        guard !m.text.isEmpty || !m.attachments.isEmpty else { return }
        held.remove(chat)
        store.wake(chat)
        guard isRunning else { go(m, in: chat); return }
        store.update(chat) { c in
            if c.messages.isEmpty, c.waiting.isEmpty, c.widgetId == nil, c.profileId == nil, c.companionId == nil, !c.isDark { c.title = TitleMaker.plainTitle(m.line) }
            c.waiting.append(m)
        }
    }

    /// Its waiting messages stay where they are until you say so.
    func isHeld(_ chat: UUID) -> Bool { held.contains(chat) }

    /// Whether a chat's waiting messages can be told to go: nothing is being written, its own
    /// reply is, or they're held.
    func canSendNow(in chat: UUID) -> Bool { !isRunning || activeConversation == chat || held.contains(chat) }

    /// Sends a waiting message now: the reply being written in its chat stops where it is.
    /// While another chat's reply is written, a held one gets back in line.
    func sendNow(_ message: UUID, in chat: UUID) {
        held.remove(chat)
        guard isRunning else {
            if let m = drop(message, in: chat) { go(m, in: chat) }
            return
        }
        guard activeConversation == chat else { return }
        takeover = (chat, message)
        stop()
    }

    /// Takes a waiting message out of the line.
    @discardableResult
    func drop(_ message: UUID, in chat: UUID) -> WaitingMessage? {
        guard let m = store.conversation(chat)?.waiting.first(where: { $0.id == message }) else { return nil }
        store.update(chat, touch: false) { $0.waiting.removeAll { $0.id == message } }
        return m
    }

    private func go(_ m: WaitingMessage, in chat: UUID) {
        switch m.mode {
        case .image: createImage(m.text, attachments: m.attachments, in: chat)
        case .research: send(m.text, attachments: m.attachments, in: chat, research: true)
        case .chat, .search: send(m.text, attachments: m.attachments, in: chat)
        }
    }

    /// A reply ended. The message sent over it goes next, or else the one that has waited
    /// longest. After a stop or an error, what waits in that chat stays put.
    private func ended(well: Bool, notify text: String? = nil) {
        if let chat = activeConversation { LeftOff.shared.ended(chat) }
        store.flush()
        LiveWork.take(nil)
        DiagnosticsCenter.shared.doing("tool", nil)
        DiagnosticsCenter.shared.doing("chat", nil)
        if !well, takeover == nil, let chat = activeConversation, store.conversation(chat)?.waiting.isEmpty == false { held.insert(chat) }
        if let chat = activeConversation, well || store.conversation(chat)?.messages.last?.error != nil { store.arrived(chat) }
        let done = activeConversation
        let next = takeover ?? store.queued.filter { !held.contains($0.id) }
            .compactMap { c in c.waiting.first.map { (at: $0.at, chat: c.id, message: $0.id) } }
            .min { $0.at < $1.at }.map { (chat: $0.chat, message: $0.message) }
        takeover = nil
        finished = []
        activeConversation = nil
        status = nil
        task = nil
        if let next, let m = drop(next.message, in: next.chat) {
            BackgroundRun.goOn(notify: text, chat: done)
            go(m, in: next.chat)
            if isRunning { return }
        }
        BackgroundRun.end(success: well, notify: text, chat: done)
    }

    /// `spoken`: said in voice mode, where the reply is read out loud.
    func send(_ text: String, attachments: [Attachment], in convId: UUID, research: Bool = false, spoken: Bool = false) {
        guard !isRunning else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty else { return }
        store.update(convId) { c in
            c.messages.append(.user(trimmed, attachments: attachments))
            if c.messages.count == 1, c.widgetId == nil, c.profileId == nil, c.companionId == nil, !c.isDark {
                let t = trimmed.isEmpty ? (attachments.first?.displayName ?? "Attachment") : trimmed
                c.title = TitleMaker.plainTitle(t)
            }
        }
        if let c = store.conversation(convId)?.companionId { CompanionLife.shared.userWrote(to: c) }
        start(convId, research: research, spoken: spoken)
    }

    /// Make an image straight from a prompt with the image generator from Settings.
    /// Attached photos are edited; with none, a follow-up edits the chat's newest image.
    func createImage(_ prompt: String, attachments: [Attachment] = [], in convId: UUID) {
        guard !isRunning else { return }
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { return }
        let source = attachments.contains { $0.kind == .image } ? attachments : ImageGen.recentImages(in: store.conversation(convId))
        let inputs = ImageGen.inputs(from: source)
        store.update(convId) { c in
            c.messages.append(.user(p, attachments: attachments))
            if c.messages.count == 1, !c.isDark { c.title = TitleMaker.plainTitle(p) }
        }
        activeConversation = convId
        LeftOff.shared.began(convId, model: nil, picture: true)
        DiagnosticsCenter.shared.doing("chat", inputs.isEmpty ? "making a picture" : "editing a picture")
        status = inputs.isEmpty ? "Creating an image…" : "Editing the image…"
        task = Seal.work(convId) { [weak self] in
            guard let self else { return }
            var well = false
            do {
                if !Seal.mayDraw(self.store.conversation(convId)) { throw ProviderError(self.store.conversation(convId)?.isDark == true ? AfterDark.noPicture : Sealing.word) }
                let (data, mime) = try await ImageGen.generate(prompt: p, size: nil, providers: self.providers, inputs: inputs)
                try Task.checkCancellation()
                let a = AttachmentStore.save(data, mimeType: mime, displayName: "Generated image")
                self.store.update(convId) { $0.messages.append(Message(role: .assistant, parts: a.map { [.generatedImage($0)] } ?? [], modelLabel: "Image")) }
                RoutineWatch.shared.picture(a, of: p, in: convId)
                well = true
            } catch is CancellationError {
            } catch {
                self.appendError(error.localizedDescription, convId)
            }
            ModelActivity.post(nil)
            self.ended(well: well)
        }
    }

    /// Drop the last reply (and its tool steps) and ask again, optionally with another
    /// model for this one reply (the chat keeps its own model).
    func regenerate(_ convId: UUID, with model: ModelRef? = nil) {
        guard !isRunning else { return }
        let thrownAway = store.conversation(convId)?.messages.last(where: { $0.role == .assistant && $0.error == nil })?.modelLabel
        ModelRatings.shared.noteRedo(model: thrownAway)
        store.wake(convId)
        store.update(convId) { c in
            while let last = c.messages.last, last.role != .user { c.messages.removeLast() }
        }
        start(convId, model: model)
    }

    /// Replace a user message's text and continue from there.
    func edit(_ messageId: UUID, newText: String, in convId: UUID) {
        guard !isRunning else { return }
        store.wake(convId)
        store.update(convId) { c in
            guard let i = c.messages.firstIndex(where: { $0.id == messageId }) else { return }
            let atts = c.messages[i].attachments
            c.messages.removeSubrange(i...)
            c.messages.append(.user(newText, attachments: atts))
        }
        start(convId)
    }

    func stop() {
        task?.cancel()
        engine.cancel()
        if let c = approvalContinuation { approvalContinuation = nil; approvalRequest = nil; NoticeDesk.settled(); c.resume(returning: false) }
    }

    func answerApproval(_ ok: Bool) {
        approvalRequest = nil
        NoticeDesk.settled()
        approvalContinuation?.resume(returning: ok)
        approvalContinuation = nil
    }

    private func requestApproval(_ call: ToolCall) async -> Bool {
        await withCheckedContinuation { cont in
            approvalContinuation = cont
            NoticeDesk.asks(in: activeConversation)
            approvalRequest = call
            NoticeDesk.show()
        }
    }

    /// Goes on with a reply the app was closed in the middle of (LeftOff).
    func goOn(_ convId: UUID, model: ModelRef?, job: String?) {
        guard !isRunning else { return }
        activeConversation = convId
        task = Task { [weak self] in
            guard let self else { return }
            if self.providers.localModels.isEmpty { await self.providers.refreshLocalModels() }
            if job != nil || PCLink.shared.runs(model) { _ = await PCLink.shared.comesBack() }
            if Task.isCancelled { self.ended(well: false); return }
            self.start(convId, model: model, going: Going(job: job))
        }
    }

    /// Writes on where the last reply stopped.
    func writeOn(_ convId: UUID, with model: ModelRef? = nil) {
        guard !isRunning else { return }
        store.wake(convId)
        start(convId, model: model, going: Going())
    }

    /// Writes the last reply once more from one of its words on: `start` is what stays, with the
    /// new word at its end. The reply there is stays, as an earlier version of it.
    func goAnotherWay(_ convId: UUID, from start: String, scores: [TokenScore], with model: ModelRef) {
        guard !isRunning, let former = store.conversation(convId)?.messages.last, former.role == .assistant else { return }
        store.wake(convId)
        store.update(convId) { $0.messages[$0.messages.count - 1] = former.another(from: start) }
        self.start(convId, model: model, going: Going(way: OtherWay(former: former, start: start, kept: scores)))
    }

    /// There's a model now: the last question that was asked before there was one is answered.
    func answerKept() {
        guard !isRunning, ModelArrival.shared.model == nil, providers.resolvedDefault() != nil,
              let c = store.conversations.filter({ $0.messages.last?.trouble?.kind == .noModel }).max(by: { $0.updatedAt < $1.updatedAt }) else { return }
        regenerate(c.id)
    }

    private func start(_ convId: UUID, research: Bool = false, model: ModelRef? = nil, spoken: Bool = false, going: Going? = nil) {
        guard let conv = store.conversation(convId) else { if isRunning { ended(well: false) }; return }
        if research, !Seal.may(conv, use: "web_search") {
            activeConversation = convId
            appendError(Sealing.word, convId)
            ended(well: false)
            return
        }
        var model = model
        if model == nil, conv.auto, !research, going == nil, conv.widgetId == nil, conv.profileId == nil, conv.companionId == nil, let p = AutoPick.shared.pick(for: conv) {
            model = p.ref
            AutoPick.shared.chose(p, for: convId)
            let first = !conv.messages.contains { $0.role == .assistant }
            store.update(convId, touch: false) { c in
                c.model = p.ref
                if first { if case .cloud = WhereItGoes.place(of: p.ref, providers) { c.wentOut = true } else { c.wentOut = false } }
            }
        }
        guard let ref = Seal.model(of: conv, asked: model) else {
            // right after the app was opened, the ones on this phone aren't known yet
            activeConversation = convId
            task = Seal.work(convId) { [weak self] in
                guard let self else { return }
                if self.providers.localModels.isEmpty { await self.providers.refreshLocalModels() }
                if !Task.isCancelled {
                    if Seal.model(of: conv) != nil { self.start(convId, research: research, spoken: spoken, going: going); return }
                    self.appendError(Trouble(.noModel), convId)
                }
                if let c = conv.companionId { CompanionLife.shared.replied(c, well: false) }
                self.ended(well: false)
            }
            return
        }
        let link = PCLink.shared
        guard link.runs(ref) else { begin(convId, research: research, model: ref, spoken: spoken, going: going); return }
        // the user's PC answers when it's there, and this phone when it isn't
        activeConversation = convId
        if !research { LeftOff.shared.began(convId, model: ref) }
        task = Seal.work(convId) { [weak self] in
            guard let self else { return }
            let there = await link.ready()
            if !there, self.providers.localModels.isEmpty { await self.providers.refreshLocalModels() }
            if !Task.isCancelled {
                if there || link.phone != nil { self.begin(convId, research: research, model: ref, spoken: spoken, going: going); return }
                if link.use { self.appendError(Trouble(.pcOff, name: link.pc?.name), convId) }
                else { self.appendError("Your PC is switched off in Settings, and there's no model on this phone.", convId) }
            }
            if let c = conv.companionId { CompanionLife.shared.replied(c, well: false) }
            self.ended(well: false)
        }
    }

    private func begin(_ convId: UUID, research: Bool = false, model picked: ModelRef, spoken: Bool = false, going: Going? = nil) {
        guard let kept = store.conversation(convId) else { ended(well: false); return }
        // what there was of a reply that was cut off stays on screen until there's more of the new one
        let before = going == nil ? nil : kept.messages.last.flatMap { $0.role == .assistant && $0.toolCalls.isEmpty ? $0 : nil }
        let conv = { var c = kept; if before != nil { c.messages.removeLast() }; return c }()
        let ref = PCLink.shared.now(picked) ?? picked
        let resolved: ProviderFactory.Resolved
        do {
            if !Seal.may(kept, ref) { throw ProviderError(Sealing.word) }
            resolved = try ProviderFactory.make(ref, providers: providers, engine: engine)
        } catch {
            if let w = going?.way { w.back(in: convId, store, saying: error.localizedDescription) } else { appendError(error.localizedDescription, convId) }
            if isRunning { ended(well: false) }
            return
        }

        let night = DarkDesk.turn(conv, ref)
        if night == .no {   // the model isn't asked
            if let w = going?.way { w.back(in: convId, store, saying: AfterDark.no) }   // the reply there was stays
            else { store.update(convId) { $0.messages.append(Message(role: .assistant, parts: [.text(AfterDark.no)])) } }
            activeConversation = convId
            ended(well: true)
            return
        }
        if conv.model == nil { store.update(convId, touch: false) { $0.model = picked } }
        if research {
            startResearch(convId, model: ref, with: resolved)
            return
        }
        let closed = Message.closingCalls(conv.messages)   // a reply may have been cut off mid-tool
        let sent = resolved.supportsAttachments && !providers.takesImages(ref) ? closed.map { $0.withoutCameraPhotos() } : closed
        let (request, agentTools, desk) = Self.request(conv, sent, ref, resolved, tools, spoken: spoken, goesOn: going != nil)
        let base = CloudTalk.isFor(resolved.provider, conv) ? closed.told(like: request.messages) : closed
        if let k = request.reuse?.key, k != kept.reuseKey { store.update(convId, touch: false) { $0.reuseKey = k } }
        let provider: ChatProvider
        if let p = resolved.provider as? PCProvider, let asked = base.last(where: { $0.role == .user })?.id {
            provider = PCLink.shared.provider(p, for: conv, asked: asked, label: resolved.label, again: going?.job)
        } else {
            provider = resolved.provider
            if let j = going?.job { PCLink.shared.ended(j, stopped: true) }   // the PC is off: this phone writes it
        }
        let onPC = provider is PCProvider, began = Date()
        // what's there of a reply that was cut off is written on from its last word (the PC sends the whole of it again)
        // (one that went another way has a beginning that's right, however short)
        let half = before.flatMap { ($0.canGoOn || $0.ways != nil) && desk?.isBuilding != true && !(onPC && going?.job != nil) ? $0 : nil }
        if let w = going?.way, half == nil {
            w.back(in: convId, store, saying: "This one can’t go another way")
            if isRunning { ended(well: false) }
            return
        }
        let scores = ScoreCatch(conv, ref, half: half, way: going?.way)
        activeConversation = convId
        AutoPick.shared.used(ref)
        LeftOff.shared.began(convId, model: picked)
        let letters = request.messages.reduce(0) { $0 + $1.text.count }, files = request.messages.flatMap(\.attachments).count
        DiagnosticsCenter.shared.doing("chat", "reply from \(resolved.label), \(request.messages.count) messages, \(letters) characters, \(files) files, \(agentTools.count) tools")
        status = LocalKVState.status
        let ctx = ToolContext(conversationId: convId)

        // when the time runs out it isn't stopped: iOS holds the app still, and it goes on from there
        BackgroundRun.begin(title: "Working on a reply", long: !agentTools.isEmpty) {}
        task = Seal.work(convId) { [weak self] in
            guard let self else { return }
            // models that read only text get PDFs, photos and recordings as text
            let toExtract = base.filter { $0.role == .user }.flatMap(\.attachments)
                .filter { AttachmentText.needsExtraction($0, modelReadsFiles: resolved.supportsAttachments) }
            // it may be reading this very message already
            await WorkAhead.shared.sending(in: convId)
            if !toExtract.isEmpty {
                self.status = "Reading attachments…"
                for a in toExtract { await AttachmentText.prepare(a) }
                self.status = LocalKVState.status
            }
            let stream = Agent.run(provider: provider, request: scores?.on(request) ?? request, tools: going?.way == nil ? agentTools : [], modelLabel: resolved.label,
                                   context: ctx, maxSteps: desk?.isBuilding == true ? 40 : 16,
                                   fit: ToolRoom.fitter(request, provider: resolved.provider, models: self.providers.localModels, engine: self.engine),
                                   workshop: half == nil ? desk?.workshop : nil, goingOn: half,
                                   watch: { LiveWork.take($0) },
                                   saveImage: { data, mime in AttachmentStore.save(data, mimeType: mime, displayName: "Generated image") },
                                   approve: { [weak self] call in await self?.requestApproval(call) ?? false })
            do {
                for try await ev in stream {
                    switch ev {
                    case .messages(let produced):
                        let shown = before.flatMap { produced.allSatisfy(\.saysNothing) ? [$0] : nil } ?? produced
                        self.store.stream(convId) { $0.messages = base + shown }
                        if self.status?.hasPrefix("Loading") == true || LocalKVState.status != nil { self.status = LocalKVState.status }
                    case .toolStarted(let call):
                        DiagnosticsCenter.shared.doing("tool", call.name)
                        self.status = self.tools.statusText(for: call)
                        // iOS shows it on the Lock Screen, and it can have the chat's words: "Looking for “…”"
                        BackgroundRun.step(self.store.conversation(convId)?.isDark == true ? nil : self.status)
                    case .toolFinished(_, let result):
                        DiagnosticsCenter.shared.doing("tool", nil)
                        DiagnosticsCenter.shared.log("tool gave \(result.content.count) characters\(result.isError ? ", an error" : "")")
                        self.finished.append(result)
                        self.status = nil
                    }
                }
            } catch {
                if onPC, !Task.isCancelled, !PCLink.shared.isOn, PCLink.shared.phone != nil, UIApplication.shared.applicationState == .active {
                    // the PC went away in the middle of it: this phone goes on with it
                    DiagnosticsCenter.shared.log("pc: gone, this phone answers")
                    desk?.stopped()
                    self.store.update(convId) { c in
                        guard let i = c.messages.indices.last, c.messages[i].role == .assistant else { return }
                        if c.messages[i].canGoOn { c.messages[i].error = nil; c.messages[i].trouble = nil } else { c.messages.removeLast() }
                    }
                    self.begin(convId, model: picked, spoken: spoken, going: Going())
                    return
                }
                if !onPC, !Task.isCancelled, error is URLError, LeftOff.shared.wasLeft(since: began) {
                    // the app was left, and the connection broke: that step again, once it's back
                    DiagnosticsCenter.shared.log("chat: connection broke while the app was away, asking again")
                    desk?.stopped()
                    await LeftOff.shared.front()
                    if !Task.isCancelled { self.begin(convId, model: picked, spoken: spoken, going: Going()); return }
                }
                if !Task.isCancelled { DiagnosticsCenter.shared.recordError("chat", error.localizedDescription) }
                self.store.update(convId) { c in
                    if let i = c.messages.indices.last, c.messages[i].role == .assistant {
                        if c.messages[i].error == nil { c.messages[i].error = error.localizedDescription; c.messages[i].trouble = Trouble.from(error) }
                    } else {
                        c.messages.append(Message(role: .assistant, parts: [], modelLabel: resolved.label, error: error.localizedDescription))
                    }
                    if let i = c.messages.indices.last { Fixes.named(&c.messages[i], model: ref) }
                }
            }
            let cut = Task.isCancelled, over = self.takeover != nil
            if cut || self.store.conversation(convId)?.messages.last?.error != nil { desk?.stopped() } else { desk?.ended() }
            self.store.update(convId) { c in
                // what a cancel leaves: a reply with nothing in it (only thinking, when a new
                // message takes its place), tools that never finished
                if let last = c.messages.last, last.role == .assistant, last.error == nil, last.parts.isEmpty || (over && last.saysNothing) {
                    c.messages.removeLast()
                }
                if cut { c.messages = Message.closingCalls(c.messages, finished: self.finished) }
                if c.auto, let i = c.messages.indices.last, c.messages[i].role == .assistant { c.messages[i].why = AutoPick.shared.why[convId] }
            }
            // a PC may have had it from before the app was closed: what was learned since wasn't in it
            await MemoryStore.shared.leaned(convId, on: request, before: going?.job == nil ? nil : base.last { $0.role == .user }?.createdAt)
            if conv.widgetId != nil {
                if !Task.isCancelled { await WidgetChat.replied(convId, self.store) }
            } else if conv.profileId != nil {
                if !Task.isCancelled { await ProfileChat.replied(convId, self.store, ref: ref, provider: resolved.provider) }
            } else if let c = conv.companionId {
                if !Task.isCancelled { CompanionChat.finish(convId, c) }
                CompanionLife.shared.replied(c, well: !Task.isCancelled)
            } else if !Task.isCancelled {
                if let t = SkillStore.shared.untaught(convId) {
                    self.store.flush()
                    LeftOff.shared.ended(convId)   // the reply is whole: closed now, the app doesn't write on it
                    self.status = "Learning…"
                    await SkillStore.shared.learn(t, from: convId, model: ref) { await self.requestApproval($0) }
                    self.status = nil
                }
                TitleMaker.titleIfNeeded(convId, store: self.store, provider: resolved.provider, model: ref.model)
                MemoryStore.shared.replied(convId, model: ref)
                LooseEndDesk.shared.replied(model: ref)
            }
            if !Task.isCancelled, conv.companionId == nil, conv.profileId == nil, conv.widgetId == nil,
               let c = self.store.conversation(convId), Sealing.may(c.sealed, .share), let m = c.messages.last, m.role == .assistant, m.error == nil, !m.text.isEmpty {
                ProfileRules.shared.happened(.answer(m.text, chat: convId))
            }
            let last = self.store.conversation(convId)?.messages.last
            if let w = going?.way { w.settle(in: convId, self.store, cut: Task.isCancelled) }
            scores?.wrote(in: convId, self.store)
            let says = CompanionStore.shared.companion(conv.companionId).map { c in last.map { CompanionChat.banner(c, $0.text) } }
                ?? (self.store.conversation(convId)?.isDark == true ? AfterDark.banner : last?.text)
            self.ended(well: !Task.isCancelled && last?.error == nil,
                       notify: Task.isCancelled ? nil : (last?.error ?? says).flatMap { $0.isEmpty ? nil : $0 })
        }
    }

    /// What a reply to `messages` in this chat would be asked with.
    static func request(_ conv: Conversation, _ messages: [Message], _ ref: ModelRef, _ resolved: ProviderFactory.Resolved,
                        _ tools: ToolRegistry, spoken: Bool = false, goesOn: Bool = false) -> (ChatRequest, [AgentTool], SiteDesk?) {
        // On-device models keep the chat in their KV cache: a system prompt that changes
        // every minute would force a full re-read, so they get the date without the time.
        let pc = resolved.provider is PCProvider   // its context isn't endless either
        let small = isOnPhone(resolved.provider) || pc
        // for a cloud model, what changes goes with each message (Asides), so the rest is the same every time
        let stays = CloudTalk.isFor(resolved.provider, conv)
        var agentTools = (conv.toolsEnabled && resolved.supportsTools) ? tools.enabledTools() : []
        if small {
            // small context: core tools, plus groups the chat has asked for (stable per chat, so the KV cache holds)
            agentTools = ToolRegistry.compactSet(agentTools, userTexts: messages.filter { $0.role == .user }.map(\.text))
        }
        // what was made for the profile that's on (a chat the app picks models for can go to a cloud one next, once it has)
        let staysHere = JournalMind.isPrivate(ref) && (!conv.auto || conv.wentOut == false)
        if conv.toolsEnabled, resolved.supportsTools, let p = ProfileShelf.shared.current { agentTools += p.tools.map { MadeTool(profile: p.id, tool: $0, staysHere: staysHere) } }
        if conv.sealed { agentTools.removeAll { $0 is MadeTool || !Seal.may(conv, use: $0.spec.name) } }
        // Asking for a website makes one, and so does the model by calling the builder. Models
        // with file tools write it with them; the others write it into their reply, where the
        // desk takes it out.
        let plain = conv.widgetId == nil && conv.profileId == nil && conv.companionId == nil
        let said = messages.filter { $0.role == .user }, hasFiles = said.contains { m in m.attachments.contains { FileRef.reads($0) } }
        // a cloud model keeps its tools: other ones would have it read, and bill, the whole chat again
        let aside: Set<String> = !plain || spoken || stays ? [] : InReply.aside(said.map(\.text), hasSite: SiteShelf.shared.site(of: conv.id) != nil, small: small, hasFiles: hasFiles)
        let builds = plain && tools.isEnabled(SiteDesk.toolName) && Seal.may(conv, use: SiteDesk.toolName) && !aside.contains(SiteDesk.toolName)
        agentTools.removeAll { aside.contains($0.spec.name) || (!builds && $0.spec.name == SiteDesk.toolName) }
        // private chats are only looked in by a model that stays private, in a chat that does
        if JournalMind.isPrivate(ref), AppPage.chat(conv.id).staysHere, !conv.auto || conv.wentOut == false { agentTools = agentTools.map { $0 is FindTool ? FindTool(isPrivate: true) as AgentTool : $0 } }
        if !MemoryStore.enabled { agentTools.removeAll { ["remember", "forget"].contains($0.spec.name) } }
        if PhoneLock.isShut(conv.id) { agentTools.removeAll { SiriWords.isKept($0.spec.name) } }
        agentTools = SkillStore.shared.fitting(agentTools, for: conv, messages, model: ref, small: small)
        var system = systemPrompt(conv, for: ref, withTime: !small, smallContext: small, spoken: spoken, tools: agentTools.map(\.spec.name), stays: stays)
        let asked = messages.last { $0.role == .user }?.text ?? ""
        let writes = !small && agentTools.contains { $0.spec.name == "write_file" }
        let limit = ref.model.hasPrefix("claude") && !ref.model.hasPrefix("claude-3") ? 32_000 : nil   // Anthropic wants a limit; its default is short for a site
        let alone = systemPrompt(conv, building: true)
        let desk = !builds ? nil : SiteShelf.shared.desk(chat: conv.id, asked: asked, messages: messages, way: writes ? .tools : .reply,
                                                                      context: PhoneModel(resolved.provider)?.context,
                                                                      sees: resolved.supportsAttachments && HubServices.shared.providers.takesImages(ref),
                                                                      designer: Building.isDesigner(ref.model),
                                                                      system: small ? alone : system, output: limit)
        if let desk { agentTools = agentTools.map { $0.spec.name == SiteDesk.toolName ? desk.tool : $0 } }
        let maxTokens = UserDefaults.standard.object(forKey: HubSettings.maxTokensKey) as? Int
        if desk?.isBuilding == true, small {   // all its room goes to the site
            agentTools = []
            system = alone
        }
        if let g = desk?.guidance(), !(stays && writes) { system += "\n\n" + g }
        var sent = CloudTalk.told(messages, conv, ref, resolved, system: system, tools: agentTools.map(\.spec.name), desk: desk, stays: stays, goesOn: goesOn,
                                  isAlone: isAlone(conv, ref, spoken: spoken))
        // what they set in the last reply's card goes along with what they ask next
        if !stays, let k = sent.lastIndex(where: { $0.role == .user }), let before = sent[..<k].last(where: { $0.role == .assistant })?.text, let note = TouchBook.shared.note(before) {
            sent[k].parts.append(.text("\n\n" + note))
        }
        if let night = DarkDesk.turn(conv, ref) { sent = AfterDark.sent(sent, night) }
        var request = ChatRequest(model: ref.model, system: system, messages: sent, tools: agentTools.map(\.spec),
                                  maxTokens: maxTokens, reasoning: HubSettings.reasoning)
        request.stopsCircles = PhoneModel(resolved.provider) != nil
        if conv.companionId == nil, !conv.isDark { request.draws = conv.id }
        request.messages = ToolRoom.fitting(request, provider: resolved.provider)
        request.nativeWebSearch = conv.toolsEnabled && !conv.sealed && agentTools.isEmpty && resolved.supportsTools
            && UserDefaults.standard.bool(forKey: "hub.nativeSearch")
        if conv.widgetId != nil {
            WidgetChat.shape(conv, &request, &agentTools, canCall: resolved.supportsTools, onPhone: small)
        } else if conv.profileId != nil {
            ProfileChat.shape(conv, &request, &agentTools, canCall: resolved.supportsTools, onPhone: small)
            request.messages = ToolRoom.fitting(request, provider: resolved.provider)
        } else if conv.companionId != nil {
            request.messages = messages
            CompanionChat.shape(conv, &request, &agentTools, registry: tools, canCall: resolved.supportsTools,
                                onPhone: small && !(resolved.provider is AppleIntelligenceProvider), spoken: spoken)
            request.messages = ToolRoom.fitting(request, provider: resolved.provider)
        }
        if stays { request.reuse = CloudTalk.reuse(conv, desk) }
        if desk?.isBuilding != true { request.mood = MoodDesk.levels(conv) }
        return (request, agentTools, desk)
    }

    /// A message is being typed in a chat (nil: a new one with this model): lets a model on
    /// this phone start on it. Cloud models get nothing until it's sent.
    func typing(_ text: String, in chat: UUID?, model: ModelRef? = nil, attachments: [Attachment] = [], cursor: Bool = false) {
        WorkAhead.shared.typed(text, in: chat, cursor: cursor) { [weak self] in
            guard let self, attachments.isEmpty else { return nil }
            var conv = self.store.conversation(chat) ?? Conversation(model: model, toolsEnabled: HubServices.shared.newChatTools)
            guard let ref = PCLink.shared.now(conv.sealed ? Seal.model(of: conv) : conv.model ?? model ?? self.providers.resolvedDefault()),
                  self.providers.provider(ref.providerId)?.kind == .onDevice,
                  let resolved = try? ProviderFactory.make(ref, providers: self.providers, engine: self.engine) else { return nil }
            conv.messages.append(.user(text.trimmingCharacters(in: .whitespacesAndNewlines)))   // the skill it's about goes along
            if DarkDesk.turn(conv, ref) == .no { return nil }
            return (resolved.provider, Self.request(conv, conv.messages, ref, resolved, self.tools).0)
        }
    }

    private func appendError(_ t: Trouble, _ convId: UUID) { appendError(t.line ?? "", convId, t) }

    private func appendError(_ text: String, _ convId: UUID, _ trouble: Trouble? = nil) {
        DiagnosticsCenter.shared.recordError("chat", trouble?.kind.rawValue ?? text)
        store.update(convId) { c in
            // a reply that can't be gone on with keeps what it has
            if c.messages.last?.role != .assistant || c.messages.last?.toolCalls.isEmpty == false { c.messages.append(Message(role: .assistant, parts: [])) }
            c.messages[c.messages.count - 1].error = text
            c.messages[c.messages.count - 1].trouble = trouble
        }
        store.arrived(convId)
    }

    // MARK: Deep research

    /// The night's research: a new chat with the question, on the phone's own model.
    /// Returns the chat, or nil when there's no model on the phone to run it.
    @discardableResult
    func startNight(_ question: String, hours: Double = 6.5) -> UUID? {
        guard !isRunning, let (ref, plan) = HubServices.shared.nightModel(hours: hours) else { return nil }
        let chat = store.create(model: ref, toolsEnabled: true)
        store.update(chat) { c in
            c.messages.append(.user(question))
            c.title = TitleMaker.plainTitle(question)
        }
        guard let resolved = try? ProviderFactory.make(ref, providers: providers, engine: engine) else { return nil }
        launch(ResearchRun(job: ResearchJob(question: question), budget: plan.budget, model: ref, chat: chat, overnight: true), with: resolved)
        return chat
    }

    /// Carries on with research that was stopped, or that the app was closed on.
    func resumeResearch() {
        guard !isRunning, let run = ResearchCenter.shared.run else { return }
        do {
            let resolved = try ProviderFactory.make(run.model, providers: providers, engine: engine)
            if store.conversation(run.chat) == nil {   // its chat was deleted: the report needs a new one
                var moved = run
                moved.chat = store.create(model: run.model, toolsEnabled: true)
                store.update(moved.chat) { c in
                    c.messages.append(.user(run.job.question))
                    c.title = TitleMaker.plainTitle(run.job.question)
                }
                launch(moved, with: resolved)
            } else {
                if let c = store.conversation(run.chat), !Seal.may(c, use: "web_search") { throw ProviderError(Sealing.word) }
                store.update(run.chat) { c in if c.messages.last?.error != nil { c.messages.removeLast() } }
                launch(run, with: resolved)
            }
        } catch { appendError(error.localizedDescription, run.chat) }
    }

    /// Researches the chat's last question.
    private func startResearch(_ convId: UUID, model ref: ModelRef, with resolved: ProviderFactory.Resolved) {
        guard let conv = store.conversation(convId), let asked = conv.messages.last(where: { $0.role == .user })?.text, !asked.isEmpty else {
            appendError("Type what to research.", convId)
            if isRunning { ended(well: false) }
            return
        }
        // on the phone, a run while you wait has to be a small one
        let budget: ResearchBudget = Self.isOnPhone(resolved.provider) ? .slowNight : .cloud
        launch(ResearchRun(job: ResearchJob(question: asked), budget: budget, model: ref, chat: convId), with: resolved,
               earlier: Array(conv.messages.dropLast()))
    }

    private static func isOnPhone(_ p: ChatProvider) -> Bool {
        p is LocalEngineProvider || p is LocalModelProvider || p is ForgeProvider || p is AppleIntelligenceProvider
    }

    private func launch(_ run: ResearchRun, with resolved: ProviderFactory.Resolved, earlier: [Message] = []) {
        let chat = run.chat
        let onPhone = Self.isOnPhone(resolved.provider)
        activeConversation = chat
        BackgroundRun.requestNotifications()
        BackgroundRun.begin(title: "Researching", long: !onPhone) { [weak self] in self?.stop() }
        if onPhone { BackgroundWork.shared.begin("research", title: "Researching") }
        task = Seal.work(chat) { [weak self] in
            guard let self else { return }
            var note: String?
            var ok = false
            do {
                var run = run
                if !earlier.isEmpty { run.job.question = await Self.standalone(run.job.question, after: earlier, with: resolved.provider, model: run.model.model) }
                run.job.model = resolved.label
                let done = try await ResearchCenter.shared.finish(run, provider: resolved.provider, onPhone: onPhone)
                var m = Message(role: .assistant, parts: [.text(done.job.markdown)], modelLabel: resolved.label)
                m.research = done.id
                Moment.shared.finished(m.id)
                self.store.update(chat) { $0.messages.append(m) }
                TitleMaker.titleIfNeeded(chat, store: self.store, provider: resolved.provider, model: run.model.model)
                note = done.job.answer
                ok = true
            } catch is CancellationError {
                // stopped: what it found so far is kept, to carry on with
            } catch {
                self.appendError(error.localizedDescription, chat)
                note = error.localizedDescription
            }
            if onPhone { BackgroundWork.shared.end("research", success: ok) }
            ModelActivity.post(nil)
            self.ended(well: ok, notify: note)
        }
    }

    /// "What about cheaper ones?" means nothing to a search engine: with a chat behind it,
    /// the model first writes the question out in full.
    private static func standalone(_ question: String, after earlier: [Message], with provider: ChatProvider, model: String) async -> String {
        let talk = earlier.suffix(4).filter { !$0.text.isEmpty }.map { "\($0.role == .user ? "User" : "Assistant"): \($0.text.prefix(700))" }
        guard !talk.isEmpty else { return question }
        let full = try? await OneShot(provider: provider, model: model).ask(
            "\(talk.joined(separator: "\n\n"))\n\nUser's new question: \(question)\n\nWrite the new question so it makes sense without the conversation. Keep its meaning. If it already does, repeat it as it is.",
            system: "You rewrite questions. Reply with the question only.", maxTokens: 160)
        guard let full, full.count < 600, !full.contains("\n") else { return question }
        return full
    }

    /// The user's prompt stands in for all of the app's own but how its tools work. Voice mode and After dark keep their rules.
    static func isAlone(_ conv: Conversation, _ ref: ModelRef?, spoken: Bool) -> Bool {
        !spoken && PromptShelf.told(conv).alone && DarkDesk.turn(conv, ref) == nil
    }

    /// `building`: only what matters for making a site.
    /// `tools`: the names of the ones that go with it.
    /// `stays`: without anything that's different with the next message.
    static func systemPrompt(_ conv: Conversation, for ref: ModelRef? = nil, withTime: Bool = true, smallContext: Bool = false, building: Bool = false, spoken: Bool = false, tools: [String] = [],
                             stays: Bool = false) -> String {
        var parts: [String] = []
        let custom = PromptShelf.told(conv).text
        // After dark a chat has its own instructions and the day, and nobody real in it: no memories, no project
        let night = DarkDesk.turn(conv, ref)
        let only = isAlone(conv, ref, spoken: spoken)
        if !custom.isEmpty, night == nil || !AfterDark.isYoung(custom) { parts.append(custom) }
        if !building, !only, night == nil, let own = Skin.shared.profile?.chat.instructions { parts.append(own) }
        if building { return parts.joined(separator: "\n\n") }
        // on-device models have small contexts: list the files, don't paste them
        let project = night == nil ? ProjectStore.shared.project(conv.projectId).map { ProjectStore.shared.promptSection($0, inlineBudget: smallContext ? 0 : 60_000) } : nil
        if only { return (parts + [project, Prompts.tools(tools, short: smallContext)].compactMap { $0 }).joined(separator: "\n\n") }
        let df = DateFormatter()
        df.dateStyle = .full
        df.timeStyle = withTime ? .short : .none
        parts.append(Prompts.chat(day: stays ? nil : df.string(from: Date()), spoken: spoken, lively: spoken && NaturalVoice.isLively))
        if let night { parts.append(AfterDark.prompt(night)) }
        if night == nil, let mem = MemoryStore.shared.section(for: conv, model: ref, onPhone: smallContext, stays: stays) { parts.append(mem) }
        if let project { parts.append(project) }
        if let t = Prompts.tools(tools, short: smallContext) { parts.append(t) }
        let shows = !spoken && night == nil && conv.widgetId == nil && conv.profileId == nil && conv.companionId == nil
        if shows { parts.append(InReply.guide(short: smallContext)) }
        // a small model hears of it once the chat has something to work out
        if shows, HubSettings.touchCards, !smallContext || TouchCard.fits(conv.messages.filter { $0.role == .user }.map(\.text)) {
            parts.append(TouchCard.guide(short: smallContext))
        }
        if night == nil, let s = SkillStore.shared.section(for: conv, model: ref, tools: tools, small: smallContext, stays: stays) { parts.append(s) }
        return parts.joined(separator: "\n\n")
    }
}
