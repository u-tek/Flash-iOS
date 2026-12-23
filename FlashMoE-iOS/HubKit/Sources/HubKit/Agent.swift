import Foundation

/// What a tool hands back.
public struct ToolOutput: Sendable {
    public var text: String
    public var isError: Bool
    /// Images to show in the chat (and save), e.g. a generated picture or a screenshot.
    public var images: [Attachment]
    /// An artifact the tool created or updated.
    public var artifact: (id: UUID, title: String)?

    public init(_ text: String, isError: Bool = false, images: [Attachment] = [], artifact: (id: UUID, title: String)? = nil) {
        self.text = text; self.isError = isError; self.images = images; self.artifact = artifact
    }

    public static func error(_ text: String) -> ToolOutput { ToolOutput(text, isError: true) }
}

public struct ToolContext: Sendable {
    public var conversationId: UUID
    public init(conversationId: UUID) { self.conversationId = conversationId }
}

/// A capability the model can call (web search, run code, make an image...).
public protocol AgentTool: Sendable {
    var spec: ToolSpec { get }
    /// Ask the user before running (actions with side effects).
    var needsApproval: Bool { get }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput
}

public extension AgentTool {
    var needsApproval: Bool { false }
}

public enum AgentEvent: Sendable {
    /// The messages this run has produced so far (assistant turns and tool results).
    case messages([Message])
    case toolStarted(ToolCall)
    case toolFinished(ToolCall, ToolResult)
}

public enum Agent {
    /// Apply one streamed event to an assistant message. `saveImage` stores image bytes
    /// and returns an attachment (nil: drop the image).
    public static func apply(_ ev: ChatEvent, to msg: inout Message, saveImage: (Data, String) -> Attachment?) {
        switch ev {
        case .text(let t): msg.appendText(t)
        case .startOver: msg.dropDraft()
        case .reasoning(let r): msg.appendReasoning(r)
        case .reasoningSignature(let s): msg.setReasoningSignature(s)
        case .toolCall(let c): msg.parts.append(.toolCall(c))
        case .image(let d, let mime): if let a = saveImage(d, mime) { msg.parts.append(.generatedImage(a)) }
        case .usage(let u):
            var cur = msg.usage ?? Usage()
            if u.inputTokens > 0 { cur.inputTokens = u.inputTokens }
            if u.outputTokens > 0 { cur.outputTokens = u.outputTokens }
            msg.usage = cur
        case .speed(let s): msg.tokensPerSecond = s
        case .doubts(let d): msg.doubts = d.isEmpty ? nil : d
        case .done: break
        }
    }

    /// Why there's no answer, for the user.
    public static func silence(_ reply: Message, _ model: String?) -> String {
        let name = model ?? "The model"
        return reply.reasoning.allSatisfy(\.isWhitespace) ? "\(name) sent an empty reply. Ask again, or pick another model."
            : "\(name) spent its whole reply thinking and never got to the answer. Ask again, or pick another model."
    }

    /// Run a chat turn, calling tools until the model stops asking for them (or
    /// `maxSteps` model calls). Streams the new messages as they grow. A reply that says
    /// nothing (all of it went on thinking) is asked for once more without the thinking;
    /// if that says nothing either, the run ends in an error.
    /// `fit`: shortens a tool's result to what the model has room for, given the messages so far.
    public static func run(provider: ChatProvider, request: ChatRequest, tools: [AgentTool], modelLabel: String?,
                           context: ToolContext, maxSteps: Int = 12,
                           fit: (@Sendable (ToolCall, String, [Message]) async -> String)? = nil,
                           saveImage: @escaping @Sendable (Data, String) -> Attachment?,
                           approve: @escaping @Sendable (ToolCall) async -> Bool) -> AsyncThrowingStream<AgentEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var produced: [Message] = []
                let byName = Dictionary(tools.map { ($0.spec.name, $0) }, uniquingKeysWith: { a, _ in a })
                do {
                    for step in 0..<maxSteps {
                        // a tool that couldn't be stopped may have come back after the run was
                        try Task.checkCancellation()
                        var req = request
                        req.messages = request.messages + produced
                        if step == maxSteps - 1 { req.tools = [] }  // last step: answer, no more tools
                        produced.append(Message(role: .assistant, parts: [], modelLabel: modelLabel))
                        let idx = produced.count - 1
                        var stop: StopReason = .endTurn
                        var lastYield = Date.distantPast
                        for again in [false, true] {
                            if again { req.reasoning = .off }
                            do {
                                for try await ev in provider.stream(req) {
                                    if case .done(let r) = ev { stop = r; continue }
                                    Agent.apply(ev, to: &produced[idx], saveImage: saveImage)
                                    // ~30 updates a second is plenty for the UI
                                    let now = Date()
                                    if now.timeIntervalSince(lastYield) > 0.033 { continuation.yield(.messages(produced)); lastYield = now }
                                }
                            } catch let e as ProviderError where again && e.status == 400 {
                                // its thinking can't be switched off
                                throw ProviderError(silence(produced[idx], modelLabel))
                            }
                            try Task.checkCancellation()
                            continuation.yield(.messages(produced))
                            // a picture or an artifact made just before can stand without words
                            let shown = idx > 0 && produced[idx - 1].parts.contains {
                                switch $0 { case .generatedImage, .artifact: return true; default: return false }
                            }
                            if stop == .cancelled || shown || !produced[idx].saysNothing { break }
                            if again { throw ProviderError(silence(produced[idx], modelLabel)) }
                        }
                        let calls = produced[idx].toolCalls
                        if !calls.isEmpty, stop == .maxTokens { throw ProviderError("The reply reached its length limit before it was finished.") }
                        guard !calls.isEmpty, stop == .toolUse || stop == .endTurn, !byName.isEmpty else { break }
                        var results = Message(role: .tool, parts: [])
                        for call in calls {
                            try Task.checkCancellation()
                            continuation.yield(.toolStarted(call))
                            let result: ToolResult
                            var images: [Attachment] = []
                            var artifact: (id: UUID, title: String)?
                            if let tool = byName[call.name] {
                                if tool.needsApproval, !(await approve(call)) {
                                    result = ToolResult(callId: call.id, name: call.name, content: "The user declined this action.", isError: true)
                                } else {
                                    do {
                                        let out = try await tool.run(call.arguments, context: context)
                                        let text = await fit?(call, out.text, request.messages + produced + [results]) ?? out.text
                                        result = ToolResult(callId: call.id, name: call.name, content: text, isError: out.isError)
                                        images = out.images
                                        artifact = out.artifact
                                    } catch is CancellationError {
                                        throw CancellationError()
                                    } catch {
                                        result = ToolResult(callId: call.id, name: call.name, content: "Error: \(error.localizedDescription)", isError: true)
                                    }
                                }
                            } else {
                                result = ToolResult(callId: call.id, name: call.name, content: "Unknown tool \(call.name).", isError: true)
                            }
                            results.parts.append(.toolResult(result))
                            for im in images { results.parts.append(.generatedImage(im)) }
                            if let a = artifact { results.parts.append(.artifact(id: a.id, title: a.title)) }
                            continuation.yield(.toolFinished(call, result))
                        }
                        produced.append(results)
                        continuation.yield(.messages(produced))
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.yield(.messages(produced))
                    continuation.finish()
                } catch {
                    if let i = produced.indices.last, produced[i].role == .assistant {
                        produced[i].error = error.localizedDescription
                        continuation.yield(.messages(produced))
                    }
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
