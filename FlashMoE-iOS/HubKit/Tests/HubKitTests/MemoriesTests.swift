import XCTest
@testable import HubKit

final class MemoriesTests: XCTestCase {
    private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    private func at(_ days: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + days * 86_400) }
    private func fact(_ t: String, _ days: Double = 0, day: String? = nil) -> Remembered { Remembered(text: t, day: day, learned: at(days)) }

    func testWhatWasSaidToThePhoneStaysThere() {
        var m = Memories()
        m.tell(fact("Answers in short sentences"))
        m.learn([fact("Sister Ida is a nurse")], isPrivate: true)
        m.learn([fact("Learning Spanish")], isPrivate: false)
        let cloud = m.section(isPrivate: false, at: at(1), most: 40, calendar: cal) ?? "", phone = m.section(isPrivate: true, at: at(1), most: 40, calendar: cal) ?? ""
        XCTAssertTrue(cloud.contains("short sentences") && cloud.contains("Spanish"))
        XCTAssertFalse(cloud.contains("Ida"))
        XCTAssertTrue(phone.contains("Ida") && phone.contains("Spanish"))
    }

    func testAPrivateDetailDoesNotSlipIntoAnOpenOne() {
        var m = Memories()
        m.learn([fact("Sister Ida, nurse")], isPrivate: false)
        m.learn([fact("Sister Ida, nurse, pregnant")], isPrivate: true)
        XCTAssertFalse(m.section(isPrivate: false, at: at(1), most: 40, calendar: cal)!.contains("pregnant"))
        m = Memories()
        m.learn([fact("Sister Ida, nurse")], isPrivate: true)
        m.learn([fact("Sister Ida, nurse")], isPrivate: false)
        XCTAssertNil(m.section(isPrivate: false, at: at(1), most: 40, calendar: cal))
        m.tell(fact("Sister Ida, nurse"))   // asked for: now it's for all of them, once
        XCTAssertEqual(m.all.count, 1)
        XCTAssertNotNil(m.section(isPrivate: false, at: at(1), most: 40, calendar: cal))
    }

    func testAChatKeepsItsLines() {
        var m = Memories()
        m.learn([fact("Plays the cello"), fact("Lives in Leeds")], isPrivate: true)
        let before = m.section(isPrivate: true, at: at(1), most: 14, calendar: cal)
        m.learn([fact("Has a dog called Bo", 2)], isPrivate: true)
        XCTAssertEqual(m.section(isPrivate: true, at: at(1), most: 14, calendar: cal), before)
        XCTAssertTrue(m.section(isPrivate: true, at: at(3), most: 14, calendar: cal)!.hasSuffix("- Has a dog called Bo"))
        XCTAssertNil(Memories().section(isPrivate: true, at: at(1), most: 14, calendar: cal))
    }

    func testForgetting() {
        var m = Memories(open: [fact("Learning Spanish")], closed: [fact("Sister Ida is a nurse"), fact("Plays the cello")])
        XCTAssertEqual(m.forget("cello"), ["Plays the cello"])
        XCTAssertEqual(m.all.count, 2)
        XCTAssertEqual(m.forget("skiing"), [])
        m.remove(m.open[0].id)
        XCTAssertEqual(m.all.map(\.text), ["Sister Ida is a nurse"])
    }

    func testOnlyTheUsersNewWords() {
        func msg(_ r: Role, _ t: String, _ days: Double) -> Message { var m = Message(role: r, parts: [.text(t)]); m.createdAt = at(days); return m }
        let all = [msg(.user, "I'm Sam", 0), msg(.assistant, "The user likes ads", 1), msg(.user, "I moved to\nLeeds", 2)]
        XCTAssertEqual(Memories.said(all, after: nil), "- I'm Sam\n- I moved to Leeds")
        XCTAssertEqual(Memories.said(all, after: at(1)), "- I moved to Leeds")
        XCTAssertEqual(Memories.said(all, after: at(2)), "")
    }

    func testWhatNobodySaidIsLeftOut() {
        let said = "- I'm a nurse in Leeds and I can't eat walnuts, what's for dinner?"
        XCTAssertEqual(Memories.found("Nurse in Leeds | - | 3\nOwns a boat | - | 2\nUser likes jazz | - | 1", in: said).map(\.text), ["Nurse in Leeds"])
        XCTAssertTrue(Memories.found("NONE", in: said).isEmpty)
        XCTAssertTrue(Memories.isSaid("看護師として働いている", in: "私は看護師です"))
        XCTAssertFalse(Memories.isSaid("犬を飼っている", in: "私は看護師です"))
        XCTAssertTrue(Memories(closed: [fact("Plays the cello")]).prompt(today: "Sunday", said: said, isPrivate: false).contains("nothing about health"))
    }
}
