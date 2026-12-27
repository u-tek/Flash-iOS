import XCTest
@testable import HubKit

final class ComparingTests: XCTestCase {
    private func reply(_ t: String) -> Message { Message(role: .assistant, parts: [.text(t)]) }

    func testTheLastQuestionAndItsReply() {
        let msgs = [Message.user("a"), reply("A"), Message.user("b"), reply("B")]
        let q = Comparing.last(in: msgs)
        XCTAssertEqual(q?.asked.text, "b")
        XCTAssertEqual(q?.reply?.text, "B")
        XCTAssertEqual(q?.before.count, 2)
        XCTAssertEqual(q?.messages.count, 3)
        XCTAssertNil(Comparing.last(in: []))
    }

    func testWhatToolsFoundGoesAlong() {
        let call = Message(role: .assistant, parts: [.toolCall(ToolCall(id: "1", name: "web_search", argumentsJSON: "{}"))])
        let found = Message(role: .tool, parts: [.toolResult(ToolResult(callId: "1", name: "web_search", content: String(repeating: "x", count: 30))),
                                                 .toolResult(ToolResult(callId: "2", name: "read", content: "no", isError: true))])
        let q = Comparing.last(in: [.user("q"), call, found, reply("done")], most: 20)
        XCTAssertEqual(q?.found, String(repeating: "x", count: 20))
        XCTAssertEqual(q?.reply?.text, "done")
        XCTAssertTrue(q?.messages.last?.text.contains("<found>") == true)
        XCTAssertEqual(q?.asked.text, "q", "what's shown stays as it was asked")
    }

    func testAFailedReplyIsNone() {
        var bad = reply("half"); bad.error = "no"
        XCTAssertNil(Comparing.last(in: [.user("q"), bad])?.reply)
    }

    func testKeepingReplacesOrAdds() {
        let a = Message.user("a"), b = Message.user("b"), new = Message.user("c")
        let msgs = [a, reply("A1"), reply("A2"), b, reply("B")]
        XCTAssertEqual(Comparing.keeping(reply("X"), to: b, in: msgs).map(\.text), ["a", "A1", "A2", "b", "X"])
        XCTAssertEqual(Comparing.keeping(reply("X"), to: a, in: msgs).map(\.text), ["a", "X", "b", "B"])
        XCTAssertEqual(Comparing.keeping(reply("X"), to: new, in: msgs).map(\.text), ["a", "A1", "A2", "b", "B", "c", "X"])
    }

    func testNothingPrivateGoesToACloudByItself() {
        XCTAssertFalse(Comparing.mayGo(from: .phone, to: .cloud("X")))
        XCTAssertFalse(Comparing.mayGo(from: .computer("PC"), to: .cloud("X")))
        XCTAssertTrue(Comparing.mayGo(from: .phone, to: .computer("PC")))
        XCTAssertTrue(Comparing.mayGo(from: .cloud("X"), to: .phone))
    }

    func testOneAtATimeOnTheSameDevice() {
        let lines = [Comparing.line(.phone), Comparing.line(.phone), Comparing.line(.cloud("A")), Comparing.line(.cloud("B"))]
        XCTAssertEqual(Comparing.starting(lines, waiting: [0, 1, 2, 3], running: []), [0, 2, 3])
        XCTAssertEqual(Comparing.starting(lines, waiting: [1], running: [0]), [])
        XCTAssertEqual(Comparing.starting(lines, waiting: [1], running: [2]), [1])
    }

    func testTime() {
        XCTAssertEqual(Comparing.time(3.21), "3.2 s")
        XCTAssertEqual(Comparing.time(72), "1:12")
    }
}
