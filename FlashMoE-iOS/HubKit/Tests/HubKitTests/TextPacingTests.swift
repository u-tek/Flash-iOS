import XCTest
@testable import HubKit

final class CompanionTextPacingTests: XCTestCase {
    func testTextComesOutBitByBitAndInOrder() async throws {
        let whole = "Sure, I'd love that! Let me know when you're done with work 👩‍🚀 and we'll go."
        let burst = AsyncThrowingStream<ChatEvent, Error> { c in
            c.yield(.text(String(whole.prefix(30)))); c.yield(.text(String(whole.dropFirst(30))))
            c.yield(.speed(80)); c.yield(.text(" After.")); c.yield(.reasoning("Hm")); c.yield(.done(.endTurn)); c.finish()
        }
        var text = "", pieces = 0, before: String?, done = false
        for try await e in TextPacing.smooth(burst) {
            switch e {
            case .text(let t): text += t; pieces += 1
            case .reasoning: before = text
            case .done: done = true
            default: break
            }
        }
        XCTAssertEqual(text, whole + " After.")
        XCTAssertEqual(before, text)
        XCTAssertTrue(done)
        XCTAssertGreaterThan(pieces, 8)
    }

    func testAnErrorComesAfterTheTextBeforeIt() async {
        let broken = AsyncThrowingStream<ChatEvent, Error> { c in c.yield(.text("Half a reply")); c.finish(throwing: ProviderError("gone")) }
        var text = ""
        do { for try await e in TextPacing.smooth(broken) { if case .text(let t) = e { text += t } }; XCTFail("no error") }
        catch { XCTAssertEqual(error.localizedDescription, "gone") }
        XCTAssertEqual(text, "Half a reply")
    }

    func testNeverFarBehind() {
        var p = TextPacer(), t = 0.0
        p.add(String(repeating: "a", count: 4000))
        while !p.isEmpty { _ = p.take(0.033); t += 0.033 }
        XCTAssertLessThan(t, 3)
    }
}
