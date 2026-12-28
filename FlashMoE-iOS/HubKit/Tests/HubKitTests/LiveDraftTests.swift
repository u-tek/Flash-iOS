import XCTest
@testable import HubKit

final class LiveDraftTests: XCTestCase {
    func testThinkingThenWords() {
        var d = LiveDraft()
        XCTAssertTrue(d.isBlank)
        d.add(.reasoning("Let's "))
        d.add(.reasoning("see.\n"))
        XCTAssertEqual(d.kind, .thinking)
        XCTAssertEqual(d.shown.text, "Let's see.")
        XCTAssertFalse(d.shown.isCode)
        d.add(.text("\n\n"))
        XCTAssertTrue(d.isBlank)
        d.add(.text("<!doctype html>"))
        XCTAssertEqual(d.shown.text, "<!doctype html>")
        XCTAssertTrue(d.shown.isCode)
    }

    func testACallInJSON() {
        var d = LiveDraft()
        d.add(.toolDraft(name: "write_file", json: ##"{"path": "notes/plan.md", "content": "# Plan\n- on"##))
        XCTAssertEqual(d.kind, .call)
        XCTAssertEqual(d.file, "notes/plan.md")
        XCTAssertEqual(d.shown.text, "# Plan\n- on")
        XCTAssertFalse(d.isDone)
        d.add(.toolCall(ToolCall(id: "1", name: "write_file", argumentsJSON: ##"{"path": "notes/plan.md", "content": "# Plan\n- one"}"##)))
        XCTAssertTrue(d.isDone)
        // the next one is another file
        d.add(.toolDraft(name: "write_file", json: ##"{"path": "b.css", "content": "p {"##))
        XCTAssertEqual(d.file, "b.css")
        XCTAssertFalse(d.isDone)
        XCTAssertEqual(LiveDraft.call(#"{"name": "run_javascript", "arguments": {"code": "let a = 1"#).text, "let a = 1")
    }

    func testACallAsModelsOnThePhoneWriteIt() {
        let raw = "\n<function=write_file>\n<parameter=path>\nnotes.md\n</parameter>\n<parameter=content>\n# Plan\n- one"
        XCTAssertEqual(LiveDraft.call(raw).file, "notes.md")
        XCTAssertEqual(LiveDraft.call(raw).text, "# Plan\n- one")
        XCTAssertEqual(LiveDraft.call(raw + "\n</param").text, "# Plan\n- one\n")
        XCTAssertEqual(LiveDraft.call(raw + "\n</parameter>\n</function>").text, "# Plan\n- one")
        XCTAssertEqual(LiveDraft.call(raw + "\n<b>").text, "# Plan\n- one\n<b>")
        XCTAssertNil(LiveDraft.call("<function=write_").text)
    }

    /// The parser of the phone's models gives a long call away while it's still coming.
    func testPhoneModelsTellOfALongCall() {
        var p = QwenToolCallParser(tools: [ToolSpec(name: "write_file", description: "", parameters: ["type": "object"])]), d = LiveDraft(), drafts = 0
        let whole = "<tool_call>\n<function=write_file>\n<parameter=path>\na.txt\n</parameter>\n<parameter=content>\n" + String(repeating: "A line of it.\n", count: 60) + "</parameter>\n</function>\n</tool_call>"
        var rest = Substring(whole), out: [ChatEvent] = []
        while !rest.isEmpty {
            for e in p.feed([.text(String(rest.prefix(7)))]) {
                d.add(e)
                if case .toolDraft = e { drafts += 1; XCTAssertFalse(d.shown.text.contains("<parameter")) } else { out.append(e) }
            }
            rest = rest.dropFirst(7)
        }
        XCTAssertGreaterThan(drafts, 5)
        XCTAssertEqual(d.file, "a.txt")
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(p.calls.first?.arguments["path"]?.stringValue, "a.txt")
    }
}
