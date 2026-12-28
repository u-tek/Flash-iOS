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
    /// The same for one call. `after`: the tools this reply has used before it, so one that acts
    /// can ask when a web page or a file may have put the idea there.
    func asksFirst(_ arguments: JSONValue, after: [String]) -> Bool
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput
}

public extension AgentTool {
    var needsApproval: Bool { false }
    func asksFirst(_ arguments: JSONValue, after: [String]) -> Bool { needsApproval }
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
        case .toolDraft: break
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

    /// Told to a model whose file stopped halfway.
    static let cutOff = "Your reply hit its length limit in the middle of this file, so only the part that came through was saved. Go on with write_file and append: true, from exactly where it stops; don't write the start again."

    static let lostCall = "Your reply hit its length limit in the middle of this call, so nothing of it was done. Do it again in smaller parts: write a long file with several write_file calls, the later ones with append: true."

    /// Tool calls of a reply that hit its length limit: when the last one was writing a file,
    /// what came through of it is worth keeping. Nil: nothing to save.
    static func mend(_ calls: [ToolCall]) -> [ToolCall]? {
        guard var l = calls.last, l.name == "write_file" else { return nil }
        if JSONValue.parse(l.argumentsJSON) == nil {
            guard let j = PartialJSON.closing(l.argumentsJSON) else { return nil }
            l.argumentsJSON = j
        }
        guard l.arguments["path"]?.stringValue?.isEmpty == false, (l.arguments["content"]?.stringValue?.count ?? 0) > 80 else { return nil }
        return calls.dropLast() + [l]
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
    /// `workshop`: takes the site out of what the model writes and sends it back to what's broken.
    /// `goingOn`: a reply that was cut off. It's written on from its last word, as the first message.
    /// `watch`: everything the model puts out, as it does (nil: it starts on something new).
    public static func run(provider: ChatProvider, request: ChatRequest, tools: [AgentTool], modelLabel: String?,
                           context: ToolContext, maxSteps: Int = 12,
                           fit: (@Sendable (ToolCall, String, [Message]) async -> String)? = nil,
                           workshop: Workshop? = nil, goingOn: Message? = nil,
                           watch: (@Sendable (ChatEvent?) -> Void)? = nil,
                           saveImage: @escaping @Sendable (Data, String) -> Attachment?,
                           approve: @escaping @Sendable (ToolCall) async -> Bool) -> AsyncThrowingStream<AgentEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var produced: [Message] = []
                var cuts = 0
                var also: [(after: Int, message: Message)] = []   // sent along, kept out of the chat
                let byName = Dictionary(tools.map { ($0.spec.name, $0) }, uniquingKeysWith: { a, _ in a })
                do {
                    // building a site takes more of them, and a model can start on one at any step
                    func limit() -> Int { max(maxSteps, workshop?.steps() ?? 0) }
                    var step = -1
                    while step + 1 < limit() {
                        step += 1
                        // a tool that couldn't be stopped may have come back after the run was
                        try Task.checkCancellation()
                        var req = request
                        req.messages = request.messages
                        for (i, m) in produced.enumerated() {
                            req.messages.append(m)
                            req.messages += also.filter { $0.after == i }.map(\.message)
                        }
                        if step == limit() - 1 { req.tools = [] }  // last step: answer, no more tools
                        let half = step == 0 ? goingOn : nil
                        produced.append(half.map { var m = $0; m.error = nil; m.trouble = nil; return m } ?? Message(role: .assistant, parts: [], modelLabel: modelLabel))
                        let idx = produced.count - 1
                        var stop: StopReason = .endTurn
                        var lastYield = Date.distantPast
                        var asItIs = true   // no site was made of it
                        var circles = Circles()
                        /// A reply that goes round in circles ends there, like one that got too long.
                        func isCircling(_ ev: ChatEvent) -> Bool {
                            guard request.stopsCircles, circles.goes(ev) else { return false }
                            stop = .maxTokens
                            return true
                        }
                        if let half {
                            var sent = half, seam: Seam?
                            sent.error = nil; sent.trouble = nil
                            req.goesOn = true
                            req.messages.append(sent)
                            if (provider as? GoesOnWriting)?.canGoOn(req) != true {
                                let s = Seam(after: half.text)
                                req.goesOn = false
                                sent.cutBack(to: s.kept)
                                req.messages[req.messages.count - 1] = sent
                                req.messages.append(.user(s.ask))
                                seam = s
                            }
                            var begun = false
                            let spent = half.usage
                            func write(_ t: String) {
                                guard !t.isEmpty else { return }
                                if !begun, let s = seam { produced[idx].cutBack(to: s.kept) }   // stays whole until there's more
                                begun = true
                                produced[idx].appendText(t)
                            }
                            watch?(nil)
                            for try await ev in provider.stream(req) {
                                watch?(ev)
                                switch ev {
                                case .done(let r): stop = r; continue
                                case .text(let t): write(seam?.add(t) ?? t)
                                case .reasoning, .reasoningSignature, .startOver, .doubts: continue
                                case .usage(let u):
                                    produced[idx].usage = Usage(inputTokens: (spent?.inputTokens ?? 0) + u.inputTokens, outputTokens: (spent?.outputTokens ?? 0) + u.outputTokens)
                                case .toolCall:
                                    write(seam?.finish() ?? "")
                                    Agent.apply(ev, to: &produced[idx], saveImage: saveImage)
                                default: Agent.apply(ev, to: &produced[idx], saveImage: saveImage)
                                }
                                if isCircling(ev) { break }
                                let now = Date()
                                if now.timeIntervalSince(lastYield) > 0.033 { continuation.yield(.messages(produced)); lastYield = now }
                            }
                            write(seam?.finish() ?? "")
                            if circles.found { produced[idx].cutBack(to: circles.kept(of: produced[idx].text)) }
                            try Task.checkCancellation()
                            continuation.yield(.messages(produced))
                        } else if let workshop {
                            // a reply can take several goes: the model is sent back until the site works
                            let whole = req
                            var spent = Usage()
                            var thoughts: [ContentPart] = []   // what it thought before it was sent back
                            goes: while true {
                                req = whole
                                workshop.prepare(&req)
                                var raw = Message(id: produced[idx].id, role: .assistant, parts: [], createdAt: produced[idx].createdAt, modelLabel: modelLabel)
                                func show() {
                                    var m = raw
                                    m.parts = thoughts + workshop.live(raw)
                                    if spent.outputTokens > 0 { m.usage = Usage(inputTokens: spent.inputTokens + (raw.usage?.inputTokens ?? 0), outputTokens: spent.outputTokens + (raw.usage?.outputTokens ?? 0)) }
                                    produced[idx] = m
                                }
                                for again in [false, true] {
                                    if again { req.reasoning = .off }
                                    circles = Circles()
                                    watch?(nil)
                                    do {
                                        for try await ev in provider.stream(req) {
                                            watch?(ev)
                                            if case .done(let r) = ev { stop = r; continue }
                                            if case .toolDraft(let name, let json) = ev { workshop.draft(name, json) }
                                            Agent.apply(ev, to: &raw, saveImage: saveImage)
                                            if isCircling(ev) { raw.cutBack(to: circles.kept(of: raw.text)); break }
                                            let now = Date()
                                            if now.timeIntervalSince(lastYield) > 0.05 { show(); continuation.yield(.messages(produced)); lastYield = now }
                                        }
                                    } catch let e as ProviderError where again && e.status == 400 {
                                        throw ProviderError(silence(raw, modelLabel))
                                    }
                                    try Task.checkCancellation()
                                    show()
                                    continuation.yield(.messages(produced))
                                    let shown = idx > 0 && produced[idx - 1].parts.contains {
                                        switch $0 { case .generatedImage, .artifact: return true; case .toolResult(let r): return SongNote.id(in: r.content) != nil; default: return false }
                                    }
                                    if stop == .cancelled || shown || !produced[idx].saysNothing { break }
                                    if again { throw ProviderError(silence(raw, modelLabel)) }
                                }
                                guard raw.toolCalls.isEmpty, stop != .cancelled else { break goes }
                                let outcome = await workshop.reply(raw, stop)
                                try Task.checkCancellation()
                                switch outcome {
                                case .asItIs: break goes
                                case .made(let parts), .again(let parts):
                                    asItIs = false
                                    thoughts += raw.parts.compactMap {
                                        guard case .reasoning(let t, _) = $0, !t.allSatisfy(\.isWhitespace) else { return nil }
                                        return .reasoning(t, signature: nil)
                                    }
                                    produced[idx].parts = thoughts + parts
                                    continuation.yield(.messages(produced))
                                    guard case .again = outcome else { break goes }
                                    spent.inputTokens += raw.usage?.inputTokens ?? 0
                                    spent.outputTokens += raw.usage?.outputTokens ?? 0
                                }
                            }
                        } else {
                        for again in [false, true] {
                            if again { req.reasoning = .off }
                            circles = Circles()
                            watch?(nil)
                            do {
                                for try await ev in provider.stream(req) {
                                    watch?(ev)
                                    if case .done(let r) = ev { stop = r; continue }
                                    Agent.apply(ev, to: &produced[idx], saveImage: saveImage)
                                    if isCircling(ev) { produced[idx].cutBack(to: circles.kept(of: produced[idx].text)); break }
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
                            // a picture, a song or an artifact made just before can stand without words
                            let shown = idx > 0 && produced[idx - 1].parts.contains {
                                switch $0 { case .generatedImage, .artifact: return true; case .toolResult(let r): return SongNote.id(in: r.content) != nil; default: return false }
                            }
                            if stop == .cancelled || shown || !produced[idx].saysNothing { break }
                            if again { throw ProviderError(silence(produced[idx], modelLabel)) }
                        }
                        }
                        var calls = produced[idx].toolCalls
                        var cut: String?, lost = false   // the call that was cut off, and whether nothing of it can be used
                        if !calls.isEmpty, stop == .maxTokens {
                            let mended = mend(calls)
                            cuts += 1
                            // asked for once more, in smaller parts; then it's over
                            guard mended != nil || cuts <= 2, !byName.isEmpty else { throw ProviderError("The reply reached its length limit before it was finished.") }
                            cut = calls.last?.id
                            lost = mended == nil
                            if lost { calls[calls.count - 1].argumentsJSON = "{}" } else { calls = mended! }
                            produced[idx].parts = produced[idx].parts.filter { if case .toolCall = $0 { return false }; return true } + calls.map { .toolCall($0) }
                        }
                        if calls.isEmpty, stop == .maxTokens, asItIs, produced[idx].canGoOn {
                            produced[idx].trouble = Trouble(circles.found ? .circles : .limit)
                            continuation.yield(.messages(produced))
                        }
                        guard !calls.isEmpty, cut != nil || stop == .toolUse || stop == .endTurn, !byName.isEmpty else { break }
                        var results = Message(role: .tool, parts: [])
                        for call in calls {
                            try Task.checkCancellation()
                            continuation.yield(.toolStarted(call))
                            var result: ToolResult
                            var images: [Attachment] = []
                            var artifact: (id: UUID, title: String)?
                            if lost, call.id == cut {
                                result = ToolResult(callId: call.id, name: call.name, content: lostCall, isError: true)
                            } else if let tool = byName[call.name] {
                                if tool.asksFirst(call.arguments, after: (produced + [results]).flatMap(\.toolResults).map(\.name)), !(await approve(call)) {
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
                            if call.id == cut, !lost { result.content += "\n" + cutOff }
                            results.parts.append(.toolResult(result))
                            for im in images { results.parts.append(.generatedImage(im)) }
                            if let a = artifact { results.parts.append(.artifact(id: a.id, title: a.title)) }
                            continuation.yield(.toolFinished(call, result))
                        }
                        if let workshop, cut == nil {
                            let after = await workshop.tools(calls, results.toolResults)
                            try Task.checkCancellation()
                            if let tell = after.tell, let i = results.parts.lastIndex(where: { if case .toolResult = $0 { return true }; return false }),
                               case .toolResult(var r) = results.parts[i] {
                                r.content += "\n\n" + tell
                                results.parts[i] = .toolResult(r)
                            }
                            results.parts += after.parts
                            if let m = after.also { also.append((produced.count, m)) }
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
                        produced[i].trouble = Trouble.from(error)
                        continuation.yield(.messages(produced))
                    }
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
