import XCTest
@testable import HubKit

/// Plays the model, the search engine and the web.
actor FakeWeb {
    var prompts: [String] = []
    var failNextRead = false
    func log(_ p: String) { prompts.append(p) }
    func setFail(_ f: Bool) { failNextRead = f }

    static let pages: [String: String] = [
        "https://a.com/heat": "Heat pumps moved 3.2 units of heat per unit of power in the test. The study ran in Leeds. Buyers paid £9,000 on average.",
        "https://b.org/cost": "Installers quoted £9,000 on average for a heat pump. A grant covers £7,500 of it. Cold days need more power.",
        "https://c.net/noise": "Modern units make 42 decibels of noise. That is quieter than a fridge.",
    ]

    nonisolated func tools() -> ResearchTools {
        ResearchTools(ask: { _, prompt, _ in
            await self.log(prompt)
            if prompt.contains("Split this into") {
                return "Sure:\n1. How well do heat pumps work? | heat pump efficiency\n2. What do heat pumps cost? | heat pump cost\n"
            }
            if prompt.contains("sentence by sentence") {
                if prompt.contains("a.com title") {
                    return "[1] Heat pumps moved 3.2 units of heat per unit of power.\n[1] They moved 5 units of heat.\n[2] Buyers paid £9,000 on average."   // a wrong number, and one off by one
                }
                if prompt.contains("b.org title") { return "- [1] Installers quoted £9,000 on average for a heat pump.\n- [2] A grant covers £7,500." }
                if prompt.contains("c.net title") { return "NONE" }
            }
            if prompt.contains("found too little") { return "\"heat pump noise\"" }
            if prompt.contains("1 to 3 short paragraphs") { return "They cost £9,000 on average [3]. A grant pays £7,500.[4] Prices will double by 2040 [3]. Everyone loves them." }
            return "They cost about £9,000 before a £7,500 grant [3][4]. They last 80 years [3]."
        }, search: { q in
            if q.contains("noise") { return [.init(title: "c.net title", url: "https://c.net/noise", snippet: "")] }
            return [.init(title: "a.com title", url: "https://a.com/heat", snippet: ""), .init(title: "a.com title", url: "https://www.a.com/heat/", snippet: ""),
                    .init(title: "b.org title", url: "https://b.org/cost", snippet: "")]
        }, read: { url in
            if await self.failNextRead { throw ProviderError("offline") }
            return Self.pages[url] ?? ""
        })
    }
}

final class ResearchTests: XCTestCase {
    let budget = ResearchBudget(topics: 3, pagesPerSearch: 3, partsPerPage: 2, partCharacters: 2_000, rounds: 2, claimsPerPart: 4)

    /// Runs a job to the end, saving and loading it between steps as the app does.
    func run(_ job: ResearchJob, _ web: FakeWeb) async throws -> ResearchJob {
        var j = job
        for _ in 0..<200 where !j.isDone {
            j = try await Research.advance(j, budget: budget, tools: web.tools())
            j = try JSONDecoder().decode(ResearchJob.self, from: JSONEncoder().encode(j))
        }
        return j
    }

    func testWholeJob() async throws {
        let j = try await run(ResearchJob(question: "Is a heat pump worth it?"), FakeWeb())
        XCTAssertTrue(j.isDone)
        XCTAssertEqual(j.topics.map(\.question), ["How well do heat pumps work?", "What do heat pumps cost?"])
        XCTAssertEqual(j.pages.map(\.url), ["https://a.com/heat", "https://b.org/cost"], "the same page twice is read once")
        XCTAssertGreaterThanOrEqual(j.rejected, 1, "the claim with a number that isn't on the page")
        XCTAssertFalse(j.claims.contains { $0.text.contains("5 units") })
        for c in j.claims { XCTAssertTrue(FakeWeb.pages.values.contains { $0.contains(c.quote) }, "quotes are the page's own words: \(c.quote)") }
        XCTAssertEqual(j.claims.first { $0.text.contains("Buyers") }?.quote, "Buyers paid £9,000 on average.", "one off is put right")
        XCTAssertTrue(j.pages.allSatisfy { $0.parts.isEmpty })
        XCTAssertEqual(Research.progress(j, budget), 1)
    }

    func testReportKeepsOnlyBackedSentences() async throws {
        let j = try await run(ResearchJob(question: "Is a heat pump worth it?"), FakeWeb())
        let md = j.markdown
        XCTAssertFalse(md.contains("2040"), "a number no claim has")
        XCTAssertFalse(md.contains("80 years"))
        XCTAssertFalse(md.contains("Everyone loves"), "no citation")
        XCTAssertTrue(md.contains("They cost about £9,000 before a £7,500 grant.[1]"), md)
        XCTAssertTrue(md.contains("## What do heat pumps cost?"), "both searches found the same pages; both parts are written\n" + md)
        XCTAssertTrue(md.contains("1. [b.org title](https://b.org/cost)"), md)
    }

    func testLooksAgainWhereLittleWasFound() async throws {
        var j = ResearchJob(question: "Is a heat pump worth it?")
        j.stage = .gathering
        j.topics = [.init(id: 1, question: "How loud is it?", searches: [])]
        XCTAssertEqual(Research.next(j, budget), .lookAgain)
        j = try await Research.advance(j, budget: budget, tools: FakeWeb().tools())
        XCTAssertEqual(j.topics[0].searches, ["heat pump noise"])
        j = try await run(j, FakeWeb())
        XCTAssertEqual(j.pages.map(\.url), ["https://c.net/noise"])
        XCTAssertTrue(j.isDone)
    }

    func testFailedStepLeavesTheJobAlone() async throws {
        let web = FakeWeb()
        var j = ResearchJob(question: "Is a heat pump worth it?")
        XCTAssertEqual(Research.next(j, budget), .plan)
        while !(Research.next(j, budget) == .open(page: 1)) { j = try await Research.advance(j, budget: budget, tools: web.tools()) }
        await web.setFail(true)
        do { _ = try await Research.advance(j, budget: budget, tools: web.tools()); XCTFail("should throw") } catch {}
        XCTAssertEqual(Research.next(j, budget), .open(page: 1))
        Research.skip(&j, budget)
        XCTAssertEqual(Research.next(j, budget), .open(page: 2))
        XCTAssertTrue(j.pages[0].failed)
    }

    func testSkippingEverythingStillEnds() {
        var j = ResearchJob(question: "Q?")
        for _ in 0..<50 where !j.isDone { Research.skip(&j, budget) }
        XCTAssertTrue(j.isDone)
        XCTAssertTrue(j.markdown.contains("Nothing it read backed up an answer."))
    }

    func testDocument() async throws {
        let text = (1...400).map { "Sentence number \($0) says the river rose \($0) metres." }.joined(separator: " ")
        let j = ResearchJob(document: "River Book", text: text, budget: budget)
        XCTAssertEqual(j.stage, .gathering)
        XCTAssertEqual(j.topics.count, 1)
        XCTAssertEqual(j.pages[0].parts.flatMap { $0 }.count, 400, "every sentence is read")
        XCTAssertEqual(Research.next(j, budget), .take(page: 1))
        XCTAssertLessThan(Research.progress(j, budget), 0.1)
        let web = ResearchTools(ask: { _, p, _ in p.contains("Facts:") ? "The river rose 3 metres [1]." : "[1] The river rose." }, search: { _ in [] }, read: { _ in "" })
        var k = j
        for _ in 0..<100 where !k.isDone { k = try await Research.advance(k, budget: budget, tools: web) }
        XCTAssertTrue(k.isDone)
        XCTAssertFalse(k.claims.isEmpty)
    }

    func testParsing() {
        let c = Research.claims(from: "Here you go:\n[4, 5] The bridge opened in 1932.\n* [12]: It carries 160,000 cars.\n[x] nope\n[3] short")
        XCTAssertEqual(c.map(\.numbers), [[4, 5], [12]])
        XCTAssertEqual(c.map(\.text), ["The bridge opened in 1932.", "It carries 160,000 cars."])
        XCTAssertEqual(Research.citations(in: "a [3][4], b [10, 3]"), [3, 4, 10])
        XCTAssertEqual(Research.address("https://www.A.com/x/#top"), "a.com/x")
    }

    func testBestParts() {
        let parts = [["Welcome to our site."], ["Heat pumps cost £9,000."], ["Cookies and privacy."], ["The grant lowers the cost of heat pumps."]]
        XCTAssertEqual(ResearchText.best(parts, for: "What do heat pumps cost?", count: 2), [parts[1], parts[3]])
    }
}
