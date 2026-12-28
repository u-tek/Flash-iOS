import Foundation

public enum Role: String, Codable, Hashable, Sendable {
    case system, user, assistant, tool
}

/// A file attached to a message (photo, PDF, text file). The bytes live on disk in
/// the app's attachment folder; `fileName` is relative to it.
public struct Attachment: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case image, pdf, text, other }
    public var id: UUID
    public var kind: Kind
    public var mimeType: String
    public var fileName: String
    public var displayName: String
    public var byteCount: Int

    public init(id: UUID = UUID(), kind: Kind, mimeType: String, fileName: String, displayName: String, byteCount: Int) {
        self.id = id; self.kind = kind; self.mimeType = mimeType
        self.fileName = fileName; self.displayName = displayName; self.byteCount = byteCount
    }
}

/// Loads an attachment's bytes when a request is built.
public typealias AttachmentLoader = @Sendable (Attachment) -> Data?

public struct ToolCall: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// Arguments as the model produced them (JSON text).
    public var argumentsJSON: String
    /// Provider data that must be sent back with the call (e.g. Gemini thought signatures).
    public var meta: [String: String]

    public init(id: String, name: String, argumentsJSON: String, meta: [String: String] = [:]) {
        self.id = id; self.name = name; self.argumentsJSON = argumentsJSON; self.meta = meta
    }

    public var arguments: JSONValue { JSONValue.parse(argumentsJSON) ?? .object([:]) }
}

public struct ToolResult: Codable, Hashable, Sendable {
    public var callId: String
    public var name: String
    public var content: String
    public var isError: Bool
    public init(callId: String, name: String, content: String, isError: Bool = false) {
        self.callId = callId; self.name = name; self.content = content; self.isError = isError
    }
}

public enum ContentPart: Codable, Hashable, Sendable {
    case text(String)
    case attachment(Attachment)
    /// Model reasoning. `signature` is provider data needed to send it back (Anthropic).
    case reasoning(String, signature: String?)
    case toolCall(ToolCall)
    case toolResult(ToolResult)
    /// An image the model or a tool produced (stored like an attachment).
    case generatedImage(Attachment)
    /// A reference to an artifact (stored separately).
    case artifact(id: UUID, title: String)
}

public struct Usage: Codable, Hashable, Sendable {
    public var inputTokens: Int
    public var outputTokens: Int
    public init(inputTokens: Int = 0, outputTokens: Int = 0) { self.inputTokens = inputTokens; self.outputTokens = outputTokens }
}

public struct Message: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var role: Role
    public var parts: [ContentPart]
    public var createdAt: Date
    /// Which model wrote it (assistant messages), for display.
    public var modelLabel: String?
    public var usage: Usage?
    public var error: String?
    /// What stopped it, when one button puts that right.
    public var trouble: Trouble?
    /// Generation speed for on-device models.
    public var tokensPerSecond: Double?
    /// Names, dates and numbers the model wasn't sure of (on-device models).
    public var doubts: [Doubt]?
    /// Why the app picked this model for it (Auto).
    public var why: String?
    /// The research job behind this report, which holds the quote for every claim.
    public var research: UUID?
    /// The other versions of this reply, when it went another way (`Ways`).
    public var ways: Ways?
    /// What the app remembers of the user that it leans on (`Memories.used`).
    public var memories: [UUID]?

    public init(id: UUID = UUID(), role: Role, parts: [ContentPart], createdAt: Date = Date(),
                modelLabel: String? = nil, usage: Usage? = nil, error: String? = nil, tokensPerSecond: Double? = nil) {
        self.id = id; self.role = role; self.parts = parts; self.createdAt = createdAt
        self.modelLabel = modelLabel; self.usage = usage; self.error = error; self.tokensPerSecond = tokensPerSecond
    }

    public static func user(_ text: String, attachments: [Attachment] = []) -> Message {
        Message(role: .user, parts: attachments.map { .attachment($0) } + (text.isEmpty ? [] : [.text(text)]))
    }

    /// All visible text, joined.
    public var text: String {
        parts.compactMap { if case .text(let t) = $0 { return t }; return nil }.joined()
    }

    public var reasoning: String {
        parts.compactMap { if case .reasoning(let t, _) = $0 { return t }; return nil }.joined()
    }

    public var toolCalls: [ToolCall] {
        parts.compactMap { if case .toolCall(let c) = $0 { return c }; return nil }
    }

    public var toolResults: [ToolResult] {
        parts.compactMap { if case .toolResult(let r) = $0 { return r }; return nil }
    }

    public var attachments: [Attachment] {
        parts.compactMap { if case .attachment(let a) = $0 { return a }; return nil }
    }

    /// Nothing to show for a reply: no words, tool calls, pictures or files (thinking doesn't count).
    public var saysNothing: Bool {
        parts.allSatisfy {
            switch $0 {
            case .text(let t): return t.allSatisfy(\.isWhitespace)
            case .reasoning: return true
            default: return false
            }
        }
    }

    /// Append streamed text, merging with a trailing text part.
    public mutating func appendText(_ s: String) {
        if case .text(let t)? = parts.last { parts[parts.count - 1] = .text(t + s) } else { parts.append(.text(s)) }
    }

    /// Leaves only this much of its text, which it starts with.
    public mutating func cutBack(to kept: String) {
        var left = kept.count
        parts = parts.compactMap { p in
            guard case .text(let t) = p else { return p }
            let part = t.prefix(max(0, left))
            left -= t.count
            return part.isEmpty ? nil : .text(String(part))
        }
    }

    /// Take back the text at the end (`ChatEvent.startOver`).
    public mutating func dropDraft() {
        while case .text? = parts.last { parts.removeLast() }
    }

    public mutating func appendReasoning(_ s: String) {
        if case .reasoning(let t, let sig)? = parts.last { parts[parts.count - 1] = .reasoning(t + s, signature: sig) }
        else { parts.append(.reasoning(s, signature: nil)) }
    }

    /// Attach a signature to the last reasoning part.
    public mutating func setReasoningSignature(_ sig: String) {
        if let i = parts.lastIndex(where: { if case .reasoning = $0 { return true }; return false }),
           case .reasoning(let t, _) = parts[i] {
            parts[i] = .reasoning(t, signature: sig)
        } else {
            parts.append(.reasoning("", signature: sig))
        }
    }
}

/// A tool the model may call. `parameters` is a JSON Schema object.
public struct ToolSpec: Codable, Hashable, Sendable {
    public var name: String
    public var description: String
    public var parameters: JSONValue
    public init(name: String, description: String, parameters: JSONValue) {
        self.name = name; self.description = description; self.parameters = parameters
    }
}

public enum ReasoningEffort: String, Codable, CaseIterable, Sendable {
    case off, low, medium, high
}

public struct ChatRequest: Sendable {
    public var model: String
    public var system: String?
    public var messages: [Message]
    public var tools: [ToolSpec]
    public var maxTokens: Int?
    public var temperature: Double?
    public var reasoning: ReasoningEffort?
    /// Ask the provider to use its own web search (Gemini grounding, etc.) when it has one.
    public var nativeWebSearch: Bool
    /// Talk, not answers: models on the phone pick words more freely and don't reuse them.
    public var lively = false
    /// The last message is a reply that was cut off: write on from its last word (`GoesOnWriting`).
    public var goesOn = false
    /// Stop a reply that says the same again and again (`Circles`): models on the phone.
    public var stopsCircles = false
    /// The chat's mood sliders: for models on this phone whose moods are known.
    public var mood: MoodLevels?
    /// The chat whose picture this reply adds to (`ExpertPicture`): models on the phone. Nil for all else that's asked.
    public var draws: UUID?
    /// Told once, at the end, how likely each piece of the answer was and what else was (models
    /// on the phone that know). Not told when it was stopped before the engine could say.
    public var onScores: (@Sendable ([TokenScore]) -> Void)?

    public init(model: String, system: String? = nil, messages: [Message], tools: [ToolSpec] = [],
                maxTokens: Int? = nil, temperature: Double? = nil, reasoning: ReasoningEffort? = nil, nativeWebSearch: Bool = false) {
        self.model = model; self.system = system; self.messages = messages; self.tools = tools
        self.maxTokens = maxTokens; self.temperature = temperature; self.reasoning = reasoning
        self.nativeWebSearch = nativeWebSearch
    }
}

public enum StopReason: String, Codable, Sendable {
    case endTurn, maxTokens, toolUse, cancelled, other
}

/// What a provider streams back.
public enum ChatEvent: Sendable, Equatable {
    case text(String)
    /// The text since the last tool call was a draft: the answer starts now.
    case startOver
    case reasoning(String)
    case reasoningSignature(String)
    case toolCall(ToolCall)
    /// A long tool call on its way: what came through of its arguments.
    case toolDraft(name: String, json: String)
    case image(data: Data, mimeType: String)
    case usage(Usage)
    /// Tokens per second (on-device models).
    case speed(Double)
    /// At the end: what the model wasn't sure of (on-device models).
    case doubts([Doubt])
    case done(StopReason)
}

public extension String {
    /// Collect a reply's visible text from its events.
    mutating func collect(_ ev: ChatEvent) {
        switch ev {
        case .text(let t): self += t
        case .startOver: self = ""
        default: break
        }
    }
}

public struct ProviderError: Error, LocalizedError, Sendable, Equatable {
    public var status: Int?
    public var message: String
    public init(status: Int? = nil, _ message: String) { self.status = status; self.message = message }
    public var errorDescription: String? {
        if let s = status { return "HTTP \(s): \(message)" }
        return message
    }
}

/// Something that streams chat completions.
public protocol ChatProvider: Sendable {
    func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error>
}
