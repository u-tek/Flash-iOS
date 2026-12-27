import XCTest
@testable import HubKit

final class GoingOnTests: XCTestCase {
    private func joined(_ old: String, _ pieces: [String]) -> String {
        var s = Seam(after: old), out = s.kept
        for p in pieces { out += s.add(p) }
        return out + s.finish()
    }

    func testGoesOnFromTheSameWord() {
        // cut in the middle of a word: that word is written again
        XCTAssertEqual(joined("A compressor squeezes the ga", ["gas until", " it is hot."]), "A compressor squeezes the gas until it is hot.")
        XCTAssertEqual(joined("It gets warm.", ["Then it cools."]), "It gets warm. Then it cools.")
        XCTAssertEqual(joined("It gets warm.\n\n", ["Then it cools."]), "It gets warm.\n\nThen it cools.")
        XCTAssertEqual(joined("It gets warm.", ["\n\nThen it cools."]), "It gets warm.\n\nThen it cools.")
        XCTAssertEqual(joined("Well then,", ["…and so on."]), "Well then, and so on.")
        XCTAssertEqual(joined("Well then", [", and so on."]), "Well then, and so on.")
        XCTAssertEqual(joined("Well then", ["\n\nNext."]), "Well then\n\nNext.")
    }

    func testDropsWordsSaidTwice() {
        let old = "Outside, a fan pulls air over a coil filled with a liquid that boils at a very low tem"
        XCTAssertEqual(joined(old, ["liquid that boils at a very ", "low temperature. Even air at minus five is warm enough."]),
                       "Outside, a fan pulls air over a coil filled with a liquid that boils at a very low temperature. Even air at minus five is warm enough.")
        XCTAssertEqual(joined(old, ["Outside, a fan pulls air over a coil filled with a liquid that boils at a very low temperature, and then it is squeezed until it is hot enough for the radiators."]),
                       "Outside, a fan pulls air over a coil filled with a liquid that boils at a very low temperature, and then it is squeezed until it is hot enough for the radiators.")
        XCTAssertEqual(joined("The first is **Baixa**.", ["**Baixa**. The second is Alfama."]), "The first is **Baixa**. The second is Alfama.")
    }

    func testCodeGoesOnAtTheNextLine() {
        let old = "Here:\n\n```python\ndef area(r):\n    pi = 3.14\n    return p"
        XCTAssertEqual(joined(old, ["```python\n    return pi * r * r\n```\nDone."]), "Here:\n\n```python\ndef area(r):\n    pi = 3.14\n    return pi * r * r\n```\nDone.")
        XCTAssertEqual(joined(old, ["    pi = 3.14\n    return pi * r * r\n```"]), "Here:\n\n```python\ndef area(r):\n    pi = 3.14\n    return pi * r * r\n```")
        XCTAssertTrue(Seam(after: old).ask.contains("pi = 3.14"))
    }

    func testMarksAReplyThatGotTooLong() async throws {
        let p = Script([[.text("A heat pump moves heat from the air outsi"), .done(.maxTokens)], [.text("outside to the rooms."), .done(.endTurn)]])
        let ask = [Message.user("How?")]
        let half = try await run(p, ask)
        XCTAssertEqual(half.last?.trouble?.kind, .limit)
        XCTAssertNil(half.last?.error)
        let whole = try await run(p, ask, goingOn: half.last)
        XCTAssertEqual(whole.count, 1)
        XCTAssertEqual(whole.last?.id, half.last?.id)
        XCTAssertEqual(whole.last?.text, "A heat pump moves heat from the air outside to the rooms.")
        XCTAssertNil(whole.last?.trouble)
        XCTAssertEqual(p.asked[1].messages.map(\.role), [.user, .assistant, .user])
        XCTAssertFalse(p.asked[1].goesOn)
    }

    func testHandsTheHalfReplyToAModelThatCanGoOn() async throws {
        let p = Script([[.text("side to the rooms."), .done(.maxTokens)]], goesOn: true)
        var half = Message(role: .assistant, parts: [.reasoning("hm", signature: nil), .text("A heat pump moves heat from the air out")], error: "x")
        half.trouble = Trouble(.pcOff, name: "Studio PC")
        let whole = try await run(p, [.user("How?")], goingOn: half)
        XCTAssertEqual(whole.last?.text, "A heat pump moves heat from the air outside to the rooms.")
        XCTAssertEqual(whole.last?.trouble?.kind, .limit, "and it can get too long again")
        XCTAssertNil(whole.last?.error)
        XCTAssertTrue(p.asked[0].goesOn)
        XCTAssertEqual(p.asked[0].messages.last?.text, half.text)
    }

    func testTroubleKeepsOldAndNewerChatsReadable() throws {
        let d = Data(#"{"kind":"fromTheFuture"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(Trouble.self, from: d).kind, .other)
        XCTAssertEqual(Trouble(.memory, needs: 8.4e9, free: 6.4e9).line, "Needs 8.4 GB, 6.4 GB free")
        XCTAssertEqual(Trouble.from(URLError(.notConnectedToInternet))?.kind, .noInternet)
        XCTAssertNil(Trouble.from(ProviderError("no")))
        let m = Message(role: .assistant, parts: [.text("x")])
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: JSONEncoder().encode(m)), m)
    }

    private func run(_ p: Script, _ messages: [Message], goingOn: Message? = nil) async throws -> [Message] {
        var out: [Message] = []
        for try await ev in Agent.run(provider: p, request: ChatRequest(model: "m", messages: messages), tools: [], modelLabel: "M", context: ToolContext(conversationId: UUID()),
                                      goingOn: goingOn, saveImage: { _, _ in nil }, approve: { _ in true }) {
            if case .messages(let m) = ev { out = m }
        }
        return out
    }
}

private final class Script: ChatProvider, GoesOnWriting, @unchecked Sendable {
    var replies: [[ChatEvent]]
    var asked: [ChatRequest] = []
    let goesOn: Bool
    init(_ r: [[ChatEvent]], goesOn: Bool = false) { replies = r; self.goesOn = goesOn }
    func canGoOn(_ request: ChatRequest) -> Bool { goesOn }
    func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
        asked.append(request)
        let r = replies.removeFirst()
        return AsyncThrowingStream { c in for e in r { c.yield(e) }; c.finish() }
    }
}
