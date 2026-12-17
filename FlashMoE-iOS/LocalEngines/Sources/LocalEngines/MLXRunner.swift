/*
 * MLXRunner.swift — runs a downloaded MLX (or plain safetensors) model folder
 * with mlx-swift-lm: text models and vision-language models alike (the library
 * picks the right one from config.json). One model is held at a time.
 */

import Foundation
import MLX
import MLXLMCommon
import MLXLLM
import MLXVLM
import Tokenizers

public actor MLXRunner {
    public static let shared = MLXRunner()

    private var container: ModelContainer?
    private var loadedDir: URL?

    public var loadedPath: String? { loadedDir?.path }

    public func load(_ dir: URL) async throws {
        if loadedDir == dir, container != nil { return }
        unload()
        // keep MLX's buffer cache small: memory goes to the weights and KV cache
        Memory.cacheLimit = 64 * 1024 * 1024
        do {
            container = try await loadModelContainer(from: dir, using: TransformersTokenizerLoader())
            loadedDir = dir
        } catch {
            throw LocalEngineError("Couldn't load this MLX model: \(error.localizedDescription)")
        }
    }

    public func unload() {
        container = nil
        loadedDir = nil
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
        let input = UserInput(chat: chat, tools: toolSpecs)
        let lmInput = try await container.prepare(input: input)
        var params = GenerateParameters(maxTokens: options.maxTokens, temperature: options.temperature, topP: options.topP)
        params.maxKVSize = options.contextTokens
        // Generation runs in the library's own task; a logit processor is the one place it
        // calls back between tokens, so the pause hook goes there. A model part loaded on
        // first use (a vision tower before its first photo) only loads through
        // ModelContainer.generate, so that one request goes that way, without pausing.
        let hasMedia = lmInput.image != nil || lmInput.video != nil
        let needsLoad = await container.perform { context in Self.hasUnloadedVision(context.model, hasMedia: hasMedia) }
        let stream: AsyncStream<Generation>
        if needsLoad {
            stream = try await container.generate(input: lmInput, parameters: params, tools: toolSpecs)
        } else {
            let box = InputBox(lmInput)
            stream = try await container.perform { context in
                try MLXLMCommon.generate(
                    input: box.input, parameters: params, context: context,
                    components: GenerationComponents(logitProcessorFactory: { PauseProcessor() }),
                    tools: toolSpecs)
            }
        }
        for await g in stream {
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
                let tps = info.generateTime > 0 ? Double(info.generationTokenCount) / info.generateTime : 0
                onEvent(.stats(promptTokens: info.promptTokenCount, generatedTokens: info.generationTokenCount, tokensPerSecond: tps))
            default:
                break
            }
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

/// Calls the app's pause hook once per generated token (before sampling it).
struct PauseProcessor: LogitProcessor {
    mutating func prompt(_ prompt: MLXArray) {}
    func process(logits: MLXArray) -> MLXArray {
        LocalEngineHooks.pausePoint()
        return logits
    }
    mutating func didSample(token: MLXArray) {}
    mutating func didEmit(token: Int) {}
    mutating func finalizeGeneration() {}
}

/// Carries the prepared input into the container's isolation.
final class InputBox: @unchecked Sendable {
    let input: LMInput
    init(_ input: LMInput) { self.input = input }
}
