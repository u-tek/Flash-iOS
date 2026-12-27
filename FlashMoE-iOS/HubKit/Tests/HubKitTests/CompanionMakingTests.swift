import XCTest
@testable import HubKit

final class CompanionMakingTests: XCTestCase {
    private func new() -> Companion { var c = Companion(name: "", age: 28); c.isDraft = true; return c }
    private func words(_ c: Companion) -> String { CompanionMaking.sentence(c, voice: "Maeve").map(\.text).joined(separator: " ") }

    func testAnswersBecomeASentence() {
        var c = new()
        XCTAssertEqual(CompanionMaking.open(c), .kind); XCTAssertEqual(words(c), "")
        CompanionMaking.pick("Woman", for: .kind, in: &c); XCTAssertEqual(words(c), "A woman.")
        CompanionMaking.pick("Ines", for: .name, in: &c); XCTAssertEqual(words(c), "Ines.")
        XCTAssertNil(CompanionMaking.take("34", for: .age, in: &c)); XCTAssertEqual(words(c), "Ines, 34.")
        XCTAssertEqual(CompanionMaking.open(c), .look)
        c.portrait.hairColour = "copper"; c.portrait.hairLength = "shoulder"; c.portrait.hairCurl = "wavy"; c.answered.insert(.look)
        CompanionMaking.pick("Architect", for: .work, in: &c)
        XCTAssertEqual(words(c), "Ines, 34, architect. Copper hair, shoulder-length and wavy.")
        CompanionMaking.pick("Warm", for: .traits, in: &c); CompanionMaking.pick("Dry", for: .traits, in: &c)
        XCTAssertEqual(CompanionMaking.open(c), .traits, "more than one can be picked, so it's done when the user goes on")
        c.answered.insert(.traits)
        CompanionMaking.pick("Old friends", for: .bond, in: &c); CompanionMaking.pick("Daily", for: .writes, in: &c); c.answered.insert(.voice)
        XCTAssertEqual(words(c), "Ines, 34, architect. Copper hair, shoulder-length and wavy. Warm, dry. Old friends. Writes every day. Maeve’s voice.")
        XCTAssertNil(CompanionMaking.open(c)); XCTAssertEqual(c.writes, .daily)
        CompanionMaking.pick("Dry", for: .traits, in: &c); XCTAssertEqual(c.traits, ["Warm"])
        XCTAssertEqual(CompanionMaking.sentence(c, voice: nil).last?.from, .writes)
    }

    func testTypedAnswers() {
        var c = new()
        XCTAssertNil(CompanionMaking.take("A grumpy fisherman of 61 with a grey beard", for: .kind, in: &c))
        XCTAssertEqual(c.portrait.kind, "man"); XCTAssertEqual(c.age, 61); XCTAssertEqual(CompanionMaking.open(c), .name); XCTAssertTrue(c.look.contains("fisherman"))
        XCTAssertNil(CompanionMaking.take("a potter in Lisbon", for: .work, in: &c)); XCTAssertEqual(c.work, "Potter"); XCTAssertEqual(c.city, "Lisbon")
        XCTAssertNil(CompanionMaking.take("works in a bakery", for: .work, in: &c)); XCTAssertEqual(c.work, "Works in a bakery")
        XCTAssertNil(CompanionMaking.take("warm, stubborn and dry", for: .traits, in: &c)); XCTAssertEqual(c.traits, ["Warm", "Stubborn", "Dry"])
        XCTAssertNil(CompanionMaking.take("Only in the evening", for: .writes, in: &c)); XCTAssertEqual(c.hours, 18...22); XCTAssertEqual(c.writes, .seldom)
        XCTAssertNil(CompanionMaking.take("every day between 9 and 12", for: .writes, in: &c)); XCTAssertEqual(c.hours, 9...12); XCTAssertEqual(c.writes, .daily)
        XCTAssertNil(CompanionMaking.take("never", for: .writes, in: &c)); XCTAssertEqual(c.writes, .never)
        XCTAssertNil(CompanionMaking.take("neighbours", for: .bond, in: &c)); XCTAssertEqual(c.bond, "Neighbours")
        XCTAssertNotNil(CompanionMaking.take("old", for: .age, in: &c)); XCTAssertEqual(c.age, 61)
    }

    func testOnlyAdults() {
        var c = new(); let was = c
        for (t, q) in [("a teenager", CompanionQuestion.kind), ("a girl", .kind), ("a boy with red hair", .kind), ("17", .age), ("12", .age), ("schoolgirl uniform", .look), ("in lingerie", .look), ("a kid", .bond)] {
            XCTAssertNotNil(CompanionMaking.take(t, for: q, in: &c), t); XCTAssertEqual(c, was, t)
        }
    }

    func testLooksInWords() {
        var p = Portrait()
        p.take("Freckles, glasses, a green coat")
        XCTAssertEqual(p.extras, ["freckles", "glasses"]); XCTAssertEqual(p.clothes, "a green coat"); XCTAssertEqual(p.words, "")
        p.take("long red hair and blue eyes"); XCTAssertEqual(p.hairColour, "copper"); XCTAssertEqual(p.hairLength, "long"); XCTAssertEqual(p.eyes, "blue"); XCTAssertEqual(p.words, "")
        p.take("dark brown, curly"); XCTAssertEqual(p.hairColour, "dark brown"); XCTAssertEqual(p.hairCurl, "curly")
        p.take("olive skin; a scar on the chin"); XCTAssertEqual(p.skin, "olive"); XCTAssertEqual(p.words, "a scar on the chin")
        p.take("pink hair in braids"); XCTAssertEqual(p.words, "a scar on the chin, pink hair in braids")
        p.take("a scar on the chin"); XCTAssertEqual(p.words, "a scar on the chin, pink hair in braids")
    }

    func testThePromptFollowsTheAnswersUntilItIsChanged() {
        var c = new()
        CompanionMaking.pick("Mara", for: .name, in: &c); c.work = "Potter"; c.traits = ["Warm", "Stubborn"]
        let parts = Prompts.personaParts(c)
        XCTAssertEqual(parts.map(\.text).joined(), Prompts.persona(c))
        XCTAssertEqual(parts.first { $0.from == .name }?.text, "Mara"); XCTAssertEqual(parts.first { $0.from == .work }?.text, "potter")
        XCTAssertTrue(Prompts.persona(c).hasPrefix("You are Mara, 28. For work: potter. You have days")); XCTAssertTrue(Prompts.persona(c).contains("You're stubborn."))
        c.work = "Chef"; XCTAssertTrue(Prompts.persona(c).contains("For work: chef."))
        c.ownPrompt = "You are Mara, who runs a lighthouse."
        c.work = "Nurse"
        let told = Prompts.companion(c, now: "noon")
        XCTAssertTrue(told.contains("lighthouse")); XCTAssertFalse(told.contains("nurse"))
        c.ownPrompt = nil
        XCTAssertTrue(Prompts.companion(c, now: "noon").contains("For work: nurse."))
    }

    func testKeptAndRead() throws {
        var c = new(); c.answered = [.kind, .name]; c.owesPhoto = true
        let back = try JSONDecoder().decode(Companion.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back.answered, [.kind, .name]); XCTAssertTrue(back.owesPhoto)
        var g = SystemRandomNumberGenerator()
        let s = CompanionChoices.surprise(new(), using: &g)
        XCTAssertNil(CompanionMaking.open(s)); XCTAssertNil(s.problem)
    }

    func testWhatTheyAreToldToRemember() {
        XCTAssertEqual(Remembering.told("second interview on Friday.\n")?.text, "Second interview on Friday")
        XCTAssertNil(Remembering.told("my card is 4111 1111 1111 1111")); XCTAssertNil(Remembering.told(" "))
    }
}
