import XCTest
@testable import HubKit

final class ExamTests: XCTestCase {
    /// The same shuffle every time.
    private struct Fixed: RandomNumberGenerator {
        var state: UInt64 = 7
        mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state ^ (state >> 31) }
    }
    private func at(_ n: Int) -> Date { Date(timeIntervalSince1970: 1_780_000_000 + Double(n) * 3600) }
    private func asked(_ n: Int, _ text: String, stays: Bool = false) -> Exam.Asked { .init(chat: UUID(), text: text, at: at(n), stays: stays) }
    private func questions(_ n: Int) -> [ExamQuestion] { (0..<n).map { ExamQuestion(text: "Question \($0)", stays: false) } }

    // MARK: choosing

    func testWhatFits() {
        XCTAssertTrue(Exam.fits(asked(1, "Why does bread rise more in summer?")))
        for t in ["Why?", "What's the weather like in Rome", "Sum up https://example.com/a please", "Explain this photo to me", "Remind me to water the plants",
                  "Which model are you exactly?", "How is the news today going?", "Who are you?", "hello there"] {
            XCTAssertFalse(Exam.fits(asked(1, t)), t)
        }
        var a = asked(1, "Why does bread rise more in summer?")
        a.hasFiles = true; XCTAssertFalse(Exam.fits(a))
        a.hasFiles = false; a.usedTools = true; XCTAssertFalse(Exam.fits(a))
        a.usedTools = false; a.wasAnswered = false; XCTAssertFalse(Exam.fits(a))
        a.wasAnswered = true; a.isPersonal = true; XCTAssertFalse(Exam.fits(a))
        XCTAssertFalse(Exam.fits(asked(1, String(repeating: "word ", count: 200))))
    }

    func testChoosesTheNewestAndNoTwoAlike() {
        let all = [asked(1, "Why does bread rise more in summer?"), asked(5, "Why does my bread rise so much in summer"), asked(2, "Explain how a heat pump works"),
                   asked(3, "Write a polite letter cancelling a gym contract"), asked(4, "What's the weather like in Rome")]
        let q = Exam.choose(all)
        XCTAssertEqual(Set(q.map(\.text)), ["Why does my bread rise so much in summer", "Explain how a heat pump works", "Write a polite letter cancelling a gym contract"])
        XCTAssertEqual(q.first?.text, "Why does my bread rise so much in summer")
        XCTAssertEqual(Exam.choose(all, count: 2).count, 2)
        let without = Exam.choose(all, without: [all[1].chat])
        XCTAssertTrue(without.contains { $0.text.hasPrefix("Why does bread") }, "the other one like it gets its place")
        XCTAssertEqual(Exam.choose(all, having: [q[0], q[1]]).count, 1)
    }

    func testHalfMayGoToACloudModel() {
        let subjects = ["bread", "engines", "volcanoes", "taxes", "guitars", "whales", "castles", "vaccines", "comets", "gardens", "bridges", "poems", "clocks", "rivers", "chess", "opera"]
        // everything newer stays on the phone
        let all = subjects.enumerated().map { asked($0.offset, "Explain the history of \($0.element) to me", stays: $0.offset >= 7) }
        let q = Exam.choose(all)
        XCTAssertEqual(q.count, 12)
        XCTAssertGreaterThanOrEqual(q.filter { !$0.stays }.count, 6)
        XCTAssertGreaterThanOrEqual(Exam.choose(all.filter(\.stays)).count, 9, "fine without any")
    }

    // MARK: a round

    private func round(_ n: Int = 4) -> ExamRound {
        var r = Fixed()
        return ExamRound(new: "n", newName: "New", old: "o", oldName: "Old", questions: questions(n), using: &r)
    }

    func testBothSidesAsOftenAndShuffled() {
        var r = Fixed()
        for n in [4, 12] {
            let x = ExamRound(new: "n", newName: "N", old: "o", oldName: "O", questions: questions(n), using: &r)
            XCTAssertEqual(x.pairs.filter(\.newIsLeft).count, n / 2)
        }
        let orders = Set((0..<20).map { _ in ExamRound(new: "n", newName: "N", old: "o", oldName: "O", questions: questions(12), using: &r).pairs.map(\.newIsLeft) })
        XCTAssertGreaterThan(orders.count, 10)
    }

    func testAnsweringJudgingAndTheResult() {
        var x = round()
        XCTAssertEqual(x.line, "Not started"); XCTAssertNil(x.next); XCTAssertEqual(x.open(.old).count, 4)
        for (i, q) in x.open(.old).enumerated() { x.put(ExamAnswer(text: "old \(i)", speed: 5), .old, to: q.id) }
        XCTAssertEqual(x.line, "4 of 8 answers"); XCTAssertNil(x.next, "nothing to compare yet")
        for (i, q) in x.open(.new).enumerated() { x.put(ExamAnswer(text: "new \(i)", speed: [2, 20, 24, 22][i]), .new, to: q.id) }
        XCTAssertTrue(x.isAnswered); XCTAssertEqual(x.line, "Ready to judge")
        // the new one is better, whatever side it's on
        for _ in 0..<2 { let p = x.pairs[x.next!]; XCTAssertEqual(p.left?.text.hasPrefix("new"), p.newIsLeft); x.judge(p.id, p.newIsLeft ? .left : .right) }
        XCTAssertEqual(x.line, "2 of 4 judged"); XCTAssertNil(x.result)
        // changed one's mind
        let second = x.pairs[1].id
        x.reopen(second); XCTAssertEqual(x.next, 1); x.judge(second, x.pairs[1].newIsLeft ? .right : .left)
        x.judge(x.pairs[2].id, .same); x.judge(x.pairs[3].id, x.pairs[3].newIsLeft ? .left : .right)
        XCTAssertTrue(x.isDone); XCTAssertNil(x.next)
        XCTAssertEqual([x.count(.new), x.count(.old), x.count(.same)], [2, 1, 1])
        XCTAssertEqual(x.result, "2 of 4"); XCTAssertEqual(x.speed, 22); XCTAssertEqual(x.line, "2 of 4, 22 tok/s")
        x.reopen(second); XCTAssertTrue(x.isDone, "a result stands")
    }

    func testNoAnswerLosesByItself() {
        var x = round(3)
        let q = x.pairs.map(\.id)
        x.put(ExamAnswer(text: " "), .new, to: q[0]); x.put(ExamAnswer(text: "yes"), .old, to: q[0])
        x.put(ExamAnswer(text: "yes"), .new, to: q[1]); x.put(ExamAnswer(text: ""), .old, to: q[1])
        x.put(ExamAnswer(text: ""), .new, to: q[2]); x.put(ExamAnswer(text: ""), .old, to: q[2])
        XCTAssertEqual(x.pairs.map(\.won), [.old, .new, .same]); XCTAssertTrue(x.isDone); XCTAssertEqual(x.result, "1 of 3")
        XCTAssertNil(round(3).next)
    }

    // MARK: the book

    func testGoesOnWithoutWhatWasntAnswered() {
        var r = round(3)
        for p in r.pairs.prefix(2) { r.put(.init(text: "n"), .new, to: p.id); r.put(.init(text: "o"), .old, to: p.id) }
        r.put(.init(text: "o"), .old, to: r.pairs[2].id)
        for p in r.pairs.prefix(2) { r.judge(p.id, .same) }
        XCTAssertNil(r.result)
        r.leaveOut()
        XCTAssertEqual(r.result, "0 of 2")
        var none = round(2)
        none.leaveOut()
        XCTAssertFalse(none.isDone, "nothing was judged")
    }

    func testTheFavouritesAnswersAreUsedAgain() {
        var r = Fixed(), b = ExamBook()
        b.questions = questions(3) + [ExamQuestion(text: "Private", stays: true)]
        let first = b.begin(new: "a", newName: "A", old: "fav", oldName: "Fav", leaves: false, using: &r)!
        XCTAssertEqual(first.pairs.count, 4)
        b.change(first.id) { x in for q in x.open(.old) { x.put(ExamAnswer(text: "fav says"), .old, to: q.id) } }
        let second = b.begin(new: "b", newName: "B", old: "fav", oldName: "Fav", leaves: false, using: &r)!
        XCTAssertTrue(second.open(.old).isEmpty); XCTAssertEqual(second.open(.new).count, 4)
        // the model's own last exam goes, the answers it held don't
        let again = b.begin(new: "a", newName: "A", old: "fav", oldName: "Fav", leaves: false, using: &r)!
        XCTAssertEqual(b.rounds.count, 2); XCTAssertNil(b.round(first.id)); XCTAssertTrue(again.open(.old).isEmpty)
        XCTAssertEqual(b.round(of: "a")?.id, again.id)
        // changed words are another question
        b.change(b.questions[0].id, to: "Something else")
        XCTAssertEqual(b.begin(new: "c", newName: "C", old: "fav", oldName: "Fav", leaves: false, using: &r)!.open(.old).map(\.text), ["Something else"])
    }

    func testWhatStaysIsNeverAskedOfACloudModel() {
        var r = Fixed(), b = ExamBook()
        b.questions = [ExamQuestion(text: "Open", stays: false), ExamQuestion(text: "Private", stays: true)]
        XCTAssertEqual(b.begin(new: "cloud", newName: "C", old: "fav", oldName: "F", leaves: true, using: &r)?.pairs.map(\.question.text), ["Open"])
        b.change(b.questions[1].id, to: "Private too")
        XCTAssertTrue(b.questions[1].stays, "changing the words doesn't let it out")
        b.change(b.questions[0].id, to: "What does Ada need?", stays: true)
        XCTAssertTrue(b.questions[0].stays, "now it names someone")
        b.remove(b.questions[0].id)
        XCTAssertNil(b.begin(new: "cloud", newName: "C", old: "fav", oldName: "F", leaves: true, using: &r))
        XCTAssertNil(b.begin(new: "fav", newName: "F", old: "fav", oldName: "F", leaves: false, using: &r), "not against itself")
    }

    /// Its chat was sealed after the question was chosen, also in the middle of an exam.
    func testASealedChatsQuestionStays() {
        let chat = UUID(), cloud = { (m: String) -> Bool in m.hasPrefix("cloud") }
        var r = Fixed(), b = ExamBook()
        b.questions = [ExamQuestion(text: "Open", stays: false), ExamQuestion(text: "Sealed", stays: false, chat: chat)]
        let out = b.begin(new: "cloud", newName: "C", old: "fav", oldName: "F", leaves: true, using: &r)!
        let half = b.begin(new: "cloud 2", newName: "D", old: "fav", oldName: "F", leaves: true, using: &r)!
        let here = b.begin(new: "phone", newName: "P", old: "fav", oldName: "F", leaves: false, using: &r)!
        b.change(half.id) { x in for q in x.open(.new) { x.put(ExamAnswer(text: "t"), .new, to: q.id) } }
        b.keepHere(from: chat, isCloud: cloud)
        XCTAssertEqual(b.asks(leaves: true).map(\.text), ["Open"])
        XCTAssertEqual(b.round(out.id)?.pairs.map(\.question.text), ["Open"], "it hadn't been asked yet")
        XCTAssertEqual(b.round(half.id)?.pairs.count, 2, "only the phone's own model still has to answer it")
        XCTAssertEqual(b.round(here.id)?.pairs.map(\.question.stays), [false, true])
        // nothing else was in it
        b.questions = [ExamQuestion(text: "Sealed", stays: false, chat: chat)]
        let all = b.begin(new: "cloud 3", newName: "E", old: "fav", oldName: "F", leaves: true, using: &r)!
        b.keepHere(from: chat, isCloud: cloud)
        XCTAssertNil(b.round(all.id))
    }

    func testChangingTheQuestions() {
        var b = ExamBook()
        let all = [asked(1, "Why does bread rise more in summer?"), asked(2, "Explain how a heat pump works")]
        b.fill(from: all)
        XCTAssertEqual(b.questions.count, 2)
        b.remove(b.questions[0].id); b.fill(from: all)
        XCTAssertEqual(b.questions.count, 1, "what was taken out doesn't come back")
        b.add("  My own question  ", stays: true); b.add("My own question", stays: true); b.add(" ", stays: true)
        XCTAssertEqual(b.questions.map(\.text).last, "My own question"); XCTAssertEqual(b.questions.count, 2)
        b.change(b.questions[1].id, to: " "); XCTAssertEqual(b.questions.count, 1)
    }

    func testSavedAndReadBack() throws {
        var r = Fixed(), b = ExamBook()
        b.questions = questions(3); b.without = [UUID()]
        let x = b.begin(new: "a", newName: "A", old: "fav", oldName: "Fav", leaves: false, at: at(1), using: &r)!
        b.change(x.id) { y in y.put(ExamAnswer(text: "t", speed: 3), .new, to: y.pairs[0].id) }
        XCTAssertEqual(try JSONDecoder().decode(ExamBook.self, from: JSONEncoder().encode(b)), b)
        XCTAssertEqual(try JSONDecoder().decode(ExamBook.self, from: Data("{}".utf8)), ExamBook())
        let q = try JSONDecoder().decode(ExamQuestion.self, from: Data("{\"id\":\"\(UUID().uuidString)\",\"text\":\"x\"}".utf8))
        XCTAssertTrue(q.stays)
    }

    func testOneThatCantBeReadDoesntTakeTheOthersAlong() throws {
        var r = Fixed(), b = ExamBook()
        b.questions = questions(3)
        b.begin(new: "a", newName: "A", old: "fav", oldName: "Fav", leaves: false, using: &r)
        b.begin(new: "b", newName: "B", old: "fav", oldName: "Fav", leaves: false, using: &r)
        var d = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(b)) as? [String: Any])
        d["rounds"] = [["id": "not one"]] + (d["rounds"] as? [Any] ?? [])
        d["questions"] = [["text": 3]] + (d["questions"] as? [Any] ?? [])
        XCTAssertEqual(try JSONDecoder().decode(ExamBook.self, from: JSONSerialization.data(withJSONObject: d)), b)
    }

    func testHowLong() {
        XCTAssertEqual(Exam.seconds(12, writes: 15), 408)
        XCTAssertEqual(Exam.seconds(12, writes: 0), .infinity)
    }
}
