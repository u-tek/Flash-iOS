/*
 * LocalEngineProvider.swift — the on-device Flash-MoE engine (Qwen3.5 / Qwen4) as a
 * chat provider. Loads the chosen model if needed, renders the chat (tools included)
 * in the model's own template, picks tool calls out of the reply, and reuses the KV
 * cache when a request only adds messages (a user follow-up, or tool results).
 */

import Foundation
import HubKit

@MainActor
enum LocalKVState {
    /// What the engine's KV cache holds: the prompt header, then one entry per
    /// message (the last one is the reply the engine just wrote).
    static var fingerprint: [String]? { didSet { cut = nil } }
    /// That reply was stopped while it was being written, or while the model still thought.
    enum Cut { case writing, thinking }
    static var cut: Cut?
    static var status: String?

    /// Text read ahead of a message being sent, on top of what `fingerprint` describes.
    struct Ahead {
        /// What it follows: the conversation in `fingerprint`, or nothing (a new prompt).
        var continues: Bool
        var text: String
    }
    static var ahead: Ahead?

    static func fingerprint(_ messages: [Message], format f: QwenChatFormat) -> [String] {
        let tools = f.tools.map { QwenChatFormat.toolJSON($0) }.joined(separator: "\n")
        return ["H:\(f.style.rawValue)|\(f.effort)|\(f.system ?? "")|\(tools)"] + messages.map { m in
            var s = "\(m.role.rawValue):\(m.role == .user ? f.userText(m) : m.text)"
            for c in m.toolCalls { s += "|call:\(c.name):\(c.arguments.jsonString)" }
            for r in m.toolResults { s += "|result:\(r.content)" }
            return s
        }
    }
}

final class LocalEngineProvider: ChatProvider, GoesOnWriting, @unchecked Sendable {
    func canGoOn(_ request: ChatRequest) -> Bool { true }

    let engine: FlashMoEEngine
    let model: LocalModel
    let effort: String
    /// KV cache positions (prompt + reply). Tool definitions alone take ~2.5K tokens.
    var contextTokens: Int { ContextChoice.tokens(model) }

    init(engine: FlashMoEEngine, model: LocalModel, effort: String) {
        self.engine = engine; self.model = model; self.effort = effort
    }

    func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { @MainActor in
                do {
                    try await self.run(request, continuation)
                    continuation.finish()
                } catch is CancellationError {
                    continuation.yield(.done(.cancelled))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { [engine] _ in
                task.cancel()
                engine.cancel()
            }
        }
    }

    @MainActor
    private func ensureLoaded() async throws {
        let context = contextTokens
        // a reply that was stopped is on its last word, or the model it asked for still loads
        let limit = Date().addingTimeInterval(90)
        while engine.state == .generating || engine.state == .loading, Date() < limit { try await Task.sleep(for: .milliseconds(30)) }
        if engine.loadedPath == model.path, engine.loadedContext == context, engine.state == .ready { return }
        if engine.state == .generating || engine.state == .loading { throw ProviderError("The on-device engine is busy.") }
        if engine.state == .ready || engine.modelInfo != nil { engine.unloadModel() }
        await OnDeviceRuntimes.unloadAll()
        LocalKVState.status = "Loading \(model.name)…"
        ModelActivity.shared.set(.loading, "Loading \(model.name)")
        defer { LocalKVState.status = nil }
        let free = MemoryRoom.free
        try await engine.loadModel(at: model.path, maxContext: context,
                                   useTiered: model.hasTiered,
                                   use2bit: model.has2bit && !model.hasTiered && !model.has4bit,
                                   cacheIOSplit: UserDefaults.standard.object(forKey: "cacheIOSplit") as? Int ?? 1,
                                   verbose: false)
        // the engine publishes .ready on the main queue just after load returns
        for _ in 0..<50 where engine.state == .loading { try await Task.sleep(for: .milliseconds(20)) }
        if case .error(let msg) = engine.state { throw MemoryRoom.short(model, context: context, free: free) ?? ProviderError(msg) }
        LocalKVState.fingerprint = nil
        LocalKVState.ahead = nil
    }

    @MainActor
    private func run(_ request: ChatRequest, _ continuation: AsyncThrowingStream<ChatEvent, Error>.Continuation) async throws {
        await WorkAhead.shared.giveWay()
        await CompanionPictures.shared.giveWay()
        await SongMaker.shared.giveWay()
        try await ensureLoaded()
        let half = request.goesOn ? request.messages.last?.text ?? "" : nil   // a reply to write on
        guard let last = request.messages.last, last.role == .user || last.role == .tool || half != nil else { throw ProviderError("Nothing to answer.") }
        let format = chatFormat(request)
        let context = engine.loadedContext
        let maxTokens = request.maxTokens ?? (format.thinkingOff ? ContextWindow.replyTokens(context) / 2 : ContextWindow.replyTokens(context))

        // Reuse the KV cache when the request only adds user or tool messages to what it holds.
        var newMessages = half == nil ? unread(request.messages, format: format) : nil
        // it may hold that very reply: then the next word is all there is to do
        let holdsHalf = half != nil && engine.canContinue && LocalKVState.ahead == nil && LocalKVState.cut != .thinking
            && LocalKVState.fingerprint == LocalKVState.fingerprint(request.messages, format: format)
        let whole = half.map { format.prompt(Array(request.messages.dropLast())) + (format.startsInsideThink ? format.thinkEnd : "") + $0 } ?? format.prompt(request.messages)
        let closing = LocalKVState.cut == .thinking ? format.thinkEnd : ""

        // What was read while the message was being typed: go on from there when it's still
        // how the message starts, else back to before it.
        var readAhead = ""
        if let a = LocalKVState.ahead {
            LocalKVState.ahead = nil
            let full = newMessages.map { closing + format.continuation($0) } ?? whole
            if engine.canContinue, a.continues == (newMessages != nil), full.hasPrefix(a.text) {
                readAhead = a.text
            } else if a.continues {
                if !(await engine.rewind()) { newMessages = nil }
            }
        }
        LocalKVState.fingerprint = nil

        var events: [ChatEvent] = []
        var count = 0
        var scores: [TokenScore] = []
        var thinking = false
        engine.setScores(HubSettings.showDoubt || request.onScores != nil)
        engine.setLively(request.lively)
        func generate(_ stream: AsyncStream<GenerationToken>) async {
            var splitter = ThinkSplitter(startInside: format.startsInsideThink && half == nil)
            var parser = QwenToolCallParser(tools: request.tools)
            var lastSpeed = Date.distantPast
            for await tok in stream {
                if Task.isCancelled { break }
                if tok.tokensGenerated < 0 { ModelActivity.prefill(tok.text); continue }   // prefill progress
                count = tok.tokensGenerated
                if let s = tok.score { scores.append(s) }
                let clean = tok.text
                    .replacingOccurrences(of: "<|im_end|>", with: "")
                    .replacingOccurrences(of: "<|im_start|>", with: "")
                    .replacingOccurrences(of: "<|endoftext|>", with: "")
                for ev in parser.feed(splitter.feed(clean)) { events.append(ev); continuation.yield(ev) }
                if Date().timeIntervalSince(lastSpeed) > 0.5 {
                    continuation.yield(.speed(tok.tokensPerSecond)); lastSpeed = Date()
                    ModelActivity.generating(thinking: splitter.inThink, tokens: count, tokensPerSecond: tok.tokensPerSecond)
                }
            }
            thinking = splitter.inThink
            for ev in parser.feed(splitter.finish()) + parser.finish() { events.append(ev); continuation.yield(ev) }
            ModelActivity.post(nil)
        }
        ModelActivity.post(.reading, "Reading the conversation")

        if holdsHalf { await generate(engine.generateContinuation(rawText: "", maxTokens: maxTokens)) }
        let done = !events.isEmpty || count > 0 || (holdsHalf && Task.isCancelled)
        if !done, newMessages != nil || !readAhead.isEmpty {
            let full = newMessages.map { closing + format.continuation($0) } ?? whole
            await generate(engine.generateContinuation(rawText: String(full.dropFirst(readAhead.count)), maxTokens: maxTokens))
            if events.isEmpty && count == 0 && !Task.isCancelled {
                // the context window is full: start over from the whole conversation
                newMessages = nil
                readAhead = ""
            }
        }
        if !done, newMessages == nil, readAhead.isEmpty {
            engine.reset()
            await generate(engine.generate(prompt: whole, maxTokens: maxTokens))
            if events.isEmpty && count == 0 && !Task.isCancelled {
                throw ProviderError(engine.failure ?? ContextChoice.full(context))
            }
        }
        continuation.yield(.speed(engine.tokensPerSecond))
        continuation.yield(.usage(Usage(inputTokens: 0, outputTokens: count)))

        // The KV cache now holds the conversation plus this reply.
        var reply = Message(role: .assistant, parts: half.map { [.text($0)] } ?? [])
        for ev in events { Agent.apply(ev, to: &reply, saveImage: { _, _ in nil }) }
        if !scores.isEmpty {
            let answer = half == nil ? DoubtFinder.afterThinking(scores, startsInside: format.startsInsideThink) : scores
            if half == nil, HubSettings.showDoubt { continuation.yield(.doubts(DoubtFinder.find(in: reply.text, tokens: answer))) }
            request.onScores?(answer)
        }
        let calledTools = events.contains { if case .toolCall = $0 { return true }; return false }
        // a stopped reply is kept too, so what comes next doesn't mean reading it all again
        if !Task.isCancelled || !calledTools {
            LocalKVState.fingerprint = LocalKVState.fingerprint((half == nil ? request.messages : Array(request.messages.dropLast())) + [reply], format: format)
            if Task.isCancelled { LocalKVState.cut = thinking ? .thinking : .writing }
        }
        if let chat = request.draws, let used = await engine.expertsUsed() {
            ExpertShelf.shared.wrote(used, in: chat, by: engine.modelInfo?.isQwen4 == true ? "qwen4" : "qwen3.5")
        }
        continuation.yield(.done(Task.isCancelled ? .cancelled
                                 : calledTools ? .toolUse
                                 : (count >= maxTokens ? .maxTokens : .endTurn)))
    }

    /// How this request is written out for the model.
    @MainActor
    func chatFormat(_ request: ChatRequest, typing: Bool = false) -> QwenChatFormat {
        let isQwen4 = engine.modelInfo?.isQwen4 ?? false
        let e = request.reasoning == .off ? "off" : QwenPrompt.normalizedEffort(effort)
        if isQwen4 { flashmoe_set_reasoning_off(e == "off" ? 1 : 0) }
        let room = ContextChoice.documentRoom(engine.loadedContext, tools: !request.tools.isEmpty)
        return QwenChatFormat(style: isQwen4 ? .qwen4 : .qwen35, effort: e, system: request.system,
                              tools: request.tools, userText: { m in
                                  // passages are looked up once the question is whole; they follow it
                                  if typing, m.id == request.messages.last?.id { return m.text }
                                  let i = request.messages.firstIndex { $0.id == m.id } ?? request.messages.endIndex
                                  return BookShelf.text(m, after: request.messages[..<i], room: room)
                              })
    }

    /// The messages the engine hasn't read, when it holds the rest of this conversation.
    @MainActor
    private func unread(_ messages: [Message], format: QwenChatFormat) -> [Message]? {
        let fp = LocalKVState.fingerprint(messages, format: format)
        guard engine.canContinue, let held = LocalKVState.fingerprint,
              let read = HeldChat.read(held, cut: LocalKVState.cut != nil, now: fp) else { return nil }
        let added = Array(messages.suffix(fp.count - read))
        return added.contains(where: { $0.role == .assistant }) ? nil : added
    }

    /// Reads a message that's still being typed (the request's last one), a few words at a
    /// time, so its answer can start sooner. Loads the model first if it has to.
    @MainActor
    func readAhead(_ request: ChatRequest) async {
        guard (try? await ensureLoaded()) != nil, !Task.isCancelled else { ModelActivity.post(nil); return }
        ModelActivity.post(nil)
        let format = chatFormat(request, typing: true)
        let new = unread(request.messages, format: format)
        guard let o = format.opening(new ?? request.messages, continuing: new != nil) else { return }
        let start = (new != nil && LocalKVState.cut == .thinking ? format.thinkEnd : "") + o.head
        let words = ReadAheadText.settled(o.typed)
        var have = ""
        if let a = LocalKVState.ahead {
            if engine.canContinue, a.continues == (new != nil), (start + words).hasPrefix(a.text) {
                have = a.text
            } else {
                // something already read was changed
                LocalKVState.ahead = nil
                if a.continues, !(await engine.rewind()) { LocalKVState.fingerprint = nil; return }
            }
        }
        // everything before the typed text in one go (its saved start is reused), then the words
        var steps: [String] = []
        if have.count < start.count {
            steps = [String(start.dropFirst(have.count))] + ReadAheadText.pieces(words).map(String.init)
        } else {
            steps = ReadAheadText.pieces(words.dropFirst(have.count - start.count)).map(String.init)
        }
        for s in steps where !s.isEmpty {
            if Task.isCancelled || WorkAhead.shared.shouldStop { return }
            if have.isEmpty {
                if new != nil { guard await engine.mark() else { return } } else { LocalKVState.fingerprint = nil }
            }
            guard await engine.read(s, fresh: have.isEmpty && new == nil) else {
                // cancelled, or no room: whatever was held is gone or behind the mark
                LocalKVState.ahead = nil
                let kept = new == nil ? false : await engine.rewind()
                if !kept { LocalKVState.fingerprint = nil; engine.reset() }
                return
            }
            have += s
            LocalKVState.ahead = .init(continues: new != nil, text: have)
        }
    }

    /// User text with attachments as text (the engine reads text only): text files
    /// inline, PDFs, photos and recordings as their extracted text (AttachmentText).
    static func userText(_ m: Message) -> String {
        var s = m.text
        for a in m.attachments {
            s += (s.isEmpty ? "" : "\n\n") + AttachmentText.inline(a)
        }
        return s
    }
}
