/*
 * ForgeProvider.swift — Qwen4 35B on ANEMLL Forge's engine (ForgeEngine) as a chat provider:
 * the GPU and the Neural Engine share the work, and a small model beside it guesses the next
 * words. The chat is written out in Qwen4's own format, as for the Flash-MoE engine; the
 * engine itself keeps what it has read of a chat.
 */

import Foundation
import os
import HubKit
import Forge

final class ForgeProvider: ChatProvider, GoesOnWriting, @unchecked Sendable {
    let model: LocalModel
    let engine: FlashMoEEngine
    let effort: String
    /// Prompt and reply.
    let contextTokens: Int

    init(model: LocalModel, engine: FlashMoEEngine, effort: String) {
        self.model = model; self.engine = engine; self.effort = effort
        contextTokens = ContextChoice.tokens(model)
    }

    func canGoOn(_ request: ChatRequest) -> Bool { true }

    /// The reply before this one: one model can't write two at a time.
    private static let last = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)

    func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let before = Self.last.withLock { $0 }
            // on the slow cores the engine waits twice as long for the graphics chip
            let task = Task(priority: .high) {
                await WorkAhead.shared.giveWay()
                await before?.value
                do {
                    try Task.checkCancellation()
                    try await self.run(request, continuation)
                    continuation.finish()
                } catch is CancellationError {
                    continuation.yield(.done(.cancelled))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            Self.last.withLock { $0 = task }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Loads the model for a message that's still being typed. It reads so quickly that
    /// reading ahead would win nothing.
    func readAhead(_ request: ChatRequest) async {
        try? await load()
        ModelActivity.post(nil)
    }

    private func load() async throws {
        await OnDeviceRuntimes.unloadAll(except: .forge, engine: engine)
        try Task.checkCancellation()
        let name = model.name
        await ModelActivity.shared.set(.loading, "Loading \(name)")
        let free = MemoryRoom.free
        do {
            try await ForgeRunner.shared.load(URL(fileURLWithPath: model.path), contextTokens: contextTokens) { stage in
                switch stage {
                case .preparing(let n, let all):
                    ModelActivity.post(.loading, "Preparing \(name), \(n) of \(all)", progress: Double(n) / Double(max(1, all)))
                case .loading(let share):
                    if let share { ModelActivity.loaded(share) }
                }
            }
        } catch let e as CancellationError {
            throw e
        } catch {
            throw MemoryRoom.short(model, context: contextTokens, free: free) ?? ProviderError(error.localizedDescription)
        }
    }

    /// Gathers a reply from the engine's pieces, which come one after the other.
    private final class Reply: @unchecked Sendable {
        private let to: AsyncThrowingStream<ChatEvent, Error>.Continuation
        private var splitter: ThinkSplitter
        private var parser: QwenToolCallParser
        private var lastSpeed = Date.distantPast
        private(set) var calledTools = false

        init(_ to: AsyncThrowingStream<ChatEvent, Error>.Continuation, thinks: Bool, tools: [ToolSpec]) {
            self.to = to
            splitter = ThinkSplitter(startInside: thinks)
            parser = QwenToolCallParser(tools: tools)
        }

        func add(_ text: String, _ perSecond: Double, _ written: Int) {
            pass(parser.feed(splitter.feed(text)))
            if perSecond > 0, Date().timeIntervalSince(lastSpeed) > 0.5 {
                lastSpeed = Date()
                to.yield(.speed(perSecond))
            }
            ModelActivity.generating(thinking: splitter.inThink, tokens: written, tokensPerSecond: perSecond)
        }

        func finish() {
            pass(parser.feed(splitter.finish()))
            pass(parser.finish())
        }

        private func pass(_ events: [ChatEvent]) {
            for e in events {
                if case .toolCall = e { calledTools = true }
                to.yield(e)
            }
        }
    }

    /// The last prompt answered.
    private static let asked = OSAllocatedUnfairLock<Int?>(initialState: nil)

    private func run(_ request: ChatRequest, _ continuation: AsyncThrowingStream<ChatEvent, Error>.Continuation) async throws {
        defer { ModelActivity.post(nil) }
        guard let last = request.messages.last, last.role == .user || last.role == .tool || request.goesOn else { throw ProviderError("Nothing to answer.") }
        try await load()

        // a reply that was cut off is written on from where it stopped
        let half = request.goesOn ? last.text : nil
        let shown = pictures(request)
        let format = written(request, showing: Set(shown.map(\.id)))
        let prompt: String
        if let half {
            prompt = format.prompt(Array(request.messages.dropLast())) + (format.startsInsideThink ? format.thinkEnd : "") + half
        } else {
            prompt = format.prompt(request.messages)
        }
        let room = ContextWindow.replyTokens(contextTokens)
        let most = request.maxTokens ?? (format.thinkingOff ? room / 2 : room)
        // Always the likeliest word would be a little quicker, but Qwen goes round in circles that way.
        // Asked the very same again, something else is wanted.
        let again = Self.asked.withLock { old in defer { old = prompt.hashValue }; return old == prompt.hashValue }
        let temperature = request.temperature ?? (request.lively || again ? 0.8 : 0.6)

        ModelActivity.post(.reading, "Reading the conversation")
        let reply = Reply(continuation, thinks: format.startsInsideThink && half == nil, tools: request.tools)
        let done: ForgeResult
        do {
            done = try await ForgeRunner.shared.generate(
                prompt, images: shown.compactMap { AttachmentStore.data($0) }, maxTokens: most, opening: half == nil ? format.generationPrompt : nil,
                temperature: temperature, countsExperts: request.draws != nil,
                reading: { ModelActivity.prefill("\($0)/\($1)") },
                piece: { reply.add($0, $1, $2) })
        } catch ForgeError.tooLong {
            throw ProviderError(ContextChoice.full(contextTokens))
        }
        reply.finish()

        if let chat = request.draws, let used = ExpertUse(layers: ForgeResult.expertLayers, experts: ForgeResult.expertsPerLayer,
                                                          words: done.countedWords, counts: done.expertCounts) {
            await ExpertShelf.shared.wrote(used, in: chat, by: "qwen4")
        }

        let cancelled = Task.isCancelled
        if done.tokensPerSecond > 0 { continuation.yield(.speed(done.tokensPerSecond)) }
        continuation.yield(.usage(Usage(inputTokens: done.promptTokens, outputTokens: done.written)))
        if !cancelled, done.written >= 16 {
            let estimate = ModelFit.tokensPerSecond(model.spec, on: DeviceProfile.current)
            ModelSpeeds.record(model.key, runtime: .forge, tps: done.tokensPerSecond, estimate: estimate)
        }
        continuation.yield(.done(cancelled ? .cancelled : reply.calledTools ? .toolUse : done.full || done.circled || done.written >= most ? .maxTokens : .endTurn))
    }

    /// The pictures the model is shown: the newest few of the chat, in its order.
    private func pictures(_ request: ChatRequest) -> [Attachment] {
        guard model.takesImages else { return [] }
        let all = request.messages.filter { $0.role == .user }.flatMap(\.attachments).filter { $0.kind == .image }
        return Array(all.filter { FileManager.default.fileExists(atPath: AttachmentStore.url($0).path) }.suffix(4))
    }

    /// How this request is written out for the model.
    private func written(_ request: ChatRequest, showing shown: Set<Attachment.ID>) -> QwenChatFormat {
        let e = request.reasoning == .off ? "off" : QwenPrompt.normalizedEffort(effort)
        let room = ContextChoice.documentRoom(contextTokens, tools: !request.tools.isEmpty)
        return QwenChatFormat(style: .qwen4, effort: e, system: request.system, tools: request.tools, userText: { m in
            let i = request.messages.firstIndex { $0.id == m.id } ?? request.messages.endIndex
            let text = BookShelf.text(m, after: request.messages[..<i], room: room, skip: { shown.contains($0.id) })
                .replacingOccurrences(of: ForgeRunner.imageMark, with: "")
            let marks = m.attachments.filter { shown.contains($0.id) }.map { _ in ForgeRunner.imageMark }.joined()
            return marks + text
        })
    }
}
