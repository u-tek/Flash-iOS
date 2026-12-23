import XCTest
@testable import HubKit

/// Replays scripted event lists, one per call, and records the requests.
final class ScriptedProvider: ChatProvider, @unchecked Sendable {
    var scripts: [[ChatEvent]]
    var requests: [ChatRequest] = []
    init(_ scripts: [[ChatEvent]]) { self.scripts = scripts }
    func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
        requests.append(request)
        let events = scripts.isEmpty ? [.text("?"), .done(.endTurn)] : scripts.removeFirst()
        return AsyncThrowingStream { c in
            for e in events { c.yield(e) }
            c.finish()
        }
    }
}

struct EchoTool: AgentTool {
    var spec: ToolSpec { ToolSpec(name: "echo", description: "Echo", parameters: ["type": "object"]) }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        ToolOutput("echo: \(arguments["text"]?.stringValue ?? "")")
    }
}

struct ApprovalTool: AgentTool {
    var spec: ToolSpec { ToolSpec(name: "delete", description: "Delete", parameters: ["type": "object"]) }
    var needsApproval: Bool { true }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput { ToolOutput("deleted") }
}

final class AgentTests: XCTestCase {
    func collect(_ s: AsyncThrowingStream<AgentEvent, Error>) async throws -> [Message] {
        var last: [Message] = []
        for try await e in s { if case .messages(let m) = e { last = m } }
        return last
    }

    /// A tool that takes no notice of being stopped: once it's back, the model isn't asked
    /// again and no other tool runs.
    func testStoppedDuringATool() async throws {
        final class Runs: @unchecked Sendable { var count = 0 }
        struct Stubborn: AgentTool {
            let runs: Runs
            var spec: ToolSpec { ToolSpec(name: "slow", description: "", parameters: ["type": "object"]) }
            func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
                runs.count += 1
                await Task.detached { try? await Task.sleep(nanoseconds: 300_000_000) }.value
                return ToolOutput("done")
            }
        }
        let runs = Runs(), tool = Stubborn(runs: runs)
        let calls = ["a", "b"].map { ChatEvent.toolCall(ToolCall(id: $0, name: "slow", argumentsJSON: "{}")) }
        let p = ScriptedProvider([calls + [.done(.toolUse)], [.text("Never asked for"), .done(.endTurn)]])
        let reading = Task {
            try await collect(Agent.run(provider: p, request: ChatRequest(model: "m", messages: [.user("go")], tools: [tool.spec]),
                                        tools: [tool], modelLabel: "M", context: ToolContext(conversationId: UUID()),
                                        saveImage: { _, _ in nil }, approve: { _ in true }))
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        reading.cancel()
        _ = try await reading.value
        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(p.requests.count, 1)
    }

    func testToolLoop() async throws {
        let p = ScriptedProvider([
            [.text("Let me check."), .toolCall(ToolCall(id: "c1", name: "echo", argumentsJSON: "{\"text\":\"hi\"}")),
             .toolCall(ToolCall(id: "c2", name: "nope", argumentsJSON: "{}")), .done(.toolUse)],
            [.text("Done: hi"), .usage(Usage(inputTokens: 3, outputTokens: 2)), .done(.endTurn)],
        ])
        let msgs = try await collect(Agent.run(provider: p, request: ChatRequest(model: "m", messages: [.user("go")], tools: [EchoTool().spec]),
                                                tools: [EchoTool()], modelLabel: "M", context: ToolContext(conversationId: UUID()),
                                                saveImage: { _, _ in nil }, approve: { _ in true }))
        XCTAssertEqual(msgs.count, 3)
        XCTAssertEqual(msgs[0].text, "Let me check.")
        XCTAssertEqual(msgs[0].toolCalls.count, 2)
        XCTAssertEqual(msgs[1].role, .tool)
        XCTAssertEqual(msgs[1].toolResults.map(\.content), ["echo: hi", "Unknown tool nope."])
        XCTAssertEqual(msgs[1].toolResults.map(\.isError), [false, true])
        XCTAssertEqual(msgs[2].text, "Done: hi")
        XCTAssertEqual(msgs[2].usage, Usage(inputTokens: 3, outputTokens: 2))
        XCTAssertEqual(msgs[2].modelLabel, "M")
        // the second request carries the first turn and the tool results
        XCTAssertEqual(p.requests.count, 2)
        XCTAssertEqual(p.requests[1].messages.map(\.role), [.user, .assistant, .tool])
    }

    func testApprovalDenied() async throws {
        let p = ScriptedProvider([
            [.toolCall(ToolCall(id: "c1", name: "delete", argumentsJSON: "{}")), .done(.toolUse)],
            [.text("ok"), .done(.endTurn)],
        ])
        let msgs = try await collect(Agent.run(provider: p, request: ChatRequest(model: "m", messages: [.user("x")]),
                                                tools: [ApprovalTool()], modelLabel: nil, context: ToolContext(conversationId: UUID()),
                                                saveImage: { _, _ in nil }, approve: { _ in false }))
        XCTAssertEqual(msgs[1].toolResults.first?.content, "The user declined this action.")
    }

    func testMaxStepsDropsToolsOnLastStep() async throws {
        let loop: [ChatEvent] = [.toolCall(ToolCall(id: "c", name: "echo", argumentsJSON: "{}")), .done(.toolUse)]
        let p = ScriptedProvider([loop, loop, [.text("final"), .done(.endTurn)]])
        let msgs = try await collect(Agent.run(provider: p, request: ChatRequest(model: "m", messages: [.user("x")]),
                                                tools: [EchoTool()], modelLabel: nil, context: ToolContext(conversationId: UUID()),
                                                maxSteps: 3, saveImage: { _, _ in nil }, approve: { _ in true }))
        XCTAssertEqual(p.requests.last?.tools.count, 0)
        XCTAssertEqual(msgs.last?.text, "final")
    }

    private func run(_ p: ScriptedProvider, tools: [AgentTool] = [], fit: (@Sendable (ToolCall, String, [Message]) async -> String)? = nil) async -> (messages: [Message], error: String?) {
        var last: [Message] = []
        do {
            for try await e in Agent.run(provider: p, request: ChatRequest(model: "m", messages: [.user("go")], tools: tools.map(\.spec), reasoning: .high),
                                         tools: tools, modelLabel: "M", context: ToolContext(conversationId: UUID()), fit: fit,
                                         saveImage: { _, _ in nil }, approve: { _ in true }) {
                if case .messages(let m) = e { last = m }
            }
        } catch { return (last, error.localizedDescription) }
        return (last, nil)
    }

    /// The whole reply went on thinking: asked once more without it, in the same message.
    func testThinkingWithoutAnAnswerIsAskedAgain() async {
        let p = ScriptedProvider([[.reasoning("Hmm, let me see…"), .done(.maxTokens)], [.text("42"), .done(.endTurn)]])
        let r = await run(p)
        XCTAssertNil(r.error)
        XCTAssertEqual(r.messages.count, 1)
        XCTAssertEqual(r.messages[0].text, "42")
        XCTAssertEqual(r.messages[0].reasoning, "Hmm, let me see…")
        XCTAssertEqual(p.requests.map(\.reasoning), [.high, .off])
    }

    func testSilenceIsAnError() async {
        var p = ScriptedProvider([[.reasoning("Hmm"), .done(.maxTokens)], [.reasoning("Still"), .done(.maxTokens)]])
        var r = await run(p)
        XCTAssertEqual(r.error, "M spent its whole reply thinking and never got to the answer. Ask again, or pick another model.")
        XCTAssertEqual(r.messages.last?.error, r.error)
        XCTAssertEqual(p.requests.count, 2)
        p = ScriptedProvider([[.text("\n"), .done(.endTurn)], [.done(.endTurn)]])
        r = await run(p)
        XCTAssertEqual(r.error, "M sent an empty reply. Ask again, or pick another model.")
        p = ScriptedProvider([[.done(.cancelled)]])
        r = await run(p)
        XCTAssertNil(r.error)
        XCTAssertEqual(p.requests.count, 1)
    }

    /// After a search, too: that's where it showed.
    func testSilenceAfterATool() async {
        let call = ToolCall(id: "c", name: "echo", argumentsJSON: "{\"text\":\"long\"}")
        let p = ScriptedProvider([[.toolCall(call), .done(.toolUse)], [.reasoning("So…"), .done(.maxTokens)], [.text("Done"), .done(.endTurn)]])
        let r = await run(p, tools: [EchoTool()], fit: { c, text, messages in "\(c.name) \(messages.count) \(text.prefix(6))" })
        XCTAssertNil(r.error)
        XCTAssertEqual(r.messages.count, 3)
        XCTAssertEqual(r.messages[1].toolResults[0].content, "echo 3 echo: ")
        XCTAssertEqual(r.messages[2].text, "Done")
        XCTAssertEqual(p.requests[2].messages.count, 3)
    }

    func testThinkSplitter() {
        var s = ThinkSplitter(startInside: true)
        var evs: [ChatEvent] = []
        for chunk in ["I should", " answer.</thi", "nk>\n\nThe ans", "wer <", "b>is</b> 4"] { evs += s.feed(chunk) }
        evs += s.finish()
        let reasoning = evs.compactMap { if case .reasoning(let r) = $0 { return r }; return nil }.joined()
        let text = evs.compactMap { if case .text(let t) = $0 { return t }; return nil }.joined()
        XCTAssertEqual(reasoning, "I should answer.")
        XCTAssertEqual(text, "\n\nThe answer <b>is</b> 4")

        var s2 = ThinkSplitter()
        let e2 = s2.feed("<think>x</think>y") + s2.finish()
        XCTAssertEqual(e2, [.reasoning("x"), .text("y")])
    }

    /// Told not to think, LFM3 may draft its answer, close a block it never opened, and answer again.
    func testDraftBeforeTheAnswer() {
        func reply(_ chunks: [String]) -> Message {
            var s = ThinkSplitter(), m = Message(role: .assistant, parts: [])
            for ev in chunks.flatMap({ s.feed($0) }) + s.finish() { Agent.apply(ev, to: &m, saveImage: { _, _ in nil }) }
            return m
        }
        XCTAssertEqual(reply(["Tok", "yo</th", "ink>", "Tokyo"]).text, "Tokyo")
        XCTAssertEqual(reply(["We halve 96.</think>\n\n", "It's 48."]).text, "It's 48.")
        // nothing after it: the draft was the answer
        XCTAssertEqual(reply(["Rome</think>", "\n"]).text, "Rome")
        // a block closed before anything was said
        XCTAssertEqual(reply(["</think>", "Paris"]).text, "Paris")
        // a real block, closed as it should be
        XCTAssertEqual(reply(["<think>hm</think>", "Oslo"]).text, "Oslo")

        // what came before a tool call stays
        var m = Message(role: .assistant, parts: [.text("Looking."), .toolCall(ToolCall(id: "1", name: "web_search", argumentsJSON: "{}")), .text("draft")])
        Agent.apply(.startOver, to: &m, saveImage: { _, _ in nil })
        XCTAssertEqual(m.text, "Looking.")

        var t = ""
        for ev in [ChatEvent.text("a"), .reasoning("b"), .startOver, .text("c")] { t.collect(ev) }
        XCTAssertEqual(t, "c")
    }
}
