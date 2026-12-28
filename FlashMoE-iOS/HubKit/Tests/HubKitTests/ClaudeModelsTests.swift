import XCTest
@testable import HubKit

final class ClaudeModelsTests: XCTestCase {
    private let ep = Endpoint(baseURL: URL(string: "https://api.anthropic.com/v1")!, apiKey: "k")
    private let router = Endpoint(baseURL: URL(string: "https://openrouter.ai/api/v1")!, apiKey: "k")

    private func body(_ req: ChatRequest) throws -> JSONValue { JSONValue.parse(try AnthropicWire().makeRequest(req, endpoint: ep, loader: { _ in nil }).httpBody!)! }
    private func routed(_ req: ChatRequest) throws -> JSONValue {
        let wire = OpenAIWire(options: .init(streamUsage: true, supportsReasoningEffort: true))
        return JSONValue.parse(try wire.makeRequest(req, endpoint: router, loader: { _ in nil }).httpBody!)!
    }
    private func ask(_ model: String, _ r: ReasoningEffort?, max: Int? = nil, temperature: Double? = 0.7) -> ChatRequest {
        ChatRequest(model: model, messages: [.user("hello")], maxTokens: max, temperature: temperature, reasoning: r)
    }

    func testNames() {
        let table: [(String, ClaudeModel.Thinking, ClaudeModel.Off, Int)] = [
            ("claude-3-5-sonnet-20241022", .never, .unasked, 8192),
            ("claude-3-haiku-20240307", .never, .unasked, 4096),
            ("claude-3-7-sonnet-latest", .budget, .unasked, 64_000),
            ("claude-opus-4-20250514", .budget, .unasked, 32_000),
            ("claude-opus-4-1-20250805", .budget, .unasked, 32_000),
            ("claude-haiku-4-5-20251001", .budget, .unasked, 64_000),
            ("anthropic/claude-sonnet-4.5", .budget, .unasked, 64_000),
            ("claude-opus-4-6", .budget, .unasked, 128_000),
            ("claude-sonnet-4-6", .budget, .unasked, 128_000),
            ("claude-opus-4-7", .adaptive, .unasked, 128_000),
            ("anthropic/claude-opus-4.8", .adaptive, .unasked, 128_000),
            ("claude-sonnet-5", .adaptive, .disabled, 128_000),
            ("claude-opus-5", .adaptive, .disabled, 128_000),
            ("claude-haiku-5-5", .adaptive, .disabled, 128_000),
            ("claude-sonnet-5-5", .adaptive, .betweenTools, 128_000),
            ("claude-sonnet-5-6", .adaptive, .never, 128_000),
            ("claude-opus-5-5@20260901", .adaptive, .never, 128_000),
            ("anthropic/claude-opus-5.6:batch", .adaptive, .never, 128_000),
            ("claude-fable-5", .adaptive, .never, 128_000),
            ("claude-mythos-5-2", .adaptive, .never, 128_000),
            // nobody knows these yet
            ("~anthropic/claude-haiku-latest", .adaptive, .never, 128_000),
            ("claude-opus-6", .adaptive, .never, 128_000),
            ("claude-opus-5-10", .adaptive, .never, 128_000),
            ("claude-next", .adaptive, .never, 128_000),
        ]
        for (name, thinking, off, most) in table {
            guard let m = ClaudeModel(name) else { XCTFail(name); continue }
            XCTAssertEqual(m.thinking, thinking, name)
            XCTAssertEqual(m.off, off, name)
            XCTAssertEqual(m.most, most, name)
        }
        for name in ["kimi-k2", "glm-5", "gpt-5.6", "gemini-4-pro"] { XCTAssertNil(ClaudeModel(name), name) }
        XCTAssertEqual(ClaudeModel("claude-fable-5-2")?.cacheRead, 0.025)
        XCTAssertEqual(ClaudeModel("claude-sonnet-5-5")?.cacheRead, 0.05)
        XCTAssertEqual(ClaudeModel("claude-haiku-5-5")?.cacheRead, 0.1)
    }

    /// Up to 4.6 nothing changes: a budget, and a temperature when it doesn't think.
    func testOlderOnesAreAskedAsBefore() throws {
        var b = try body(ask("claude-sonnet-4-6", .medium, max: 1000))
        XCTAssertEqual(b["thinking"], ["type": "enabled", "budget_tokens": 8192])
        XCTAssertEqual(b["max_tokens"], 16384)
        XCTAssertNil(b["temperature"])
        XCTAssertNil(b["output_config"])
        b = try body(ask("claude-sonnet-4-6", .off))
        XCTAssertNil(b["thinking"])
        XCTAssertEqual(b["temperature"], 0.7)
        XCTAssertEqual(b["max_tokens"], 8192)
        // one that never thought isn't asked to
        b = try body(ask("claude-3-5-haiku-20241022", .high, max: 20_000))
        XCTAssertNil(b["thinking"])
        XCTAssertEqual(b["max_tokens"], 8192)
        // and who only speaks the same language gets what it got
        b = try body(ask("kimi-k2-thinking", .low))
        XCTAssertEqual(b["thinking"], ["type": "enabled", "budget_tokens": 2048])
    }

    func testNewerOnesDecideThemselves() throws {
        for name in ["claude-opus-4-7", "claude-opus-5-6", "claude-sonnet-5", "claude-haiku-5-5", "claude-fable-5-2", "claude-opus-9"] {
            let b = try body(ask(name, .high))
            XCTAssertEqual(b["thinking"], ["type": "adaptive", "display": "summarized"], name)
            XCTAssertEqual(b["output_config"], ["effort": "high"], name)
            XCTAssertNil(b["temperature"], name)
            XCTAssertEqual(b["max_tokens"], 64_000, name)
        }
        // nothing chosen: its own measure, and the thoughts can still be read
        XCTAssertNil(try body(ask("claude-opus-4-8", nil))["thinking"])
        XCTAssertEqual(try body(ask("claude-opus-5-6", nil))["thinking"], ["type": "adaptive", "display": "summarized"])
        XCTAssertNil(try body(ask("claude-opus-5-6", nil))["output_config"])
    }

    func testThinkingOff() throws {
        func b(_ m: String) throws -> (JSONValue?, JSONValue?, JSONValue?) { let b = try body(ask(m, .off, max: 160)); return (b["thinking"], b["output_config"], b["max_tokens"]) }
        XCTAssertNil(try b("claude-opus-4-8").0)
        XCTAssertEqual(try b("claude-opus-5").0, ["type": "disabled"])
        XCTAssertEqual(try b("claude-haiku-5-5").0, ["type": "disabled"])
        XCTAssertEqual(try b("claude-haiku-5-5").2, 160)
        XCTAssertEqual(try b("claude-sonnet-5-5").0, ["type": "between_tools"])
        // it can't be switched off here: as little as it can, with room for it beside the 160 of a title
        XCTAssertEqual(try b("claude-opus-5-6").0, ["type": "adaptive"])
        XCTAssertEqual(try b("claude-opus-5-6").1, ["effort": "low"])
        XCTAssertEqual(try b("claude-opus-5-6").2, 4256)
    }

    func testThroughOpenRouter() throws {
        var b = try routed(ask("anthropic/claude-opus-5.6", .high, max: 32_000))
        XCTAssertEqual(b["reasoning"], ["effort": "high"])
        XCTAssertNil(b["reasoning_effort"])
        XCTAssertNil(b["temperature"])
        XCTAssertEqual(b["max_tokens"], 64_768)
        XCTAssertEqual(try routed(ask("anthropic/claude-opus-5", .off))["reasoning"], ["enabled": false])
        XCTAssertEqual(try routed(ask("anthropic/claude-opus-5.6", .off))["reasoning"], ["effort": "low", "exclude": true])
        b = try routed(ask("anthropic/claude-sonnet-4.5", .low, max: 1000))
        XCTAssertEqual(b["reasoning_effort"], "low")
        XCTAssertEqual(b["temperature"], 0.7)
        XCTAssertEqual(b["max_tokens"], 1000)
        XCTAssertEqual(try routed(ask("openai/gpt-5.6", .off))["reasoning_effort"], "minimal")
    }

    // MARK: how an answer ends

    private func event(_ json: String) -> SSEEvent { SSEEvent(event: nil, data: json) }

    /// It costs, nothing it was about to do is done, and it isn't an empty reply.
    func testRefusal() throws {
        let d = AnthropicWire().makeDecoder()
        _ = try d.decode(event(#"{"type":"message_start","message":{"usage":{"input_tokens":50,"output_tokens":1}}}"#))
        XCTAssertEqual(try d.decode(event(#"{"type":"message_delta","delta":{"stop_reason":"refusal"},"usage":{"output_tokens":3}}"#)), [.usage(Usage(inputTokens: 50, outputTokens: 3))])
        XCTAssertThrowsError(try d.decode(event(#"{"type":"message_stop"}"#))) { XCTAssertTrue($0.localizedDescription.contains("declined to answer"), $0.localizedDescription) }
    }

    func testRefusalThroughOpenRouter() throws {
        let d = OpenAIWire().makeDecoder()
        XCTAssertEqual(try d.decode(event(#"{"choices":[{"delta":{"content":""},"finish_reason":"stop","native_finish_reason":"refusal"}]}"#)), [])
        XCTAssertEqual(try d.decode(event(#"{"choices":[],"usage":{"prompt_tokens":50,"completion_tokens":3}}"#)), [.usage(Usage(inputTokens: 50, outputTokens: 3))])
        XCTAssertThrowsError(try d.decode(event("[DONE]"))) { XCTAssertTrue($0.localizedDescription.contains("declined to answer")) }
        let fine = OpenAIWire().makeDecoder()
        _ = try fine.decode(event(#"{"choices":[{"delta":{"content":"Hi"},"finish_reason":"stop","native_finish_reason":"end_turn"}]}"#))
        XCTAssertEqual(try fine.decode(event("[DONE]")), [.done(.endTurn)])
    }

    /// It rests while it searches the web: what it has goes back as it is, and the rest of the answer follows.
    func testRest() throws {
        let x = try AnthropicWire().exchange(ask("claude-opus-5-6", .low), endpoint: ep, loader: { _ in nil })
        for e in [
            #"{"type":"message_start","message":{"usage":{"input_tokens":50,"output_tokens":1}}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"S1"}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"content_block_start","index":1,"content_block":{"type":"server_tool_use","id":"srv_1","name":"web_search","input":{}}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"query\":\"tides\"}"}}"#,
            #"{"type":"content_block_stop","index":1}"#,
            #"{"type":"content_block_start","index":2,"content_block":{"type":"web_search_tool_result","tool_use_id":"srv_1","content":[{"type":"web_search_result","url":"https://example.com","encrypted_content":"E"}]}}"#,
            #"{"type":"content_block_stop","index":2}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"pause_turn"},"usage":{"output_tokens":30}}"#,
            #"{"type":"message_stop"}"#,
        ] { _ = try x.decoder.decode(event(e)) }
        let next = try XCTUnwrap(x.rest?())
        let b = JSONValue.parse(next.request.httpBody!)!
        XCTAssertEqual(b["messages"]?.arrayValue?.count, 2)
        XCTAssertEqual(b["messages"]?[1]?["role"], "assistant")
        XCTAssertEqual(b["messages"]?[1]?["content"], [
            ["type": "thinking", "thinking": "", "signature": "S1"],
            ["type": "server_tool_use", "id": "srv_1", "name": "web_search", "input": ["query": "tides"]],
            ["type": "web_search_tool_result", "tool_use_id": "srv_1", "content": [["type": "web_search_result", "url": "https://example.com", "encrypted_content": "E"]]],
        ])
        // both halves are counted, and a thought behind something the chat doesn't keep isn't kept either
        var got: [ChatEvent] = []
        for e in [
            #"{"type":"message_start","message":{"usage":{"input_tokens":10,"cache_read_input_tokens":80,"output_tokens":1}}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"So"}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"S2"}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"High at noon."}}"#,
            #"{"type":"content_block_stop","index":1}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":9}}"#,
            #"{"type":"message_stop"}"#,
        ] { got += try next.decoder.decode(event(e)) }
        XCTAssertEqual(got, [.reasoning("So"), .text("High at noon."), .usage(Usage(inputTokens: 140, outputTokens: 39, cacheRead: 80)), .done(.endTurn)])
        XCTAssertNil(next.rest?())
    }

    func testFullContext() throws {
        let d = AnthropicWire().makeDecoder()
        XCTAssertEqual(try d.decode(event(#"{"type":"message_delta","delta":{"stop_reason":"model_context_window_exceeded"},"usage":{"output_tokens":3}}"#)), [.usage(Usage(outputTokens: 3))])
        XCTAssertThrowsError(try d.decode(event(#"{"type":"message_stop"}"#))) { XCTAssertEqual(($0 as? Stopped)?.trouble.kind, .full) }
    }
}
