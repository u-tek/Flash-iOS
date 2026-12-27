import XCTest
@testable import HubKit

final class JournalTextTests: XCTestCase {
    private let text = "Slept 7.5 hours, two coffees. The flat is good! “Too much?” Ana asked.\n\nRan 5 km by the canal and felt better after. They answer in five days"

    func testSentences() {
        let s = JournalText.sentences(text).map { String(text[$0]) }
        XCTAssertEqual(s.joined(), text)
        XCTAssertEqual(s.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) },
                       ["Slept 7.5 hours, two coffees.", "The flat is good!", "“Too much?”", "Ana asked.", "Ran 5 km by the canal and felt better after.", "They answer in five days"])
        XCTAssertEqual(JournalText.sentences("").count, 0)
    }

    func testFindsWhatAQuestionIsAbout() {
        XCTAssertEqual(JournalText.about("What helped?", quote: "Ran 5 km by", in: text), 4)
        XCTAssertEqual(JournalText.about("What was it like by the canal?", in: text), 4)
        XCTAssertEqual(JournalText.about("What do you like about the flat?", quote: "something made up", in: text), 1)
        XCTAssertNil(JournalText.about("And what now?", in: text))
        let n = JournalReading.read("ask | What would make the flat yours? | The flat is", of: JournalEntry(at: Date(), text: text))
        XCTAssertEqual(n.about, 1)
        XCTAssertEqual(n.questions, ["What would make the flat yours?"])
    }

    func testFindsTheFiguresInTheWords() {
        var e = JournalEntry(at: Date(), text: text)
        e.numbers = [.init("Sleep", 7.5, "h"), .init("Coffee", 2), .init("Running", 5, "km")]
        e.did = ["Run"]
        let p = JournalText.places(in: e).mapValues { String(text[$0]) }
        XCTAssertEqual(p["Sleep"], "7.5 hours")
        XCTAssertEqual(p["Coffee"], "two coffees")
        XCTAssertEqual(p["Running"], "5 km")
        XCTAssertEqual(p["Run"], "Ran")
        var b = JournalEntry(at: Date(), text: "Slept seven and a half hours.")
        b.numbers = [.init("Sleep", 7.5, "h"), .init("Steps", 9000)]
        XCTAssertEqual(JournalText.places(in: b).mapValues { String(b.text[$0]) }, ["Sleep": "seven and a half hours"])
    }

    func testCutsIntoPieces() {
        let s = JournalText.sentences(text), mark = text.range(of: "7.5 hours")!
        let p = JournalText.pieces(text, lit: s[0], marks: [mark])
        XCTAssertEqual(p.map(\.text).joined(), text)
        XCTAssertEqual(p.filter(\.isLit).map(\.text).joined(), "Slept 7.5 hours, two coffees. ")
        XCTAssertEqual(p.filter { $0.mark == 0 }.map(\.text), ["7.5 hours"])
        XCTAssertEqual(JournalText.pieces(text, lit: nil, marks: []), [.init(text: text, isLit: true)])
    }

    func testIdeas() {
        let d = [JournalSeries.Day(day: Date(), value: 1)]
        let s = [JournalSeries(name: "Mood", unit: "", chart: .line, days: d), .init(name: "Sleep", unit: "h", chart: .columns, days: d), .init(name: "Coffee", unit: "", chart: .columns, days: d), .init(name: "Run", unit: "", chart: .dots, days: d)]
        let q = JournalAsk.ideas(s, topics: ["Ana"], not: ["does coffee change my sleep?"])
        XCTAssertEqual(q, ["Am I happier on run days?", "When did I last write about Ana?", "How has my sleep been?", "How has my mood been?"])
        let names = s.map(\.name)
        XCTAssertEqual(JournalAsk.plan("", question: "Am I happier on run days?", names: names, topics: []), .over("Run", days: 30))
        XCTAssertEqual(JournalAsk.ideas([], topics: []), [])
    }
}
