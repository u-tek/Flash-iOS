import XCTest
@testable import HubKit

final class GeminiTests: XCTestCase {
    let ep = Endpoint(baseURL: URL(string: "https://generativelanguage.googleapis.com/v1beta")!, apiKey: "g")

    func testRequest() throws {
        let call = ToolCall(id: "call_1_x", name: "lookup", argumentsJSON: "{\"q\":\"a\"}", meta: ["thoughtSignature": "TS"])
        let req = ChatRequest(model: "models/gemini-x", system: "sys", messages: [
            Message.user("hi"),
            Message(role: .assistant, parts: [.text("calling"), .toolCall(call)]),
            Message(role: .tool, parts: [.toolResult(ToolResult(callId: "call_1_x", name: "lookup", content: "found"))]),
        ], tools: [ToolSpec(name: "lookup", description: "L", parameters: [
            "type": "object", "additionalProperties": false, "$schema": "x",
            "properties": ["q": ["type": "string", "default": "z"]], "required": ["q"]])],
           maxTokens: 50, reasoning: .low)
        let r = try GeminiWire().makeRequest(req, endpoint: ep, loader: { _ in nil })
        XCTAssertEqual(r.url?.absoluteString,
                       "https://generativelanguage.googleapis.com/v1beta/models/gemini-x:streamGenerateContent?alt=sse")
        XCTAssertEqual(r.value(forHTTPHeaderField: "x-goog-api-key"), "g")
        let b = JSONValue.parse(r.httpBody!)!
        XCTAssertEqual(b["systemInstruction"]?["parts"]?[0]?["text"], "sys")
        XCTAssertEqual(b["generationConfig"]?["maxOutputTokens"], 50)
        XCTAssertEqual(b["generationConfig"]?["thinkingConfig"]?["thinkingBudget"], 1024)
        let decl = b["tools"]?[0]?["functionDeclarations"]?[0]
        XCTAssertNil(decl?["parameters"]?["additionalProperties"])
        XCTAssertNil(decl?["parameters"]?["$schema"])
        XCTAssertNil(decl?["parameters"]?["properties"]?["q"]?["default"])
        XCTAssertEqual(decl?["parameters"]?["required"], ["q"])
        let c = b["contents"]!.arrayValue!
        XCTAssertEqual(c.map { $0["role"]!.stringValue! }, ["user", "model", "user"])
        XCTAssertEqual(c[1]["parts"]?[1]?["functionCall"]?["args"]?["q"], "a")
        XCTAssertEqual(c[1]["parts"]?[1]?["thoughtSignature"], "TS")
        XCTAssertNil(c[1]["parts"]?[1]?["functionCall"]?["id"])
        XCTAssertEqual(c[2]["parts"]?[0]?["functionResponse"]?["response"]?["result"], "found")
        XCTAssertNil(c[2]["parts"]?[0]?["functionResponse"]?["id"])
    }

    func testStream() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47]).base64EncodedString()
        let sse = """
        data: {"candidates":[{"content":{"role":"model","parts":[{"text":"Thinking about it","thought":true}]}}]}

        data: {"candidates":[{"content":{"role":"model","parts":[{"text":"Here"}]}}]}

        data: {"candidates":[{"content":{"role":"model","parts":[{"inlineData":{"mimeType":"image/png","data":"\(png)"}}]}}]}

        data: {"candidates":[{"content":{"role":"model","parts":[{"functionCall":{"name":"f","args":{"n":2}},"thoughtSignature":"SIG"}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":10,"candidatesTokenCount":5,"thoughtsTokenCount":3}}


        """
        let evs = try decodeSSE(sse, with: GeminiWire().makeDecoder())
        XCTAssertEqual(evs.count, 6)
        XCTAssertEqual(evs[0], .reasoning("Thinking about it"))
        XCTAssertEqual(evs[1], .text("Here"))
        XCTAssertEqual(evs[2], .image(data: Data([0x89, 0x50, 0x4E, 0x47]), mimeType: "image/png"))
        guard case .toolCall(let c) = evs[3] else { return XCTFail("no call") }
        XCTAssertEqual(c.name, "f")
        XCTAssertEqual(c.arguments["n"], 2)
        XCTAssertEqual(c.meta["thoughtSignature"], "SIG")
        XCTAssertEqual(evs[4], .usage(Usage(inputTokens: 10, outputTokens: 8)))
        XCTAssertEqual(evs[5], .done(.toolUse))
    }

    func testErrorAndBlocked() {
        XCTAssertThrowsError(try decodeSSE("data: {\"error\":{\"code\":400,\"message\":\"API key not valid\"}}\n\n", with: GeminiWire().makeDecoder()))
        XCTAssertThrowsError(try decodeSSE("data: {\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}\n\n", with: GeminiWire().makeDecoder()))
    }

    func testModelListParsing() {
        let g = Data("""
        {"models":[{"name":"models/gemini-a","supportedGenerationMethods":["generateContent","countTokens"]},
                   {"name":"models/embedding-1","supportedGenerationMethods":["embedContent"]}]}
        """.utf8)
        XCTAssertEqual(ModelLister.parse(g, kind: .gemini), ["gemini-a"])
        let o = Data("{\"object\":\"list\",\"data\":[{\"id\":\"b\"},{\"id\":\"a\"}]}".utf8)
        XCTAssertEqual(ModelLister.parse(o, kind: .openAICompatible), ["a", "b"])
        XCTAssertEqual(Wire.errorMessage(from: Data("{\"error\":{\"message\":\"bad key\"}}".utf8)), "bad key")
        XCTAssertEqual(Wire.errorMessage(from: Data("[{\"error\":{\"message\":\"g\"}}]".utf8)), "g")
    }
}
