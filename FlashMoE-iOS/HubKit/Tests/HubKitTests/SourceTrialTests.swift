import XCTest
@testable import HubKit

final class SourceTrialTests: XCTestCase {
    private func changes(_ a: String, _ b: String) -> [LineChange?] { SourceTrial.compare(AnswerLine.all(in: a), with: b) }
    private func change(_ a: String, _ b: String, file: StaticString = #filePath, line: UInt = #line) -> LineChange? {
        let c = changes(a, b)
        XCTAssertEqual(c.count, 1, file: file, line: line)
        return c.first ?? nil
    }

    // MARK: Sentences

    func testLines() {
        let l = AnswerLine.all(in: "# The tower\nIt is **330 m** tall.[1] It opened in 1889 [2, 3].\n\n- Built by *Eiffel*\n- See [the site](https://x.org)\n\n| Part | Height |\n|---|---|\n| Top | 330 m |\n\n```\ncode\n```")
        XCTAssertEqual(l.map(\.text), ["The tower", "It is 330 m tall.", "It opened in 1889.", "Built by Eiffel", "See the site", "Top, Height: 330 m"])
        XCTAssertEqual(l.map(\.place), [.heading, .text, .text, .item, .item, .item])
        XCTAssertEqual(l[1].paragraph, l[2].paragraph)
        XCTAssertNotEqual(l[3].paragraph, l[4].paragraph)
        XCTAssertEqual(AnswerLine.bare("a snake_case_name and 2 * 3 * 4"), "a snake_case_name and 2 * 3 * 4")
    }

    // MARK: The same, changed, gone

    func testReworded() {
        XCTAssertEqual(change("The Eiffel Tower is 330 metres tall.", "At 330 m, the Eiffel Tower is a tall structure."), .same)
        XCTAssertEqual(change("The tower opened on 31 March 1889.", "It was on March 31, 1889 that the tower opened."), .same)
        XCTAssertEqual(change("About 7 million people visit it each year.", "Each year, some seven million people visit."), .same)
        XCTAssertEqual(change("Der Turm ist 330 Meter hoch.", "Mit 330 m ist der Turm sehr hoch."), .same)
        XCTAssertEqual(change("東京の人口は1400万人です。", "東京の人口は約1400万人である。"), .same)
    }

    func testFiguresAndNamesMatter() {
        XCTAssertEqual(change("The Eiffel Tower is 330 metres tall.", "The Eiffel Tower is 300 metres tall."), .now("The Eiffel Tower is 300 metres tall."))
        XCTAssertEqual(change("It was designed by Gustave Eiffel in Paris.", "It was designed by Stephen Sauvestre in Paris."), .now("It was designed by Stephen Sauvestre in Paris."))
        XCTAssertEqual(change("The museum is open on Mondays.", "The museum is not open on Mondays."), .now("The museum is not open on Mondays."))
        XCTAssertEqual(change("Der Laden hat montags offen.", "Der Laden hat montags nicht offen."), .now("Der Laden hat montags nicht offen."))
    }

    func testGone() {
        XCTAssertEqual(change("The tower is repainted every seven years.", "The tower stands in Paris and draws many visitors."), .gone)
        XCTAssertEqual(change("The tower is repainted every seven years.", "I couldn't find that in the sources."), .gone)
        XCTAssertEqual(change("The tower is repainted every seven years.", ""), .gone)
    }

    func testOneSentenceBecomesTwo() {
        XCTAssertEqual(change("The tower was built by Gustave Eiffel's company and opened in 1889 in Paris.", "The tower was built by the company of Gustave Eiffel. It opened in 1889 in Paris."), .same)
    }

    func testNothingToCompare() {
        XCTAssertEqual(changes("# Title\nThe tower is 330 m tall. Yes.", "The tower is 330 m tall."), [nil, .same, nil])
        XCTAssertEqual(change("330 m", "It is 330 metres tall"), .same)
    }

    /// The same figures in other words, and one of them changed.
    func testFiguresHoldASentence() {
        let a = "The company reported revenue of $4.2 billion in 2023, up 12% from the year before."
        XCTAssertEqual(change(a, "Revenue rose 12% to $4.2bn in 2023."), .same)
        XCTAssertEqual(change(a, "Revenue rose 9% to $4.1bn in 2023."), .now("Revenue rose 9% to $4.1bn in 2023."))
        XCTAssertEqual(change(a, "The war in the north ended in 2023."), .gone, "a year is in many sentences")
        XCTAssertEqual(change("The population is about 8.3 million.", "Around 8,300,000 people live there."), .same)
        XCTAssertEqual(change("The population is about 8.3 million.", "Its population is 8.8 million."), .now("Its population is 8.8 million."))
        XCTAssertEqual(change("It costs between €20 and €30.", "It costs €20–30."), .same)
        XCTAssertEqual(change("The ferry leaves at 10:30 from Piraeus.", "From Piraeus, the ferry leaves at 10.30 am."), .same)
        XCTAssertEqual(change("You should store it in the fridge for up to three days.", "It keeps in the fridge for 3 days."), .now("It keeps in the fridge for 3 days."))
    }

    /// "Yes." is a whole answer too.
    func testShortAnswers() {
        XCTAssertEqual(changes("Yes.", "Yes, it is."), [.same])
        XCTAssertEqual(changes("Yes.", "No."), [.now("No.")])
        XCTAssertEqual(changes("Yes, it is waterproof.", "It is waterproof."), [.same])
        XCTAssertEqual(changes("It is waterproof.", "It is not waterproof."), [.now("It is not waterproof.")])
        XCTAssertEqual(changes("Yes.", ""), [.gone])
        XCTAssertEqual(TrialResult(answer: "Yes.[1]", again: "Yes.", without: [1: "Yes."]).verdict, .anyway)
        XCTAssertEqual(TrialResult(answer: "Yes.[1]", again: "Yes.", without: [1: "No."]).effects[1], [0: .now("No.")])
    }

    // MARK: The result

    private let answer = "The Eiffel Tower is 330 metres tall.[1] It is repainted every seven years.[2] Paris is the capital of France."

    func testDependsOnOneSource() {
        let r = TrialResult(answer: answer, again: "The Eiffel Tower stands 330 m tall.[1] Every seven years it is repainted.[2] The capital of France is Paris.",
                            without: [1: "The Eiffel Tower is about 300 metres tall. It is repainted every seven years.[2] Paris is the capital of France.",
                                      2: "The Eiffel Tower is 330 metres tall.[1] Paris is the capital of France."])
        XCTAssertEqual(r.verdict, .depends)
        XCTAssertEqual(r.steady, [0, 1, 2])
        XCTAssertEqual(r.effects[1], [0: .now("The Eiffel Tower is about 300 metres tall.")])
        XCTAssertEqual(r.effects[2], [1: .gone])
        XCTAssertEqual(r.sources(of: 0), [1])
        XCTAssertEqual(r.sources(of: 2), [])
    }

    func testWhatChangesByItselfDoesntCount() {
        let r = TrialResult(answer: answer, again: "The Eiffel Tower is 330 metres tall.[1] Paris is the capital of France.",
                            without: [1: "The Eiffel Tower is 330 metres tall. Paris is the capital of France."])
        XCTAssertEqual(r.steady, [0, 2])
        XCTAssertEqual(r.effects[1], [:], "the paint was gone with everything there too")
        XCTAssertEqual(r.verdict, .anyway)
    }

    func testAnyway() {
        XCTAssertEqual(TrialResult(answer: answer, again: answer, without: [1: answer, 2: answer]).verdict, .anyway)
    }

    func testUnsteady() {
        let r = TrialResult(answer: answer, again: "Bridges of steel need paint. Lyon has two rivers.", without: [1: "Nothing much."])
        XCTAssertEqual(r.verdict, .unsteady)
        XCTAssertTrue(r.effects[1]!.isEmpty)
    }

    // MARK: What is asked

    private func material(_ n: Int, text: String = "Some words about it.") -> TrialMaterial {
        TrialMaterial(system: "Answer.", before: [.init(asked: true, text: "Hi"), .init(asked: false, text: "Hello")], opening: "Question: How tall?\n\nSources:\n",
                      sources: (1...n).map { TrialSource(id: $0, title: "Page \($0)", url: "https://p\($0).org", place: "p\($0).org", text: "[\($0)] Page \($0)\n\(text)") })
    }

    func testLeavingOneOut() {
        let m = material(3)
        let all = m.messages(), less = m.messages(without: 2)
        XCTAssertEqual(all.map(\.role), [.user, .assistant, .user])
        XCTAssertTrue(all.last!.text.contains("[2] Page 2"))
        XCTAssertFalse(less.last!.text.contains("Page 2"))
        XCTAssertTrue(less.last!.text.contains("[3] Page 3"), "the others keep their numbers")
        XCTAssertEqual(material(1).messages(without: 1).last!.text, "Question: How tall?\n\nSources:\n(none)")
    }

    func testPictures() {
        let a = Attachment(kind: .image, mimeType: "image/jpeg", fileName: "a.jpg", displayName: "a", byteCount: 1)
        var m = material(1)
        m.sources.append(TrialSource(id: 2, title: "a", text: "", picture: a))
        XCTAssertEqual(m.messages().last!.attachments, [a])
        XCTAssertEqual(m.messages(without: 2).last!.attachments, [])
        let alone = TrialMaterial(system: "", opening: "What is this?", sources: [TrialSource(id: 1, title: "a", text: "", picture: a)])
        XCTAssertEqual(alone.messages().last!.text, "What is this?", "nothing is said to be missing")
    }

    func testAtMostSix() {
        let m = material(9)
        XCTAssertEqual(m.tried(for: "None cited.").map(\.id), [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(m.tried(for: "Tall [8]. Old [9, 2].").map(\.id), [1, 2, 3, 4, 8, 9])
        XCTAssertEqual(material(2).tried(for: "").count, 2)
    }

    func testUsage() {
        let m = material(2, text: String(repeating: "word ", count: 400))
        let u = m.usage(trying: [1, 2], reply: 300)
        XCTAssertEqual(u.outputTokens, 900)
        let one = m.usage(trying: [], reply: 300).inputTokens
        XCTAssertGreaterThan(u.inputTokens, one * 3 / 2)
        XCTAssertLessThan(u.inputTokens, one * 3)
    }

    func testFitting() {
        var m = material(3, text: "The tower is tall. " + String(repeating: "Something else entirely stands here for a while. ", count: 200))
        m.sources[0].text = "[1] Short\nThe tower is 330 m tall."
        let f = m.fitting(1500, question: "How tall is the tower?")
        XCTAssertLessThan(TokenCount.estimate(f.messages()), 1600)
        XCTAssertEqual(f.sources[0], m.sources[0], "the short one stays whole")
        XCTAssertTrue(f.sources[1].text.hasPrefix("[2] Page 2\n"))
        XCTAssertTrue(f.sources[2].text.contains("The tower is tall."))
        XCTAssertEqual(m.fitting(100_000, question: ""), m)
        XCTAssertFalse(m.fitting(60, question: "").sources[2].text.isEmpty)
    }

    // MARK: From a chat

    func testSourcesOfAChat() {
        func call(_ id: String, _ name: String, _ args: String = "{}") -> Message { Message(role: .assistant, parts: [.toolCall(ToolCall(id: id, name: name, argumentsJSON: args))]) }
        func result(_ id: String, _ text: String, error: Bool = false) -> Message { Message(role: .tool, parts: [.toolResult(ToolResult(callId: id, name: "", content: text, isError: error))]) }
        let msgs = [
            call("a", "web_search"), result("a", "1. Tower\n   https://www.tower.org/x\n   It is 330 m tall.\n2. Paris\n   https://paris.fr\n   The city."),
            call("b", "web_search"), result("b", "1. Paris\n   https://paris.fr\n   The city.\n2. Iron\n   https://iron.com\n   Metal."),
            call("c", "fetch_page"), result("c", "Title: Tower\nURL: https://tower.org/x/\n\nIt was built in 1889.\n\nLinks:\n- a"),
            call("d", "offline_lookup"), result("d", "## Eiffel Tower (Wikipedia)\nA tower.\n\nMore of it.\n\n## Gustave Eiffel (Wikipedia)\nAn engineer."),
            call("e", "weather"), result("e", "Sunny, 21 °C"),
            call("f", "reminders_add"), result("f", "Added."),
            call("g", "fetch_page"), result("g", "Not found", error: true),
        ]
        let s = TrialMaterial.sources(of: msgs) { $0.name == "weather" ? "Weather in Paris" : "?" }
        XCTAssertEqual(s.map(\.id), [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(s.map(\.title), ["Tower", "Paris", "Iron", "Eiffel Tower", "Gustave Eiffel", "Weather in Paris"])
        XCTAssertEqual(s[0].place, "tower.org")
        XCTAssertTrue(s[0].text.contains("330 m") && s[0].text.contains("1889"), "the page that was read goes with its search result")
        XCTAssertFalse(s[0].text.contains("Links"))
        XCTAssertEqual(s[3].place, "Wikipedia")
        XCTAssertTrue(s[3].text.contains("More of it."))
        XCTAssertEqual(s[5].text, "[6] Weather in Paris\nSunny, 21 °C")
    }

    func testKept() throws {
        let m = material(2)
        XCTAssertEqual(try JSONDecoder().decode(TrialMaterial.self, from: JSONEncoder().encode(m)), m)
        // older ones without what was added later still load
        let old = #"{"id":1,"title":"A","url":"","place":"","text":"x"}"#
        XCTAssertNil(try JSONDecoder().decode(TrialSource.self, from: Data(old.utf8)).picture)
    }

    func testPiecesAreTheBlock() {
        let pages = [SourcePage(id: 1, title: "A", site: "a.org", text: String(repeating: "The tower is tall. ", count: 300)), SourcePage(id: 4, title: "B", site: "b.org", snippet: "Short.")]
        for t in [200, 600, 100_000] {
            let p = SourceReading.pieces(pages, question: "tower", tokens: t)
            XCTAssertEqual(p.map(\.text).joined(separator: "\n\n"), SourceReading.block(pages, question: "tower", tokens: t))
            XCTAssertEqual(p.first?.id, 1)
        }
    }
}
