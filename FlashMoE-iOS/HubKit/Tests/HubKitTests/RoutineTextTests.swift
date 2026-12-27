import XCTest
@testable import HubKit

final class RoutineTextTests: XCTestCase {
    private func check(_ said: String, _ task: String, _ h: Int, _ m: Int = 0, _ days: Set<Int> = Set(1...7), every: Int? = nil, quiet: Bool = false,
                       line: UInt = #line) {
        guard let r = RoutineText(said) else { return XCTFail("nothing left of: \(said)", line: line) }
        XCTAssertEqual(r.task, task, line: line)
        XCTAssertEqual([r.hour, r.minute], [h, m], line: line)
        XCTAssertEqual(r.weekdays, days, line: line)
        XCTAssertEqual(r.repeatHours, every, line: line)
        XCTAssertEqual(r.quiet, quiet, line: line)
    }

    func testEnglish() {
        check("Weather and calendar every morning", "Weather and calendar", 7)
        check("New papers on batteries on Mondays", "New papers on batteries", 7, 0, [2])
        check("Back up my chats every night at 2", "Back up my chats", 2)
        check("every weekday at 8:30 am, five stories, two lines each", "Five stories, two lines each", 8, 30, Set(2...6))
        check("Ask me about my day every evening at 9", "Ask me about my day", 21)
        check("News at 7 pm", "News", 19)
        check("Check my GitHub on Tuesdays and Thursdays at 14:15", "Check my GitHub", 14, 15, [3, 5])
        check("At noon, a joke", "A joke", 12)
        check("Plan the weekend trip ideas every Friday evening", "Plan the weekend trip ideas", 20, 0, [6])
        check("Weekend trips near me every day at 8", "Weekend trips near me", 8)
        check("Summarise my inbox at weekends", "Summarise my inbox", 7, 0, [1, 7])
    }

    func testRepeats() {
        check("Price of the Sony WH-1000 every 6 hours, only if there's something new", "Price of the Sony WH-1000", 8, 0, every: 6, quiet: true)
        check("Is the training run finished? every hour", "Is the training run finished?", 8, 0, every: 1)
        check("Look at the page every five hours", "Look at the page every five hours", 7)
    }

    func testAConditionStaysInTheWords() {
        check("Flats in Leipzig every day at 8, only if they're under €900", "Flats in Leipzig, only if they're under €900", 8, quiet: true)
        check("Tell me when the album is out", "Tell me when the album is out", 7, quiet: true)
    }

    func testGerman() {
        check("Wetter und Kalender jeden Morgen um 7", "Wetter und Kalender", 7)
        check("Montags um 8 Uhr 30 neue Paper über Akkus", "Neue Paper über Akkus", 8, 30, [2])
        check("Jeden Abend um halb neun eine Frage zu meinem Tag", "Eine Frage zu meinem Tag", 20, 30)
        check("Preis der Kopfhörer alle 3 Stunden, nur wenn es etwas Neues gibt", "Preis der Kopfhörer", 8, every: 3, quiet: true)
        check("Werktags um 7.45 Uhr die Nachrichten", "Die Nachrichten", 7, 45, Set(2...6))
        check("Am Wochenende Ausflugstipps", "Ausflugstipps", 7, 0, [1, 7])
        check("Dienstags und freitags abends die Mails zusammenfassen", "Die Mails zusammenfassen", 20, 0, [3, 6])
    }

    func testNumbersThatArentTimes() {
        check("Look at 5 stories about space", "Look at 5 stories about space", 7)
        check("Flats under 900 euros", "Flats under 900 euros", 7)
        check("Was gibt es morgen im Kino", "Was gibt es morgen im Kino", 7)
    }

    func testNothingLeft() {
        XCTAssertNil(RoutineText("every day at 7"))
        XCTAssertNil(RoutineText("  "))
    }

    func testName() {
        XCTAssertEqual(RoutineText.name("Five stories, two lines each"), "Five stories, two lines each")
        XCTAssertEqual(RoutineText.name("Flats under €900 in the south of Leipzig with a balcony"), "Flats under €900 in the south…")
    }

    func testMovingTheTime() {
        XCTAssertTrue(RoutineText.move(hour: 7, minute: 0, steps: 1) == (7, 15))
        XCTAssertTrue(RoutineText.move(hour: 23, minute: 45, steps: 1) == (0, 0))
        XCTAssertTrue(RoutineText.move(hour: 0, minute: 0, steps: -1) == (23, 45))
        XCTAssertTrue(RoutineText.move(hour: 8, minute: 20, steps: 0) == (8, 15))
    }
}
