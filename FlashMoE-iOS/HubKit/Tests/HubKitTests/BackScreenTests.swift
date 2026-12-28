import XCTest
@testable import HubKit

final class BackScreenTests: XCTestCase {
    private let t = Date(timeIntervalSince1970: 1_800_000_000)
    private func open() -> BackScreen { var b = BackScreen(); b.turns(.open); return b }

    func testItsOffUntilItsSwitchedOn() {
        var b = open()
        XCTAssertFalse(b.isOn)
        b.available(true, at: t)      // iOS would, nobody asked
        XCTAssertFalse(b.isShowing)
        b.flip(true, at: t)
        XCTAssertTrue(b.isOn)
        XCTAssertTrue(b.isShowing)
    }

    func testItShowsOnceIOSGivesIt() {
        var b = open()
        b.flip(true, at: t)
        XCTAssertTrue(b.isOn)
        XCTAssertFalse(b.isShowing)
        b.available(true, at: t + 1)
        XCTAssertTrue(b.isShowing)
        b.passes(t + 1000)
        XCTAssertTrue(b.isShowing)
        XCTAssertNil(b.trouble)
        b.flip(false, at: t + 1001)
        XCTAssertFalse(b.isOn)
        XCTAssertNil(b.trouble)
        b.available(false, at: t + 1001)   // the camera has stopped: no news
        XCTAssertNil(b.trouble)
    }

    func testItSaysWhenIOSTakesItAway() {
        var b = open()
        b.flip(true, at: t)
        b.available(true, at: t)
        b.available(false, at: t + 5)
        XCTAssertFalse(b.isShowing)
        XCTAssertEqual(b.trouble, .taken)
        XCTAssertTrue(b.isOn)             // it may come back
        b.available(true, at: t + 6)
        XCTAssertTrue(b.isShowing)
        XCTAssertNil(b.trouble)
        b.available(false, at: t + 10)
        b.passes(t + 10 + BackScreen.patience - 1)
        XCTAssertTrue(b.isOn)
        b.passes(t + 10 + BackScreen.patience)
        XCTAssertFalse(b.isOn)            // the camera doesn't run for nobody
        XCTAssertEqual(b.trouble, .taken)
    }

    func testIOSNeverGivesIt() {
        var b = open()
        b.flip(true, at: t)
        b.passes(t + BackScreen.patience)
        XCTAssertFalse(b.isOn)
        XCTAssertEqual(b.trouble, .refused)
        b.flip(true, at: t + 60)
        XCTAssertNil(b.trouble)
        XCTAssertTrue(b.isOn)
    }

    func testAskingForTheCameraTakesTime() {
        var b = open()
        b.flip(true, at: t)
        b.runs(t + 60)
        b.passes(t + 61)
        XCTAssertTrue(b.isOn)
        b.passes(t + 60 + BackScreen.patience)
        XCTAssertFalse(b.isOn)
        b.runs(t + 100)
        XCTAssertFalse(b.isOn)
    }

    func testShutItsOverAtOnce() {
        var b = open()
        b.flip(true, at: t)
        b.available(true, at: t)
        b.turns(.shut)
        XCTAssertFalse(b.isOn)
        b.available(false, at: t)
        XCTAssertNil(b.trouble)           // that's what shutting it is for
        b.flip(true, at: t + 1)
        XCTAssertFalse(b.isOn)
        XCTAssertEqual(b.trouble, .notOpen)
        b.turns(.partly)
        XCTAssertEqual(b.trouble, .notOpen)
        b.turns(.open)
        XCTAssertNil(b.trouble)
        XCTAssertFalse(b.isOn)            // and doesn't come on by itself
    }

    func testPartlyOpen() {
        var b = open()
        b.flip(true, at: t)
        b.available(true, at: t)
        b.turns(.partly)
        XCTAssertTrue(b.isShowing)        // iOS decides
        b.available(false, at: t + 1)
        XCTAssertEqual(b.trouble, .notOpen)
        b.turns(.open)
        XCTAssertNil(b.trouble)
        b.available(true, at: t + 2)
        XCTAssertTrue(b.isShowing)
    }

    func testTheCameraAndLeaving() {
        var b = open()
        b.flip(true, at: t)
        b.fails(.blocked)
        XCTAssertFalse(b.isOn)
        XCTAssertEqual(b.trouble, .blocked)
        b.leaves()
        XCTAssertNil(b.trouble)
        b.flip(true, at: t)
        b.leaves()
        XCTAssertFalse(b.isOn)
        XCTAssertEqual(b.pose, .open)
    }

    func testHowLargeTheWordsAre() {
        XCTAssertEqual(BackWords.size("Back in five minutes"), 72)
        XCTAssertEqual(BackWords.size("Two of the dark loaves, please."), 56)
        XCTAssertEqual(BackWords.size(String(repeating: "words ", count: 20)), 44)
    }

    func testAPictureIsntCutToPieces() {
        let back = CGSize(width: 466, height: 678)
        XCTAssertTrue(BackWords.fills(CGSize(width: 3024, height: 4032), back))
        XCTAssertTrue(BackWords.fills(CGSize(width: 1024, height: 1024), back))
        XCTAssertFalse(BackWords.fills(CGSize(width: 4032, height: 3024), back))
        XCTAssertFalse(BackWords.fills(CGSize(width: 1290, height: 2796 * 2), back))
        XCTAssertFalse(BackWords.fills(.zero, back))
    }

    // MARK: a friend

    private let quiz = [QuizQuestion(ask: "Which planet turns fastest?", answer: "Jupiter", others: ["Mars", "Earth", "Venus"], source: "A day on Jupiter lasts just under ten hours."),
                        QuizQuestion(ask: "How many hearts does an octopus have?", answer: "Three", source: "It has three hearts.")]

    func testAFriendAnswers() {
        var r = QuizRound(quiz)
        XCTAssertEqual(Set(r.choices), ["Jupiter", "Mars", "Earth", "Venus"])
        XCTAssertEqual(r.place, "1 of 2")
        r.next()
        XCTAssertEqual(r.at, 0)               // not before it's answered
        r.pick("Pluto")
        XCTAssertFalse(r.isAnswered)          // not one of them
        r.pick("Mars")
        XCTAssertEqual(r.wasRight, false)
        r.pick("Jupiter")
        XCTAssertEqual(r.picked, "Mars")      // the first tap counts
        XCTAssertEqual(r.place, "1 of 2  ·  0 right")
        r.next()
        XCTAssertNil(r.picked)
        XCTAssertTrue(r.choices.isEmpty)      // said out loud
        r.judge(true)
        XCTAssertEqual(r.place, "2 of 2  ·  1 right")
        r.next()
        XCTAssertTrue(r.isOver)
        XCTAssertNil(r.question)
        XCTAssertEqual(r.rights, 1)
        r.judge(true)
        r.next()
        XCTAssertEqual(r.rights, 1)
        XCTAssertEqual(r.at, 2)
        XCTAssertEqual(r.questions, quiz)     // nothing about them has changed
    }

    func testNoQuestions() {
        XCTAssertTrue(QuizRound([]).isOver)
    }
}
