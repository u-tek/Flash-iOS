import XCTest
@testable import HubKit

final class SourceReadingTests: XCTestCase {
    let question = "How long does the battery of the Heron e-bike last?"

    /// A page of `n` paragraphs about nothing much, with `fact` in one of them.
    private func page(_ n: Int, fact: String? = nil, at: Int = 0, topic: String = "gardens") -> String {
        (0..<n).map { i in
            let filler = "Paragraph \(i) goes on about \(topic) at some length. It says little that matters here. Readers may skip it, and many of them do so every day."
            return i == at && fact != nil ? "\(filler) \(fact!)" : filler
        }.joined(separator: "\n")
    }

    private func pages(_ n: Int = 5, long: Int = 80) -> [SourcePage] {
        (1...n).map { k in
            SourcePage(id: k, title: "Page \(k)", site: "example.org", snippet: "Snippet \(k) about bikes.",
                       text: page(long, fact: k == 3 ? "The Heron e-bike's battery lasts 95 km on a charge." : nil, at: long - 5))
        }
    }

    // MARK: Counting

    func testEstimate() {
        XCTAssertEqual(TokenCount.estimate(""), 1)
        // counted with Qwen3.5's and LFM's tokenizers: 22 and 21
        let s = "The battery lasts about 95 km on a charge, or 60 km in winter."
        XCTAssertTrue((18...30).contains(TokenCount.estimate(s)), "\(TokenCount.estimate(s))")
        XCTAssertGreaterThanOrEqual(TokenCount.estimate("电池可以续航九十五公里"), 11)
        XCTAssertGreaterThanOrEqual(TokenCount.estimate("1234567890"), 10)
    }

    func testHead() {
        let s = page(40)
        for n in [20, 100, 500] {
            let h = TokenCount.head(s, tokens: n)
            XCTAssertLessThanOrEqual(TokenCount.estimate(h), n)
            XCTAssertGreaterThan(TokenCount.estimate(h), n / 2)
            XCTAssertTrue(s.hasPrefix(h))
        }
        XCTAssertEqual(TokenCount.head("short", tokens: 50), "short")
        XCTAssertFalse(TokenCount.head(String(repeating: "电", count: 400), tokens: 50).isEmpty)
    }

    // MARK: Fitting

    /// Five long pages against a 4K context: before this they were pasted in whole (chat) or
    /// cut to their first 1,500 characters (search), which lost the one sentence that matters.
    func testLongSourcesInFourK() {
        let all = pages()
        let whole = all.map { $0.text! }.joined(separator: "\n")
        XCTAssertGreaterThan(TokenCount.estimate(whole), 4096 * 2)
        XCTAssertFalse(all[2].text!.prefix(1500).contains("95 km"))

        let used = 420
        let room = SourceReading.room(context: 4096, used: used)
        let block = SourceReading.block(all, question: question, tokens: room)
        XCTAssertLessThanOrEqual(TokenCount.estimate(block), room)
        XCTAssertLessThanOrEqual(TokenCount.estimate(block) + used + SourceReading.reply(context: 4096), 4096)
        XCTAssertTrue(block.contains("The Heron e-bike's battery lasts 95 km on a charge."))
        for k in 1...5 { XCTAssertTrue(block.contains("[\(k)] Page \(k) — example.org\n"), "\(k)") }
    }

    func testWholeWhenItFits() {
        let two = [SourcePage(id: 1, title: "A", site: "a.org", snippet: "x", text: "First line.\nSecond line."),
                   SourcePage(id: 2, title: "B", site: "", snippet: "Only a snippet.")]
        XCTAssertEqual(SourceReading.block(two, question: "?", tokens: 500), "[1] A — a.org\nFirst line.\nSecond line.\n\n[2] B\nOnly a snippet.")
    }

    func testNeverOverBudget() {
        for n in [60, 90, 150, 400, 900, 2000, 6000] {
            for q in [question, "nothing shared whatsoever xyzzy", ""] {
                let b = SourceReading.block(pages(), question: q, tokens: n)
                XCTAssertLessThanOrEqual(TokenCount.estimate(b), n + 4, "\(n) \(q)")
                XCTAssertTrue(b.hasPrefix("[1] Page 1"), "\(n)")
                XCTAssertGreaterThan(b.count, 60, "\(n)")
            }
        }
        // one endless line without a full stop, and one without spaces
        for t in [String(repeating: "word and ", count: 4000), String(repeating: "电池续航", count: 3000)] {
            let b = SourceReading.block([SourcePage(id: 1, title: "T", site: "s", text: t)], question: "电池", tokens: 200)
            XCTAssertLessThanOrEqual(TokenCount.estimate(b), 204)
            XCTAssertGreaterThan(b.count, 60)
        }
        XCTAssertEqual(SourceReading.block([], question: "q", tokens: 100), "")
    }

    /// Everything shown is the page's own words, so the quote checker finds them.
    func testSentencesAreThePagesOwn() {
        let all = pages()
        let b = SourceReading.block(all, question: question, tokens: 900)
        for line in b.components(separatedBy: "\n") where !line.hasPrefix("[") {
            for bit in line.components(separatedBy: " … ") where bit.count > 20 {
                XCTAssertTrue(all.contains { $0.text!.contains(bit) }, bit)
            }
        }
        let quote = QuoteFinder.best(for: "The Heron e-bike's battery lasts 95 km", in: all[2].text!)
        XCTAssertEqual(quote?.quote, "The Heron e-bike's battery lasts 95 km on a charge.")
    }

    func testChineseQuestion() {
        let text = (0..<60).map { "这是关于花园的第\($0)段文字，没有什么重要的内容。" }.joined(separator: "\n") + "\n苍鹭电动车的电池续航为九十五公里。"
        let b = SourceReading.block([SourcePage(id: 1, title: "页", site: "", text: text)], question: "电池续航多少公里？", tokens: 200)
        XCTAssertTrue(b.contains("九十五公里"))
    }

    // MARK: Room

    func testRoom() {
        XCTAssertEqual(SourceReading.reply(context: 4096), 1024)
        XCTAssertEqual(SourceReading.reply(context: 32_768), 1500)
        XCTAssertEqual(SourceReading.room(context: 4096, used: 5000), 0)
        // streamed from storage, 9 a second: as little as makes sense
        XCTAssertEqual(SourceReading.allowance(room: 12_000, pace: ModelPace(writes: 9, streamed: true)), 1000)
        XCTAssertEqual(SourceReading.allowance(room: 12_000, pace: ModelPace(writes: 24, streamed: false)), 1536)
        XCTAssertEqual(SourceReading.allowance(room: 12_000, pace: ModelPace(writes: 200, streamed: false)), 5000)
        XCTAssertEqual(SourceReading.allowance(room: 700, pace: ModelPace(writes: 24, streamed: false)), 700)
        XCTAssertEqual(SourceReading.allowance(room: 100_000, pace: nil), 6000)
    }

    // MARK: A tool's result

    func testPageResult() {
        let links = (0..<80).map { "- Link \($0): https://example.org/page/\($0)" }.joined(separator: "\n")
        let out = "Title: Heron\nURL: https://example.org/heron\n\n" + page(150, fact: "The Heron's battery lasts 95 km.", at: 140) + "\n\nLinks:\n" + links
        let cut = SourceReading.result(out, isPage: true, question: question, tokens: 700)
        XCTAssertLessThanOrEqual(TokenCount.estimate(cut), 704)
        XCTAssertTrue(cut.hasPrefix("Title: Heron\nURL: https://example.org/heron\n\nParagraph"))
        XCTAssertTrue(cut.contains("lasts 95 km"))
        XCTAssertTrue(cut.contains("Links:\n- Link 0: https://example.org/page/0"))
        XCTAssertEqual(SourceReading.result("short", isPage: false, question: "", tokens: 700), "short")
        let file = SourceReading.result(page(200), isPage: false, question: question, tokens: 300)
        XCTAssertTrue(file.hasPrefix("Paragraph 0"))
        XCTAssertTrue(file.hasSuffix("[the rest was too long to show]"))
        XCTAssertLessThanOrEqual(TokenCount.estimate(file), 304)
        XCTAssertTrue(SourceReading.result(page(200), isPage: true, question: question, tokens: 10).hasPrefix("There is no room"))
    }

    /// Page after page in a 4K chat: there's always room left for the reply.
    func testManyPagesNeverFillTheContext() {
        let context = 4096, fixed = 1300
        var messages: [Message] = [.user(question)]
        for i in 0..<10 {
            messages.append(Message(role: .assistant, parts: [.toolCall(ToolCall(id: "\(i)", name: "fetch_page", argumentsJSON: "{\"url\":\"https://example.org/\(i)\"}"))]))
            let room = SourceReading.resultRoom(context: context, used: fixed + TokenCount.estimate(messages), pace: nil)
            let text = SourceReading.result("Title: T\nURL: u\n\n" + page(170), isPage: true, question: question, tokens: room)
            messages.append(Message(role: .tool, parts: [.toolResult(ToolResult(callId: "\(i)", name: "fetch_page", content: text))]))
        }
        XCTAssertLessThan(fixed + TokenCount.estimate(messages) + SourceReading.reply(context: context) / 2, context)
    }

    func testOldResultsMakeRoom() {
        func turn(_ i: Int, _ size: Int) -> [Message] {
            [.user("Question \(i)"), Message(role: .assistant, parts: [.toolCall(ToolCall(id: "\(i)", name: "web_search", argumentsJSON: "{}"))]),
             Message(role: .tool, parts: [.toolResult(ToolResult(callId: "\(i)", name: "web_search", content: page(size)))]),
             Message(role: .assistant, parts: [.text("Answer \(i)")])]
        }
        let chat = turn(1, 30) + turn(2, 30) + turn(3, 30).dropLast()
        XCTAssertEqual(SourceReading.shorteningOldResults(chat, to: 100_000), chat)
        let less = SourceReading.shorteningOldResults(chat, to: TokenCount.estimate(chat) - 300)
        XCTAssertLessThan(less[2].toolResults[0].content.count, 400)
        XCTAssertEqual(less[6], chat[6])          // the first was enough
        XCTAssertEqual(less.map(\.id), chat.map(\.id))
        let least = SourceReading.shorteningOldResults(chat, to: 10)
        XCTAssertEqual(least[10], chat[10])       // what the last question found stays
        XCTAssertLessThan(least[6].toolResults[0].content.count, 400)
    }

    // MARK: A lighter model

    func testReaderPicks() {
        let p = PageText(page(80, fact: "The Heron e-bike's battery lasts 95 km on a charge.", at: 70))
        let sheet = LightReading.sheet(p, question: question)
        XCTAssertLessThan(sheet.count, p.sentences.count)
        let ask = LightReading.prompt(p, title: "Heron", question: question, sheet: sheet)
        XCTAssertLessThan(TokenCount.estimate(LightReading.system + ask) + LightReading.replyTokens, 2200)   // Apple's model holds 4096
        let n = sheet.firstIndex { p.sentences[$0].contains("95 km") }!
        XCTAssertTrue(ask.contains("[\(n + 1)] The Heron e-bike's battery"))
        XCTAssertEqual(LightReading.picks("\(n + 1), 2", sheet: sheet), [sheet[n], sheet[1]])
        XCTAssertEqual(LightReading.picks("Sentences 2-4 help.", sheet: sheet), Array(sheet[1...3]))
        XCTAssertEqual(LightReading.picks("<think>9 or 10?</think>\n[1]", sheet: sheet), [sheet[0]])
        XCTAssertEqual(LightReading.picks("None", sheet: sheet), [])
        XCTAssertEqual(LightReading.picks("none\n\nThe page (version 1.86) has no answer.", sheet: sheet), [])   // what LFM3 says
        XCTAssertEqual(LightReading.picks("2, 3\n\nLines 7 and 9 say more.", sheet: sheet), Array(sheet[1...2]))
        XCTAssertNil(LightReading.picks("I can't help with that.", sheet: sheet))
        XCTAssertNil(LightReading.picks("99999", sheet: sheet))
        XCTAssertEqual(LightReading.picks((1...40).map(String.init).joined(separator: ", "), sheet: sheet)?.count, 8)
    }

    func testPicksGoFirst() {
        let all = pages()
        let texts = all.map { PageText($0.text!) }
        // far down page 1, nothing in common with the question
        let far = texts[0].sentences.count - 4
        let b = SourceReading.block(all, question: question, tokens: 1500, picked: [1: [far], 2: [], 4: [99_999]])
        XCTAssertTrue(b.contains(texts[0].sentences[far]))
        XCTAssertTrue(b.contains("[2] Page 2 — example.org\nSnippet 2 about bikes."))
        XCTAssertTrue(b.contains("95 km"))
        XCTAssertLessThan(TokenCount.estimate(b), 1500)
    }

    /// A page that was read gets more than a bare snippet, and all of what was picked goes
    /// in before anything that's only ranked.
    func testPicksOutweighSnippets() {
        var all = pages(3)
        for k in 4...8 { all.append(SourcePage(id: k, title: "Page \(k)", site: "example.org", snippet: "Snippet \(k) says a little about bikes and batteries.")) }
        let first = PageText(all[0].text!), picks = [200, 150, 100, 50, 30, 10]
        let b = SourceReading.block(all, question: question, tokens: 1000, picked: [1: picks])
        XCTAssertLessThanOrEqual(TokenCount.estimate(b), 1004)
        for i in picks { XCTAssertTrue(b.contains(first.sentences[i]), "\(i)") }
        for k in 1...8 { XCTAssertTrue(b.contains("[\(k)] Page"), "\(k)") }
        XCTAssertTrue(b.contains("95 km"))
    }

    /// Time a lighter model may take: about what it saves, and only when that's enough for a page.
    func testReaderTime() {
        let apple = ModelPace(reads: 700, writes: 25), small = ModelPace(writes: 40, streamed: false)
        let streamed = LightReading.seconds(tokens: 1000, pace: ModelPace(writes: 8, streamed: true))
        XCTAssertEqual(streamed, 15)
        XCTAssertEqual(LightReading.sheetTokens(seconds: streamed, pace: small), 1700)
        let held = LightReading.seconds(tokens: 1000, pace: ModelPace(writes: 13, streamed: false))
        XCTAssertEqual(held, 6.8, accuracy: 0.1)
        XCTAssertTrue((700...1100).contains(LightReading.sheetTokens(seconds: held - 1, pace: small) ?? 0))
        XCTAssertNotNil(LightReading.sheetTokens(seconds: 3.2, pace: apple))
        XCTAssertNil(LightReading.sheetTokens(seconds: 1.4, pace: apple))
        XCTAssertNil(LightReading.sheetTokens(seconds: -2, pace: small))
    }

    /// Finding the quotes and fitting the pages are done while the user waits.
    func testLongPagesAreQuick() {
        let all = pages(5, long: 280)   // 40,000 characters each
        let start = Date()
        _ = SourceReading.block(all, question: question, tokens: 1500)
        let fit = Date().timeIntervalSince(start)
        for _ in 0..<12 { _ = QuoteFinder.best(for: "The Heron e-bike's battery lasts 95 km", in: all[2].text!) }
        print("CHECK \(all[0].text!.count * 5) characters: fitted in \(Int(fit * 1000)) ms, 12 quotes in \(Int((Date().timeIntervalSince(start) - fit) * 1000)) ms (debug build)")
        XCTAssertLessThan(Date().timeIntervalSince(start), 20)
    }

    /// The numbers behind "does it fit in memory": iPhone Duo lets the app use about 9.3 GB.
    func testReaderFitsNextToTheBigOne() {
        let duo = DeviceSpec(name: "Duo", ramBytes: 12 << 30, appMemoryLimitBytes: 9_985_798_963, bandwidthGBps: 77, freeDiskBytes: 100 << 30)
        func gguf(_ params: Double, active: Double? = nil, _ bytes: UInt64, _ a: AttentionLayout, context: Int = 4096) -> ModelSpec {
            ModelSpec(runtime: .gguf, totalParams: params, activeParams: active, weightBytes: bytes, contextTokens: context, attention: a)
        }
        let lfm = gguf(1.73e9, 1_050_000_000, AttentionLayout(fullLayers: 6, windowLayers: 5, window: 256, kvHeads: 4, headDim: 128))
        let q08 = gguf(0.85e9, 740_000_000, AttentionLayout(fullLayers: 6, kvHeads: 2, headDim: 256, stateBytes: 19_000_000))
        let bonsai = gguf(9e9, 3_180_000_000, AttentionLayout(fullLayers: 8, kvHeads: 4, headDim: 256, stateBytes: 50_000_000), context: 32_768)
        let mini = gguf(15e9, active: 2.5e9, 6_850_000_000, AttentionLayout(fullLayers: 28, kvHeads: 2, headDim: 128), context: 16_384)
        let qwen4 = ModelSpec(runtime: .flashMoE, totalParams: 35e9, activeParams: 3e9, weightBytes: 21_000_000_000, residentBytes: 2_500_000_000,
                              contextTokens: 16_384, attention: AttentionLayout(fullLayers: 10, kvHeads: 2, headDim: 256, stateBytes: 63_000_000))
        for (n, m) in [("LFM3 1.7B", lfm), ("Qwen3.5 0.8B", q08), ("Bonsai 9B", bonsai), ("MiniCPM5 15B", mini), ("Qwen4 35B", qwen4)] {
            print("CHECK \(n): \(String(format: "%.2f GB, writes %.0f tok/s", (ModelFit.ramNeeded(m) ?? 0) / 1e9, ModelFit.tokensPerSecond(m, on: duo) ?? 0))")
        }
        let small = [q08, lfm]
        XCTAssertEqual(LightReading.pick(small, for: qwen4, mainLoaded: true, on: duo), 1)
        XCTAssertEqual(LightReading.pick(small, for: bonsai, mainLoaded: true, on: duo), 1)
        XCTAssertNil(LightReading.pick(small, for: mini, mainLoaded: true, on: duo))          // no room next to it
        XCTAssertNil(LightReading.pick(small, for: lfm, mainLoaded: false, on: duo))          // it's as quick itself
        XCTAssertNil(LightReading.pick([], for: qwen4, mainLoaded: false, on: duo))
    }
}
