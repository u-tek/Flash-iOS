import XCTest
@testable import HubKit

final class WhoSaysTests: XCTestCase {
    private typealias R = RecordingReading
    private let lines = [R.Line(start: 0, text: "Thanks for coming in."), R.Line(start: 4, text: "Glad to be here."), R.Line(start: 7, text: "What did you do before?"),
                         R.Line(start: 10, text: "Mostly the booking system."), R.Line(start: 30, text: "Fine.")]

    private func h(_ v: String, _ a: Double, _ b: Double) -> R.Heard { R.Heard(voice: v, start: a, end: b) }

    func testALineBelongsToWhoIsHeardMost() {
        let s = R.speakers(lines, heard: [h("S2", 0.2, 3.9), h("S1", 4.1, 6.8), h("S2", 6.9, 10.4), h("S1", 9.8, 28), h("S2", 30.1, 31)])
        XCTAssertEqual(s.lines, [0, 1, 0, 1, 0], "whoever talks first is 0, whatever the model calls them")
        XCTAssertEqual(s.each(of: 5), ["Speaker 1", "Speaker 2", "Speaker 1", "Speaker 2", "Speaker 1"])
        XCTAssertEqual(s.count, 2)
    }

    func testOneVoiceHasNoNames() {
        XCTAssertEqual(R.speakers(lines, heard: [h("S1", 0, 28), h("S1", 30, 31)]), R.Speakers())
        XCTAssertEqual(R.speakers(lines, heard: []), R.Speakers())
        XCTAssertEqual(R.speakers([], heard: [h("S1", 0, 28), h("S2", 30, 40)]), R.Speakers())
        XCTAssertEqual(R.Speakers().each(of: 2), [nil, nil])
        XCTAssertNil(R.Speakers(lines: [0, 0]).who(0))
    }

    func testACoughIsNobody() {
        XCTAssertEqual(R.speakers(lines, heard: [h("S1", 0, 28), h("S2", 30, 31)]), R.Speakers(), "a second of something else in half a minute")
        // a short question after an hour's talk still counts
        let talk = [R.Line(start: 0, text: "Welcome."), R.Line(start: 3600, text: "How long did it take?"), R.Line(start: 3610, text: "Four years.")]
        XCTAssertEqual(R.speakers(talk, heard: [h("S1", 0, 3590), h("S2", 3600, 3608), h("S1", 3610, 3620)]).lines, [0, 1, 0])
    }

    func testWhereNobodyWasHeard() {
        let s = R.speakers(lines, heard: [h("S1", 0, 3.5), h("S2", 8.5, 12)])
        XCTAssertEqual(s.lines, [0, 0, 1, 1, nil], "the voice right beside it, and nobody when there's none near")
        XCTAssertEqual(R.speakers(lines, heard: [h("S1", .nan, 4), h("S1", 5, 2), h("S2", 0, 30)]), R.Speakers(), "nonsense from the model")
    }

    func testRenaming() {
        var s = R.Speakers(lines: [0, 1, 0, 2, nil])
        XCTAssertEqual(s.turn(at: 0), 0); XCTAssertEqual(s.turn(at: 1), 1); XCTAssertNil(s.turn(at: 4))
        let r = s.rename(0, "  Anna \n Berg ")
        XCTAssertEqual(r?.old, "Speaker 1"); XCTAssertEqual(r?.new, "Anna Berg")
        XCTAssertEqual(s.each(of: 6), ["Anna Berg", "Speaker 2", "Anna Berg", "Speaker 3", nil, nil])
        XCTAssertNil(s.rename(0, "Anna Berg"), "nothing changed")
        XCTAssertNil(s.rename(7, "Nobody"))
        XCTAssertEqual(s.rename(0, "")?.new, "Speaker 1", "an empty name takes it away")
        XCTAssertNil(s.names[0])
    }

    func testTheSameNameIsTheSamePerson() {
        var s = R.Speakers(lines: [0, 1, 2, 1], names: [0: "Anna"])
        let r = s.rename(2, "anna")
        XCTAssertEqual(r?.old, "Speaker 3"); XCTAssertEqual(r?.new, "Anna")
        XCTAssertEqual(s.lines, [0, 1, 0, 1])
        XCTAssertEqual(s.rename(1, "Speaker 1")?.new, "Speaker 1", "nobody is called that any more")
        XCTAssertEqual(s.each(of: 2), ["Anna", "Speaker 1"])
        var two = R.Speakers(lines: [0, 1])
        _ = two.rename(1, "Speaker 1")
        XCTAssertEqual(two.count, 1)
        XCTAssertEqual(two.each(of: 2), [nil, nil], "one person left: no names")
    }

    func testNamesToPickFrom() {
        let s = R.Speakers(lines: [0, 1], names: [0: "Anna"])
        XCTAssertEqual(s.offers(["Anna", "Ben", "Jonas Berg", "ben", "Mia"], typed: ""), ["Ben", "Jonas Berg", "Mia"])
        XCTAssertEqual(s.offers(["Ben", "Jonas Berg"], typed: "be"), ["Ben", "Jonas Berg"])
        XCTAssertEqual(s.offers(["Ben"], typed: "Ben"), [])
    }

    func testANameInAText() {
        XCTAssertEqual(R.renamed("Speaker 1 asks. speaker 1's turn, not Speaker 10's or **Speaker 1**.", from: "Speaker 1", to: "Anna"), "Anna asks. Anna's turn, not Speaker 10's or **Anna**.")
        XCTAssertEqual(R.renamed("Will will call Willem.", from: "Will", to: "Ben"), "Ben will call Willem.")
        XCTAssertEqual(R.renamed("Speaker 2 left.", from: "Speaker 2", to: "Speaker 2 (guest)"), "Speaker 2 (guest) left.")
        XCTAssertEqual(R.renamed("Nothing here", from: "", to: "x"), "Nothing here")
    }

    func testNamesStayWhenItIsWrittenDownAgain() {
        let old = R.Speakers(lines: [0, 1, 0, 1, 0], names: [0: "Anna", 1: "Ben"])
        // other lines, and the first one belongs to the other voice now
        let now = [R.Line(start: 4.2, text: "Glad"), R.Line(start: 7.1, text: "What"), R.Line(start: 10, text: "Mostly"), R.Line(start: 20, text: "Yes")]
        XCTAssertEqual(R.Speakers(lines: [0, 1, 0, 0]).named(like: old, lines, now).names, [0: "Ben", 1: "Anna"])
        XCTAssertEqual(R.Speakers(lines: [0, 1, 0, 0]).named(like: R.Speakers(lines: [0, 1]), lines, now).names, [:])
        XCTAssertEqual(R.Speakers().named(like: old, lines, now), R.Speakers())
        // a third voice has no name yet
        XCTAssertEqual(R.Speakers(lines: [0, 1, 2, 2]).named(like: old, lines, now).names.count, 2)
    }

    func testATextWrittenBeforeANameWasGiven() {
        let old = R.Speakers(lines: [0, 1]), now = R.Speakers(lines: [0, 1], names: [0: "Anna"])
        XCTAssertEqual(now.caughtUp("Speaker 1 calls Speaker 2.", from: old), "Anna calls Speaker 2.")
        XCTAssertEqual(old.caughtUp("Anna calls Speaker 2.", from: now), "Speaker 1 calls Speaker 2.")
        let was = RecordingReading.Speakers(lines: [0, 1], names: [0: "Anna", 1: "Ben"])
        let swapped = RecordingReading.Speakers(lines: [0, 1], names: [0: "Ben", 1: "Anna"])
        XCTAssertEqual(swapped.caughtUp("Anna calls Ben. Ben is out.", from: was), "Ben calls Anna. Anna is out.")
    }

    func testNamesStandInTheTranscript() {
        let named = [R.Line(start: 0, text: " Hello. ", who: "Anna"), R.Line(start: 5, text: "Hi.")]
        XCTAssertEqual(R.outline(named, most: .max), "[0:00] Anna: Hello.\n[0:05] Hi.")
        XCTAssertEqual(R.words(named + [R.Line(start: 9, text: " ")]), "Anna: Hello.\nHi.")
    }

    func testItIsKept() throws {
        let s = R.Speakers(lines: [0, nil, 1], names: [1: "Ben"])
        XCTAssertEqual(try JSONDecoder().decode(R.Speakers.self, from: JSONEncoder().encode(s)), s)
        // a recording from before
        struct Old: Codable { var title: String; var speakers: R.Speakers? }
        XCTAssertNil(try JSONDecoder().decode(Old.self, from: Data(#"{"title":"x"}"#.utf8)).speakers)
    }
}
