import XCTest
@testable import HubKit

final class SavedPromptsTests: XCTestCase {
    func testKeptUnderItsNameOrItsFirstWords() {
        var all = SavedPrompt.saving(SavedPrompt(name: "  Patient   tutor ", text: "\nExplain it slowly.\n"), into: [])
        XCTAssertEqual(all.map(\.name), ["Patient tutor"])
        XCTAssertEqual(all[0].text, "Explain it slowly.")
        all = SavedPrompt.saving(SavedPrompt(text: "You are a grumpy ship's cook, and you answer in rhyme."), into: all)
        XCTAssertEqual(all[1].name, "You are a grumpy ship's cook")
        XCTAssertEqual(SavedPrompt.saving(SavedPrompt(text: "你是一位耐心的老师。"), into: []).first?.name, "你是一位耐心的老师")
        XCTAssertEqual(SavedPrompt.saving(SavedPrompt(text: String(repeating: "x", count: 90)), into: []).first?.name.count, 32)
        XCTAssertEqual(SavedPrompt.saving(SavedPrompt(text: "!!!"), into: []).first?.name, "!")
    }

    func testNothingWithoutText() {
        let one = SavedPrompt(name: "One", text: "Be brief.")
        XCTAssertEqual(SavedPrompt.saving(SavedPrompt(name: "Two", text: " \n"), into: [one]), [one])
        XCTAssertEqual(SavedPrompt.saving(SavedPrompt(id: one.id, name: "One", text: ""), into: [one]), [one])
    }

    func testChangedInItsPlaceAndNoNameTwice() {
        let a = SavedPrompt(name: "Tutor", text: "A"), b = SavedPrompt(name: "Cook", text: "B")
        var all = [a, b].reduce(into: []) { $0 = SavedPrompt.saving($1, into: $0) }
        all = SavedPrompt.saving(SavedPrompt(id: a.id, name: "Tutor", text: "A2", alone: true), into: all)
        XCTAssertEqual(all.map(\.name), ["Tutor", "Cook"])
        XCTAssertEqual(all[0].text, "A2"); XCTAssertTrue(all[0].alone)
        all = SavedPrompt.saving(SavedPrompt(name: "tutor", text: "C"), into: all)
        all = SavedPrompt.saving(SavedPrompt(name: "Tutor", text: "D"), into: all)
        XCTAssertEqual(all.map(\.name), ["Tutor", "Cook", "tutor 2", "Tutor 3"])
    }

    func testSaysTheSame() {
        let p = SavedPrompt(name: "x", text: "Be brief.", alone: true)
        XCTAssertTrue(p.says("Be brief.\n", alone: true))
        XCTAssertFalse(p.says("Be brief.", alone: false))
        XCTAssertFalse(p.says("Be brief", alone: true))
    }

    func testOldAndShortFilesLoad() throws {
        let j = Data(#"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","text":"Be brief."}]"#.utf8)
        let all = try JSONDecoder().decode([SavedPrompt].self, from: j)
        XCTAssertEqual(all[0].name, ""); XCTAssertFalse(all[0].alone)
        XCTAssertEqual(try JSONDecoder().decode([SavedPrompt].self, from: JSONEncoder().encode(all)), all)
    }

    func testWhatAChatIsTold() {
        func told(_ chat: String?, _ alone: Bool, _ every: String, _ everyAlone: Bool) -> String {
            let t = SavedPrompt.told(chat: chat, alone: alone, every: every, everyAlone: everyAlone)
            return t.text + (t.alone ? " (alone)" : "")
        }
        XCTAssertEqual(told("Mine", true, "All", false), "Mine (alone)")
        XCTAssertEqual(told("Mine", false, "All", true), "Mine")          // a chat's own prompt has its own switch
        XCTAssertEqual(told(nil, true, "All", false), "All")
        XCTAssertEqual(told(" \n", false, "All", true), "All (alone)")
        XCTAssertEqual(told(nil, true, " ", true), "")                    // never no prompt at all by accident
    }
}
