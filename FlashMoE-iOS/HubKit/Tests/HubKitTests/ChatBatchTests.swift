import XCTest
@testable import HubKit

final class VerdictTests: XCTestCase {
    func testReadsTheLines() throws {
        let v = try XCTUnwrap(Verdict(reading: """
        Here is the comparison:
        SAME: Paris is the capital
        - **SAME**: It lies on the Seine
        SPLIT: how many people | A: 2.1 million | B: 11 million, with the suburbs
        ONLY B: It was called Lutetia
        """, count: 2))
        XCTAssertEqual(v.agree, ["Paris is the capital", "It lies on the Seine"])
        XCTAssertEqual(v.split, [.init(about: "how many people", sides: [.init(who: 0, says: "2.1 million"), .init(who: 1, says: "11 million, with the suburbs")])])
        XCTAssertEqual(v.alone, [.init(who: 1, says: "It was called Lutetia")])
    }

    func testLeavesOutWhatIsNoDifference() {
        XCTAssertNil(Verdict(reading: "SPLIT: year | A: 1889 | B: 1889", count: 2))
        XCTAssertNil(Verdict(reading: "SPLIT: year | A: 1889", count: 2))
        XCTAssertNil(Verdict(reading: "ONLY C: there is no third answer", count: 2))
        XCTAssertNil(Verdict(reading: "They are both good answers.", count: 2))
    }

    func testAnswersHaveNoNamesAndFit() {
        let p = Verdict.prompt(question: "Q", answers: [String(repeating: "a", count: 9000), "b"], limit: 2000)
        XCTAssertTrue(p.contains("<answer A>") && p.contains("<answer B>"))
        XCTAssertLessThan(p.count, 1300)
        XCTAssertEqual(Verdict.all(2), "Both say"); XCTAssertEqual(Verdict.all(3), "All three say")
    }
}

final class SideTalkTests: XCTestCase {
    func testKeepsTheMarkedWordsOfALongReply() {
        let reply = String(repeating: "x ", count: 4000) + "the mitochondria" + String(repeating: " y", count: 4000)
        let p = SideTalk.prompt("Why?", words: "the mitochondria", reply: reply, before: [], notes: [], limit: 1500)
        XCTAssertLessThan(p.count, 1700)
        XCTAssertEqual(p.components(separatedBy: "the mitochondria").count, 3)   // in the reply, and as what was marked
        XCTAssertTrue(p.hasSuffix("Question: Why?"))
    }

    func testWhatWasAskedBeforeComesAlong() {
        let p = SideTalk.prompt("And then?", words: "", reply: "R", before: [.user("first"), Message(role: .assistant, parts: [.text("old")])],
                                notes: [SideNote(words: "R", question: "What?", answer: "That.")], limit: 4000)
        XCTAssertTrue(p.contains("User: first") && p.contains("Reply: old") && p.contains("A: That."))
        XCTAssertFalse(p.contains("Marked words"))
    }
}

final class AutoModelTests: XCTestCase {
    private let small = AutoModel.Candidate(id: "small", place: .phone, wit: 1.5, speed: 40, context: 8000, tools: false)
    private let big = AutoModel.Candidate(id: "big", place: .phone, wit: 4.2, speed: 11, context: 16_000, sees: true)
    private let cloud = AutoModel.Candidate(id: "cloud", place: .cloud("Claude"), wit: 8, speed: 70, sees: true, price: 0.02)

    func testReadsTheQuestion() {
        XCTAssertEqual(AutoModel.need("Capital of Peru?").kind, .small)
        XCTAssertEqual(AutoModel.need("Translate good morning everyone to Italian please").kind, .small)
        XCTAssertEqual(AutoModel.need("Why is the sky blue in the day and red at night?").kind, .usual)
        XCTAssertEqual(AutoModel.need("There’s a bug in this function, it returns nil").kind, .hard)
        XCTAssertEqual(AutoModel.need("What is this?", pictures: 1).kind, .usual)
        XCTAssertTrue(AutoModel.need("What is this?", pictures: 1).sees)
    }

    func testSmallestThatWillDo() {
        XCTAssertEqual(AutoModel.pick(AutoModel.need("Capital of Peru?"), from: [big, small, cloud], last: nil, mayCloud: true)?.id, "small")
        XCTAssertEqual(AutoModel.pick(AutoModel.need("Why is the sky blue in the day and red at night?"), from: [big, small, cloud], last: nil, mayCloud: true)?.id, "big")
        XCTAssertEqual(AutoModel.pick(AutoModel.need("Find the bug in this code"), from: [big, small, cloud], last: nil, mayCloud: true)?.id, "cloud")
    }

    func testTheBigOneAnswersShortOnesWhileItIsInMemory() {
        var ready = big; ready.isReady = true
        XCTAssertEqual(AutoModel.pick(AutoModel.need("Capital of Peru?"), from: [ready, small], last: .phone, mayCloud: false)?.id, "big")
    }

    func testNeverLeavesByItself() {
        let hard = AutoModel.need("Find the bug in this code")
        XCTAssertEqual(AutoModel.pick(hard, from: [big, small, cloud], last: .phone, mayCloud: true)?.id, "big")
        XCTAssertTrue(AutoModel.pick(hard, from: [big, small, cloud], last: .phone, mayCloud: true)?.why.contains("stays off the cloud") == true)
        XCTAssertEqual(AutoModel.pick(hard, from: [big, small, cloud], last: nil, mayCloud: false)?.id, "big")
        XCTAssertEqual(AutoModel.pick(hard, from: [big, small, cloud], last: .cloud("Claude"), mayCloud: true)?.id, "cloud")
        XCTAssertNil(AutoModel.pick(hard, from: [cloud], last: .phone, mayCloud: true))
    }

    func testCloudNames() {
        XCTAssertEqual(AutoModel.cloudWit("gemini-3-flash"), 6)
        XCTAssertEqual(AutoModel.cloudWit("some-big-model"), 8)
    }

    func testPicturesAndLongChats() {
        XCTAssertEqual(AutoModel.pick(AutoModel.need("What is this?", pictures: 1), from: [small, big], last: nil, mayCloud: false)?.id, "big")
        XCTAssertEqual(AutoModel.pick(AutoModel.need("Capital of Peru?", tokens: 9000), from: [small, big], last: nil, mayCloud: false)?.id, "big")
        // nobody can look at it: somebody still answers
        XCTAssertEqual(AutoModel.pick(AutoModel.need("What is this?", pictures: 1), from: [small], last: nil, mayCloud: false)?.id, "small")
    }
}
