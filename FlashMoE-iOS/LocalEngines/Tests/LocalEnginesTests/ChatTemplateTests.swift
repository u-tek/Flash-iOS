import XCTest
@testable import LocalEngines

final class ChatTemplateTests: XCTestCase {
    private func render(_ t: String, tools: [[String: any Sendable]] = []) throws -> String {
        try ChatTemplate.render(t, messages: [["role": "user", "content": "Hi"]], tools: tools, thinking: false, bos: "<s>", eos: "</s>")
    }

    func testSpaceGoesWhereTheTemplateSaysSo() throws {
        XCTAssertEqual(try render("\n\n{%- set a = 1 -%}\n  <x> {{- messages[0].content -}} \n</x>"), "<x>Hi</x>")
        // a "{" of the text right before a mark
        XCTAssertEqual(try render("p:{ {%- if true -%} {%- set a = 1 -%} {% endif -%}\n q:{{- 1 }}}"), "p:{q:1}")
    }

    func testToolFieldsKeepTheirUsualOrder() throws {
        let tool: [String: any Sendable] = ["type": "function", "function": [
            "parameters": ["required": ["city"], "type": "object", "properties": ["city": ["type": "string"] as [String: any Sendable]] as [String: any Sendable]] as [String: any Sendable],
            "description": "Weather", "name": "get_weather"] as [String: any Sendable]]
        XCTAssertEqual(try render("{{ tools[0] | tojson }}", tools: [tool]),
                       #"{"type": "function", "function": {"name": "get_weather", "description": "Weather", "parameters": {"type": "object", "properties": {"city": {"type": "string"}}, "required": ["city"]}}}"#)
    }
}
