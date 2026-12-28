/*
 * LocalTypes.swift — what goes in and out of the local engines.
 */

import Foundation

public struct LocalToolCall: Sendable, Equatable {
    public var id: String?
    public var name: String
    public var argumentsJSON: String
    public init(id: String? = nil, name: String, argumentsJSON: String) {
        self.id = id; self.name = name; self.argumentsJSON = argumentsJSON
    }
}

public struct LocalMessage: Sendable {
    /// "system", "user", "assistant" or "tool".
    public var role: String
    public var content: String
    /// Image files (vision models only).
    public var images: [URL]
    public var toolCalls: [LocalToolCall]
    /// For role "tool": which call this answers.
    public var toolCallId: String?
    public var toolName: String?

    public init(role: String, content: String, images: [URL] = [], toolCalls: [LocalToolCall] = [],
                toolCallId: String? = nil, toolName: String? = nil) {
        self.role = role; self.content = content; self.images = images; self.toolCalls = toolCalls
        self.toolCallId = toolCallId; self.toolName = toolName
    }
}

/// A way of writing an MLX model has been taught (MLXTrainer), and how much of it to use:
/// 0 is the model as it came, 1 what it learned.
public struct LocalStyle: Sendable, Equatable {
    public var folder: URL
    public var strength: Double
    public init(folder: URL, strength: Double = 1) { self.folder = folder; self.strength = strength }
}

public struct LocalOptions: Sendable {
    public var maxTokens: Int
    /// Nil: what the model's maker recommends.
    public var temperature: Float?
    public var topP: Float?
    /// KV cache length (prompt + reply).
    public var contextTokens: Int
    /// Report how sure the model was of each token (LocalEvent.scores).
    public var scores: Bool
    /// False: ask for the answer without thinking first, on models that can switch it off.
    public var thinking: Bool
    /// For talk instead of answers: freer word choice, and words just used are held back.
    public var lively = false
    /// What the reply says already: it's written on from there.
    public var goesOn = ""
    /// A mood for the answer (GGUF models only). Nil: the model as it is.
    public var steering: LocalSteering?
    struct Lively { static let temperature: Float = 0.8, topP: Float = 0.92, topK = 40, minP: Float = 0.05, penalty: Float = 1.05, last = 256 }
    public init(maxTokens: Int = 1024, temperature: Float? = nil, topP: Float? = nil, contextTokens: Int = 4096, scores: Bool = false,
                thinking: Bool = true) {
        self.maxTokens = maxTokens; self.temperature = temperature; self.topP = topP; self.contextTokens = contextTokens
        self.scores = scores; self.thinking = thinking
    }
}

/// How likely one written token was, before temperature, and the likeliest others there.
public struct LocalTokenScore: Sendable, Equatable {
    public var text: String
    public var probability: Double
    public var rivals: [(text: String, probability: Double)]
    public init(text: String, probability: Double, rivals: [(text: String, probability: Double)]) {
        self.text = text; self.probability = probability; self.rivals = rivals
    }
    public static func == (a: Self, b: Self) -> Bool {
        a.text == b.text && a.probability == b.probability && a.rivals.elementsEqual(b.rivals, by: { $0 == $1 })
    }

    static let rivalCount = 5
}

public enum LocalEvent: Sendable {
    case text(String)
    case reasoning(String)
    case toolCall(LocalToolCall)
    /// Part of a tool call that's still being written, as the model writes it.
    case held(String)
    /// Twice a second while it writes: tokens so far, and how many a second since the first.
    case progress(tokens: Int, perSecond: Double)
    /// At the end: prompt and reply token counts and decoding speed.
    case stats(promptTokens: Int, generatedTokens: Int, tokensPerSecond: Double)
    /// At the end, when asked for: every token of the reply with its certainty.
    case scores([LocalTokenScore])
}

/// When it's time for the next `.progress`.
struct WritingPace {
    private let start = Date()
    private var told = Date()

    /// Nil: not yet.
    mutating func progress(_ tokens: Int) -> LocalEvent? {
        let now = Date()
        guard now.timeIntervalSince(told) >= 0.5 else { return nil }
        told = now
        return .progress(tokens: tokens, perSecond: Double(tokens) / now.timeIntervalSince(start))
    }
}

public struct LocalEngineError: Error, LocalizedError, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }

    static func full(_ context: Int) -> LocalEngineError {
        LocalEngineError("This chat is longer than the model’s \(context / 1024)K context window. Pick a bigger one in Settings, or start a new chat.")
    }
}

/// Set by the app: called between tokens (and between prompt chunks for GGUF). It may
/// block: the app holds GPU work there while it is in the background, where iOS
/// doesn't allow it.
public enum LocalEngineHooks {
    nonisolated(unsafe) public static var pausePoint: () -> Void = {}
    /// A line for the app's log (never what was written).
    nonisolated(unsafe) public static var log: (String) -> Void = { _ in }
    /// How much of a GGUF has been loaded, 0...1; called from the loading thread.
    nonisolated(unsafe) public static var loading: (Double) -> Void = { _ in }
    /// For tests: the next tokens are guessed even where it's slower, or never.
    nonisolated(unsafe) public static var guesses: Bool?
    /// An MLX model has been loaded in this run.
    nonisolated(unsafe) public internal(set) static var usesMLX = false
}

/// "12.3", for the log.
func seconds(since d: Date) -> String { String(format: "%.1f", Date().timeIntervalSince(d)) }
