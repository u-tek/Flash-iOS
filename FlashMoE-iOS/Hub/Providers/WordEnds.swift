/*
 * WordEnds.swift — the model writes on from one piece of a word until the word is over, so the
 * panel over a tapped word (WordPanel) can show whole words. Only a model that's loaded does
 * it. The own engine holds the chat afterwards as it did before; GGUF and MLX models go back to
 * that word, and read the rest of the reply again with the next question.
 */

import Foundation
import os
import HubKit
import LocalEngines

protocol EndsWords: Sendable {
    /// The reply that's there is in its view: begun like the word in it, it would come to that one again.
    var seesReply: Bool { get }
    /// `before`: what stands in the reply up to there. `request`: what the reply was the answer
    /// to. Nil when the word didn't end, or the model isn't there for it.
    func wordEnd(_ piece: String, after before: String, _ request: ChatRequest) async -> String?
}

extension LocalModelProvider: EndsWords {
    var seesReply: Bool { false }

    /// The chat up to there is mostly read already: both engines go on from what they hold.
    func wordEnd(_ piece: String, after before: String, _ request: ChatRequest) async -> String? {
        let letters = request.messages.reduce((request.system?.count ?? 0) + before.count) { $0 + $1.text.count }
        let photos = model.takesImages && request.messages.contains { $0.attachments.contains { $0.kind == .image } }
        guard letters < 16_000, !photos else { return nil }
        let thinking = request.reasoning != .off
        var options = LocalOptions(maxTokens: 8, temperature: 0, contextTokens: contextTokens, thinking: thinking)
        options.goesOn = before + piece
        let tools = request.tools.isEmpty ? nil : request.tools.map(Self.toolSpec)
        let more = OSAllocatedUnfairLock(initialState: (text: "", tokens: -1))   // -1: it never came to its end
        let take: @Sendable (LocalEvent) -> Void = { ev in
            switch ev {
            case .text(let s): more.withLock { $0.text += s }
            case .stats(_, let n, _): more.withLock { $0.tokens = n }
            default: break
            }
        }
        do {
            switch model.engine {
            case .mlx:
                guard await MLXRunner.shared.loadedPath == URL(fileURLWithPath: model.path).path else { return nil }
                if Self.templateOpensThink(model.path, thinking: thinking) { options.goesOn = "\n</think>\n\n" + options.goesOn }
                try await MLXRunner.shared.generate(localMessages(request), tools: tools, options: options, onEvent: take)
            case .gguf:
                guard let file = model.mainFile, await LlamaRunner.shared.loadedPath == (model.path as NSString).appendingPathComponent(file) else { return nil }
                try await LlamaRunner.shared.generate(localMessages(request), tools: tools, options: options, onEvent: take)
            case .flashMoE, .forge:
                return nil
            }
        } catch { return nil }
        guard !Task.isCancelled else { return nil }
        let said = more.withLock { $0 }
        return WordEnd.whole(piece, then: said.text, over: said.tokens >= 0 && said.tokens < options.maxTokens)
    }
}

extension LocalEngineProvider: EndsWords {
    var seesReply: Bool { true }

    /// This engine can't go back into the middle of what it has read, only to a mark. So it reads
    /// the last words before the piece once more after everything it holds, as a reply of its own,
    /// writes the word and goes back: the next question still finds the chat read.
    @MainActor
    func wordEnd(_ piece: String, after before: String, _ request: ChatRequest) async -> String? {
        guard engine.loadedPath == model.path, engine.state == .ready, engine.canContinue, LocalKVState.ahead == nil else { return nil }
        let format = chatFormat(request)
        // from the start of a word on
        var near = String(before.suffix(240))
        if near.count < before.count, let gap = near.firstIndex(where: \.isWhitespace) { near = String(near[near.index(after: gap)...]) }
        var text = LocalKVState.cut == .thinking ? format.thinkEnd : ""
        text += format.continuation([])
        if format.startsInsideThink { text += format.thinkEnd }
        text += near + piece
        guard await engine.mark() else { return nil }
        engine.setScores(false)
        engine.setLively(false)
        var more = "", whole: String?, over = false
        for await t in engine.generateContinuation(rawText: text, maxTokens: 8, aside: true) where t.tokensGenerated >= 0 {
            if t.text.hasPrefix("<|") { over = true; break }
            more += t.text
            whole = WordEnd.whole(piece, then: more)
            if whole != nil { break }
        }
        engine.cancel()
        if !(await engine.rewind()) { LocalKVState.fingerprint = nil }
        return whole ?? (over ? WordEnd.whole(piece, then: more, over: true) : nil)
    }
}
