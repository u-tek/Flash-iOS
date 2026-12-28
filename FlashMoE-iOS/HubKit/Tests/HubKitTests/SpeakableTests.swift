import XCTest
@testable import HubKit

final class SpeakableTests: XCTestCase {
    // MARK: words

    func testMarkdownIsNotReadOut() {
        XCTAssertEqual(Speakable.line("## Opening hours"), "Opening hours.")
        XCTAssertEqual(Speakable.line("- **Museum**: opens at *nine*"), "Museum: opens at nine.")
        XCTAssertEqual(Speakable.line("> [ ] a `quick` ~~slow~~ note!"), "a quick slow note!")
        XCTAssertEqual(Speakable.line("- [x] Book the train"), "Book the train.")
        XCTAssertEqual(Speakable.line("---"), "")
        XCTAssertEqual(Speakable.line("| Day | Hours |"), "Day, Hours.")
        XCTAssertEqual(Speakable.line("|---|:--:|"), "")
        XCTAssertEqual(Speakable.line("Use snake_case_names and _really_ mean it."), "Use snake_case_names and really mean it.")
        XCTAssertEqual(Speakable.line("It costs $18 & takes 2 * 3 hours."), "It costs $18 & takes 2 times 3 hours.")
    }

    func testLinksAndSources() {
        XCTAssertEqual(Speakable.line("See [the guide](https://example.com/a?b=c)."), "See the guide.")
        XCTAssertEqual(Speakable.line("It's on https://www.example.com/path/to?x=1."), "It's on example.com.")
        XCTAssertEqual(Speakable.line("It opens at nine [1][2], or ten [3, 4]."), "It opens at nine, or ten.")
        XCTAssertEqual(Speakable.line("It opens at nine.[1]"), "It opens at nine.")
        XCTAssertEqual(Speakable.line("Rain is likely【3†source】."), "Rain is likely.")
        XCTAssertEqual(Speakable.line("Rain[^2] is [5](https://a.b) likely."), "Rain is likely.")
    }

    func testPicturesTagsAndMath() {
        XCTAssertEqual(Speakable.line("Great 🎉👍🏽 job ❤️ 1️⃣"), "Great job 1.")
        XCTAssertEqual(Speakable.line("A<br>B &amp; C"), "A B & C.")
        XCTAssertEqual(Speakable.line(#"So \(\frac{a}{b} \approx 3 \times 4\)."#), "So a over b is about 3 times 4.")
        XCTAssertEqual(Speakable.line("🎉"), "")
        XCTAssertEqual(Speakable.line("London → Paris"), "London to Paris.")
    }

    func testWholeReply() {
        let reply = """
        # Trains

        1. Go to **Kings Cross** [1].
        2. Buy a ticket

        ```swift
        let a = 1. Next
        ```
        Done.
        """
        XCTAssertEqual(Speakable.text(reply), "Trains. Go to Kings Cross. Buy a ticket. The code is on screen. Done.")
        XCTAssertEqual(Speakable.text(""), "")
    }

    // MARK: cutting

    /// Feeds `s` a few characters at a time.
    private func stream(_ s: String, step: Int = 3) -> [String] {
        var c = SpeechCutter()
        var out: [String] = []
        var n = 0
        while n < s.count { n = min(s.count, n + step); out += c.take(String(s.prefix(n))) }
        return out + c.take(s, final: true)
    }

    func testStartsAtTheFirstCommaThenWholeSentences() {
        XCTAssertEqual(stream("If you leave before nine, you'll miss the queue, mostly. Bring water, too. Bye"),
                       ["If you leave before nine,", "you'll miss the queue, mostly.", "Bring water, too.", "Bye."])
        // too short a start to be worth it
        XCTAssertEqual(stream("Well, yes. It does."), ["Well, yes.", "It does."])
    }

    func testDoesNotCutInsideASentence() {
        XCTAssertEqual(stream("Dr. Lee wrote it, e.g. The Guide. See No. 5 first. J. K. Moss agreed."),
                       ["Dr. Lee wrote it,", "e.g. The Guide.", "See No. 5 first.", "J. K. Moss agreed."])
        XCTAssertEqual(stream("It's 3.5 km away. No. That's wrong."), ["It's 3.5 km away.", "No.", "That's wrong."])
        XCTAssertEqual(stream("He said \"go now.\" Then he left."), ["He said \"go now.\"", "Then he left."])
        XCTAssertEqual(stream("It opens at nine.[1] Tickets are $18 [2]. Go early."), ["It opens at nine.", "Tickets are $18.", "Go early."])
    }

    func testChinese() {
        var c = SpeechCutter()
        XCTAssertEqual(c.take("蜜蜂很小。但是它"), ["蜜蜂很小。"], "without a space after it")
        XCTAssertEqual(c.take("蜜蜂很小。但是它们很重要！“真的？”是的", final: true), ["但是它们很重要！", "“真的？”", "是的."])
        XCTAssertEqual(Speakable.text("- 你好，\n- 「很好。」"), "你好， 「很好。」")
    }

    func testStreamingSaysTheSameWordsAsTheWhole() {
        let reply = "## Plan\n\nThe museum opens at nine, so go early.[1] Then:\n\n- **Lunch** at noon\n- See [the park](https://a.com/x. y)\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\n```\ncode. Here\n```\n\nReady? Let's go!"
        for step in [1, 2, 5, 17, 400] {
            XCTAssertEqual(stream(reply, step: step).joined(separator: " "), Speakable.text(reply), "step \(step)")
        }
        XCTAssertEqual(Speakable.text(reply), "Plan. The museum opens at nine, so go early. Then: Lunch at noon. See the park. A, B. 1, 2. The code is on screen. Ready? Let's go!")
    }

    func testAReplacedDraftStartsOver() {
        var c = SpeechCutter()
        XCTAssertEqual(c.take("I think so. Maybe"), ["I think so."])
        XCTAssertEqual(c.take("It opens at nine. Go"), ["It opens at nine."])
        XCTAssertEqual(c.take("It opens at nine. Go early", final: true), ["Go early."])
        XCTAssertEqual(c.take("It opens at nine. Go early", final: true), [])
    }

    func testATrimmedEndIsNotReadAgain() {
        var c = SpeechCutter()
        XCTAssertEqual(c.take("It opens at nine.\n\n"), ["It opens at nine."])
        XCTAssertEqual(c.take("It opens at nine.", final: true), [])
    }

    // MARK: pauses

    private func tone(_ seconds: Double) -> [Float] { (0..<Int(seconds * 24000)).map { 0.3 * sin(Float($0) * 0.05) } }
    private func quiet(_ seconds: Double) -> [Float] { [Float](repeating: 0.0002, count: Int(seconds * 24000)) }

    func testPausesAreShortAndEven() {
        for block in [1920, 700, 24000 * 9] {
            var t = PauseTrimmer(sampleRate: 24000, pause: 0.25, lead: 0.03)
            let all = quiet(0.2) + tone(1) + quiet(0.5) + tone(1) + quiet(0.8)
            var out: [Float] = []
            for i in stride(from: 0, to: all.count, by: block) { out += t.add(Array(all[i..<min(all.count, i + block)])) }
            out += t.finish()
            XCTAssertEqual(Double(out.count) / 24000, 0.03 + 1 + 0.5 + 1 + 0.25, accuracy: 0.03, "block \(block)")
        }
        var t = PauseTrimmer(sampleRate: 24000, pause: 0.25)
        XCTAssertEqual(t.add(quiet(1)), [])
        XCTAssertEqual(t.finish(), [])
        _ = t.add(tone(0.5))
        XCTAssertEqual(t.finish().count, 6000)       // sound right to the end still gets its pause
        XCTAssertLessThan(PauseTrimmer.pause(after: "Well,"), PauseTrimmer.pause(after: "Well."))
    }

    // MARK: cutting in

    func testTheVoicesOwnWordsAreNotAPerson() {
        let saying = "The museum opens at nine thirty and tickets are eighteen dollars."
        XCTAssertFalse(Interruption.cutsIn("museum opens at nine", saying: saying))
        XCTAssertFalse(Interruption.cutsIn("museum opens and nine thirty and tickets", saying: saying))
        XCTAssertFalse(Interruption.cutsIn("opens", saying: saying))
        XCTAssertFalse(Interruption.cutsIn("", saying: saying))
        XCTAssertFalse(Interruption.cutsIn("hmm", saying: saying))
        XCTAssertTrue(Interruption.cutsIn("stop", saying: saying))
        XCTAssertTrue(Interruption.cutsIn("what about Sunday", saying: saying))
        XCTAssertTrue(Interruption.cutsIn("tickets are what about children", saying: saying))
        XCTAssertEqual(Interruption.own("tickets are what about children", saying: saying), ["what", "about", "children"])
        XCTAssertEqual(Interruption.own("What’s that", saying: ""), ["what's", "that"])
    }

    // MARK: models that take images

    func testImageModelsByName() {
        for m in ["claude-sonnet-5-6", "claude-3-haiku-20240307", "gpt-4o-mini", "gpt-5.2", "o3", "chatgpt-4o-latest", "gemini-2.5-flash", "openai/gpt-4.1",
                  "anthropic/claude-opus-5-6", "qwen/qwen3-vl-235b", "Qwen2.5-VL-7B-Instruct", "gemma-3-27b-it", "pixtral-12b", "grok-4", "meta-llama/llama-4-scout", "glm-4.5v",
                  "llama3.2-vision:11b"] {
            XCTAssertTrue(ImageInput.known(m), m)
        }
        for m in ["claude-2.1", "gpt-3.5-turbo", "gpt-4", "gpt-oss-120b", "o3-mini", "deepseek-chat", "deepseek-reasoner", "text-embedding-3-small", "whisper-1", "gpt-4o-transcribe",
                  "gpt-image-1", "llama-3.3-70b-versatile", "gemma-3-1b-it", "grok-3", "qwen3-32b", "mistral-7b-instruct", "gpt-4o-audio-preview", "something-new"] {
            XCTAssertFalse(ImageInput.known(m), m)
        }
    }

    func testCameraPhotosStayOutForTextModels() {
        let frame = Attachment(kind: .image, mimeType: "image/jpeg", fileName: "a.jpg", displayName: Attachment.voiceCameraName, byteCount: 1)
        let photo = Attachment(kind: .image, mimeType: "image/jpeg", fileName: "b.jpg", displayName: "Photo.jpg", byteCount: 1)
        let m = Message.user("What's this?", attachments: [frame, photo]).withoutCameraPhotos()
        XCTAssertEqual(m.attachments, [photo])
        XCTAssertEqual(m.text, "What's this?")
    }

    func testModelListsThatSay() {
        let j = #"""
        {"data": [
          {"id": "a/one", "architecture": {"input_modalities": ["text", "image"]}},
          {"id": "a/two", "architecture": {"input_modalities": ["text"]}},
          {"id": "three", "capabilities": {"vision": true}},
          {"id": "four", "capabilities": {"image_input": {"supported": false}}},
          {"id": "five", "type": "vlm"},
          {"id": "six", "supports_image_in": true},
          {"id": "seven", "type": "llm"}
        ]}
        """#
        XCTAssertEqual(ImageInput.parse(Data(j.utf8)), ["a/one": true, "a/two": false, "three": true, "four": false, "five": true, "six": true])
        XCTAssertEqual(ImageInput.parse(Data("[]".utf8)), [:])
        XCTAssertEqual(ImageInput.parse(Data("nope".utf8)), [:])
    }

    /// A drawing is called by its title once it's there; its code is never read.
    func testDrawingsAreCalledByTheirNames() {
        let reply = "Here you go.\n```svg\n<svg viewBox=\"0 0 9 9\">\n<title>Cat in space</title>\n<rect/>\n</svg>\n```\nLike it?"
        XCTAssertEqual(Speakable.text(reply), "Here you go. Cat in space. Like it?")
        XCTAssertEqual(Speakable.text("Look:\n<svg viewBox='0 0 9 9'>\n<path d='M0 0. L1 1. Z'/></svg>\nNice."), "Look: Drawing. Nice.")
        XCTAssertEqual(Speakable.text("```chart\n{\"title\":\"Rain\",\"kind\":\"line\",\"values\":[1,2]}\n```"), "Rain.")
        XCTAssertEqual(Speakable.text("```html\n<b>x</b>\n```"), "The code is on screen.")
        var c = SpeechCutter(), said: [String] = []
        for n in 1...reply.count { said += c.take(String(reply.prefix(n))) }
        said += c.take(reply, final: true)
        XCTAssertEqual(said, ["Here you go.", "Cat in space.", "Like it?"])
        var cut = SpeechCutter()
        XCTAssertEqual(cut.take("So.\n```svg\n<svg viewBox='0 0 9 9'><rect/>", final: true), ["So.", "Drawing."])
    }
}
