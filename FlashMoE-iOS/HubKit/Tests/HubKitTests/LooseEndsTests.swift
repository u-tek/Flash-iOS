import XCTest
@testable import HubKit

final class LooseEndsTests: XCTestCase {
    private let cal = Calendar.gregorian()
    /// A Tuesday in December 2026, and days after it.
    private func at(_ days: Int = 0, _ hour: Int = 10) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 22 + days, hour: hour))! }
    private let chat = LooseEnd.Place(.chat, UUID(), title: "Lease"), tape = LooseEnd.Place(.recording, UUID(), title: "Call"), page = LooseEnd.Place(.journal, UUID(), title: "22 December")

    private func found(_ t: String, _ to: LooseReading.Listener = .assistant) -> [LooseEnd] {
        LooseReading.byRule(LooseReading.sentences(t).map { .init($0, said: at(), place: to == .assistant ? chat : tape, to: to) }, calendar: cal).new
    }

    // MARK: the day a sentence names

    func testTheDayThatIsNamed() {
        let said: [(String, String?)] = [
            ("I'll send it tomorrow", "2026-12-23"), ("the day after tomorrow", "2026-12-24"), ("I'll do it tonight", "2026-12-22"),
            ("by Friday", "2026-12-25"), ("on Tuesday", "2026-12-29"), ("next Friday", "2027-01-01"), ("this weekend", "2026-12-26"), ("next week", "2026-12-28"),
            ("by the end of the week", "2026-12-25"), ("by the end of the month", "2026-12-31"), ("next month", "2027-01-01"),
            ("in three days", "2026-12-25"), ("in a couple of weeks", "2027-01-05"), ("on 4 January", "2027-01-04"), ("on January 4th", "2027-01-04"), ("on the 28th", "2026-12-28"), ("on the 5th of January 2028", "2028-01-05"), ("due 2027-02-03", "2027-02-03"),
            ("morgen früh", "2026-12-23"), ("übermorgen", "2026-12-24"), ("heute Abend", "2026-12-22"), ("am Freitagabend", "2026-12-25"), ("nächste Woche", "2026-12-28"), ("bis Ende der Woche", "2026-12-25"),
            ("in zwei Wochen", "2027-01-05"), ("am 4. Januar", "2027-01-04"), ("am 28.", "2026-12-28"), ("am 3.1.", "2027-01-03"), ("am 3.1.2027", "2027-01-03"),
            // no day
            ("guten Morgen", nil), ("am Morgen", nil), ("3.5 km", nil), ("the second one", nil), ("I sat down", nil), ("in Berlin", nil), ("the sun is out", nil), ("freitags", nil), ("version 2.1 is out", nil), ("this week was long", "2026-12-25"),
        ]
        for (t, day) in said { XCTAssertEqual(NamedDay.day(in: t, said: at(), calendar: cal), day, t) }
        // on a Saturday the weekend is now
        XCTAssertEqual(NamedDay.day(in: "this weekend", said: at(4), calendar: cal), "2026-12-26")
        XCTAssertEqual(NamedDay.day(in: "next weekend", said: at(4), calendar: cal), "2027-01-02")
        XCTAssertEqual(NamedDay.day(in: "next weekend", said: at(), calendar: cal), "2027-01-02")
        XCTAssertNil(NamedDay.date("2026-13-40", cal))
    }

    // MARK: what counts

    func testPromisesInEnglish() {
        let said: [(String, String, String?)] = [
            ("I'll send Anna the lease tomorrow.", "Send Anna the lease", "2026-12-23"),
            ("I’ll send Anna the lease tomorrow", "Send Anna the lease", "2026-12-23"),
            ("On Friday I will call the landlord about the boiler.", "Call the landlord about the boiler", "2026-12-25"),
            ("I'm going to book the flights this weekend", "Book the flights", "2026-12-26"),
            ("I promised Tom I'd bring back his drill.", "Bring back his drill", nil),
            ("I told Mum I'd call her on Sunday", "Call her", "2026-12-27"),
            ("I need to hand in the essay by Monday", "Hand in the essay", "2026-12-28"),
            ("I still have to pay the electricity bill today", "Pay the electricity bill", "2026-12-22"),
            ("It rained, but I'll fix the shelf, because it looks awful", "Fix the shelf", nil),
            ("I'll buy milk, bread and eggs tomorrow.", "Buy milk, bread and eggs", "2026-12-23"),
            ("When I get home I'll email the school.", "Email the school", nil),
            ("I'll ask Ida if she can feed the cat", "Ask Ida if she can feed the cat", nil),
            ("I must remember to water Ida's plants on Saturday", "Water Ida's plants", "2026-12-26"),
            ("I'll have to renew the passport next month.", "Renew the passport", "2027-01-01"),
            ("I'll buy milk, bread, and eggs on 30.12.", "Buy milk, bread, and eggs", "2026-12-30"),
            ("I'll finish the slides tonight, promise!", "Finish the slides", "2026-12-22"),
            ("I have to give a talk on Friday, I'm nervous", "Give a talk", "2026-12-25"),
            ("I'll email Tom first thing tomorrow", "Email Tom", "2026-12-23"),
            ("I'll book a table for Friday", "Book a table", "2026-12-25"),
            ("I'll call Tom tomorrow at 3", "Call Tom at 3", "2026-12-23"),
            ("I talked to Ida yesterday, I'm gonna clean the garage on Saturday", "Clean the garage", "2026-12-26"),
        ]
        for (t, text, due) in said {
            let f = found(t)
            XCTAssertEqual(f.map(\.text), [text], t)
            XCTAssertEqual(f.first?.due, due, t)
            XCTAssertEqual(f.first?.sentence, t)
        }
        XCTAssertEqual(found("I'll send Anna the lease and I'll call Tom on Friday.").map(\.text), ["Send Anna the lease", "Call Tom"])
    }

    func testPromisesInGerman() {
        let said: [(String, String, String?)] = [
            ("Ich schicke Anna morgen den Vertrag.", "Anna den Vertrag schicken", "2026-12-23"),
            ("Morgen schicke ich Anna den Vertrag.", "Anna den Vertrag schicken", "2026-12-23"),
            ("Ich werde den Vermieter am Freitag anrufen", "Den Vermieter anrufen", "2026-12-25"),
            ("Ich rufe Mama am Sonntag an.", "Mama anrufen", "2026-12-27"),
            ("Ich muss bis Montag noch die Miete überweisen", "Die Miete überweisen", "2026-12-28"),
            ("Am Wochenende werde ich das Regal reparieren.", "Das Regal reparieren", "2026-12-26"),
            ("Ich gebe Tom am Freitag das Buch zurück", "Tom das Buch zurückgeben", "2026-12-25"),
            ("Ich bring das Paket morgen zur Post", "Das Paket zur Post bringen", "2026-12-23"),
            ("Ich hole die Kinder am Freitag ab", "Die Kinder abholen", "2026-12-25"),
            ("ich muss den Vertrag bis Ende des Monats kündigen", "Den Vertrag kündigen", "2026-12-31"),
            ("Ich kümmere mich morgen um den Garten", "Mich um den Garten kümmern", "2026-12-23"),
        ]
        for (t, text, due) in said {
            let f = found(t)
            XCTAssertEqual(f.map(\.text), [text], t)
            XCTAssertEqual(f.first?.due, due, t)
        }
        XCTAssertEqual(["schicke", "rufe", "kümmere", "sammle", "wechsle", "hole", "ruf", "fahre"].map(LooseReading.infinitive), ["schicken", "rufen", "kümmern", "sammeln", "wechseln", "holen", "rufen", "fahren"])
    }

    func testWhatDoesNotCount() {
        for t in [
            // questions
            "Should I send Anna the lease tomorrow?", "Will I need to pay the bill on Friday?", "I'll send it tomorrow, ok?",
            // maybes and ifs
            "If it rains I'll call Tom tomorrow.", "Maybe I'll paint the kitchen this weekend.", "I might call Tom tomorrow.", "I would send Anna the lease.", "I'll come unless the train is late", "I think I'll repaint the hall", "I'll probably sell the car",
            "I'd love to call Tom tomorrow", "I wish I'd call Mum more",
            // no
            "I won't send Anna the lease.", "I'm not going to call Tom.", "I'll never pay that bill", "I don't need to call Tom tomorrow",
            // others
            "Anna will send me the lease tomorrow.", "Tom said I'll get a letter", "He says “I'll fix the roof tomorrow”", "She told me she'd call on Friday",
            // done
            "I sent Anna the lease yesterday.", "I've already called the landlord",
            // to the assistant
            "I'll send you the file tomorrow", "I'll take the second one", "I'll go with the blue one", "I need to know the capital of Peru", "I have to say that's good", "I'll try it", "I'll let you know tomorrow", "I'll check that", "I'll restart the phone", "I'll paint it white I guess", "ok, I'll do that tomorrow", "Ich schaue mir das morgen an", "Ich werde mich darum kümmern", "Ich nehme das zweite", "I'll have to look at that", "I'll come back to that in a minute", "Ich fasse das morgen zusammen", "I need to find a good restaurant in Leeds",
            // plans and places
            "I'm going to the dentist tomorrow", "I'm going to Berlin on Friday", "I'll be in Leeds tomorrow", "I'll see Tom on Friday",
            // secrets
            "I'll change the password to hunter2 tomorrow",
            // nothing to be reminded of
            "I'll kill myself tomorrow", "I'll kiss Tom tomorrow", "Ich bringe mich morgen um",
            // German
            "Soll ich Anna morgen den Vertrag schicken?", "Vielleicht schicke ich Anna morgen den Vertrag.", "Wenn es regnet, rufe ich Tom morgen an.", "Ich würde Anna den Vertrag schicken.", "Ich schicke Anna morgen doch nicht den Vertrag.", "Ich werde Tom nicht anrufen",
            "Ich habe Anna den Vertrag geschickt.", "Anna schickt mir morgen den Vertrag.", "Ich schicke dir morgen die Datei", "Ich fahre morgen nach Köln", "Ich glaube morgen regnet es", "Ich werde müde", "Ich muss morgen zum Zahnarzt", "Ich schicke Anna oft Fotos",
        ] { XCTAssertEqual(found(t).map(\.text), [], t) }
    }

    func testPeopleAreToldYou() {
        XCTAssertEqual(found("I'll send you the photos tomorrow", .people).map(\.text), ["Send you the photos"])
        XCTAssertEqual(found("Ich schicke dir morgen die Fotos", .people).map(\.text), ["Dir die Fotos schicken"])
        XCTAssertEqual(found("I have to call the landlord", .people).map(\.text), ["Call the landlord"])
    }

    func testTextsToWorkOnAreNotTheirs() {
        func msg(_ r: Role, _ t: String) -> Message { var m = Message(role: r, parts: [.text(t)]); m.createdAt = at(); return m }
        func texts(_ t: String) -> [String] { LooseReading.byRule(LooseReading.lines(in: [msg(.user, t)], place: chat), calendar: cal).new.map(\.text) }
        XCTAssertEqual(texts("Translate this to German: I'll send Anna the lease tomorrow."), [])
        XCTAssertEqual(texts("I'll send Anna the lease tomorrow. Can you translate that?"), [])
        XCTAssertEqual(texts("Write a story. I'll kill the dragon tomorrow."), [])
        XCTAssertEqual(texts("Hi Anna,\nI'll send the lease tomorrow.\nBest, Sam"), [])
        XCTAssertEqual(texts("```\nI'll send Anna the lease tomorrow\n```"), [])
        XCTAssertEqual(texts("I'll send Anna the lease tomorrow. Write a short note to go with my mail."), ["Send Anna the lease"])
        XCTAssertEqual(texts("I'll write the report on Friday."), ["Write the report"])
        // the model's words never count
        XCTAssertEqual(LooseReading.lines(in: [msg(.assistant, "I'll send Anna the lease tomorrow.")], place: chat), [])
        XCTAssertEqual(LooseReading.lines(in: [msg(.user, "I'll send Anna the lease tomorrow.")], after: at(), place: chat), [])
    }

    func testDoneAndTakenBack() {
        func left(_ t: [String]) -> [String] {
            LooseReading.byRule(t.enumerated().map { .init($1, said: at(0, 10).addingTimeInterval(Double($0) * 60), place: chat, to: .assistant) }, calendar: cal).new.map(\.text)
        }
        XCTAssertEqual(left(["I'll send Anna the lease tomorrow.", "I sent Anna the lease."]), [])
        XCTAssertEqual(left(["I'll send Anna the lease tomorrow.", "Never mind."]), [])
        XCTAssertEqual(left(["I'll send Anna the lease tomorrow.", "I won't send Anna the lease after all."]), [])
        XCTAssertEqual(left(["I'll call Tom tomorrow.", "I sent Anna the lease."]), ["Call Tom"])
        XCTAssertEqual(left(["I'll call Tom tomorrow.", "I sent Tom the keys."]), ["Call Tom"])
        XCTAssertEqual(left(["I sent Anna the lease.", "I'll send Anna the lease tomorrow."]), ["Send Anna the lease"])
        XCTAssertEqual(left(["Ich schicke Anna morgen den Vertrag.", "Ich habe Anna den Vertrag geschickt."]), [])
        XCTAssertEqual(left(["Ich muss bis Montag die Miete überweisen.", "Die Miete habe ich überwiesen."]), [])
        XCTAssertEqual(left(["Ich rufe Mama morgen an.", "Doch nicht."]), [])
        // a no that leaves it to be done
        for t in ["I still didn't call Tom.", "I did not call Tom yet.", "I must not forget to call Tom.", "Don't let me forget to call Tom!", "I don't know when to call Tom.", "I won't call Tom before noon.", "If I don't call Tom he'll be cross.", "She asked whether I called Tom."] {
            XCTAssertEqual(left(["I'll call Tom tomorrow.", t]).first, "Call Tom", t)
        }
        XCTAssertEqual(left(["Ich rufe Tom morgen an.", "Ich darf nicht vergessen, Tom anzurufen."]), ["Tom anrufen"])
        XCTAssertEqual(left(["Ich schicke Anna morgen den Vertrag.", "Ich habe Anna den Vertrag noch nicht geschickt."]), ["Anna den Vertrag schicken"])
        XCTAssertEqual(left(["I'll call Tom tomorrow.", "I don't have to call Tom."]), [])
        // one from before
        let old = LooseEnd(text: "Pay the electricity bill", sentence: "I have to pay the electricity bill today", place: tape, said: at(-3))
        let f = LooseReading.byRule([.init("I finally paid the electricity bill", said: at(), place: chat, to: .assistant)], open: [old], calendar: cal)
        XCTAssertEqual(f, .init(new: [], closed: [old.id]))
    }

    // MARK: a model

    func testAModelPicksByNumber() {
        let open = [LooseEnd(text: "Call Tom", sentence: "I'll call Tom", place: chat, said: at(-2))]
        let lines: [LooseReading.Line] = ["I'll send Anna the lease tomorrow.", "What's the capital of Peru?", "Enverrai le bail à Paul le 4 janvier", "Rang Tom, all good", "Maybe I'll paint the hall"].map { .init($0, said: at(), place: chat, to: .assistant) }
        let p = LooseReading.prompt(lines, open: open, today: at(), calendar: cal)
        XCTAssertTrue(p.contains("Tuesday 2026-12-22") && p.contains("\n1 I'll send Anna") && p.contains("\nA Call Tom"))
        let f = LooseReading.read("1 | Send the lease to Anna | 2026-12-30\n2 | Find the capital | -\n3 | Envoyer le bail à Paul | 2027-01-04\n5 | Paint the hall | -\ndone | A\n9 | Nothing | -", lines: lines, open: open, calendar: cal)!
        XCTAssertEqual(f.new.map(\.text), ["Send the lease to Anna", "Envoyer le bail à Paul"])
        // the day that was said counts, not the model's
        XCTAssertEqual(f.new.map(\.due), ["2026-12-23", "2027-01-04"])
        XCTAssertEqual(f.new[0].sentence, "I'll send Anna the lease tomorrow.")
        XCTAssertEqual(f.closed, [open[0].id])
        XCTAssertEqual(LooseReading.read("NONE", lines: lines, open: open), .init())
        XCTAssertNil(LooseReading.read("I'm sorry, I can't help with that.", lines: lines, open: open))
        let later = lines + [.init("I sent Anna the lease", said: at(0, 11), place: chat, to: .assistant)]
        XCTAssertEqual(LooseReading.read("1 | Send Anna the lease", lines: lines, all: later, open: [], calendar: cal)?.new.map(\.text), [])
        // a model that picks what hangs on something, or a no
        let maybe: [LooseReading.Line] = ["I'll send Anna the lease tomorrow if she signs.", "I will not call Tom tomorrow", "Ich schicke Anna morgen den Vertrag, falls sie unterschreibt"].map { .init($0, said: at(), place: tape, to: .people) }
        XCTAssertEqual(LooseReading.read("1 | Send Anna the lease | -\n2 | Call Tom | -\n3 | Anna den Vertrag schicken | -", lines: maybe, open: [], calendar: cal)?.new, [])
        XCTAssertEqual(LooseReading.worth(maybe, done: false), [])
        // something the sentence doesn't say: the rules' words
        XCTAssertEqual(LooseReading.read("1 | Zebra party", lines: lines, open: [], calendar: cal)?.new.map(\.text), ["Send Anna the lease"])
    }

    func testPortions() {
        let l = (0..<10).map { _ in LooseReading.Line(String(repeating: "a", count: 300), said: at(), place: chat, to: .people) }
        XCTAssertEqual(LooseReading.portions(l, letters: 1000).map(\.count), [3, 3, 3, 1])
        XCTAssertEqual(LooseReading.portions([]).count, 0)
        let r = LooseReading.lines(in: [(12, "I'll call Tom. Fine by me.")], said: at(), place: tape)
        XCTAssertEqual(r.map(\.text), ["I'll call Tom.", "Fine by me."])
        XCTAssertEqual(r[0].place.start, 12)
        let j = LooseReading.joined([(0, "So I'll send"), (3, "Anna the lease tomorrow."), (6, " "), (7, "Right.")])
        XCTAssertEqual(j.map(\.text), ["So I'll send Anna the lease tomorrow.", "Right."])
        XCTAssertEqual(j.map(\.start), [0, 7])
        let mixed: [LooseReading.Line] = ["What's new?", "I'll call Tom", "I called Tom", "Anna will call the bank"].map { .init($0, said: at(), place: chat, to: .assistant) }
        XCTAssertEqual(LooseReading.worth(mixed, done: false).map(\.text), ["I'll call Tom"])
        XCTAssertEqual(LooseReading.worth(mixed, done: true).map(\.text), ["I'll call Tom", "I called Tom"])
    }

    // MARK: the list

    private func end(_ t: String, _ days: Int = 0, due: String? = nil, _ p: LooseEnd.Place? = nil) -> LooseEnd {
        LooseEnd(text: t, sentence: "I'll " + t.lowercased() + ".", place: p ?? chat, said: at(days), due: due)
    }

    func testTheSameThingIsOneThing() {
        var all = LooseEnds()
        all.add([end("Send Anna the lease", due: "2026-12-23")])
        all.add([end("Send the lease to Anna", 1, due: "2026-12-26")])
        XCTAssertEqual(all.open.map(\.due), ["2026-12-26"])
        all.close(all.all[0].id, at: at(2))
        all.add([end("Send Anna the lease", 1)])
        XCTAssertEqual(all.open.count, 0)   // said before it was done
        all.add([end("Send Anna the lease", 3)])
        XCTAssertEqual(all.open.count, 1)
        all.close(all.open[0].id, as: .notMine, at: at(4))
        all.add([end("Send Anna the lease", 5)])
        XCTAssertEqual(all.open.count, 0)
    }

    func testGroupsAndLater() {
        var all = LooseEnds([end("Pay the rent", due: "2026-12-22"), end("Call Tom", -1), end("Paint the hall", due: "2027-01-10"), end("Sell the car", due: "2026-12-20")])
        var g = all.groups(on: at(), calendar: cal)
        XCTAssertEqual(g.due.map(\.text), ["Sell the car", "Pay the rent"])
        XCTAssertEqual(g.open.map(\.text), ["Paint the hall", "Call Tom"])
        all.put(g.due[0].id, off: "2026-12-28")
        g = all.groups(on: at(), calendar: cal)
        XCTAssertEqual(g.later.map(\.text), ["Sell the car"])
        XCTAssertEqual(all.groups(on: at(6), calendar: cal).due.map(\.text), ["Sell the car", "Pay the rent"])
    }

    func testOneMessageADayAndNeverAThird() {
        var all = LooseEnds([end("Pay the rent", due: "2026-12-22"), end("Call Tom", -4), end("Write to Ida", 0, page)])
        all.plan(from: at(0, 8), minutes: 9 * 60, calendar: cal)
        let texts = all.planned.map { all[$0.end]!.text }
        XCTAssertEqual(texts, ["Call Tom", "Pay the rent", "Call Tom", "Pay the rent"])
        XCTAssertEqual(Set(all.planned.map { cal.startOfDay(for: $0.at) }).count, 4)
        XCTAssertEqual(all.planned[0].at, at(0, 9))
        // the first one came: no other today, whatever the time is set to
        all.plan(from: at(0, 12), minutes: 18 * 60, calendar: cal)
        XCTAssertEqual(all[all.all[1].id]?.told, ["2026-12-22"])
        XCTAssertEqual(all.planned.first?.at, at(1, 18))
        all.plan(from: at(20), minutes: 9 * 60, calendar: cal)
        XCTAssertEqual(all.planned, [])
        XCTAssertEqual(all.open.map(\.told.count).max(), 2)
        // off
        var one = LooseEnds([end("Pay the rent", due: "2026-12-22")])
        one.plan(from: at(0, 8), minutes: nil, calendar: cal)
        XCTAssertEqual(one.planned, [])
    }

    func testPutOffToTomorrowComesTomorrow() {
        var all = LooseEnds([end("Pay the rent", due: "2026-12-22")])
        all.plan(from: at(0, 8), minutes: 9 * 60, calendar: cal)
        XCTAssertEqual(all.planned.map { cal.component(.day, from: $0.at) }, [22, 25])
        // "Tomorrow" on the message itself
        all.put(all.all[0].id, off: "2026-12-23")
        all.plan(from: at(0, 10), minutes: 9 * 60, calendar: cal)
        XCTAssertEqual(all.planned.map(\.at), [at(1, 9)])
        // and still never a third
        all.plan(from: at(1, 10), minutes: 9 * 60, calendar: cal)
        all.put(all.all[0].id, off: "2026-12-24")
        all.plan(from: at(1, 11), minutes: 9 * 60, calendar: cal)
        XCTAssertEqual(all.planned, [])
    }

    func testNothingDueNoMessage() {
        var all = LooseEnds([end("Pay the rent", due: "2027-03-01"), end("Old thing", -60, due: "2026-11-01")])
        all.plan(from: at(0, 8), minutes: 9 * 60, calendar: cal)
        XCTAssertEqual(all.planned, [])
        var j = LooseEnds([end("Write to Ida", -5, page)])
        j.plan(from: at(0, 8), minutes: 9 * 60, calendar: cal)
        XCTAssertEqual(j.planned, [])
        // done: its message goes too
        var d = LooseEnds([end("Pay the rent", due: "2026-12-22")])
        d.plan(from: at(0, 8), minutes: 9 * 60, calendar: cal)
        XCTAssertEqual(d.planned.count, 2)
        d.close(d.all[0].id, at: at(0, 8))
        XCTAssertEqual(d.planned, [])
    }

    func testTheReason() {
        let e = LooseEnd(text: "Send Anna the lease", sentence: "I'll send Anna the lease tomorrow.", place: chat, said: at(), due: "2026-12-23")
        XCTAssertEqual(e.reason(on: at(3), calendar: cal), "You said on Tuesday: “I'll send Anna the lease tomorrow.”")
        XCTAssertEqual(e.reason(on: at(1), calendar: cal).prefix(19), "You said yesterday:")
        XCTAssertEqual(e.reason(on: at(0, 23), calendar: cal).prefix(15), "You said today:")
        XCTAssertEqual(e.reason(on: at(9), calendar: cal).prefix(24), "You said on 22 December:")
        XCTAssertEqual(e.dueName(on: at(), calendar: cal), "Tomorrow")
        XCTAssertEqual(e.dueName(on: at(3), calendar: cal), "Since Wednesday")
        XCTAssertEqual(e.dueName(on: at(-20), calendar: cal), "23 December")
    }

    func testKeepingIt() throws {
        var all = LooseEnds([end("Pay the rent", due: "2026-12-22"), end("Call Tom", -100), end("Read a book", 0, tape)])
        all.plan(from: at(0, 8), minutes: 9 * 60, calendar: cal)
        XCTAssertEqual(try JSONDecoder().decode(LooseEnds.self, from: JSONEncoder().encode(all)), all)
        // the least there is of one in a file
        let kept = #"{"planned":[],"all":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","text":"Pay the rent","sentence":"I'll pay the rent.","said":800000000,"place":{"kind":"chat","id":"6F9619FF-8B86-D011-B42D-00C04FC964FE","title":"Flat"},"state":"done","told":["2026-12-28"]}]}"#
        let old = try JSONDecoder().decode(LooseEnds.self, from: Data(kept.utf8))
        XCTAssertEqual(old.all.map(\.state), [.done]); XCTAssertEqual(old.all.map(\.told), [["2026-12-28"]]); XCTAssertNil(old.all[0].due)
        all.tidy(now: at(), calendar: cal) { $0.kind != .recording }
        XCTAssertEqual(all.all.map(\.text), ["Pay the rent"])
        let gone = all.all[0]
        all.close(gone.id, at: at())
        all.restore(gone)
        XCTAssertEqual(all.open, [gone])
    }

    func testARoutinesMessageIsntTheirs() {
        let run = RoutineLog.message("Suggest an answer", given: "I'll bring the cake on Friday.", now: "Friday, 1 January 2027 at 08:00")
        let place = LooseEnd.Place(.chat, UUID(), title: "Mail")
        XCTAssertEqual(LooseReading.lines(in: [.user(run), .user("I'll call the bank tomorrow.")], place: place).map(\.text), ["I'll call the bank tomorrow."])
    }

    func testOnlyTheOwnersLinesOfARecordingCount() {
        typealias L = RecordingReading.Line
        let one = [L(start: 0, text: "I'll call"), L(start: 2, text: "the bank tomorrow.")]
        XCTAssertEqual(LooseReading.mine(one)?.map(\.text), ["I'll call the bank tomorrow."])
        XCTAssertTrue(LooseReading.isMine(one, at: 0))

        let two = [L(start: 0, text: "I'll send", who: "Me"), L(start: 2, text: "I'll book the room.", who: "Anna"), L(start: 4, text: "the list on Friday.", who: "Me"), L(start: 6, text: "Hm.")]
        XCTAssertEqual(LooseReading.mine(two)?.map(\.text), ["I'll send", "the list on Friday."])
        XCTAssertTrue(LooseReading.isMine(two, at: 0))
        XCTAssertFalse(LooseReading.isMine(two, at: 2))
        XCTAssertTrue(LooseReading.isMine(two, at: 4.5))
        XCTAssertFalse(LooseReading.isMine(two, at: 6))

        // told apart, but nobody said which one they are
        let unnamed = [L(start: 0, text: "I'll send the list.", who: "Speaker 1"), L(start: 2, text: "Good.", who: "Speaker 2")]
        XCTAssertNil(LooseReading.mine(unnamed))
        XCTAssertFalse(LooseReading.isMine(unnamed, at: 0))
        XCTAssertNotNil(LooseReading.mine([L(start: 0, text: "Ich rufe Tom an.", who: "Ich"), L(start: 2, text: "Gut.", who: "Tom")]))
    }
}
