/*
 * MLXRunner.swift — runs a downloaded MLX (or plain safetensors) model folder
 * with mlx-swift-lm: text models and vision-language models alike (the library
 * picks the right one from config.json). One model is held at a time.
 */

import Foundation
import MLX
import MLXLMCommon
import MLXLLM
import MLXNN
import MLXVLM
import Tokenizers

public actor MLXRunner {
    public static let shared = MLXRunner()

    private var container: ModelContainer?
    private var loadedDir: URL?
    /// The trained add-on in use, and how strongly.
    private var loadedStyle: LocalStyle?

    public var loadedPath: String? { loadedDir?.path }

    public func load(_ dir: URL, style: LocalStyle? = nil) async throws {
        if loadedDir == dir, loadedStyle == style, container != nil { return }
        unload()
        LocalEngineHooks.usesMLX = true
        LocalEngineHooks.log("MLX load \(dir.lastPathComponent), GPU \(GPU.deviceInfo().architecture)")
        let began = Date()
        // keep MLX's buffer cache small: memory goes to the weights and KV cache
        Memory.cacheLimit = 64 * 1024 * 1024
        do {
            if let style {
                // trained as a text model, so it has to be loaded as one
                let c = try await LLMModelFactory.shared.loadContainer(from: dir, using: TransformersTokenizerLoader())
                let saved = try LoRAContainer.from(directory: style.folder)
                let l = saved.configuration.loraParameters
                let scaled = LoRAContainer(
                    configuration: .init(numLayers: saved.configuration.numLayers, fineTuneType: saved.configuration.fineTuneType,
                                         loraParameters: .init(rank: l.rank, scale: l.scale * Float(style.strength), keys: l.keys)),
                    parameters: saved.parameters)
                try await c.perform { context in try scaled.load(into: context.model) }
                container = c
            } else {
                container = try await loadModelContainer(from: dir, using: TransformersTokenizerLoader())
            }
            loadedDir = dir
            loadedStyle = style
            LocalEngineHooks.log("MLX loaded in \(seconds(since: began)) s")
        } catch {
            LocalEngineHooks.log("MLX load failed: \(error)")
            throw LocalEngineError("Couldn't load this MLX model: \(error.localizedDescription)")
        }
    }

    /// The way the model's maker recommends to pick the next token (generation_config.json).
    static func recommended(_ dir: URL?, into params: inout GenerateParameters) {
        guard let dir, let d = try? Data(contentsOf: dir.appendingPathComponent("generation_config.json")),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
        func value(_ key: String) -> Float? { (j[key] as? NSNumber)?.floatValue }
        if let t = value("temperature"), t > 0 { params.temperature = t }
        if let p = value("top_p"), p > 0 { params.topP = p }
        if let k = value("top_k"), k > 0 { params.topK = Int(k) }
        if let m = value("min_p"), m > 0 { params.minP = m }
        if let r = value("repetition_penalty"), r > 0, r != 1 { params.repetitionPenalty = r }
    }

    public func unload() {
        if container != nil { LocalEngineHooks.log("MLX unload") }
        container = nil
        loadedDir = nil
        loadedStyle = nil
        Memory.clearCache()
    }

    /// Generates a reply to the conversation; events arrive through `onEvent`.
    public func generate(_ messages: [LocalMessage], tools: [[String: any Sendable]]?, options: LocalOptions,
                         onEvent: @Sendable (LocalEvent) -> Void) async throws {
        guard let container else { throw LocalEngineError("No MLX model is loaded.") }
        let chat: [Chat.Message] = messages.map { m in
            switch m.role {
            case "system":
                return .system(m.content)
            case "assistant":
                let calls = m.toolCalls.map { c in
                    ToolCall(function: .init(name: c.name, arguments: Self.arguments(c.argumentsJSON)), id: c.id)
                }
                return .assistant(m.content, toolCalls: calls.isEmpty ? nil : calls)
            case "tool":
                return .tool(m.content, id: m.toolCallId, name: m.toolName)
            default:
                return .user(m.content, images: m.images.map { .url($0) })
            }
        }
        let toolSpecs = (tools?.isEmpty ?? true) ? nil : tools
        let input = UserInput(chat: chat, tools: toolSpecs, additionalContext: options.thinking ? nil : ["enable_thinking": false])
        let lmInput = try await container.prepare(input: input)
        // past this the cache drops the start of the prompt, and the reply is about nothing
        if lmInput.text.tokens.size >= options.contextTokens - 16 { throw LocalEngineError.full(options.contextTokens) }
        LocalEngineHooks.log("MLX prompt \(lmInput.text.tokens.size) tokens, room for \(options.contextTokens), up to \(options.maxTokens) more\(lmInput.image != nil ? ", with photos" : "")")
        var params = GenerateParameters(maxTokens: options.maxTokens, temperature: options.temperature ?? 0.7, topP: options.topP ?? 0.95)
        if options.temperature == nil { Self.recommended(loadedDir, into: &params) }
        params.maxKVSize = options.contextTokens
        // Generation runs in the library's own task; a logit processor is the one place it
        // calls back between tokens, so the pause hook goes there. A model part loaded on
        // first use (a vision tower before its first photo) only loads through
        // ModelContainer.generate, so that one request goes that way, without pausing.
        let hasMedia = lmInput.image != nil || lmInput.video != nil
        let needsLoad = await container.perform { context in Self.hasUnloadedVision(context.model, hasMedia: hasMedia) }
        let stream: AsyncStream<Generation>
        let sink = options.scores && !needsLoad ? ScoreSink() : nil
        let ending = AsyncStream<Void>.makeStream()
        if needsLoad {
            stream = try await container.generate(input: lmInput, parameters: params, tools: toolSpecs)
        } else {
            let box = InputBox(lmInput)
            stream = try await container.perform { context in
                try MLXLMCommon.generate(
                    input: box.input, parameters: params, context: context,
                    components: GenerationComponents(logitProcessorFactory: {
                        WatchProcessor(sink: sink, alive: Alive { ending.continuation.finish() })
                    }),
                    tools: toolSpecs)
            }
        }
        var generated = 0
        var began: Date? = Date()
        for await g in stream {
            if let b = began { LocalEngineHooks.log("MLX first words after \(seconds(since: b)) s"); began = nil }
            if Task.isCancelled { break }
            switch g {
            case .chunk(let s):
                onEvent(.text(s))
            case .reasoning(let s):
                onEvent(.reasoning(s))
            case .toolCall(let tc):
                let json = (try? JSONEncoder().encode(tc.function.arguments)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
                onEvent(.toolCall(LocalToolCall(id: tc.id, name: tc.function.name, argumentsJSON: json)))
            case .info(let info):
                generated = info.generationTokenCount
                let tps = info.generateTime > 0 ? Double(info.generationTokenCount) / info.generateTime : 0
                LocalEngineHooks.log("MLX wrote \(info.generationTokenCount) tokens at \(String(format: "%.1f", tps))/s, ended by \(info.stopReason)")
                onEvent(.stats(promptTokens: info.promptTokenCount, generatedTokens: info.generationTokenCount, tokensPerSecond: tps))
            default:
                break
            }
        }
        if Task.isCancelled {
            LocalEngineHooks.log("MLX stopped")
            // the library is on its last token; two replies at once would share the GPU
            if !needsLoad { await Self.wait(for: ending.stream, atMost: .seconds(5)) }
            return
        }
        if let sink {
            let count = generated
            let scores = await container.perform { context in sink.scores(context.tokenizer, count: count) }
            onEvent(.scores(scores))
        }
    }

    /// Waits even though the task it's called from is cancelled.
    private static func wait(for end: AsyncStream<Void>, atMost limit: Duration) async {
        await Task.detached {
            await withTaskGroup(of: Void.self) { g in
                g.addTask { for await _ in end {} }
                g.addTask { try? await Task.sleep(for: limit) }
                await g.next()
                g.cancelAll()
            }
        }.value
    }

    /// How surprised the loaded model is by a reply (the average over its tokens): read all
    /// at once the way training does, or a token at a time the way a reply is written. The
    /// two should agree; tests compare them.
    func surprise(_ e: LocalExample, stepwise: Bool) async throws -> Float {
        guard let container else { throw LocalEngineError("No MLX model is loaded.") }
        return try await container.perform { context in
            guard let t = try MLXTrainer.tokens(e, context, longest: 512) else { throw LocalEngineError("Too short.") }
            let all = MLXArray(t.all.map(Int32.init)).reshaped(1, t.all.count)
            let n = t.all.count - 1
            var rows: [MLXArray] = []
            if stepwise {
                let cache = try context.model.newCache(parameters: nil)
                var logits = context.model(all[0..., ..<t.head], cache: cache)
                rows.append(logits[0, -1])
                for i in t.head..<n {
                    logits = context.model(all[0..., i..<(i + 1)], cache: cache)
                    rows.append(logits[0, -1])
                    eval(rows.last!)
                }
            } else {
                let logits = context.model(all[0..., ..<n], cache: nil)
                rows = ((t.head - 1)..<n).map { logits[0, $0] }
            }
            let logp = logSoftmax(stacked(rows).asType(.float32), axis: -1)
            return -takeAlong(logp, all[0, t.head...].reshaped(-1, 1), axis: -1).mean().item(Float.self)
        }
    }

    /// Whether `input` needs a model part that hasn't loaded yet (vision on first photo).
    static func hasUnloadedVision(_ model: any LanguageModel, hasMedia: Bool) -> Bool {
        guard hasMedia else { return false }
        guard let m = model as? any ModelComponentsProviding else { return false }
        return m.onDemandComponents.contains { $0.component == .vision && !$0.isLoaded }
    }

    static func arguments(_ json: String) -> [String: JSONValue] {
        (try? JSONDecoder().decode([String: JSONValue].self, from: Data(json.utf8))) ?? [:]
    }
}

/// Reads tokenizer.json / tokenizer_config.json with swift-transformers (what
/// mlx-swift-lm's #huggingFaceTokenizerLoader macro expands to, without the macro).
struct TransformersTokenizerLoader: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        let upstream = try await Tokenizers.AutoTokenizer.from(modelFolder: directory)
        return TokenizerBridge(upstream)
    }
}

struct TokenizerBridge: MLXLMCommon.Tokenizer {
    private let upstream: any Tokenizers.Tokenizer
    init(_ upstream: any Tokenizers.Tokenizer) { self.upstream = upstream }

    func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        upstream.encode(text: text, addSpecialTokens: addSpecialTokens)
    }
    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens)
    }
    func convertTokenToId(_ token: String) -> Int? { upstream.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { upstream.convertIdToToken(id) }
    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }

    func applyChatTemplate(messages: [[String: any Sendable]], tools: [[String: any Sendable]]?,
                           additionalContext: [String: any Sendable]?) throws -> [Int] {
        do {
            return try upstream.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext)
        } catch Tokenizers.TokenizerError.missingChatTemplate {
            throw MLXLMCommon.TokenizerError.missingChatTemplate
        }
    }
}

/// Calls the app's pause hook once per generated token (before sampling it), and notes
/// how sure the model was of each when there's a sink for it.
struct WatchProcessor: LogitProcessor {
    let sink: ScoreSink?
    /// goes when the library is done with this reply
    var alive: Alive?
    mutating func prompt(_ prompt: MLXArray) {}
    func process(logits: MLXArray) -> MLXArray {
        LocalEngineHooks.pausePoint()
        sink?.logits = logits
        return logits
    }
    mutating func didSample(token: MLXArray) { sink?.sampled(token) }
}

/// Says when the last thing holding it lets go.
final class Alive: Sendable {
    private let onEnd: @Sendable () -> Void
    init(_ onEnd: @escaping @Sendable () -> Void) { self.onEnd = onEnd }
    deinit { onEnd() }
}

/// Collects certainty while the library generates. The numbers are worked out on the GPU
/// alongside the next token and only read once the reply is finished, so generation isn't
/// held up. (`didEmit` would be the natural place to read them, but the library only calls
/// it for speculative decoding.) Used from one task at a time.
final class ScoreSink: @unchecked Sendable {
    private struct Sampled { var token: MLXArray; var chosen: MLXArray; var ids: MLXArray; var values: MLXArray }
    private var kept: [Sampled] = []
    var logits: MLXArray?

    func sampled(_ token: MLXArray) {
        guard let row = logits else { return }
        logits = nil
        let k = LocalTokenScore.rivalCount + 1
        let id = token.reshaped(1, 1).asType(.int32)
        let logp = logSoftmax(row.reshaped(1, -1).asType(.float32), axis: -1)
        let ids = argPartition(-logp, kth: k - 1, axis: -1)[0..., ..<k]
        let w = Sampled(token: id, chosen: takeAlong(logp, id, axis: -1), ids: ids, values: takeAlong(logp, ids, axis: -1))
        asyncEval(w.token, w.chosen, w.ids, w.values)
        kept.append(w)
    }

    /// `count`: how many tokens the reply has. The library samples one or two past its end.
    func scores(_ tokenizer: any MLXLMCommon.Tokenizer, count: Int) -> [LocalTokenScore] {
        // decoding one token alone can lose the space in front of it: the vocabulary has it
        func text(_ id: Int) -> String {
            let s = tokenizer.decode(tokenIds: [id], skipSpecialTokens: false)
            let raw = tokenizer.convertIdToToken(id) ?? ""
            return (raw.hasPrefix("▁") || raw.hasPrefix("Ġ")) && s.first?.isWhitespace != true ? " " + s : s
        }
        return kept.prefix(count).map { w in
            let token = Int(w.token.item(Int32.self))
            let ids = w.ids.asType(.int32).asArray(Int32.self), values = w.values.asArray(Float.self)
            let rivals = zip(ids, values).map { (id: Int($0), probability: Double(exp($1))) }
                .filter { $0.id != token }.sorted { $0.probability > $1.probability }.prefix(LocalTokenScore.rivalCount)
            return LocalTokenScore(text: text(token), probability: Double(exp(w.chosen.item(Float.self))),
                                   rivals: rivals.map { (text($0.id), $0.probability) })
        }
    }
}

/// Carries the prepared input into the container's isolation.
final class InputBox: @unchecked Sendable {
    let input: LMInput
    init(_ input: LMInput) { self.input = input }
}
