/*
 * LocalEngineProvider.swift — the on-device Flash-MoE engine (Qwen3.5 / Qwen4) as a
 * chat provider. Loads the chosen model if needed and reuses the KV cache when a
 * chat simply continues (same history plus one new user message).
 */

import Foundation
import HubKit

@MainActor
enum LocalKVState {
    /// Fingerprint of the conversation currently held in the engine's KV cache.
    static var fingerprint: [String]?
    static var status: String?

    static func fingerprint(_ messages: [Message], system: String?) -> [String] {
        ["S:" + (system ?? "")] + messages.map { "\($0.role.rawValue):\($0.text)" }
    }
}

final class LocalEngineProvider: ChatProvider, @unchecked Sendable {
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
        LocalKVState.status = "Loading \(model.name)…"
        defer { LocalKVState.status = nil }
        try await engine.loadModel(at: model.path, maxContext: 4096,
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
        guard let last = request.messages.last, last.role == .user else { throw ProviderError("Nothing to answer.") }
        if !last.attachments.isEmpty && last.text.isEmpty {
            throw ProviderError("The on-device model reads text only. Pick a cloud vision model for images and files.")
        }
        let isQwen4 = engine.modelInfo?.isQwen4 ?? false
        let e = QwenPrompt.normalizedEffort(effort)
        if isQwen4 { flashmoe_set_reasoning_off(e == "off" ? 1 : 0) }

        let history = Array(request.messages.dropLast())
        let canContinue = engine.canContinue &&
            LocalKVState.fingerprint == LocalKVState.fingerprint(history, system: request.system)
        let maxTokens = request.maxTokens ?? (isQwen4 && e != "off" ? 2048 : 1024)

        let stream: AsyncStream<GenerationToken>
        if canContinue {
            stream = engine.generateContinuation(userMessage: Self.userText(last), maxTokens: maxTokens)
        } else {
            engine.reset()
            stream = engine.generate(prompt: prompt(request, isQwen4: isQwen4, effort: e), maxTokens: maxTokens)
        }

        var splitter = ThinkSplitter(startInside: isQwen4 && e != "off")
        var produced = ""
        var count = 0
        var lastSpeed = Date.distantPast
        for await tok in stream {
            if Task.isCancelled { break }
            if tok.tokensGenerated < 0 { continue }   // prefill progress
            count = tok.tokensGenerated
            let clean = tok.text
                .replacingOccurrences(of: "<|im_end|>", with: "")
                .replacingOccurrences(of: "<|im_start|>", with: "")
                .replacingOccurrences(of: "<|endoftext|>", with: "")
            produced += clean
            for ev in splitter.feed(clean) { continuation.yield(ev) }
            if Date().timeIntervalSince(lastSpeed) > 0.5 {
                continuation.yield(.speed(tok.tokensPerSecond)); lastSpeed = Date()
            }
        }
        for ev in splitter.finish() { continuation.yield(ev) }
        continuation.yield(.speed(engine.tokensPerSecond))
        continuation.yield(.usage(Usage(inputTokens: 0, outputTokens: count)))

        // The KV cache now holds history + this user turn + the reply.
        var reply = Message(role: .assistant, parts: [])
        var s2 = ThinkSplitter(startInside: isQwen4 && e != "off")
        for ev in s2.feed(produced) + s2.finish() { Agent.apply(ev, to: &reply, saveImage: { _, _ in nil }) }
        LocalKVState.fingerprint = Task.isCancelled ? nil
            : LocalKVState.fingerprint(request.messages + [reply], system: request.system)
        continuation.yield(.done(Task.isCancelled ? .cancelled : (count >= maxTokens ? .maxTokens : .endTurn)))
    }

    /// User text, with text attachments inlined (the engine reads text only).
    static func userText(_ m: Message) -> String {
        var s = m.text
        for a in m.attachments where a.kind == .text {
            if let d = AttachmentStore.data(a) {
                s += "\n\nAttached file \(a.displayName):\n```\n\(String(decoding: d.prefix(60_000), as: UTF8.self))\n```"
            }
        }
        return s
    }

    private func prompt(_ request: ChatRequest, isQwen4: Bool, effort: String) -> String {
        let turns: [(isUser: Bool, text: String)] = request.messages.compactMap { m in
            switch m.role {
            case .user: return (true, Self.userText(m))
            case .assistant:
                // Qwen4's template keeps past reasoning; Qwen3.5's drops it.
                let r = m.reasoning
                return (false, (!isQwen4 || r.isEmpty) ? m.text : "<think>\(r)</think>\(m.text)")
            default: return nil
            }
        }
        if isQwen4 {
            var p = QwenPrompt.qwen4(history: turns, effort: effort)
            if let s = request.system, !s.isEmpty {
                p = p.replacingOccurrences(of: "<|im_end|>\n", with: "\n\(s)<|im_end|>\n", options: [], range: p.range(of: "<|im_end|>\n"))
            }
            return p
        }
        var p = "<|im_start|>system\n\((request.system ?? "").isEmpty ? "You are a helpful assistant." : request.system!)<|im_end|>\n"
        for t in turns {
            p += "<|im_start|>\(t.isUser ? "user" : "assistant")\n\(t.text)<|im_end|>\n"
        }
        return p + "<|im_start|>assistant\n"
    }
}
