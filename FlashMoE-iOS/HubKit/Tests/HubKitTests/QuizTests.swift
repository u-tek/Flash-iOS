import XCTest
@testable import HubKit

final class QuizTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private func on(_ day: Int, _ h: Int = 10) -> Date { cal.date(from: DateComponents(year: 2026, month: 3, day: day, hour: h))! }

    private let text = """
    The Suez Canal opened in 1869 after ten years of work. It joins the Mediterranean Sea to the Red Sea.
    Ferdinand de Lesseps led the company that dug it. About 12% of world trade passes through it today.
    In 1956 Egypt took the canal over. Why did that matter?
    """
    private var sentences: [String] { QuizText.sentences(text, limit: 9_000) }

    // MARK: coming back

    func testRightTheFirstTimeIsDone() {
        let r = Recall().answered(true, at: on(1), calendar: cal)
        XCTAssertNil(r.due); XCTAssertNil(r.step); XCTAssertEqual(r.wasRight, true)
        XCTAssertFalse(r.isDue(on(30)))
    }

    func testAMissedOneComesBackInSteps() {
        var r = Recall().answered(false, at: on(1, 23), calendar: cal)
        XCTAssertEqual(r.due, on(2, 0))
        XCTAssertFalse(r.isDue(on(1, 23))); XCTAssertTrue(r.isDue(on(2, 0)))
        r = r.answered(true, at: on(2), calendar: cal); XCTAssertEqual(r.due, on(5, 0))
        r = r.answered(true, at: on(5), calendar: cal); XCTAssertEqual(r.due, on(12, 0))
        r = r.answered(true, at: on(13), calendar: cal); XCTAssertEqual(r.due, cal.date(byAdding: .day, value: 21, to: on(13, 0)))
        let last = cal.date(byAdding: .day, value: 40, to: on(13))!
        r = r.answered(true, at: last, calendar: cal)
        XCTAssertNil(r.due); XCTAssertNil(r.step)
        // and starts over when it's missed again
        XCTAssertEqual(r.answered(false, at: on(1), calendar: cal).due, on(2, 0))
    }

    func testPracticeBeforeItsTimeChangesNothingWhenRight() {
        let r = Recall().answered(false, at: on(1), calendar: cal).answered(true, at: on(2), calendar: cal)   // due on the 5th
        let early = r.answered(true, at: on(3), calendar: cal)
        XCTAssertEqual(early.due, on(5, 0)); XCTAssertEqual(early.step, 1)
        XCTAssertEqual(r.answered(false, at: on(3), calendar: cal).due, on(4, 0))
    }

    private func quiz(_ recalls: [Recall]) -> Quiz {
        Quiz(title: "Canal", made: on(1), questions: recalls.enumerated().map { QuizQuestion(ask: "Question \($0.offset)?", answer: "a", source: "s", recall: $0.element) })
    }

    func testWhatIsAskedAndHowItReads() {
        let new = Recall(), done = Recall().answered(true, at: on(1), calendar: cal), missed = Recall().answered(false, at: on(1), calendar: cal)
        XCTAssertEqual(quiz([new, new]).line(on(1)), "2 questions")
        XCTAssertEqual(quiz([done, new, new]).line(on(1)), "2 of 3 left")
        let q = quiz([done, missed, new])
        XCTAssertEqual(q.next(on(1)).map(\.ask), ["Question 2?"])
        XCTAssertEqual(q.next(on(2)).map(\.ask), ["Question 1?", "Question 2?"])
        XCTAssertEqual(q.line(on(2)), "1 to go over")
        XCTAssertEqual(quiz([done, missed]).next(on(1)).count, 2, "nothing open: all of it once more")
        XCTAssertEqual(quiz([done]).line(on(9)), "1 question")
    }

    func testDueAcrossQuizzesTheOldestFirst() {
        let a = quiz([Recall().answered(false, at: on(3), calendar: cal)]), b = quiz([Recall().answered(false, at: on(1), calendar: cal), Recall()])
        XCTAssertEqual(Quizzes.due([a, b], now: on(10)), [QuizSpot(quiz: b.id, question: b.questions[0].id), QuizSpot(quiz: a.id, question: a.questions[0].id)])
        XCTAssertEqual(Quizzes.due([a, b], now: on(10), most: 1).count, 1)
        XCTAssertEqual(Quizzes.due([a, b], now: on(3)).count, 1)
        XCTAssertTrue(Quizzes.due([], now: on(3)).isEmpty)
    }

    func testAtMostOneReminderADay() {
        let missed = { (d: Int) in Recall().answered(false, at: self.on(d), calendar: self.cal) }
        let all = [quiz([missed(1), missed(1), missed(4)]), quiz([missed(4), Recall()])]   // back on the 2nd and the 5th
        let r = Quizzes.reminders(all, from: on(1, 20), at: 18 * 60, calendar: cal)
        XCTAssertEqual(r, [.init(at: on(2, 18), count: 2), .init(at: on(5, 18), count: 4)])
        XCTAssertEqual(Quizzes.reminders(all, from: on(2, 19), at: 18 * 60, calendar: cal).map(\.at), [on(5, 18)], "not for what was said already")
        XCTAssertTrue(Quizzes.reminders([quiz([Recall()])], from: on(1), calendar: cal).isEmpty)
    }

    // MARK: the text

    func testSentences() {
        XCTAssertEqual(sentences.count, 5)
        XCTAssertFalse(sentences.contains { $0.hasSuffix("?") })
        let long = (0..<400).map { "Sentence number \($0) says something of its own." }.joined(separator: " ")
        let some = QuizText.sentences(long, limit: 3_000)
        XCTAssertLessThanOrEqual(some.reduce(0) { $0 + $1.count + 6 }, 3_000)
        XCTAssertGreaterThan(some.count, 30)
        XCTAssertTrue(some[0].contains("number 0 "))
        XCTAssertTrue(some.last!.contains(" 39"), "the end is in it too: \(some.last!)")
        XCTAssertEqual(QuizText.count(1), 1); XCTAssertEqual(QuizText.count(9), 5); XCTAssertEqual(QuizText.count(90), 8)
    }

    func testAReplyWithoutItsMarks() {
        let md = """
        ## The canal
        It **opened** in *1869* [1], see [this page](https://a.b/c).
        - One `thing` more
        1. First of all
        ```swift
        let x = 1
        ```
        | Year | Owner |
        |---|---|
        | 1956 | Egypt |
        """
        XCTAssertEqual(QuizText.plain(md), "The canal\nIt opened in 1869 , see this page.\nOne thing more\nFirst of all\nYear, Owner\n1956, Egypt")
        XCTAssertEqual(QuizText.plain("2 * 3 * 4 stays"), "2 * 3 * 4 stays")
        XCTAssertEqual(QuizText.plain("Sales grew 5% [1](https://a.example/x)[2](cite:3).\n\n## Sources\n\n1. [A page](https://a.example/x)"), "Sales grew 5%.", "a report")
    }

    func testPutsAPagesLinesBackTogether() {
        let page = """
        The Suez Canal
        The canal was dug by the company of Ferdinand de
        Lesseps and opened to ships of every nation in Novem-
        ber 1869.
        A second one was planned.

        It is 193 km long now, and still has no locks at
        - all
        """
        XCTAssertEqual(QuizText.unwrapped(page), "The Suez Canal\nThe canal was dug by the company of Ferdinand de Lesseps and opened to ships of every nation in November 1869.\nA second one was planned.\nIt is 193 km long now, and still has no locks at\n- all")
    }

    // MARK: writing

    func testReadsAndChecksQuestions() {
        let reply = """
        **Q:** When did the Suez Canal open?
        A: 1869
        N: 1896
        N: 1914
        N: 1896
        N: 1956
        S: 1

        2.
        - Q: Who led the company that dug the canal?
        - A: Ferdinand de Lesseps
        - N: Gustave Eiffel
        - S: "Ferdinand de Lesseps led the company"

        Q: How long is the canal?
        A: 193 kilometres
        S: 2

        Q: How much of world trade passes through the canal?
        A: 20%
        S: 4

        Q: Which seas does the canal join?
        A: the Mediterranean and the Red Sea
        S: [3]

        Q: Who owned it in 1950?
        A: Britain
        S: Britain owned the canal until the war.
        """
        let q = QuizWriting.read(reply, sentences: sentences, text: text)
        XCTAssertEqual(q.map(\.ask), ["When did the Suez Canal open?", "Who led the company that dug the canal?", "Which seas does the canal join?"])
        XCTAssertEqual(q[0].others, ["1896", "1914", "1956"])
        XCTAssertEqual(q[0].source, "The Suez Canal opened in 1869 after ten years of work.")
        XCTAssertEqual(q[1].others, [], "one wrong answer is no choice")
        XCTAssertEqual(q[1].source, "Ferdinand de Lesseps led the company that dug it.")
        XCTAssertEqual(q[2].source, "It joins the Mediterranean Sea to the Red Sea.", "it miscounted by one")
        XCTAssertTrue(q.allSatisfy { text.contains($0.source) })
    }

    func testNoTwiceNoGivenAwayAndNoYes() {
        let reply = """
        Q: In which year did the canal open?
        A: 1869
        S: 1
        Q: In which year did the canal open?
        A: in 1869
        S: 1
        Q: What did Ferdinand de Lesseps lead?
        A: Ferdinand de Lesseps
        S: 3
        Q: Did Egypt take the canal over?
        A: Yes
        S: 5
        Q: Without an answer?
        S: 1
        """
        XCTAssertEqual(QuizWriting.read(reply, sentences: sentences).map(\.answer), ["1869"])
        XCTAssertTrue(QuizWriting.read("Sorry, I can't do that.", sentences: sentences).isEmpty)
        XCTAssertTrue(QuizWriting.prompt(title: "Canal", sentences: sentences, count: 1).hasSuffix("Write 1 question."))
    }

    func testOtherLanguages() {
        let s = ["東京は日本の首都です。", "Die Brücke wurde 1932 eröffnet."]
        let q = QuizWriting.read("Q：日本の首都はどこですか？\nA：東京\nS：1\nQ: Wann wurde die Brücke eröffnet?\nA: 1932\nS: 2", sentences: s)
        XCTAssertEqual(q.map(\.answer), ["東京", "1932"])
    }

    // MARK: judging

    func testWhatIsPlain() {
        let q = QuizQuestion(ask: "Who led it?", answer: "Ferdinand de Lesseps", source: "Ferdinand de Lesseps led it.")
        XCTAssertEqual(QuizJudge.plainly("ferdinand de lesseps.", q), true)
        XCTAssertEqual(QuizJudge.plainly("It was Ferdinand de Lesseps", q), true)
        XCTAssertNil(QuizJudge.plainly("not Ferdinand de Lesseps", q))
        XCTAssertNil(QuizJudge.plainly("Lesseps", q))
        XCTAssertEqual(QuizJudge.plainly("  ", q), false)
        XCTAssertEqual(QuizJudge.plainly("I don’t know", q), false)
        XCTAssertEqual(QuizJudge.plainly("?", q), false)
    }

    func testReadsTheMark() {
        XCTAssertEqual(QuizJudge.read("RIGHT"), true)
        XCTAssertEqual(QuizJudge.read("**Wrong.** The canal opened earlier, right?"), false)
        XCTAssertEqual(QuizJudge.read("Correct"), true)
        XCTAssertNil(QuizJudge.read("Hard to say"))
        let q = QuizQuestion(ask: "Who led it?", answer: "Lesseps", source: "Lesseps led it.")
        XCTAssertTrue(QuizJudge.prompt("him", q).contains("Sentence: Lesseps led it."))
    }

    func testChoicesHaveTheRightOneOnce() {
        var r = SystemRandomNumberGenerator()
        let q = QuizQuestion(ask: "?", answer: "a", others: ["b", "c", "d"], source: "s")
        XCTAssertEqual(q.choices(using: &r).sorted(), ["a", "b", "c", "d"])
        XCTAssertTrue(QuizQuestion(ask: "?", answer: "a", source: "s").choices(using: &r).isEmpty)
    }

    // MARK: kept

    func testSavedAndReadBack() throws {
        let z = Quiz(title: "Canal", made: on(1), questions: [QuizQuestion(ask: "Q?", answer: "a", others: ["b", "c"], source: "s", recall: Recall().answered(false, at: on(1), calendar: cal))], stays: true)
        XCTAssertEqual(try JSONDecoder().decode(Quiz.self, from: JSONEncoder().encode(z)), z)
        let old = Data("{\"id\":\"\(UUID().uuidString)\",\"questions\":[{\"id\":\"\(UUID().uuidString)\",\"ask\":\"Q?\",\"answer\":\"a\"}]}".utf8)
        let read = try JSONDecoder().decode(Quiz.self, from: old)
        XCTAssertTrue(read.stays, "nobody knows where it's from: it stays")
        XCTAssertEqual(read.questions[0].recall, Recall())
        XCTAssertNil(read.chat)
    }

    func testOneThatCantBeReadDoesntTakeTheOthersAlong() throws {
        let q = QuizQuestion(ask: "Q?", answer: "a", source: "s"), good = Quiz(title: "Canal", made: on(1), questions: [q], stays: false, chat: UUID())
        let one = try XCTUnwrap(String(data: JSONEncoder().encode(good), encoding: .utf8))
        XCTAssertEqual(try Quizzes.read(Data("[{\"title\":\"no id\"},\(one)]".utf8)), [good])
        let half = Data("[{\"id\":\"\(UUID().uuidString)\",\"questions\":[{\"ask\":\"no answer\"},{\"id\":\"\(UUID().uuidString)\",\"ask\":\"Q?\",\"answer\":\"a\"}]}]".utf8)
        XCTAssertEqual(try Quizzes.read(half).map { $0.questions.map(\.ask) }, [["Q?"]])
        XCTAssertThrowsError(try Quizzes.read(Data("{".utf8)), "then the file is put aside, not written over")
    }

    func testASealedChatsQuizStays() {
        let chat = UUID(), q = [QuizQuestion(ask: "Q?", answer: "a", source: "s")]
        let all = [Quiz(title: "Its", questions: q, chat: chat), Quiz(title: "Another's", questions: q, chat: UUID()), Quiz(title: "A file's", questions: q)]
        XCTAssertEqual(Quizzes.keepHere(all, from: chat).map(\.stays), [true, false, false])
    }

    func testHomeOffersWhatIsBack() {
        var p = PhoneNow(); p.quiz = 3
        let t = NextThings.all(p, now: on(2), calendar: cal)
        XCTAssertEqual(t.map(\.kind), [.quiz]); XCTAssertEqual(t[0].detail, "3 to go over")
        p.quiz = 2
        XCTAssertTrue(NextThings.all(p, putAway: [t[0].id], now: on(2, 20), calendar: cal).isEmpty, "put away for the day")
        XCTAssertEqual(NextThings.all(p, putAway: [t[0].id], now: on(3), calendar: cal).count, 1)
    }
}
