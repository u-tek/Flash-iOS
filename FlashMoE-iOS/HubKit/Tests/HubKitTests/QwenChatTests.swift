import XCTest
@testable import HubKit

final class QwenChatTests: XCTestCase {
    static let tools = [
        ToolSpec(name: "web_search", description: "Search the web. Returns \"titles\" & links.",
                 parameters: ["type": "object", "required": ["query"],
                              "properties": ["query": ["type": "string"], "count": ["type": "integer", "description": "How many"]]]),
        ToolSpec(name: "run_python", description: "Run Python code.",
                 parameters: ["type": "object", "required": ["code"], "properties": ["code": ["type": "string"]]]),
    ]

    static func conversation() -> [Message] {
        [
            Message(role: .user, parts: [.text("Weather in Paris?")]),
            Message(role: .assistant, parts: [
                .reasoning("Need search.", signature: nil), .text("Let me check.\n\n"),
                .toolCall(ToolCall(id: "c1", name: "web_search", argumentsJSON: #"{"query":"Paris weather","count":3}"#)),
            ]),
            Message(role: .tool, parts: [.toolResult(ToolResult(callId: "c1", name: "web_search", content: "Sunny, 21°C"))]),
            Message(role: .assistant, parts: [
                .toolCall(ToolCall(id: "c2", name: "run_python", argumentsJSON: #"{"code":"print(21*9/5+32)"}"#)),
                .toolCall(ToolCall(id: "c3", name: "web_search", argumentsJSON: #"{"query":"Paris forecast"}"#)),
            ]),
            Message(role: .tool, parts: [
                .toolResult(ToolResult(callId: "c2", name: "run_python", content: "69.8")),
                .toolResult(ToolResult(callId: "c3", name: "web_search", content: "Rain tomorrow")),
            ]),
        ]
    }

    static let expected: [String: String] = {
        let d = qwenExpectedJSON.data(using: .utf8)!
        return try! JSONSerialization.jsonObject(with: d) as! [String: String]
    }()

    func check(_ got: String, _ key: String, file: StaticString = #filePath, line: UInt = #line) {
        let want = Self.expected[key]!
        if got != want {
            let g = Array(got), w = Array(want)
            let i = (0..<min(g.count, w.count)).first { g[$0] != w[$0] } ?? min(g.count, w.count)
            XCTFail("\(key) differs at \(i): got …\(String(g[max(0, i - 40)..<min(g.count, i + 40)]).debugDescription) want …\(String(w[max(0, i - 40)..<min(w.count, i + 40)]).debugDescription)",
                    file: file, line: line)
        }
    }

    func testQwen4MatchesReferenceEncoder() {
        let msgs = Self.conversation()
        check(QwenChatFormat(style: .qwen4, effort: "low", system: "Be brief.", tools: Self.tools).prompt(msgs), "q4_low")
        check(QwenChatFormat(style: .qwen4, effort: "off", system: "Be brief.", tools: Self.tools).prompt(msgs), "q4_off")
        check(QwenChatFormat(style: .qwen4, effort: "high", system: "Be brief.").prompt([msgs[0]]), "q4_notools")
    }

    func testQwen35MatchesChatTemplate() {
        let msgs = Self.conversation()
        check(QwenChatFormat(style: .qwen35, effort: "low", system: "Be brief.", tools: Self.tools).prompt(msgs), "q35_tools")
        check(QwenChatFormat(style: .qwen35, effort: "off", system: "Be brief.", tools: Self.tools).prompt(msgs), "q35_off")
        check(QwenChatFormat(style: .qwen35, effort: "low", system: "Be brief.").prompt([msgs[0]]), "q35_notools")
    }

    /// Continuing a cached context gives the same text as rendering it whole.
    func testContinuationMatchesFullPrompt() {
        for style in [QwenStyle.qwen4, .qwen35] {
            let f = QwenChatFormat(style: style, effort: "low", system: "Be brief.", tools: Self.tools)
            let msgs = Self.conversation()
            let upToCall = f.prompt(Array(msgs.prefix(4)))
            // context = everything before the last assistant turn's end marker
            let full = f.prompt(msgs)
            let cut = full.range(of: "</tool_call><|im_end|>", options: .backwards)!
            let cached = String(full[..<cut.lowerBound]) + "</tool_call>"
            XCTAssertEqual(cached + f.continuation([msgs[4]]), full, "\(style)")
            XCTAssertTrue(upToCall.hasSuffix(f.generationPrompt))
        }
    }

    func testToolResultsAreClipped() {
        var f = QwenChatFormat(style: .qwen4, effort: "low", system: nil)
        f.toolResultLimit = 10
        let m = Message(role: .tool, parts: [.toolResult(ToolResult(callId: "x", name: "t", content: String(repeating: "a", count: 25)))])
        XCTAssertTrue(f.continuation([m]).contains("aaaaaaaaaa\n[… cut: 15 more characters]\n<|im_end|>"))
    }

    // MARK: Parser

    func feedAll(_ chunks: [String], tools: [ToolSpec] = QwenChatTests.tools) -> (events: [ChatEvent], calls: [ToolCall]) {
        var p = QwenToolCallParser(tools: tools)
        var out: [ChatEvent] = []
        for c in chunks { out += p.feed([.text(c)]) }
        out += p.finish()
        return (out, p.calls)
    }

    func text(_ events: [ChatEvent]) -> String {
        events.compactMap { if case .text(let t) = $0 { return t }; return nil }.joined()
    }

    func testParsesXMLCallsSplitAcrossChunks() {
        let s = "Let me check.\n\n<tool_call>\n<function=web_search>\n<parameter=query>\nParis weather\n</parameter>\n<parameter=count>\n3\n</parameter>\n</function>\n</tool_call>\n<tool_call>\n<function=run_python>\n<parameter=code>\nfor i in range(3):\n    print(i)\n\n</parameter>\n</function>\n</tool_call>"
        // every chunking at 1..7 characters gives the same result
        for size in 1...7 {
            var chunks: [String] = []
            var i = s.startIndex
            while i < s.endIndex {
                let j = s.index(i, offsetBy: size, limitedBy: s.endIndex) ?? s.endIndex
                chunks.append(String(s[i..<j])); i = j
            }
            let r = feedAll(chunks)
            XCTAssertEqual(text(r.events), "Let me check.\n\n", "size \(size)")
            XCTAssertEqual(r.calls.count, 2)
            XCTAssertEqual(r.calls[0].name, "web_search")
            XCTAssertEqual(r.calls[0].arguments, ["query": "Paris weather", "count": 3])
            XCTAssertEqual(r.calls[1].arguments["code"], .string("for i in range(3):\n    print(i)\n"))
        }
    }

    func testTypesFollowTheSchema() {
        let spec = ToolSpec(name: "f", description: "", parameters: ["type": "object", "properties": [
            "s": ["type": "string"], "n": ["type": "number"], "b": ["type": "boolean"],
            "o": ["type": "object"], "a": ["type": ["array", "null"]],
        ]])
        let body = "<function=f>\n<parameter=s>\n42\n</parameter>\n<parameter=n>\n2.5\n</parameter>\n<parameter=b>\nTrue\n</parameter>\n<parameter=o>\n{\"k\": 1}\n</parameter>\n<parameter=a>\n[1, \"x\"]\n</parameter>\n<parameter=extra>\n7\n</parameter>\n</function>"
        let c = QwenToolCallParser.parse(body, specs: ["f": spec])!
        XCTAssertEqual(c.arguments, ["s": "42", "n": 2.5, "b": true, "o": ["k": 1], "a": [1, "x"], "extra": 7])
    }

    func testJSONFormAndMissingCloseTags() {
        let r = feedAll(["<tool_call>\n{\"name\": \"web_search\", \"arguments\": {\"query\": \"q\"}}\n</tool_call>"])
        XCTAssertEqual(r.calls.first?.arguments, ["query": "q"])
        // cut off by the token limit before </tool_call>
        let r2 = feedAll(["<tool_call>\n<function=web_search>\n<parameter=query>\nabc"])
        XCTAssertEqual(r2.calls.first?.arguments, ["query": "abc"])
        // nonsense inside the tags stays visible as text
        let r3 = feedAll(["<tool_call>oops</tool_call> done"])
        XCTAssertTrue(r3.calls.isEmpty)
        XCTAssertEqual(text(r3.events), "<tool_call>oops</tool_call> done")
    }

    func testNoToolsPassesTextThrough() {
        let r = feedAll(["a <tool_call>b"], tools: [])
        XCTAssertEqual(text(r.events), "a <tool_call>b")
        XCTAssertTrue(r.calls.isEmpty)
    }

    func testPartialTagAtEndIsReleased() {
        let r = feedAll(["see <tool_c"])
        XCTAssertEqual(text(r.events), "see <tool_c")
    }

    func testPyJSON() {
        XCTAssertEqual(PyJSON.dump(["b": [1, 2.5, true, .null], "a": "é\"\n\u{01}/"]),
                       #"{"a": "é\"\n\u0001/", "b": [1, 2.5, true, null]}"#)
    }
}
