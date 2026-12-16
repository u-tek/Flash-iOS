import XCTest
@testable import HubKit

final class MCPTests: XCTestCase {
    func testExtractFromSSEAndJSON() throws {
        let sse = "event: message\ndata: {\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\"}\n\nevent: message\ndata: {\"jsonrpc\":\"2.0\",\"id\":3,\"result\":{\"tools\":[{\"name\":\"t\"}]}}\n\n"
        let r = try MCPClient.extractResult(Data(sse.utf8), contentType: "text/event-stream", id: 3)
        XCTAssertEqual(r["tools"]?[0]?["name"], "t")
        let json = "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"ok\":true}}"
        XCTAssertEqual(try MCPClient.extractResult(Data(json.utf8), contentType: "application/json", id: 1)["ok"], true)
        let err = "{\"jsonrpc\":\"2.0\",\"id\":2,\"error\":{\"code\":-32601,\"message\":\"Method not found\"}}"
        XCTAssertThrowsError(try MCPClient.extractResult(Data(err.utf8), contentType: "application/json", id: 2))
    }

    func testCallResultParsing() {
        let r: JSONValue = ["content": [["type": "text", "text": "hello"],
                                        ["type": "image", "data": .string(Data([1, 2]).base64EncodedString()), "mimeType": "image/png"]],
                            "isError": false]
        let out = MCPClient.parseCallResult(r)
        XCTAssertEqual(out.text, "hello")
        XCTAssertEqual(out.images.count, 1)
        XCTAssertFalse(out.isError)
    }

    func testToolNames() {
        XCTAssertEqual(mcpToolName(server: "My GitHub", tool: "create.issue"), "My_GitHub__create_issue")
        XCTAssertLessThanOrEqual(mcpToolName(server: String(repeating: "s", count: 50), tool: String(repeating: "t", count: 80)).count, 64)
    }
}
