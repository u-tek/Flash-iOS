/*
 * InklingChatTests.swift — Inkling 2's chat format, against what the template in the model's own
 * file (ISTA-DASLab/Inkling-2-Mini-GSQ-RCO-GGUF) makes of the same chats with Jinja.
 */

import XCTest
@testable import LocalEngines

final class InklingChatTests: XCTestCase {
    private let tool: [String: any Sendable] = ["type": "function", "function": [
        "name": "get_weather", "description": "The weather in a city / place",
        "parameters": ["type": "object", "properties": ["city": ["type": "string"] as [String: any Sendable]] as [String: any Sendable],
                       "required": ["city"]] as [String: any Sendable]] as [String: any Sendable]]
    private let brief = LocalMessage(role: "system", content: "Be brief.")

    func testPrompts() {
        XCTAssertEqual(InklingChat.prompt([brief, LocalMessage(role: "user", content: "Hi")], thinking: false), #"""
<|message_system|><|content_text|>Be brief.<|end_message|><|message_system|><|content_text|>Thinking effort level: 0<|end_message|><|message_user|><|content_text|>Hi<|end_message|>
"""#)
        XCTAssertEqual(InklingChat.prompt([LocalMessage(role: "user", content: "Hi"), LocalMessage(role: "assistant", content: "Hello é"),
                                           LocalMessage(role: "user", content: "And?\nMore")], thinking: true), #"""
<|message_system|><|content_text|>Thinking effort level: 0.7<|end_message|><|message_user|><|content_text|>Hi<|end_message|><|message_model|><|content_text|>Hello é<|end_message|><|content_model_end_sampling|><|message_user|><|content_text|>And?
More<|end_message|>
"""#)
        XCTAssertEqual(InklingChat.prompt([brief], thinking: false), #"""
<|message_system|><|content_text|>Be brief.<|end_message|><|message_system|><|content_text|>Thinking effort level: 0<|end_message|>
"""#)
        XCTAssertEqual(InklingChat.prompt([
            brief, LocalMessage(role: "user", content: "Weather?"),
            LocalMessage(role: "assistant", content: "", toolCalls: [LocalToolCall(id: "a", name: "get_weather", argumentsJSON: #"{"city":"Tokyo","days":2,"rain":true}"#)]),
            LocalMessage(role: "tool", content: "21 °C", toolCallId: "a", toolName: "get_weather")], tools: [tool], thinking: false), #"""
<|message_system|>tool_declare<|content_xml|>[{"description":"The weather in a city / place","name":"get_weather","parameters":{"properties":{"city":{"type":"string"}},"required":["city"],"type":"object"},"type":"function"}]<|end_message|><|message_system|><|content_text|>Be brief.<|end_message|><|message_system|><|content_text|>Thinking effort level: 0<|end_message|><|message_user|><|content_text|>Weather?<|end_message|><|message_model|>get_weather<|content_invoke_tool_json|>{"name":"get_weather","args":{"city":"Tokyo","days":2,"rain":true}}<|end_message|><|content_model_end_sampling|><|message_tool|>get_weather<|content_text|>21 °C<|end_message|>
"""#)
    }

    private func read(_ parts: [String]) -> (text: String, calls: [LocalToolCall]) {
        var text = "", calls: [LocalToolCall] = []
        let r = InklingChat.Reader { e in
            switch e {
            case .text(let s): text += s
            case .toolCall(let c): calls.append(c)
            default: break
            }
        }
        for p in parts { if InklingChat.marks.contains(p) { r.mark(p) } else { r.write(p) } }
        r.finish()
        return (text, calls)
    }

    func testReplies() {
        let m = InklingChat.model, t = InklingChat.text, end = InklingChat.endMessage
        XCTAssertEqual(read([m, t, "Par", "is", end]).text, "Paris")
        XCTAssertEqual(read([m, InklingChat.thinking, "Hmm", end, m, t, "Paris", end]).text, "<think>\nHmm\n</think>\n\nParis")
        XCTAssertEqual(read([m, t, "One", end, m, t, "Two", end]).text, "One\n\nTwo")
        let one = read([m, "get_weather", InklingChat.callJSON, #"{"name":"get_weather","#, #""args":{"city":"Tokyo"}}"#, end])
        XCTAssertEqual(one.text, "")
        XCTAssertEqual(one.calls, [LocalToolCall(name: "get_weather", argumentsJSON: #"{"city":"Tokyo"}"#)])
        // the reply stopped at the length limit: the call is whole, or it is shown as it is
        XCTAssertEqual(read([m, "f", InklingChat.callJSON, #"{"name":"f","args":{}}"#]).calls, [LocalToolCall(name: "f", argumentsJSON: "{}")])
        XCTAssertEqual(read([m, "f", InklingChat.callJSON, #"{"name":"f","ar"#]).text, #"{"name":"f","ar"#)
    }

    func testOnlyItsOwnTemplate() {
        XCTAssertTrue(InklingChat.speaks("… <|message_model|> <|content_invoke_tool_json|> <|content_model_end_sampling|>"))
        XCTAssertFalse(InklingChat.speaks("<|im_start|>assistant"))
        XCTAssertFalse(InklingChat.speaks(nil))
    }
}
