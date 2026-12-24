import XCTest
@testable import HubKit

final class CompanionTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private func day(_ s: String) -> Date { let f = ISO8601DateFormatter(); return f.date(from: s + ":00Z")! }

    func testCompanionsAreAdults() throws {
        XCTAssertEqual(Companion(name: "A", age: 12).age, 18)
        var c = Companion(name: "Mara", age: 29, look: "curly hair, freckles")
        c.setAge(3); XCTAssertEqual(c.age, 18)
        XCTAssertNil(c.problem)
        for bad in ["schoolgirl uniform", "looks 16 years old", "a teen", "aged 15", "17yo", "young girl"] { c.look = bad; XCTAssertNotNil(c.problem, bad) }
        for fine in ["29 years old", "a kind face", "young woman of 25", "grey hair, aged 61", "tall, teal coat"] { c.look = fine; XCTAssertNil(c.problem, fine) }
        // a file changed by hand doesn't get past it either
        var j = String(data: try JSONEncoder().encode(Companion(name: "A", age: 30)), encoding: .utf8)!
        j = j.replacingOccurrences(of: "\"age\":30", with: "\"age\":14")
        XCTAssertGreaterThanOrEqual(try JSONDecoder().decode(Companion.self, from: Data(j.utf8)).age, 18)
    }

    func testExplicitNeedsEverything() {
        var c = Companion(name: "Theo", age: 34)
        XCTAssertFalse(c.mayBeExplicit(adult: true, onPhone: true))
        c.explicit = true
        XCTAssertTrue(c.mayBeExplicit(adult: true, onPhone: true))
        XCTAssertFalse(c.mayBeExplicit(adult: false, onPhone: true))
        XCTAssertFalse(c.mayBeExplicit(adult: true, onPhone: false))
        c.look = "looks like a teenager"
        XCTAssertFalse(c.mayBeExplicit(adult: true, onPhone: true))
    }

    func testBirthday() {
        let t = day("2026-12-24T12:00")
        func a(_ y: Int, _ m: Int, _ d: Int) -> Bool { AgeCheck.isAdult(born: DateComponents(year: y, month: m, day: d), today: t, calendar: cal) }
        XCTAssertTrue(a(2008, 12, 24)); XCTAssertFalse(a(2008, 12, 25)); XCTAssertTrue(a(1994, 6, 14)); XCTAssertFalse(a(1990, 2, 31)); XCTAssertFalse(a(1, 1, 1))
        XCTAssertFalse(AgeCheck.isAdult(born: DateComponents(), today: t))
    }

    func testReadingWhatToRemember() {
        let r = Remembering.read("""
        - Second interview | 2026-12-29
        Sister Ana's birthday | 03-04
        * Allergic to walnuts | -
        NONE
        Card is 4111 1111 1111 1111 | -
        Here is what I found:
        """)
        XCTAssertEqual(r.map(\.text), ["Second interview", "Sister Ana's birthday", "Allergic to walnuts"])
        XCTAssertEqual(r.map(\.day), ["2026-12-29", "03-04", nil])
        XCTAssertTrue(Remembering.read("NONE").isEmpty)
        var all = Remembering.merge(r, into: [])
        all = Remembering.merge([Remembered(text: "Second interview", day: "2026-12-30")], into: all)
        XCTAssertEqual(all.count, 3); XCTAssertEqual(all[0].day, "2026-12-30")
        XCTAssertEqual(Remembering.merge([Remembered(text: "Allergic to penicillin")], into: all).count, 4)
    }

    func testWhichMemoriesFit() {
        let all = (0..<30).map { Remembered(text: "Thing number\($0) about gardens") } + [Remembered(text: "Interview at the bank", day: "2026-12-26")] + (30..<60).map { Remembered(text: "Other\($0) note") }
        let f = Remembering.fitting(all, to: "thinking of the bank", today: day("2026-12-24T12:00"), calendar: cal)
        XCTAssertEqual(f.first?.text, "Interview at the bank"); XCTAssertEqual(f.count, 14)
    }

    func testWritingFirst() {
        var c = Companion(id: UUID(uuidString: "6F1D2C3B-0000-4000-8000-000000000001")!, name: "Mara", age: 29, hours: 9...21,
                          memories: [Remembered(text: "Second interview", day: "2026-12-25"), Remembered(text: "Ana's birthday", day: "12-26")])
        let now = day("2026-12-24T10:00")
        let p = WritingFirst.plan(c, now: now, unanswered: 0, calendar: cal)
        XCTAssertEqual(p.count, 3)
        guard case .soon = p[0].why, case .after = p[1].why, case .birthday = p[2].why else { return XCTFail("\(p)") }
        for t in p { XCTAssertTrue((9...21).contains(cal.component(.hour, from: t.at)), "\(t.at)"); XCTAssertGreaterThan(t.at, now) }
        c.memories = []
        XCTAssertEqual(WritingFirst.plan(c, now: now, unanswered: 0, calendar: cal).count, 3)
        XCTAssertEqual(WritingFirst.plan(c, now: now, unanswered: 1, calendar: cal).count, 2)
        XCTAssertTrue(WritingFirst.plan(c, now: now, unanswered: 3, calendar: cal).isEmpty)
        c.textsFirst = false
        XCTAssertTrue(WritingFirst.plan(c, now: now, unanswered: 0, calendar: cal).isEmpty)
    }

    func testPhotosStayDressed() {
        let c = Companion(name: "June", age: 41, look: "black hair with a grey streak")
        XCTAssertNotNil(CompanionPhoto.portrait(c))
        XCTAssertTrue(CompanionPhoto.prompt(c, scene: "at a ramen counter at night in a denim jacket")!.contains("fully dressed"))
        for bad in ["naked on the sofa", "in lingerie", "with a school girl", "", "topless at the beach"] { XCTAssertNil(CompanionPhoto.prompt(c, scene: bad), bad) }
        XCTAssertNotNil(CompanionPhoto.prompt(c, scene: "holding a glass of orange juice, a branch of blossom behind her"))
    }

    func testWhatTheyAreTold() {
        let c = Companion(name: "Mara", age: 29, traits: ["Warm", "Dry"], work: "ceramicist")
        let p = Prompts.companion(c, now: "Thursday 18:42", knows: [Remembered(text: "Second interview", day: "2026-12-29")])
        XCTAssertTrue(p.contains("You are Mara, 29")); XCTAssertTrue(p.contains("Second interview (2026-12-29)")); XCTAssertTrue(p.contains("say you're an AI"))
        XCTAssertFalse(p.contains("sexual"))
        XCTAssertTrue(Prompts.companion(c, now: "now", explicit: true).contains("Never anyone under 18"))
    }
}
