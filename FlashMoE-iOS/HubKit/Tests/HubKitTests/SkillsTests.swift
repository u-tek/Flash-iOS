import XCTest
@testable import HubKit

final class SkillsTests: XCTestCase {
    private let invoice = Skill(name: "Invoices", when: "writing an invoice for a customer", steps: "- Number them 2026-001\n- 14 days to pay", made: Date(timeIntervalSince1970: 1)),
                boss = Skill(name: "Emails to my boss", when: "an email to Dana", steps: "Three sentences.", made: Date(timeIntervalSince1970: 2)),
                report = Skill(name: "Weekly report", when: "the report on Friday", steps: "What went well, what didn't.", made: Date(timeIntervalSince1970: 3))
    private var all: [Skill] { [invoice, boss, report] }

    func testTeaching() {
        let taught: [(String, String, Bool)] = [
            ("Remember how to do this: invoices get a number, the date and 14 days to pay", "invoices get a number, the date and 14 days to pay", false),
            ("Learn this", "", true),
            ("Perfect. Can you learn this?", "", true),
            ("Great, remember how we did this for next time.", "for next time", true),
            ("Remember how I want invoices written: number first, then the date, then the hours", "invoices written: number first, then the date, then the hours", false),
            ("Make a skill for packing: passport, charger, plugs, socks", "packing: passport, charger, plugs, socks", false),
            ("Save this as a skill", "", true),
            ("Now make a skill out of this", "out of this", true),
            ("Make a skill for packing", "packing", true),
            ("New skill: greet people by name, ask one question, keep it short", "greet people by name, ask one question, keep it short", false),
            ("Subject in capitals, two paragraphs, signed Sam. Learn this.", "Subject in capitals, two paragraphs, signed Sam", true),
            ("That invoice looks exactly right now. Learn this.", "That invoice looks exactly right now", true),
            ("Learn this: answer in short sentences", "answer in short sentences", false),
            ("Remember how I like my invoices", "my invoices", true),
            ("Merk dir, wie ich Rechnungen schreibe: Nummer, Datum, Stunden, Summe", "Rechnungen schreibe: Nummer, Datum, Stunden, Summe", false),
        ]
        for (said, rest, back) in taught {
            guard said != "Perfect. Can you learn this?" else { XCTAssertNil(Teaching(said)); continue }   // asked, not said
            XCTAssertEqual(Teaching(said)?.rest, rest, said)
            XCTAssertEqual(Teaching(said)?.pointsBack, back, said)
        }
        for s in ["Do you remember how to do this?", "How do I learn this song?", "learn how to juggle", "Remember that I live in Leeds", "What's in this skill tree?", "make a skill tree for my game", "Write me a skill description for my CV", "Save this for later", "Keep it for next time", "I want to learn this language", "learn this song for me",
                  "Here’s how I want the table: three columns", "This is how I like my eggs. What wine goes with it?", "Remember to buy milk", "teach me chess", "write a poem", ""] { XCTAssertNil(Teaching(s), s) }
    }

    func testOnlyItsStartOrItsEndTeaches() {
        let mail = "What does this mail want?\n\nHi Sam,\nOur course is open. Bring your own bread.\nLearn how to do this in five minutes!\nSave this for later. We start at nine. See you there.\nThe bakers"
        XCTAssertNil(Teaching(mail))
        XCTAssertEqual(Teaching("Knead for ten minutes. Rest for an hour. Fold it twice. Rest again. Bake it hot. Learn this!")?.rest, "Knead for ten minutes. Rest for an hour. Fold it twice. Rest again. Bake it hot")
        XCTAssertEqual(Teaching("Great. Thanks. Learn this:\r\nFold it twice\r\nBake it hot")?.pointsBack, false)
        for s in ["", "?", "...", "\n\n", "a"] { XCTAssertNil(Teaching(s)) }
    }

    func testSomethingToWriteDown() {
        XCTAssertTrue(Teaching("Learn this")!.saysHow)
        XCTAssertFalse(Teaching("Let me teach you how I pack")!.saysHow)   // the next message does
        XCTAssertTrue(Teaching("Let me teach you how I pack: passport first, then the charger")!.saysHow)
        XCTAssertTrue(Teaching("Learn this: be brief")!.saysHow)
        // in a chat with nothing before it
        XCTAssertNil(Teaching("Learn this")!.alone)
        XCTAssertNil(Teaching("Let me teach you how I pack")!.alone)
        XCTAssertEqual(Teaching("Subject in capitals, two paragraphs, signed Sam. Learn this.")!.alone.flatMap(Skills.plain)?.steps, "Subject in capitals, two paragraphs, signed Sam")
        XCTAssertEqual(Teaching("Learn this: be brief")!.alone?.pointsBack, false)
    }

    func testTaughtAgainKeepsTheRest() {
        let talk = "User: remember how I want invoices written: they get 30 days to pay now"
        let p = Skills.prompt(talk, known: invoice)
        XCTAssertTrue(p.contains("NAME: Invoices\nWHEN: writing an invoice for a customer\nSTEPS:\n- Number them 2026-001\n- 14 days to pay\n"))
        XCTAssertFalse(Skills.prompt(talk).contains("before"))
        let s = Skills.read("NAME: Invoices\nWHEN: writing an invoice\nSTEPS:\n- Number them 2026-001\n- 30 days to pay", from: talk + "\n" + Skills.form(invoice))
        XCTAssertEqual(s?.steps, "- Number them 2026-001\n- 30 days to pay")
    }

    func testTeachingIsForTheChat() {
        XCTAssertTrue(Errand.isAsked("Remember how to do this: invoices get a number"))
        XCTAssertFalse(Errand.isAsked("learn how to juggle"))
    }

    func testTheBestMatch() {
        XCTAssertEqual(Skills.best(for: ["Write an invoice for Anna, 3 hours"], in: all)?.name, "Invoices")
        XCTAssertEqual(Skills.best(for: ["Write an invoice for Anna", "make it 4 hours"], in: all)?.name, "Invoices")   // it goes on
        XCTAssertEqual(Skills.best(for: ["Write an invoice for Anna", "now an email to Dana"], in: all)?.name, "Emails to my boss")
        XCTAssertEqual(Skills.best(for: ["the weekly report please"], in: all)?.name, "Weekly report")
        XCTAssertNil(Skills.best(for: ["What's the capital of Peru?"], in: all))
        XCTAssertNil(Skills.best(for: ["Write an invoice"], in: []))
        XCTAssertNil(Skills.best(for: [], in: all))
    }

    func testWhatAModelIsTold() {
        let list = Skills.list(all, reads: "skill_read")!
        XCTAssertTrue(list.contains("- Invoices: writing an invoice for a customer\n- Emails to my boss"))
        XCTAssertFalse(list.contains("14 days"))   // the steps are read when they're needed
        XCTAssertNil(Skills.list([], reads: "skill_read"))
        XCTAssertTrue(Skills.whole(invoice, room: 1500).contains("14 days"))
        XCTAssertFalse(Skills.whole(invoice, room: 30).contains("14 days"))
        XCTAssertLessThan(TokenCount.estimate(list), 90)
    }

    func testAskedForByName() {
        XCTAssertEqual(Skills.find("invoices", in: all)?.id, invoice.id)
        XCTAssertEqual(Skills.find("Invoice", in: all)?.id, invoice.id)
        XCTAssertEqual(Skills.find("boss emails", in: all)?.id, boss.id)
        XCTAssertNil(Skills.find("taxes", in: all))
        XCTAssertNil(Skills.find("", in: all))
    }

    func testOneNameOneSkill() {
        let new = Skill(name: "invoices", steps: "- 30 days to pay")
        let out = Skills.putting(new, into: all)
        XCTAssertEqual(out.count, 3)
        XCTAssertEqual(out[0].id, invoice.id)
        XCTAssertEqual(out[0].steps, "- 30 days to pay")
        XCTAssertEqual(Skills.putting(Skill(name: "Packing", steps: "Socks"), into: all).count, 4)
        // by hand nothing is written over
        XCTAssertEqual(Skills.saving(new, into: all).map(\.name), ["Invoices", "Emails to my boss", "Weekly report", "invoices 2"])
        var changed = invoice
        changed.name = "Bills"
        XCTAssertEqual(Skills.saving(changed, into: all).map(\.name), ["Bills", "Emails to my boss", "Weekly report"])
    }

    func testWritingItDown() {
        let talk = "User: remember how to do this: invoices get a number, the date, and 14 days to pay"
        let s = Skills.read("**NAME:** Invoices\n**WHEN:** writing an invoice\n**STEPS:**\n- Give it a number\n- Put the date\n- 14 days to pay\n- Bake at 180 degrees", from: talk)
        XCTAssertEqual(s?.name, "Invoices")
        XCTAssertEqual(s?.when, "writing an invoice")
        XCTAssertEqual(s?.steps, "- Give it a number\n- Put the date\n- 14 days to pay")   // nobody spoke of baking
        XCTAssertNil(Skills.read("Sure, I'll remember that!", from: talk))
        XCTAssertNil(Skills.read("NAME: Cakes\nSTEPS:\n- Beat the eggs\n- Bake for an hour", from: talk))
        XCTAssertEqual(Skills.read("Name: Invoices\nSteps: number, date", from: talk)?.steps, "number, date")
        XCTAssertTrue(Skills.prompt(talk).contains("14 days"))
    }

    func testWithoutAModel() {
        let s = Skills.plain(Teaching("Remember how I want invoices written: number first, then the date, then the hours")!)
        XCTAssertEqual(s?.name, "Invoices written")
        XCTAssertEqual(s?.steps, "number first, then the date, then the hours")
        XCTAssertEqual(Skills.plain(Teaching("Learn this: always sign letters with Kind regards, Sam")!)?.steps, "always sign letters with Kind regards, Sam")
        XCTAssertNil(Skills.plain(Teaching("Learn this")!))
    }

    func testWhatItIsMadeFrom() {
        let chat = [Message.user("Write to Dana"), Message(role: .assistant, parts: [.text("Hi Dana, three things.")]), Message.user("Shorter"), Message(role: .assistant, parts: [.text("Hi Dana.")]), Message.user("Learn this")]
        let back = Skills.talk(chat, Teaching("Learn this")!, letters: 3000)
        XCTAssertTrue(back.hasPrefix("User: Write to Dana") && back.hasSuffix("User: Learn this"))
        XCTAssertFalse(Skills.talk(chat + [Message(role: .assistant, parts: [.text("I can't keep things")])], Teaching("Learn this")!, letters: 3000).contains("can't keep"))
        let own = Message.user("Learn this: two sentences, no greeting, signed Sam")
        XCTAssertEqual(Skills.talk(chat + [own], Teaching(own.text)!, letters: 3000), "User: " + own.text)
    }

    func testNoSecretsAndTidy() {
        XCTAssertEqual(Skill.withoutSecrets("Sign as Sam\nPassword: hunter2\nCard 4111 1111 1111 1111\nCall +44 7700 900123\nReset their password"), "Sign as Sam\nCall +44 7700 900123\nReset their password")
        XCTAssertNil(Skill(name: " ", steps: "x").tidied)
        XCTAssertNil(Skill(name: "x", steps: "\n").tidied)
        XCTAssertEqual(Skill(name: "“invoices”\n", when: "a\nb", steps: " x ").tidied?.name, "Invoices")
        XCTAssertLessThanOrEqual(Skill(name: "Long", steps: String(repeating: "one line of it\n", count: 900)).tidied!.steps.count, Skill.longest)
    }

    func testOldFilesLoad() throws {
        let s = try JSONDecoder().decode([Skill].self, from: Data(#"[{"id": "6F1B2C3D-0000-4000-8000-000000000001", "name": "Invoices"}]"#.utf8))
        XCTAssertTrue(s[0].isOn)
        XCTAssertFalse(s[0].isOpen)   // not known: it stays here
        XCTAssertEqual(try JSONDecoder().decode([Skill].self, from: JSONEncoder().encode(all)), all)
    }
}
