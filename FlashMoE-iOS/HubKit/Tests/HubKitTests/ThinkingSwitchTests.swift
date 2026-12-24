import XCTest
@testable import HubKit

final class ThinkingSwitchTests: XCTestCase {
    func testThinkingIsSwitchedOffWhereThePromptIsMade() throws {
        var wire = OpenAIWire()
        let at = Endpoint(baseURL: URL(string: "http://100.64.0.1:8799/v1")!, apiKey: "k")
        func sent(_ r: ReasoningEffort?) throws -> [String: Any] {
            let q = ChatRequest(model: "m", messages: [.user("hi")], reasoning: r)
            return try JSONSerialization.jsonObject(with: wire.makeRequest(q, endpoint: at, loader: { _ in nil }).httpBody ?? Data()) as? [String: Any] ?? [:]
        }
        XCTAssertNil(try sent(.off)["chat_template_kwargs"])
        wire.switchesThinking = true
        XCTAssertEqual((try sent(.off)["chat_template_kwargs"] as? [String: Bool])?["enable_thinking"], false)
        XCTAssertNil(try sent(nil)["chat_template_kwargs"])
    }
}
