import XCTest
@testable import HubKit

final class MeaningTests: XCTestCase {
    func testWordsAndNames() {
        let m = Meaning("In 1903 Marie Curie shared the Nobel Prize in Physics with Pierre Curie.")
        XCTAssertEqual(m.names, ["Marie Curie", "Nobel Prize", "Physics", "Pierre Curie"])
        XCTAssertEqual(m.quantities.map(\.text), ["1903"])
        XCTAssertFalse(m.denies)
        XCTAssertFalse(m.words.contains("the"))
        XCTAssertEqual(Meaning("Paris is the capital of France.").opening, "Paris")
        XCTAssertEqual(Meaning("Paris is the capital of France.").names, ["France"])
        XCTAssertEqual(Meaning("It was painted by Leonardo da Vinci, who lived in Florence.").names, ["Leonardo da Vinci", "Florence"])
        XCTAssertEqual(Meaning("She taught at the University of Oxford.").names, ["University of Oxford"])
        XCTAssertEqual(Meaning("The chip is the A20 by TSMC.").names, ["A20", "TSMC"])
        XCTAssertEqual(Meaning("J. R. R. Tolkien wrote it.").names, ["J. R. R. Tolkien"])
    }

    func testGermanNounsAreNotNames() {
        let m = Meaning("Der Turm wurde in Paris von Gustave Eiffel für die Ausstellung gebaut.")
        XCTAssertEqual(m.tongue, .de)
        XCTAssertEqual(m.names, ["Paris", "Gustave Eiffel"])
        XCTAssertEqual(Meaning("Er las bei Alexander von Humboldt darüber nach und nicht hier.").names, ["Alexander von Humboldt"])
        XCTAssertEqual(Meaning("Das Haus hat einen Garten und eine Garage.").names, [])
    }

    func testDenials() {
        XCTAssertTrue(Meaning("It is not open.").denies)
        XCTAssertTrue(Meaning("It isn't open.").denies)
        XCTAssertTrue(Meaning("Er ist nicht offen und hat kein Dach.").denies)
        XCTAssertTrue(Meaning("Elle n'est pas ouverte.").denies)
        XCTAssertFalse(Meaning("The noted knot is open.").denies)
    }

    func testOtherForms() {
        let m = Meaning("Japanese factories improved quickly.")
        XCTAssertTrue(m.has("japan"))
        XCTAssertTrue(m.has("improves"))
        XCTAssertFalse(m.has("import"))
        XCTAssertGreaterThan(Meaning("東京は日本の首都です。").share(in: Meaning("日本の首都は東京である。")), 0.4)
    }

    func testSentencesAsTheyStand() {
        let t = "Am 20. Juli 1969 landete die Fähre. Rund 3 Mio. Menschen sahen zu.\nIm 19. Jahrhundert war das undenkbar. Ende."
        let r = ReadText(t)
        XCTAssertEqual(r.ranges.indices.map(r.sentence), ["Am 20. Juli 1969 landete die Fähre.", "Rund 3 Mio. Menschen sahen zu.", "Im 19. Jahrhundert war das undenkbar.", "Ende."])
        XCTAssertTrue(r.together(0, 1))
        XCTAssertFalse(r.together(1, 2))
        XCTAssertFalse(r.together(3, 4))
    }
}
