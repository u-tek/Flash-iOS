import XCTest
@testable import HubKit

final class ReplyTests: XCTestCase {
    // MARK: the short answer

    func testShortAnswerFirst() {
        let r = "19 March 1932. It took eight years to build, and sixteen workers died.\n\nMore about it."
        XCTAssertEqual(AnswerShape.headline(r).lead, "19 March 1932.")
        XCTAssertEqual(AnswerShape.headline(r).rest, "It took eight years to build, and sixteen workers died.\n\nMore about it.")
        let cited = "**John Bradfield** led it [1].\n\nRalph Freeman did the detailed design [2]."
        XCTAssertEqual(AnswerShape.headline(cited).lead, "**John Bradfield** led it [1].")
        XCTAssertEqual(AnswerShape.headline("Dr. Bradfield led it. He was an engineer.").lead, "Dr. Bradfield led it.")
    }

    func testNoHeadline() {
        for r in ["# Title\nText here.", "- one\n- two", "1. First thing\n2. Second", "**A heading**\n\nText that follows it.",
                  "Roses are red,\nViolets are blue.", "Great question! The bridge opened in 1932.", "Sure! Here you go.",
                  "Here are three ideas:\n\n- one", "Hello!", "Short.",
                  "This first sentence goes on for much longer than anyone would want to read in large type, and it keeps on going until it's over the limit. Then more."] {
            XCTAssertEqual(AnswerShape.headline(r).lead, "", r)
            XCTAssertEqual(AnswerShape.headline(r).rest, r)
        }
        XCTAssertEqual(AnswerShape.headline("Happy birthday, Sam! I hope it's a good one.", asked: "Please write a birthday message").lead, "")
        XCTAssertEqual(AnswerShape.headline("Happy birthday, Sam! I hope it's a good one.", asked: "Can you help me draft a card?").lead, "")
        XCTAssertFalse(AnswerShape.isForWriting("Can you climb it?"))
        XCTAssertFalse(AnswerShape.isForWriting("What makes the sky blue?"))
    }

    func testHeadlineWhileWriting() {
        XCTAssertEqual(AnswerShape.headline("Because blue light", writing: true).lead, "Because blue light")
        XCTAssertEqual(AnswerShape.headline("Because blue light", writing: false).lead, "")
        XCTAssertEqual(AnswerShape.headline("Because blue light scatters more. Red", writing: true).lead, "Because blue light scatters more.")
    }

    func testBrief() {
        let first = "About 3 billion of its 35 billion parameters run for each word."
        let long = first + "\n\n" + String(repeating: "More words that say more. ", count: 14)
        XCTAssertEqual(AnswerShape.brief(long), first)
        XCTAssertNil(AnswerShape.brief(first + "\n\nOne more line."))
        // nothing above it: never only "More"
        let more = "\n\n" + String(repeating: "Words again and again. ", count: 20)
        XCTAssertEqual(AnswerShape.brief("# Bridges\n\n## The first\nIt opened in 1932." + more, alone: true), "# Bridges\n\n## The first\n\nIt opened in 1932.")
        XCTAssertEqual(AnswerShape.brief("**Bridges**\n\nIt opened in 1932." + more, alone: true), "**Bridges**\n\nIt opened in 1932.")
        let slow = String(repeating: "A long first paragraph goes on and on. ", count: 14).trimmingCharacters(in: .whitespaces)
        XCTAssertEqual(AnswerShape.brief(slow + more, alone: true), slow)
        for s in ["- one\n- two", "1. one\n2. two", "```\ncode\n```", "# Steps\n- one\n- two", "| a | b |\n|---|---|", "# Only a title"] {
            XCTAssertNil(AnswerShape.brief(s + more, alone: true), s)
        }
        XCTAssertNil(AnswerShape.brief("# Title\n\nShort.", alone: true))
        XCTAssertEqual(AnswerShape.brief("| a | b |\n|---|---|\n\n" + String(repeating: "Words again and again. ", count: 20)), "")
    }

    // MARK: figures

    func testBars() throws {
        let f = try XCTUnwrap(BarFigure(header: ["Bridge", "Main span"], rows: [["1915 Çanakkale", "2,023 m"], ["Akashi Kaikyō", "1,991 m"], ["Golden Gate", "1,280 m"], ["Sydney Harbour", "503 m"]]))
        XCTAssertEqual(f.bars.map(\.value), [2023, 1991, 1280, 503])
        XCTAssertEqual(f.bars[3].share, 503.0 / 2023, accuracy: 0.001)
        XCTAssertNotNil(BarFigure(header: ["Plan", "Price"], rows: [["A", "$4.99"], ["B", "**$10**"], ["C", "$20 [1]"]]))
    }

    func testNotBars() {
        XCTAssertNil(BarFigure(header: ["", ""], rows: [["Length", "1,149 m"], ["Height", "134 m"], ["Steel", "52,800 tonnes"]]))
        XCTAssertNil(BarFigure(header: ["Bridge", "Opened"], rows: [["A", "1932"], ["B", "1937"], ["C", "1998"]]))
        XCTAssertNil(BarFigure(header: ["Bridge", "Finished"], rows: [["A", "1932"], ["B", "1937"], ["C", "1998"]]))
        XCTAssertNil(BarFigure(header: ["a", "b"], rows: [["A", "1 m"], ["B", "2 m"]]))
        XCTAssertNil(BarFigure(header: ["a", "b", "c"], rows: [["A", "1", "2"], ["B", "2", "2"], ["C", "3", "2"]]))
        XCTAssertNil(BarFigure(header: ["a", "b"], rows: [["A", "10-20 m"], ["B", "2 m"], ["C", "3 m"]]))
        XCTAssertTrue(TableNumbers.isAmounts(["1932", "1,149 m", "134 m"]))
        XCTAssertFalse(TableNumbers.isAmounts(["Sydney", "Marin", "3"]))
    }

    // MARK: links

    private func doubt(_ t: String, _ n: Int = 0) -> Doubt { Doubt(text: t, occurrence: n, confidence: 0.4, nearly: ["x"], sentence: "") }

    func testLinks() {
        let r = ReplyMarkup.link("It opened in 1932 [1]. Sixteen workers died.[2][3] See [9] and [2024].", known: [1, 2, 3], doubts: [doubt("1932"), doubt("Sixteen")])
        XCTAssertEqual(r.text, "It opened in [1932](doubt:0) [[1]](cite:0). [Sixteen](doubt:1) workers died.[[2]](cite:1)[[3]](cite:2) See  and [2024].")
        XCTAssertEqual(r.cites.map(\.number), [1, 2, 3])
        XCTAssertEqual(r.cites[0].claim, "It opened in 1932")
        XCTAssertEqual(r.cites[2].claim, "Sixteen workers died.")
        XCTAssertEqual(ReplyMarkup.targets("cite", in: r.text), [0, 1, 2])
        XCTAssertEqual(ReplyMarkup.targets("doubt", in: r.text), [0, 1])
    }

    func testDoubtThatLooksLikeACitation() {
        let r = ReplyMarkup.link("There are 8 of them [8].", known: [8], doubts: [doubt("8")])
        XCTAssertEqual(r.text, "There are [8](doubt:0) of them [[8]](cite:0).")
    }

    func testLeavesCodeAndLinksAlone() {
        let t = "Use `a[1]` or [Marie Curie](https://x.org/Curie) and\n```\nb[2] Curie\n```"
        XCTAssertEqual(ReplyMarkup.link(t, known: [1, 2], doubts: [doubt("Marie Curie"), doubt("Curie", 1), doubt("Curie", 2)]).text, t)
        XCTAssertEqual(ReplyMarkup.link("No sources: [1] and [12].", known: []).text, "No sources: [1] and [12].")
    }

    func testSharesDoubts() {
        let d = [doubt("1932", 0), doubt("1932", 1), doubt("Sam", 0)]
        let s = ReplyMarkup.share(d, lead: "In 1932.", rest: "Not 1932, says Sam.")
        XCTAssertEqual(s.lead.map { $0 != nil }, [true, false, false])
        XCTAssertEqual(s.rest.map { $0?.occurrence }, [nil, 0, 0])
        XCTAssertEqual(ReplyMarkup.link("Not 1932, says Sam.", known: [], doubts: s.rest).text, "Not [1932](doubt:1), says [Sam](doubt:2).")
    }

    func testQuoteFinder() throws {
        let page = "The bridge is popular with visitors from all over. Sixteen workers died while it was being built between 1923 and 1932. Tickets cost $30 for adults on weekdays."
        let q = try XCTUnwrap(QuoteFinder.best(for: "Sixteen workers died during construction", in: page))
        XCTAssertTrue(q.quote.hasPrefix("Sixteen workers"))
        XCTAssertTrue(q.backed)
        let other = try XCTUnwrap(QuoteFinder.best(for: "Eighteen workers died while it was built", in: page))
        XCTAssertFalse(other.backed)
        XCTAssertNil(QuoteFinder.best(for: "Bananas are rich in potassium", in: page))
    }

    func testResearchUsage() {
        let u = ResearchBudget.cloud.usage
        XCTAssertGreaterThan(u.inputTokens, 100_000)
        XCTAssertLessThan(u.outputTokens, 40_000)
    }

    func testSettlesDoubts() {
        let d = Doubt(text: "Sixteen", occurrence: 0, confidence: 0.4, nearly: ["Fourteen"], sentence: "Sixteen workers died building the bridge.")
        let right = "Of the workers who built the bridge, sixteen died. It opened in 1932."
        let wrong = "In all, 14 workers died while building the bridge."
        XCTAssertEqual(DoubtCheck.settle(d, pages: ["Nothing here about it at all.", right]), .agrees(page: 1))
        XCTAssertEqual(DoubtCheck.settle(d, pages: [wrong]), .says("14", page: 0))
        XCTAssertEqual(DoubtCheck.settle(d, pages: ["The bridge is popular with tourists."]), .unclear)
        let name = Doubt(text: "Bradfield", occurrence: 0, confidence: 0.4, nearly: ["Freeman"], sentence: "Bradfield led the design of the bridge.")
        XCTAssertEqual(DoubtCheck.settle(name, pages: ["The design of the bridge was led by John Bradfield."]), .agrees(page: 0))
        XCTAssertEqual(DoubtCheck.settle(name, pages: ["The bridge design was led by Ralph Freeman of London."]), .says("Freeman", page: 0))
    }

    func testBarsFromLinkedCells() {
        XCTAssertEqual(AnswerShape.plain("[503](doubt:1) m [[2]](cite:0)"), "503 m")
        XCTAssertEqual(TableNumbers.read("[503](doubt:1) m [[2]](cite:0)")?.value, 503)
    }
}
