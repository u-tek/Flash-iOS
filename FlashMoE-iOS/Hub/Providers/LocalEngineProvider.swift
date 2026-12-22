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
    static var fingerprint: [String]?
    static var status: String?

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

final class LocalEngineProvider: ChatProvider, @unchecked Sendable {
    /// KV cache positions (prompt + reply). Tool definitions alone take ~2.5K tokens.
    static let contextTokens = 8192

    let engine: FlashMoEEngine
    let model: LocalModel
    let effort: String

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
        if engine.loadedPath == model.path, engine.state == .ready { return }
        if engine.state == .generating || engine.state == .loading { throw ProviderError("The on-device engine is busy.") }
        if engine.state == .ready || engine.modelInfo != nil { engine.unloadModel() }
        await OnDeviceRuntimes.unloadAll()
        LocalKVState.status = "Loading \(model.name)…"
        ModelActivity.shared.set(.loading, "Loading \(model.name)")
        defer { LocalKVState.status = nil }
        try await engine.loadModel(at: model.path, maxContext: Self.contextTokens,
                                   useTiered: model.hasTiered,
                                   use2bit: model.has2bit && !model.hasTiered && !model.has4bit,
                                   cacheIOSplit: UserDefaults.standard.object(forKey: "cacheIOSplit") as? Int ?? 1,
                                   verbose: false)
        // the engine publishes .ready on the main queue just after load returns
        for _ in 0..<50 where engine.state == .loading { try await Task.sleep(for: .milliseconds(20)) }
        if case .error(let msg) = engine.state { throw ProviderError(msg) }
        LocalKVState.fingerprint = nil
    }

    @MainActor
    private func run(_ request: ChatRequest, _ continuation: AsyncThrowingStream<ChatEvent, Error>.Continuation) async throws {
        try await ensureLoaded()
        guard let last = request.messages.last, last.role == .user || last.role == .tool else { throw ProviderError("Nothing to answer.") }
        let isQwen4 = engine.modelInfo?.isQwen4 ?? false
        let e = QwenPrompt.normalizedEffort(effort)
        if isQwen4 { flashmoe_set_reasoning_off(e == "off" ? 1 : 0) }
        let format = QwenChatFormat(style: isQwen4 ? .qwen4 : .qwen35, effort: e, system: request.system,
                                    tools: request.tools, userText: { Self.userText($0) })
        let maxTokens = request.maxTokens ?? (e != "off" ? 2048 : 1024)

        // Reuse the KV cache when the request only adds user or tool messages to what it holds.
        let fp = LocalKVState.fingerprint(request.messages, format: format)
        var newMessages: [Message]?
        if engine.canContinue, let held = LocalKVState.fingerprint, fp.count > held.count, Array(fp.prefix(held.count)) == held {
            let added = Array(request.messages.suffix(fp.count - held.count))
            if !added.contains(where: { $0.role == .assistant }) { newMessages = added }
        }
        LocalKVState.fingerprint = nil

        var events: [ChatEvent] = []
        var count = 0
        var scores: [TokenScore] = []
        engine.setScores(HubSettings.showDoubt)
        func generate(_ stream: AsyncStream<GenerationToken>) async {
            var splitter = ThinkSplitter(startInside: format.startsInsideThink)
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
            for ev in parser.feed(splitter.finish()) + parser.finish() { events.append(ev); continuation.yield(ev) }
            ModelActivity.post(nil)
        }
        ModelActivity.post(.reading, "Reading the conversation")

        if let added = newMessages {
            await generate(engine.generateContinuation(rawText: format.continuation(added), maxTokens: maxTokens))
            if events.isEmpty && count == 0 && !Task.isCancelled {
                // the context window is full: start over from the whole conversation
                newMessages = nil
            }
        }
        if newMessages == nil {
            engine.reset()
            await generate(engine.generate(prompt: format.prompt(request.messages), maxTokens: maxTokens))
            if events.isEmpty && count == 0 && !Task.isCancelled {
                throw ProviderError("This chat no longer fits the on-device model's \(Self.contextTokens)-token context. Start a new chat\(request.tools.isEmpty ? "" : ", or turn tools off for it to save room").")
            }
        }
        continuation.yield(.speed(engine.tokensPerSecond))
        continuation.yield(.usage(Usage(inputTokens: 0, outputTokens: count)))

        // The KV cache now holds the conversation plus this reply.
        var reply = Message(role: .assistant, parts: [])
        for ev in events { Agent.apply(ev, to: &reply, saveImage: { _, _ in nil }) }
        if !scores.isEmpty {
            let answer = DoubtFinder.afterThinking(scores, startsInside: format.startsInsideThink)
            continuation.yield(.doubts(DoubtFinder.find(in: reply.text, tokens: answer)))
        }
        if !Task.isCancelled { LocalKVState.fingerprint = LocalKVState.fingerprint(request.messages + [reply], format: format) }
        let calledTools = events.contains { if case .toolCall = $0 { return true }; return false }
        continuation.yield(.done(Task.isCancelled ? .cancelled
                                 : calledTools ? .toolUse
                                 : (count >= maxTokens ? .maxTokens : .endTurn)))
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
