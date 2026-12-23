import XCTest
@testable import HubKit

final class InterruptedTests: XCTestCase {
    private let a = ToolCall(id: "a", name: "web_search", argumentsJSON: "{}"), b = ToolCall(id: "b", name: "read_page", argumentsJSON: "{}")

    func testClosesCallsLeftOpen() {
        let asked = Message(role: .assistant, parts: [.text("Looking."), .toolCall(a), .toolCall(b)])
        // stopped with one of two done, then a new message
        let out = Message.closingCalls([.user("hi"), asked, .user("never mind")], finished: [ToolResult(callId: "a", name: "web_search", content: "found")])
        XCTAssertEqual(out.map(\.role), [.user, .assistant, .tool, .user])
        XCTAssertEqual(out[2].toolResults.map(\.content), ["found", "Stopped before it finished."])
        XCTAssertEqual(out[2].toolResults.map(\.isError), [false, true])
        // at the very end too, and a second time changes nothing
        XCTAssertEqual(Message.closingCalls([asked]).map(\.role), [.assistant, .tool])
        XCTAssertEqual(Message.closingCalls(out), out)
    }

    func testFillsAHalfAnsweredStep() {
        let asked = Message(role: .assistant, parts: [.toolCall(a), .toolCall(b)])
        let half = Message(role: .tool, parts: [.toolResult(ToolResult(callId: "a", name: "web_search", content: "found"))])
        let out = Message.closingCalls([asked, half])
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[1].toolResults.map(\.callId), ["a", "b"])
    }

    func testLeavesAFinishedChatAlone() {
        let asked = Message(role: .assistant, parts: [.toolCall(a)])
        let done = Message(role: .tool, parts: [.toolResult(ToolResult(callId: "a", name: "web_search", content: "found"))])
        let chat = [Message.user("hi"), asked, done, Message(role: .assistant, parts: [.text("There.")])]
        XCTAssertEqual(Message.closingCalls(chat), chat)
    }

    func testReadsOnlyWhatIsNew() {
        let held = ["H:x", "user:hi", "assistant:Hello there"]
        XCTAssertEqual(HeldChat.read(held, cut: false, now: held + ["user:more"]), 3)
        XCTAssertNil(HeldChat.read(held, cut: false, now: held), "nothing new to read")
        XCTAssertNil(HeldChat.read(held, cut: false, now: ["H:x", "user:hi", "assistant:Hello", "user:more"]))
        XCTAssertNil(HeldChat.read([], cut: true, now: held))
    }

    func testReadsOnFromAStoppedReply() {
        let held = ["H:x", "user:hi", "assistant:Hello there, how"]
        // the screen was a word behind, or level
        XCTAssertEqual(HeldChat.read(held, cut: true, now: ["H:x", "user:hi", "assistant:Hello there", "user:stop, do this"]), 3)
        XCTAssertEqual(HeldChat.read(held, cut: true, now: held + ["user:stop, do this"]), 3)
        // stopped while thinking: the chat has no reply at all
        XCTAssertEqual(HeldChat.read(["H:x", "user:hi", "assistant:"], cut: true, now: ["H:x", "user:hi", "user:do this"]), 2)
        // changed since, or a tool call was cut
        XCTAssertNil(HeldChat.read(held, cut: true, now: ["H:x", "user:hi", "assistant:Good day", "user:do this"]))
        XCTAssertNil(HeldChat.read(held, cut: true, now: ["H:x", "user:hey", "assistant:Hello there", "user:do this"]))
        XCTAssertNil(HeldChat.read(["H:x", "user:hi", "assistant:"], cut: true, now: ["H:x", "user:hi", "assistant:|call:a:{}", "tool:|result:x"]))
        XCTAssertNil(HeldChat.read(held, cut: true, now: ["H:x", "user:hi", "assistant:Hello there"]), "nothing new to read")
    }

    /// A reply stopped while thinking, closed and followed by a message, reads like the
    /// template's own version of that chat.
    func testClosesThinkingThatWasCut() {
        for style in [QwenStyle.qwen4, .qwen35] {
            let f = QwenChatFormat(style: style, effort: "low", system: nil, tools: [])
            let cut = Message(role: .assistant, parts: [.reasoning("Let me see", signature: nil)])
            let written = f.prompt([.user("hi")]) + "Let me see" + f.thinkEnd + "<|im_end|>\n"
            XCTAssertEqual(written, f.prompt([.user("hi")]).replacingOccurrences(of: f.generationPrompt, with: "") + f.assistant(cut, afterLastQuery: true), "\(style)")
        }
    }
}
