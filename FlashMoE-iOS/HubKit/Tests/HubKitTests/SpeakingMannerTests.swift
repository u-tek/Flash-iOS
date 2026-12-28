import XCTest
@testable import HubKit

final class SpeakingMannerTests: XCTestCase {
    func testHearsAMood() {
        for s in ["Guess what, I got the job!", "Haha, that's so good", "I passed!!"] { XCTAssertEqual(SpeakingManner.mood(of: s), .glad, s) }
        for s in ["My grandpa died last week.", "I had a really rough day", "I’m tired."] { XCTAssertEqual(SpeakingManner.mood(of: s), .low, s) }
        for s in ["I'm so stressed about tomorrow", "I can't sleep"] { XCTAssertEqual(SpeakingManner.mood(of: s), .tense, s) }
        for s in ["The baby is asleep, what's the weather?", "Whisper please"] { XCTAssertEqual(SpeakingManner.mood(of: s), .quiet, s) }
        for s in ["What's the capital of Peru?", "I'm not worried", "I didn't panic", "", "How do I hurtle down a hill", "Is it exciting?"] { XCTAssertEqual(SpeakingManner.mood(of: s), .even, s) }
    }

    func testSaysItThatWay() {
        let glad = SpeakingManner.talking("Congratulations! You earned it.", after: "I got the job!").controls
        let low = SpeakingManner.talking("Oh, I'm so sorry! That's hard.", after: "my dog died").controls
        XCTAssertGreaterThan(glad[SpeakingManner.happy] ?? 0, 2)
        XCTAssertNil(low[SpeakingManner.happy], "never cheerful about something sad, whatever its punctuation")
        XCTAssertLessThan(low[SpeakingManner.pace] ?? 0, 0)
        XCTAssertLessThan(low[SpeakingManner.lively] ?? 0, glad[SpeakingManner.lively] ?? 0)
        XCTAssertGreaterThan(SpeakingManner.talking("Hmm, let me think.", after: "").controls[SpeakingManner.hesitant] ?? 0, 2)
        XCTAssertNotNil(SpeakingManner.talking("Sure.", after: "whisper please").controls[SpeakingManner.whisper])
    }

    func testMovesAStepAtATime() {
        let sad = SpeakingManner.talking("I'm here.", after: "my dog died")
        let next = SpeakingManner.talking("That is great!", after: "I got the job", last: sad)
        let far = SpeakingManner.talking("That is great!", after: "I got the job")
        let k = SpeakingManner.happy
        XCTAssertGreaterThan(next.controls[k] ?? 0, 0)
        XCTAssertLessThan(next.controls[k] ?? 0, far.controls[k] ?? 0)
        var m = next
        for _ in 0..<8 { m = SpeakingManner.talking("That is great!", after: "I got the job", last: m) }
        for (name, v) in far.controls { XCTAssertEqual(m.controls[name] ?? 0, v, accuracy: 0.06, name) }
        XCTAssertNil(m.controls[SpeakingManner.sad])
    }

    /// The makers' safe ranges (steer.gguf, "ui"): nothing said ever leaves them.
    func testStaysSafe() {
        let safe: [String: ClosedRange<Double>] = [SpeakingManner.chatty: -4...4, SpeakingManner.hesitant: -8...8, SpeakingManner.lively: -8...8, SpeakingManner.pace: -2...2,
                                                   SpeakingManner.whisper: 0...1.5, SpeakingManner.happy: 0...4, SpeakingManner.sad: 0...6, SpeakingManner.calm: 0...6]
        let said = ["", "I got the job", "my dog died", "I'm stressed", "whisper"], lines = ["Wow! No way!", "Hmm... well.", "Sorry, no.", "Fine.", "Ha! Nice…"]
        var last: SpeakingManner?
        for s in said { for l in lines {
            for m in [SpeakingManner.talking(l, after: s), SpeakingManner.talking(l, after: s, last: last)] {
                for (k, v) in m.controls { XCTAssertTrue(safe[k]?.contains(v) ?? false, "\(k) \(v)") }
                last = m
            }
        } }
        for (k, v) in SpeakingManner.reading.controls { XCTAssertTrue(safe[k]?.contains(v) ?? false) }
    }

    func testJoinsShortOnes() {
        XCTAssertNil(SpeakingManner.joined([]))
        XCTAssertEqual(SpeakingManner.joined(["Oh!", "Nice.", "How did it go today?", "Tell me."])?.piece, "Oh! Nice. How did it go today?")
        XCTAssertEqual(SpeakingManner.joined(["Oh!", "Nice.", "How did it go today?", "Tell me."])?.taken, 3)
        XCTAssertEqual(SpeakingManner.joined(["This one is long enough.", "Yes."])?.taken, 1)
        XCTAssertEqual(SpeakingManner.joined(["Yes."])?.piece, "Yes.")
        XCTAssertTrue(SpeakingManner.isShort("Oh, nice!"))
        XCTAssertFalse(SpeakingManner.isShort("That is really good news."))
    }
}
