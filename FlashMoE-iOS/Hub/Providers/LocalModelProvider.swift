/*
 * LocalModelProvider.swift — MLX and GGUF models downloaded from Hugging Face,
 * as chat providers (the Flash-MoE engine has its own, LocalEngineProvider).
 *
 * Only one on-device model is held in memory at a time: starting one of these
 * unloads the Flash-MoE engine and the other runner first. MLX and GGUF models get
 * the chat's tools (when the model's template supports them) and, for vision models,
 * its images (MLX vision models, and GGUF models with a vision file); others get text.
 * Each reply's decoding speed is recorded for the model's badge (ModelSpeeds).
 */

import Foundation
import os
import HubKit
import LocalEngines
import ComfyEngine
import Forge

@MainActor
enum OnDeviceRuntimes {
    /// Frees whatever the MLX and llama.cpp runners hold.
    static func unloadAll() async {
        await LivelyVoice.shared.giveWay()
        await WorkAhead.shared.giveWay()
        await CompanionPictures.shared.giveWay()
        await SongMaker.shared.giveWay()
        LocalDiffusion.shared.unload()
        EngineModels.shared.unloadAll()   // Z-Image / MOSS-Image
        await ForgeRunner.shared.unload()
        await MLXRunner.shared.unload()
        await LlamaRunner.shared.unload()
        await LlamaRunner.reader.unload()
    }

    /// Frees everything, Flash-MoE included (before loading another model).
    static func unloadAll(except keep: ModelRuntime, engine: FlashMoEEngine) async {
        await LivelyVoice.shared.giveWay()
        await WorkAhead.shared.giveWay()
        await CompanionPictures.shared.giveWay()
        await SongMaker.shared.giveWay()
        LocalDiffusion.shared.unload()   // an image model and a language model won't both fit
        EngineModels.shared.unloadAll()
        if keep != .flashMoE, engine.state == .ready || engine.modelInfo != nil { engine.unloadModel() }
        if keep != .forge { await ForgeRunner.shared.unload() }
        if keep != .mlx { await MLXRunner.shared.unload() }
        if keep != .gguf { await LlamaRunner.shared.unload() }
        await LlamaRunner.reader.unload()
    }
}

final class LocalModelProvider: ChatProvider, GoesOnWriting, @unchecked Sendable {
    let model: LocalModel
    let engine: FlashMoEEngine
    /// KV cache positions (prompt + reply).
    let contextTokens: Int

    init(model: LocalModel, engine: FlashMoEEngine) {
        self.model = model; self.engine = engine
        contextTokens = ContextChoice.tokens(model)
    }

    func canGoOn(_ request: ChatRequest) -> Bool { supportsTools }
    var supportsTools: Bool { model.engine == .mlx || model.engine == .gguf }

    /// The reply before this one. A stopped one still has a token to finish, and one model
    /// can't write two at a time.
    private static let last = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)

    func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let before = Self.last.withLock { $0 }
            let task = Task {
                await WorkAhead.shared.giveWay()   // what's before it may be work done ahead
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

    /// Collects a reply's events from the runner's callback.
    private final class Collector: @unchecked Sendable {
        let continuation: AsyncThrowingStream<ChatEvent, Error>.Continuation
        var splitter = ThinkSplitter()
        var calledTools = false
        var generated = 0
        var prompt = 0
        var tps = 0.0
        var lastSpeed = Date.distantPast
        var chunks = 0
        /// The visible reply so far, and every token's certainty (at the end).
        var reply = ""
        var scores: [TokenScore] = []
        var startedInThink = false
        var onScores: (@Sendable ([TokenScore]) -> Void)?
        private var thinks = false
        /// The tool call being written, and how much of it was passed on.
        private var held = "", passed = 0
        /// When the first words came: loading and reading aren't writing.
        private var began: Date?
        private let counts: Bool

        init(_ c: AsyncThrowingStream<ChatEvent, Error>.Continuation, counts: Bool) { continuation = c; self.counts = counts }

        func handle(_ ev: LocalEvent) {
            switch ev {
            case .text(let s):
                thinks = false
                held = ""; passed = 0
                for e in splitter.feed(s) { pass(e) }
                counted()
            case .reasoning(let s):
                thinks = true
                continuation.yield(.reasoning(s))
                counted()
            case .progress(let n, let perSecond):
                if perSecond > 0 { continuation.yield(.speed(perSecond)) }
                ModelActivity.generating(thinking: thinks || splitter.inThink, tokens: n, tokensPerSecond: perSecond)
            case .toolCall(let c):
                calledTools = true
                held = ""; passed = 0
                continuation.yield(.toolCall(ToolCall(id: c.id ?? "call_\(UUID().uuidString.prefix(8))", name: c.name, argumentsJSON: c.argumentsJSON)))
            case .held(let s):
                held += s
                guard held.utf8.count - passed >= 80 else { return }
                passed = held.utf8.count
                continuation.yield(.toolDraft(name: "", json: held))
            case .stats(let p, let g, let t):
                prompt = p; generated = g; tps = t
            case .scores(let list):
                scores = list.map { s in TokenScore(s.text, s.probability, rivals: s.rivals.map { .init($0.text, $0.probability) }) }
            }
        }

        /// For the engine that doesn't count its tokens while writing: about one a piece.
        private func counted() {
            guard counts else { return }
            chunks += 1
            let first = began ?? Date()
            began = first
            let secs = Date().timeIntervalSince(first)
            guard Date().timeIntervalSince(lastSpeed) > 0.5 else { return }
            lastSpeed = Date()
            let perSecond = chunks > 1 && secs > 0 ? Double(chunks - 1) / secs : 0
            if perSecond > 0 { continuation.yield(.speed(perSecond)) }
            ModelActivity.generating(thinking: thinks || splitter.inThink, tokens: chunks, tokensPerSecond: perSecond)
        }

        private func pass(_ e: ChatEvent) {
            reply.collect(e)
            continuation.yield(e)
        }

        func finish() {
            for e in splitter.finish() { pass(e) }
            guard !scores.isEmpty else { return }
            let answer = DoubtFinder.afterThinking(scores, startsInside: startedInThink)
            if HubSettings.showDoubt { continuation.yield(.doubts(DoubtFinder.find(in: reply, tokens: answer))) }
            onScores?(answer)
        }
    }

    /// Whether the model's chat template starts the reply inside a think block
    /// (Qwen3.5 and later write "<think>\n" into the prompt), so the reply's first
    /// words are its reasoning even though no opening tag arrives. With thinking off, only
    /// templates that can't switch it off still do.
    static func templateOpensThink(_ folder: String, thinking: Bool) -> Bool {
        let dir = URL(fileURLWithPath: folder)
        var template = (try? String(contentsOf: dir.appendingPathComponent("chat_template.jinja"), encoding: .utf8)) ?? ""
        if template.isEmpty, let d = try? Data(contentsOf: dir.appendingPathComponent("tokenizer_config.json")),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            template = j["chat_template"] as? String ?? ""
        }
        return template.contains("'<think>\\n'") && (thinking || !template.contains("enable_thinking"))
    }

    private func run(_ request: ChatRequest, _ continuation: AsyncThrowingStream<ChatEvent, Error>.Continuation) async throws {
        await OnDeviceRuntimes.unloadAll(except: model.engine, engine: engine)
        // a reply that was cut off is given back as the start of the new one
        var asked = request
        let half = request.goesOn ? asked.messages.popLast()?.text ?? "" : ""
        let messages = localMessages(asked)
        let maxTokens = request.maxTokens ?? ContextWindow.replyTokens(contextTokens)
        let thinking = request.reasoning != .off
        var options = LocalOptions(maxTokens: maxTokens, temperature: request.temperature.map { Float($0) },
                                   contextTokens: contextTokens, scores: HubSettings.showDoubt || request.onScores != nil, thinking: thinking)
        options.lively = request.lively
        options.goesOn = half
        options.steering = MoodFiles.steering(request.mood, model)
        let collector = Collector(continuation, counts: model.engine != .gguf)
        collector.onScores = request.onScores
        if model.engine == .mlx {
            collector.startedInThink = half.isEmpty && Self.templateOpensThink(model.path, thinking: thinking)
            if !half.isEmpty, Self.templateOpensThink(model.path, thinking: thinking) { options.goesOn = "\n</think>\n\n" + half }
            collector.splitter = ThinkSplitter(startInside: collector.startedInThink)
        }

        await ModelActivity.shared.set(.loading, "Loading \(model.name)")
        defer { ModelActivity.post(nil) }
        switch model.engine {
        case .mlx:
            let free = MemoryRoom.free
            // it reads the weights into memory: when they and the chat alone are too much, it would only crash
            if await MLXRunner.shared.loadedPath != URL(fileURLWithPath: model.path).path,
               let e = MemoryRoom.short(model, context: contextTokens, free: free, surely: true) { throw e }
            do { try await MLXRunner.shared.load(URL(fileURLWithPath: model.path)) }
            catch { throw MemoryRoom.short(model, context: contextTokens, free: free) ?? error }
            ModelActivity.post(.reading, "Reading the conversation")
            let tools = request.tools.isEmpty ? nil : request.tools.map(Self.toolSpec)
            try await MLXRunner.shared.generate(messages, tools: tools, options: options) { collector.handle($0) }
        case .gguf:
            guard let file = model.mainFile else { throw ProviderError("This GGUF download has no model file.") }
            let vision = model.visionFile.map { (model.path as NSString).appendingPathComponent($0) }
            let path = (model.path as NSString).appendingPathComponent(file)
            let free = await LlamaRunner.shared.loadedPath == nil ? MemoryRoom.free : nil
            do {
                try await LlamaRunner.shared.load(path, contextTokens: contextTokens, vision: vision,
                                                  helper: SpeedHelpers.path(for: model), settings: LoopChoice.settings(model))
            } catch { throw free.flatMap { MemoryRoom.short(model, context: contextTokens, free: $0) } ?? error }
            ModelActivity.post(.reading, "Reading the conversation")
            let tools = request.tools.isEmpty ? nil : request.tools.map(Self.toolSpec)
            try await LlamaRunner.shared.generate(messages, tools: tools, options: options) { collector.handle($0) }
        case .flashMoE, .forge:
            throw ProviderError("This model runs on an engine of its own.")
        }
        collector.finish()

        let cancelled = Task.isCancelled
        if collector.tps > 0 { continuation.yield(.speed(collector.tps)) }
        continuation.yield(.usage(Usage(inputTokens: collector.prompt, outputTokens: collector.generated)))
        if !cancelled, collector.generated >= 16 {
            let estimate = ModelFit.tokensPerSecond(model.spec, on: DeviceProfile.current)
            ModelSpeeds.record(model.speedKey, runtime: model.engine, tps: collector.tps, estimate: estimate)
        }
        continuation.yield(.done(cancelled ? .cancelled
                                 : collector.calledTools ? .toolUse
                                 : collector.generated >= maxTokens ? .maxTokens : .endTurn))
    }

    /// Gets ready for a message that's still being typed (the request's last one): loads the
    /// model, and has it read what won't change when the message is finished.
    func readAhead(_ request: ChatRequest) async {
        await OnDeviceRuntimes.unloadAll(except: model.engine, engine: engine)
        await ModelActivity.shared.set(.loading, "Loading \(model.name)")
        defer { ModelActivity.post(nil) }
        let tools = request.tools.isEmpty ? nil : request.tools.map(Self.toolSpec)
        var options = LocalOptions(maxTokens: 0, contextTokens: contextTokens, thinking: request.reasoning != .off)   // 0: only reads
        options.steering = MoodFiles.steering(request.mood, model)   // what's kept was written in it
        switch model.engine {
        case .mlx:
            try? await MLXRunner.shared.load(URL(fileURLWithPath: model.path))
            ModelActivity.post(nil)
            guard !Task.isCancelled else { return }
            try? await MLXRunner.shared.generate(localMessages(request), tools: tools, options: options) { _ in }
        case .gguf:
            guard let file = model.mainFile else { return }
            let vision = model.visionFile.map { (model.path as NSString).appendingPathComponent($0) }
            try? await LlamaRunner.shared.load((model.path as NSString).appendingPathComponent(file), contextTokens: contextTokens,
                                               vision: vision, helper: SpeedHelpers.path(for: model), settings: LoopChoice.settings(model))
            ModelActivity.post(nil)
            guard !Task.isCancelled else { return }
            var messages = localMessages(request)
            // models that can drop the end of what they've read take in the words so far too
            if await LlamaRunner.shared.canTakeBack, let last = messages.last, last.images.isEmpty {
                messages[messages.count - 1].content = String(ReadAheadText.settled(last.content))
            }
            try? await LlamaRunner.shared.generate(messages, tools: tools, options: options) { _ in }
        case .flashMoE, .forge:
            break
        }
    }

    func localMessages(_ request: ChatRequest) -> [LocalMessage] {
        var out: [LocalMessage] = []
        let room = ContextChoice.documentRoom(contextTokens, tools: !request.tools.isEmpty)
        if let s = request.system, !s.isEmpty { out.append(LocalMessage(role: "system", content: s)) }
        let readsImages = model.takesImages
        for (i, m) in request.messages.enumerated() {
            switch m.role {
            case .user:
                let seen = { (a: Attachment) in readsImages && a.kind == .image }
                let images = m.attachments.filter(seen).map { AttachmentStore.url($0) }
                let text = BookShelf.text(m, after: request.messages[..<i], room: room, skip: seen)
                out.append(LocalMessage(role: "user", content: text, images: images))
            case .assistant:
                out.append(LocalMessage(role: "assistant", content: m.text,
                                        toolCalls: m.toolCalls.map { LocalToolCall(id: $0.id, name: $0.name, argumentsJSON: $0.argumentsJSON) }))
            case .tool:
                for r in m.toolResults {
                    out.append(LocalMessage(role: "tool", content: r.content, toolCallId: r.callId, toolName: r.name))
                }
            default:
                break
            }
        }
        return out
    }

    /// A tool in the OpenAI-style shape chat templates expect.
    static func toolSpec(_ t: ToolSpec) -> [String: any Sendable] {
        ["type": "function",
         "function": ["name": t.name, "description": t.description, "parameters": sendable(t.parameters)] as [String: any Sendable]]
    }

    static func sendable(_ v: JSONValue) -> any Sendable {
        switch v {
        case .string(let s): return s
        case .number(let n):
            if n.rounded() == n && abs(n) < 1e15 { return Int(n) }
            return n
        case .bool(let b): return b
        case .array(let a): return a.map(sendable)
        case .object(let o): return o.mapValues(sendable)
        default: return Optional<String>.none as any Sendable
        }
    }
}
