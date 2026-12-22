import XCTest
@testable import HubKit

final class ReadAheadTests: XCTestCase {
    func testSettled() {
        XCTAssertEqual(ReadAheadText.settled("What is the capi"), "What is the")
        XCTAssertEqual(ReadAheadText.settled("What is "), "What is")
        XCTAssertEqual(ReadAheadText.settled("Wha"), "")
        XCTAssertEqual(ReadAheadText.settled("a  b"), "", "two spaces are one piece to the model")
        XCTAssertEqual(ReadAheadText.settled("one two\n\n three"), "one", "no cut next to a line break")
    }

    func testPiecesJoinUp() {
        let s = "The quick brown fox jumps over the lazy dog, and then it  sleeps\n\n for a very long time under the old oak tree by the river."
        let p = ReadAheadText.pieces(Substring(s), size: 20)
        XCTAssertGreaterThan(p.count, 3)
        XCTAssertEqual(p.joined(), s)
        for x in p.dropFirst() { XCTAssertTrue(x.hasPrefix(" ") && !x.dropFirst().first!.isWhitespace) }
        XCTAssertEqual(ReadAheadText.pieces("short"), ["short"])
        XCTAssertEqual(ReadAheadText.pieces(""), [])
    }

    func testOpeningIsAPrefixOfTheRealPrompt() {
        for style in [QwenStyle.qwen4, .qwen35] {
            for effort in ["off", "low"] {
                let f = QwenChatFormat(style: style, effort: effort, system: "Be brief.", tools: [], userText: { $0.text })
                let history: [Message] = [.user("Hi"), Message(role: .assistant, parts: [.text("Hello!")])]
                let typed = history + [.user("How tall is the")], sent = history + [.user("How tall is the Eiffel Tower?")]
                let o = f.opening(typed, continuing: false)!
                XCTAssertEqual(o.typed, "How tall is the")
                XCTAssertTrue(f.prompt(sent).hasPrefix(o.head + o.typed))
                let c = f.opening([typed.last!], continuing: true)!
                XCTAssertTrue(f.continuation([sent.last!]).hasPrefix(c.head + c.typed))
            }
        }
    }
}
