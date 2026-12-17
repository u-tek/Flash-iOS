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

public struct LocalOptions: Sendable {
    public var maxTokens: Int
    public var temperature: Float
    public var topP: Float
    /// KV cache length (prompt + reply).
    public var contextTokens: Int
    public init(maxTokens: Int = 1024, temperature: Float = 0.7, topP: Float = 0.95, contextTokens: Int = 4096) {
        self.maxTokens = maxTokens; self.temperature = temperature; self.topP = topP; self.contextTokens = contextTokens
    }
}

public enum LocalEvent: Sendable {
    case text(String)
    case reasoning(String)
    case toolCall(LocalToolCall)
    /// At the end: prompt and reply token counts and decoding speed.
    case stats(promptTokens: Int, generatedTokens: Int, tokensPerSecond: Double)
}

public struct LocalEngineError: Error, LocalizedError, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Set by the app: called between tokens (and between prompt chunks for GGUF). It may
/// block: the app holds GPU work there while it is in the background, where iOS
/// doesn't allow it.
public enum LocalEngineHooks {
    nonisolated(unsafe) public static var pausePoint: () -> Void = {}
}
