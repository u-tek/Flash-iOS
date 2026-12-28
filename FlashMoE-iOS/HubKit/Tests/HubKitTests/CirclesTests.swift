import XCTest
@testable import HubKit

final class CirclesTests: XCTestCase {
    /// What's left of a reply that comes in small pieces, nil when it was never stopped.
    private func stopped(_ text: String, thinking: Bool = false, piece: Int = 7) -> String? {
        var c = Circles(), sent = "", rest = Substring(text)
        while !rest.isEmpty {
            let p = String(rest.prefix(piece))
            rest = rest.dropFirst(piece)
            sent += p
            if c.goes(thinking ? .reasoning(p) : .text(p)) { return c.kept(of: sent) }
        }
        return nil
    }

    private let start = "Here is what I found about the harbour. It was built in 1890 and opened two years later.\n\n"

    func testStopsTheSameSentenceOverAndOver() {
        let s = "Let me think about what would make this page truly exceptional for the people who read it. "
        XCTAssertEqual(stopped(start + String(repeating: s, count: 40)), start + s.trimmingCharacters(in: .whitespaces))
        XCTAssertNotNil(stopped(start + String(repeating: "no no ", count: 60)))
    }

    func testStopsLongPassagesOverAndOver() {
        let p = (0..<220).map { i in String(String(10_000 + i * 7919, radix: 26).map { $0.isNumber ? Character(UnicodeScalar(UInt8(ascii: "r") + $0.asciiValue! - 48)) : $0 }) }.joined(separator: " ") + "\n\n"
        XCTAssertEqual(stopped(start + String(repeating: p, count: 8))?.trimmingCharacters(in: .whitespacesAndNewlines),
                       (start + p).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func testStopsTheSameThoughtsInNearlyTheSameWords() {
        let ideas = ["The user wants the page to be award winning and the current version is decent but not exceptional yet",
                     "I should think about the hero section and the way the colours change while the reader scrolls down",
                     "Then the footer needs a map and the opening hours and a small form for the people who want to write"]
        var t = ""
        for i in 0..<60 { t += "\(i + 1). " + ideas[i * 2 % 3] + (i % 2 == 0 ? ", version \(i). " : ". Wait, let me look again. ") }
        XCTAssertNotNil(stopped(t, thinking: true))
        let kept = stopped(start + t)
        XCTAssertNotNil(kept)
        XCTAssertTrue(kept?.hasPrefix(start) == true)
        XCTAssertLessThan(kept?.count ?? .max, 1200, "the later rounds are taken off")
    }

    func testThinkingKeepsTheAnswerWhole() {
        var c = Circles()
        _ = c.goes(.text("Fine."))
        XCTAssertTrue((0..<200).contains { _ in c.goes(.reasoning("and so it goes on and on like that ")) })
        XCTAssertFalse(c.inAnswer)
        XCTAssertEqual(c.kept(of: "Fine."), "Fine.")
    }

    func testLeavesCodeAndTablesAlone() {
        let star = "      <svg class=\"star\" viewBox=\"0 0 20 20\" fill=\"currentColor\"><path d=\"M10 1l3 6 6 1-4 4 1 6-6-3-6 3 1-6-4-4 6-1z\"/></svg>\n"
        var page = "```html\n<section class=\"reviews\">\n"
        for i in 0..<9 { page += "  <article class=\"card\">\n    <h3>Guest \(i)</h3>\n" + String(repeating: star, count: 5) + "    <p>Stayed \(i + 2) nights.</p>\n  </article>\n" }
        XCTAssertNil(stopped(page + "</section>\n```\nDone."))
        let board = "```js\nconst board = [\n" + String(repeating: "  [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],\n", count: 20) + "];\n```\n"
        XCTAssertNil(stopped(board))
        let table = "| Day | Open | Close |\n|---|---|---|\n" + (0..<60).map { "| \($0) | 10:00 | 18:00 |\n" }.joined()
        XCTAssertNil(stopped(table))
        XCTAssertNotNil(stopped("```css\n" + String(repeating: ".a { color: red; margin: 0; }\n", count: 200)))
    }

    func testLeavesOrdinaryTextAlone() {
        let verse = (0..<5).map { v in (0..<30).map { "v\(v)word\($0)" }.joined(separator: " ") }
        let chorus = "Row row row your boat gently down the stream merrily merrily merrily merrily life is but a dream\n\n"
        XCTAssertNil(stopped(verse.map { $0 + "\n\n" + chorus }.joined()))
        let list = (1...80).map { "\($0). Step \($0): turn the \(["left", "right", "upper", "lower"][$0 % 4]) screw \($0 * 3) times, then note reading \($0 * 7) as r\(String($0 * 7919, radix: 26)).\n" }.joined()
        XCTAssertNil(stopped(list))
    }

    /// Two goes at the most: the first one, and what's written after it.
    private final class Spins: ChatProvider, @unchecked Sendable {
        var goes: [[ChatEvent]]
        private(set) var asked: [ChatRequest] = []
        init(_ g: [[ChatEvent]]) { goes = g }
        func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
            asked.append(request)
            let events = goes.isEmpty ? [] : goes.removeFirst()
            return AsyncThrowingStream { c in events.forEach { c.yield($0) }; c.finish() }
        }
    }

    private func run(_ p: Spins, on: Bool = true) async throws -> [Message] {
        var r = ChatRequest(model: "m", messages: [.user("Make it better.")])
        r.stopsCircles = on
        var last: [Message] = []
        for try await ev in Agent.run(provider: p, request: r, tools: [], modelLabel: "M", context: ToolContext(conversationId: UUID()),
                                      saveImage: { _, _ in nil }, approve: { _ in true }) {
            if case .messages(let m) = ev { last = m }
        }
        return last
    }

    func testAnswersWithoutThinkingAfterThinkingInCircles() async throws {
        let round = ChatEvent.reasoning("Let me think about what would make this page truly exceptional for the people who read it. ")
        let p = Spins([Array(repeating: round, count: 50) + [.text("never"), .done(.endTurn)], [.text("A map would help."), .done(.endTurn)]])
        let m = try await run(p)
        XCTAssertEqual(m.last?.text, "A map would help.")
        XCTAssertNil(m.last?.trouble)
        XCTAssertEqual(p.asked.last?.reasoning, .off)
    }

    func testMarksAnAnswerThatWentInCircles() async throws {
        let say = "A map would help the people who come here for the very first time by boat. "
        let events = [ChatEvent.text(start)] + Array(repeating: .text(say), count: 50) + [.text("never"), .done(.endTurn)]
        let m = try await run(Spins([events]))
        XCTAssertEqual(m.last?.text, start + say.trimmingCharacters(in: .whitespaces))
        XCTAssertEqual(m.last?.trouble?.kind, .circles)
        let free = try await run(Spins([events]), on: false)
        XCTAssertTrue(free.last?.text.hasSuffix("never") == true)
    }
}
