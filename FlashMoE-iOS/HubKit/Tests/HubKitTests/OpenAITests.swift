import XCTest
@testable import HubKit

final class OpenAITests: XCTestCase {
    let ep = Endpoint(baseURL: URL(string: "https://api.example.com/v1")!, apiKey: "sk-test")

    func body(_ r: URLRequest) -> JSONValue { JSONValue.parse(r.httpBody!)! }

    func testRequest() throws {
        let img = Attachment(kind: .image, mimeType: "image/png", fileName: "a.png", displayName: "a.png", byteCount: 3)
        let call = ToolCall(id: "call_1", name: "web_search", argumentsJSON: "{\"query\":\"x\"}")
        let req = ChatRequest(model: "gpt-x", system: "Be brief.", messages: [
            Message.user("What is this?", attachments: [img]),
            Message(role: .assistant, parts: [.reasoning("hmm", signature: nil), .toolCall(call)]),
            Message(role: .tool, parts: [.toolResult(ToolResult(callId: "call_1", name: "web_search", content: "results"))]),
            Message.user("thanks"),
        ], tools: [ToolSpec(name: "web_search", description: "Search", parameters: ["type": "object"])], maxTokens: 100,
           reasoning: .high)
        let wire = OpenAIWire(options: .init(streamUsage: true, maxTokensField: "max_completion_tokens", supportsReasoningEffort: true))
        let r = try wire.makeRequest(req, endpoint: ep, loader: { _ in Data([1, 2, 3]) })
        XCTAssertEqual(r.url?.absoluteString, "https://api.example.com/v1/chat/completions")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test")
        let b = body(r)
        XCTAssertEqual(b["max_completion_tokens"], 100)
        XCTAssertEqual(b["reasoning_effort"], "high")
        XCTAssertEqual(b["stream_options"]?["include_usage"], true)
        let msgs = b["messages"]!.arrayValue!
        XCTAssertEqual(msgs.count, 5)
        XCTAssertEqual(msgs[0]["role"], "system")
        XCTAssertEqual(msgs[1]["content"]?[0]?["type"], "image_url")
        XCTAssertEqual(msgs[1]["content"]?[0]?["image_url"]?["url"], "data:image/png;base64,AQID")
        XCTAssertEqual(msgs[1]["content"]?[1]?["text"], "What is this?")
        XCTAssertEqual(msgs[2]["content"], .null)
        XCTAssertEqual(msgs[2]["tool_calls"]?[0]?["function"]?["arguments"], "{\"query\":\"x\"}")
        XCTAssertEqual(msgs[3]["role"], "tool")
        XCTAssertEqual(msgs[3]["tool_call_id"], "call_1")
        XCTAssertEqual(msgs[4]["content"], "thanks")
        XCTAssertEqual(b["tools"]?[0]?["function"]?["name"], "web_search")
    }

    func testDefaultOptionsOmitExtras() throws {
        let r = try OpenAIWire().makeRequest(ChatRequest(model: "m", messages: [.user("hi")], maxTokens: 5, reasoning: .low),
                                             endpoint: Endpoint(baseURL: URL(string: "http://10.0.0.2:1234/v1")!, apiKey: nil),
                                             loader: { _ in nil })
        let b = body(r)
        XCTAssertNil(b["stream_options"])
        XCTAssertNil(b["reasoning_effort"])
        XCTAssertEqual(b["max_tokens"], 5)
        XCTAssertNil(r.value(forHTTPHeaderField: "Authorization"))
    }

    func testStreamTextReasoningToolsUsage() throws {
        let sse = """
        data: {"choices":[{"index":0,"delta":{"role":"assistant","content":""}}]}

        data: {"choices":[{"index":0,"delta":{"reasoning_content":"think"}}]}

        data: {"choices":[{"index":0,"delta":{"content":"Hel"}}]}

        data: {"choices":[{"index":0,"delta":{"content":"lo"}}]}

        data: {"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"id":"call_a","type":"function","function":{"name":"get_","arguments":""}}]}}]}

        data: {"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"function":{"name":"time","arguments":"{\\"tz\\":"}}]}}]}

        data: {"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\\"UTC\\"}"}}]}}]}

        data: {"choices":[{"index":0,"delta":{},"finish_reason":"tool_calls"}]}

        data: {"choices":[],"usage":{"prompt_tokens":12,"completion_tokens":7}}

        data: [DONE]


        """
        let evs = try decodeSSE(sse, with: OpenAIWire().makeDecoder())
        XCTAssertEqual(evs, [
            .reasoning("think"), .text("Hel"), .text("lo"),
            .usage(Usage(inputTokens: 12, outputTokens: 7)),
            .toolCall(ToolCall(id: "call_a", name: "get_time", argumentsJSON: "{\"tz\":\"UTC\"}")),
            .done(.toolUse),
        ])
    }

    func testStreamErrorChunk() {
        let sse = "data: {\"error\":{\"message\":\"Rate limit\"}}\n\n"
        XCTAssertThrowsError(try decodeSSE(sse, with: OpenAIWire().makeDecoder())) { e in
            XCTAssertEqual((e as? ProviderError)?.message, "Rate limit")
        }
    }

    func testLengthStop() throws {
        let sse = "data: {\"choices\":[{\"delta\":{\"content\":\"a\"},\"finish_reason\":\"length\"}]}\n\n"
        XCTAssertEqual(try decodeSSE(sse, with: OpenAIWire().makeDecoder()), [.text("a"), .done(.maxTokens)])
    }

    /// A long file on its way shows before it's all there.
    func testLongToolCallsAreDrafted() throws {
        let long = String(repeating: "a", count: 700), start = "{\"path\":\"x\",\"content\":\""
        let d = OpenAIWire().makeDecoder()
        var got: [ChatEvent] = []
        for (i, part) in [start, long, "\"}"].enumerated() {
            let j: JSONValue = ["choices": .array([["delta": ["tool_calls": .array([["index": 0, "function": ["name": .string(i == 0 ? "write_file" : ""), "arguments": .string(part)]]])]]])]
            got += try d.decode(SSEEvent(event: nil, data: j.jsonString))
        }
        XCTAssertEqual(got, [.toolDraft(name: "write_file", json: start + long)])
    }
}
