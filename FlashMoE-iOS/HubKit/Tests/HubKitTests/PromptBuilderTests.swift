import XCTest
@testable import HubKit

final class PromptBuilderTests: XCTestCase {
    func testReadsTheQuestions() {
        let q = PromptBuilder.questions(in: """
        Sure! Here are some questions:
        Q: What is the fox doing? | Reading by candlelight | Asleep on a shelf | Reading by candlelight
        2. **Q:** Which style? | A photo | "An oil painting"
        Question 3: Where? | Old library
        Q: Which style? | A | B
        """)
        XCTAssertEqual(q, [.init("What is the fox doing?", ["Reading by candlelight", "Asleep on a shelf"]), .init("Which style?", ["A photo", "An oil painting"])])
        XCTAssertTrue(PromptBuilder.questions(in: "I'd love to help.").isEmpty)
    }

    func testReadsAPicturesPrompt() {
        let b = PromptBuilder.read("**PROMPT:** \"A red fox reads by candlelight\nin an old library.\"\nLEAVE OUT: blurry, text\nSHAPE: tall", for: .picture(sentences: false))
        XCTAssertEqual(b, .init(prompt: "A red fox reads by candlelight in an old library.", shape: .classicTall, leaveOut: "blurry, text"))
        XCTAssertNil(PromptBuilder.read("Sorry.", for: .picture(sentences: true)))
        XCTAssertNotNil(PromptBuilder.read("A red fox reads by candlelight in an old library, seen from the stairs.", for: .picture(sentences: true)))
    }

    func testReadsASong() {
        let b = PromptBuilder.read("PROMPT: dreamy indie pop, 92 bpm, soft female voice\nLENGTH: 1:30\nLYRICS:\n[verse]\nThe rain: it falls\n\n[chorus]\nOh", for: .song)
        XCTAssertEqual(b?.length, 90)
        XCTAssertEqual(b?.lyrics, "[verse]\nThe rain: it falls\n\n[chorus]\nOh")
        XCTAssertEqual(PromptBuilder.read("PROMPT: calm piano\nLYRICS:\n[instrumental]", for: .song)?.lyrics, "")
    }

    func testWithoutAModel() {
        let b = PromptBuilder.plain("A fox in a library.", [.init(ask: "What should it look like?", said: "An oil painting"), .init(ask: "What light is there?", said: nil),
                                                            .init(ask: "Which shape?", said: "Wide")], for: .picture(sentences: true))
        XCTAssertEqual(b, .init(prompt: "A fox in a library, an oil painting", shape: .wide))
        let s = PromptBuilder.plain("Rain on a tent", [.init(ask: "Who sings?", said: "Nobody"), .init(ask: "How long?", said: "2 minutes")], for: .song)
        XCTAssertEqual(s.prompt, "Rain on a tent, instrumental"); XCTAssertEqual(s.length, 120)
        for m in [PromptBuilder.Making.picture(sentences: true), .song, .video] { XCTAssertTrue((3...PromptBuilder.most).contains(PromptBuilder.usual(m).count)) }
    }

    func testAChangeKeepsWhatWasThere() {
        let t = PromptBuilder.brief("A fox", [.init(ask: "Where?", said: nil)], change: "make it night", before: .init(prompt: "A fox in the sun"))
        XCTAssertTrue(t.contains("Where? (you choose)") && t.contains("PROMPT: A fox in the sun") && t.hasSuffix("make it night"))
    }
}
