import XCTest
@testable import HubKit

final class AnthropicTests: XCTestCase {
    let ep = Endpoint(baseURL: URL(string: "https://api.anthropic.com/v1")!, apiKey: "k")

    func testRequestMergesToolResultsAndKeepsThinking() throws {
        let pdf = Attachment(kind: .pdf, mimeType: "application/pdf", fileName: "d.pdf", displayName: "d.pdf", byteCount: 1)
        let c1 = ToolCall(id: "toolu_1", name: "a", argumentsJSON: "{\"x\":1}")
        let c2 = ToolCall(id: "toolu_2", name: "b", argumentsJSON: "not json")
        let req = ChatRequest(model: "claude-x", system: "sys", messages: [
            Message.user("read", attachments: [pdf]),
            Message(role: .assistant, parts: [.reasoning("plan", signature: "SIG"), .text("ok "), .toolCall(c1), .toolCall(c2)]),
            Message(role: .tool, parts: [.toolResult(ToolResult(callId: "toolu_1", name: "a", content: "r1")),
                                         .toolResult(ToolResult(callId: "toolu_2", name: "b", content: "bad", isError: true))]),
            Message.user("and?"),
            Message(role: .assistant, parts: [], error: "failed"),
        ], tools: [ToolSpec(name: "a", description: "A", parameters: ["type": "object"])], maxTokens: 1000,
           temperature: 0.5, reasoning: .medium, nativeWebSearch: true)
        let r = try AnthropicWire().makeRequest(req, endpoint: ep, loader: { _ in Data("%PDF".utf8) })
        XCTAssertEqual(r.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(r.value(forHTTPHeaderField: "x-api-key"), "k")
        XCTAssertEqual(r.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
        let b = JSONValue.parse(r.httpBody!)!
        XCTAssertEqual(b["system"], "sys")
        XCTAssertEqual(b["thinking"]?["budget_tokens"], 8192)
        XCTAssertEqual(b["max_tokens"], 16384)          // raised above the thinking budget
        XCTAssertNil(b["temperature"])                     // not allowed with thinking
        XCTAssertEqual(b["tools"]?[1]?["type"], "web_search_20250305")
        let msgs = b["messages"]!.arrayValue!
        XCTAssertEqual(msgs.map { $0["role"]!.stringValue! }, ["user", "assistant", "user"])
        XCTAssertEqual(msgs[0]["content"]?[0]?["type"], "document")
        let a = msgs[1]["content"]!.arrayValue!
        XCTAssertEqual(a.map { $0["type"]!.stringValue! }, ["thinking", "text", "tool_use", "tool_use"])
        XCTAssertEqual(a[0]["signature"], "SIG")
        XCTAssertEqual(a[2]["input"]?["x"], 1)
        XCTAssertEqual(a[3]["input"], .object([:]))
        // tool results and the next user text merge into one user turn
        let u = msgs[2]["content"]!.arrayValue!
        XCTAssertEqual(u.map { $0["type"]!.stringValue! }, ["tool_result", "tool_result", "text"])
        XCTAssertEqual(u[1]["is_error"], true)
    }

    func testStream() throws {
        let sse = """
        event: message_start
        data: {"type":"message_start","message":{"id":"m","usage":{"input_tokens":25,"output_tokens":1}}}

        event: content_block_start
        data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"Let me"}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"EqQ"}}

        event: content_block_stop
        data: {"type":"content_block_stop","index":0}

        event: content_block_start
        data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}

        event: ping
        data: {"type": "ping"}

        event: content_block_delta
        data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Checking."}}

        event: content_block_stop
        data: {"type":"content_block_stop","index":1}

        event: content_block_start
        data: {"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"toolu_9","name":"get_weather","input":{}}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\\"city\\": \\"Pa"}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"ris\\"}"}}

        event: content_block_stop
        data: {"type":"content_block_stop","index":2}

        event: message_delta
        data: {"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":89}}

        event: message_stop
        data: {"type":"message_stop"}


        """
        let evs = try decodeSSE(sse, with: AnthropicWire().makeDecoder())
        XCTAssertEqual(evs, [
            .reasoning("Let me"), .reasoningSignature("EqQ"), .text("Checking."),
            .toolCall(ToolCall(id: "toolu_9", name: "get_weather", argumentsJSON: "{\"city\": \"Paris\"}")),
            .usage(Usage(inputTokens: 25, outputTokens: 89)), .done(.toolUse),
        ])
    }

    func testStreamError() {
        let sse = "event: error\ndata: {\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\",\"message\":\"Overloaded\"}}\n\n"
        XCTAssertThrowsError(try decodeSSE(sse, with: AnthropicWire().makeDecoder())) { e in
            XCTAssertEqual((e as? ProviderError)?.message, "Overloaded")
        }
    }

    func testApplyBuildsMessage() throws {
        var m = Message(role: .assistant, parts: [])
        for ev in [ChatEvent.reasoning("a"), .reasoning("b"), .reasoningSignature("S"), .text("x"), .text("y")] {
            Agent.apply(ev, to: &m, saveImage: { _, _ in nil })
        }
        XCTAssertEqual(m.parts, [.reasoning("ab", signature: "S"), .text("xy")])
    }
}
