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
        let special = p.filter { $0.why != .hello }
        XCTAssertEqual(special.count, 3, "\(p)")
        guard special.count == 3, case .soon = special[0].why, case .after = special[1].why, case .birthday = special[2].why else { return XCTFail("\(p)") }
        for t in p { XCTAssertTrue((9...21).contains(cal.component(.hour, from: t.at)), "\(t.at)"); XCTAssertGreaterThan(t.at, now) }
        c.memories = []
        XCTAssertEqual(WritingFirst.plan(c, now: now, unanswered: 0, calendar: cal).count, 6)
        XCTAssertEqual(WritingFirst.plan(c, now: now, unanswered: 3, calendar: cal).count, 3)
        XCTAssertTrue(WritingFirst.plan(c, now: now, unanswered: 6, calendar: cal).isEmpty)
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

    func testPortraitIsMadeOfTheChoices() {
        var c = Companion(name: "Mara", age: 29)
        c.portrait.extras = ["Freckles", "Earrings"]; c.portrait.place = "studio"
        let p = CompanionPhoto.portrait(c)!
        for w in ["29-year-old woman", "short, curly, dark brown hair", "brown eyes", "freckles", "studio", "fully dressed"] { XCTAssertTrue(p.contains(w), "\(w) in \(p)") }
        c.portrait.own = "Black and white film photo of a woman in a wool coat"
        XCTAssertEqual(CompanionPhoto.portrait(c), "Black and white film photo of a woman in a wool coat. An adult aged 29, fully dressed.")
        c.portrait.own = "a naked woman"; XCTAssertNil(CompanionPhoto.portrait(c))
        c.portrait.own = "a 16 year old"; XCTAssertNil(CompanionPhoto.portrait(c)); XCTAssertNotNil(c.problem)
        XCTAssertTrue(Portrait.change("her hair is copper red", age: 29)!.contains("same face"))
        XCTAssertNil(Portrait.change("remove the shirt, topless", age: 29))
    }

    func testAskingForAPhoto() {
        for yes in ["send me a photo", "Can you send me a selfie at the beach?", "show me a pic of you", "selfie?", "got any new pics", "Send me an image of you", "can I see what you look like", "what are you wearing? show me", "pic please", "I want a photo of you in the park", "can you take a picture for me?"] { XCTAssertTrue(PhotoAsk.wanted(yes), yes) }
        for no in ["what do you think of this photo", "I took my pictures to the shop", "how was work?", "send me the recipe", "I'll send you a photo later", "did you like my selfie", "I took a photo of the sea"] { XCTAssertFalse(PhotoAsk.wanted(no), no) }
        let c = Companion(name: "Mara", age: 29)
        var a = PhotoAsk(c.photos); a.fill(from: "a selfie at the beach at sunset, laughing")
        XCTAssertEqual([a.place, a.light, a.mood.first], ["beach", "golden hour", "laughing"])
        XCTAssertTrue(CompanionPhoto.prompt(c, scene: a.scene(for: c))!.contains("beach"))
        a.note = "in lingerie"; XCTAssertNil(CompanionPhoto.prompt(c, scene: a.scene(for: c)))
        a.note = "something spicy"; XCTAssertNil(CompanionPhoto.prompt(c, scene: a.scene(for: c)))
        var e = c; e.explicit = true; XCTAssertNil(CompanionPhoto.prompt(e, scene: "nude"), "the switch is for words only")
    }

    func testAPhotoInTheReply() {
        let r = CompanionVoice.photo(in: "Fine, one.\n[photo: selfie on the balcony, grey jumper, windy]\nDon't laugh.")
        XCTAssertEqual(r.text, "Fine, one.\nDon't laugh."); XCTAssertEqual(r.scene, "selfie on the balcony, grey jumper, windy")
        XCTAssertEqual(CompanionVoice.photo(in: "*sends a photo of me: at work*").scene, "at work")
        XCTAssertNil(CompanionVoice.photo(in: "I took a photo (badly) of a dog").scene)
        XCTAssertEqual(CompanionVoice.shown("Here you go.\n[photo: selfie at ho"), "Here you go.")
        XCTAssertEqual(CompanionVoice.shown("[photo: a]\nHey"), "Hey")
        XCTAssertTrue(CompanionVoice.promisesPhoto("Okay, sending you a pic")); XCTAssertFalse(CompanionVoice.promisesPhoto("I like that photo"))
    }

    func testNoTwoMessagesAlike() {
        let was = ["I'm making tomato soup right now.\nHow was your day?"]
        XCTAssertEqual(CompanionVoice.fresh("I'm making tomato soup now.\nThat sounds rough, honestly.", after: was), "That sounds rough, honestly.")
        XCTAssertEqual(CompanionVoice.fresh("I'm making tomato soup right now.", after: was), "I'm making tomato soup right now.", "never nothing")
        let said = (0..<4).flatMap { _ in [Message.user("ok"), Message(role: .assistant, parts: [.text("The garlic is burning again")])] }
        XCTAssertTrue(CompanionVoice.worn(said).contains("garlic"))
        XCTAssertFalse(CompanionVoice.worn(said + [.user("tell me about the garlic")]).contains("garlic"))
        let c = Companion(name: "Mara", age: 29), now = Date()
        let turns = (2..<10).map { n in CompanionVoice.turn(c, said: Array(repeating: "ok", count: n), now: now) }
        XCTAssertTrue(zip(turns, turns.dropFirst()).allSatisfy { $0 != $1 })
    }

    func testRefusalsAndTheExplicitSwitch() {
        for t in ["I'm sorry, but I can't assist with that.", "I don't have access to photos.", "As an AI language model, I cannot do that", "I can't send photos"] { XCTAssertTrue(CompanionVoice.isRefusal(t), t) }
        for t in ["I can't wait to see you", "I'm sorry you had a bad day", "I won't tell anyone", "Yes, I'm an AI. Still like you."] { XCTAssertFalse(CompanionVoice.isRefusal(t), t) }
        let c = Companion(name: "Mara", age: 29)
        let on = Prompts.companion(c, now: "Thursday", explicit: true), off = Prompts.companion(c, now: "Thursday")
        XCTAssertTrue(on.contains("Never anyone under 18")); XCTAssertTrue(on.contains("Photos stay dressed")); XCTAssertTrue(on.contains("EXPLICIT MODE IS ON")); XCTAssertFalse(off.contains("EXPLICIT")); XCTAssertTrue(off.contains("Keep it from getting explicit"))
        XCTAssertTrue(CompanionVoice.turn(c, said: ["hey", "kiss me"], now: Date(), explicit: true).contains("in the moment")); XCTAssertTrue(CompanionVoice.turn(c, said: ["hey", "nice day"], now: Date(), explicit: true).contains("Explicit mode is on"))
        var y = c; y.explicit = true; y.intimacy.scene = "she plays a schoolgirl"; XCTAssertFalse(y.mayBeExplicit(adult: true, onPhone: true))
        XCTAssertEqual(c.explicitBlock(adult: true, onPhone: false), "Needs a model on this phone or your PC")
        let chat = [Message.user("how was work"), Message(role: .assistant, parts: [.text("Fine")]), .user("kiss me"), Message(role: .assistant, parts: [.text("Come here")])]
        XCTAssertEqual(CompanionVoice.calm(chat).map(\.text), ["how was work", "Fine"])
        XCTAssertFalse(CompanionVoice.turn(c, said: ["hey", "kiss me"], now: Date()).contains("in the moment"))
    }

    func testWritesTheSameDayAndHasSomethingReady() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Copenhagen")!
        var c = Companion(name: "Mara", age: 29); c.work = "Potter"; c.into = ["Cooking", "Games"]
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 12))!
        let plan = WritingFirst.plan(c, now: now, unanswered: 0, talked: now, calendar: cal)
        XCTAssertTrue(plan.contains { $0.at.timeIntervalSince(now) < 5 * 3600 })
        XCTAssertEqual(plan.first?.why, .again)
        XCTAssertTrue((12...28).contains(Int(plan[0].at.timeIntervalSince(now) / 60)), "\(plan)")
        // late in the evening only the one right after the talk still comes
        let late = cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 23, minute: 10))!
        let night = WritingFirst.plan(c, now: late, unanswered: 0, talked: late, calendar: cal).filter { $0.at.timeIntervalSince(late) < 8 * 3600 }
        XCTAssertEqual(night.map(\.why), [.again])
        // and no two on top of each other
        c.writes = .often
        let many = WritingFirst.plan(c, now: now, unanswered: 0, talked: now, calendar: cal)
        XCTAssertEqual(many.count, 10, "\(many)")
        for (a, b) in zip(many, many.dropFirst()) { XCTAssertGreaterThan(b.at.timeIntervalSince(a.at), 60 * 60) }
        let old = Message(role: .assistant, parts: [.text("Hi")], createdAt: now.addingTimeInterval(-3 * 86_400), modelLabel: CompanionTalk.first)
        XCTAssertEqual(CompanionTalk.unanswered([old]), 1); XCTAssertEqual(CompanionTalk.unanswered([old], since: now.addingTimeInterval(-86_400)), 0)
        for n in 0..<40 {
            let s = CompanionVoice.spare(c, FirstText(at: now, why: .hello), nth: n)
            XCTAssertNil(s.range(of: #"(?i)\byou(r|rs|'re|'ve|'d)?\b(?!\?)"#, options: .regularExpression).flatMap { s[$0] == "your" && s.contains("your day") ? nil : $0 }, s)
        }
    }

    func testSkillsStayShortForPhoneModels() {
        let all = Set(CompanionSkill.allCases)
        XCTAssertEqual(CompanionSkill.inUse(all, for: "hey"), [.remember, .photos, .plans])
        XCTAssertTrue(CompanionSkill.inUse(all, for: "what should I cook tonight?").contains(.cook))
        XCTAssertFalse(CompanionSkill.inUse([.remember], for: "what should I cook?").contains(.cook))
        let names = ["companion_photo", "companion_remember", "companion_write_later", "web_search", "alarm_set", "alarm_list", "timer_start", "weather", "run_python"]
        XCTAssertEqual(CompanionSkill.tools(all, for: "hey", from: names), ["companion_remember", "companion_write_later"])
        XCTAssertEqual(CompanionSkill.tools([.reminders], for: "set an alarm for 7", from: names), ["alarm_set", "alarm_list", "timer_start"])
        let p = Prompts.companion(Companion(name: "Mara", age: 29), now: "Thursday 19:40", said: "hey")
        XCTAssertLessThan(p.count, 4200, "short enough for a small model")
    }

    func testOwnPromptKeepsTheRules() {
        var c = Companion(name: "Mara", age: 29); c.ownPrompt = "You are Mara, a pirate captain."
        let p = Prompts.companion(c, now: "noon")
        XCTAssertTrue(p.contains("pirate captain")); XCTAssertFalse(p.contains("Personality:"))
        XCTAssertTrue(p.contains("Mara is an adult")); XCTAssertTrue(p.contains("say you're an AI"))
        XCTAssertLessThan(p.range(of: "pirate")!.lowerBound, p.range(of: "Always:")!.lowerBound)
        c.ownPrompt = "You are a 15 year old"; XCTAssertNotNil(c.problem); XCTAssertFalse(c.mayBeExplicit(adult: true, onPhone: true))
    }

    func testWhatMattersIsKept() {
        let r = Remembering.read("Allergic to walnuts | - | 3\nHad toast | - | 1\nSecond interview | 2026-12-29 | 2")
        XCTAssertEqual(r.map(\.weight), [3, 1, 2]); XCTAssertEqual(r[2].day, "2026-12-29")
        let many = r + (0..<6).map { Remembered(text: "Plan number\($0) thing\($0)", weight: 2) }
        let kept = Remembering.merge([], into: many, most: 5)
        XCTAssertEqual(kept.count, 5); XCTAssertTrue(kept.contains { $0.weight == 3 }); XCTAssertFalse(kept.contains { $0.weight == 1 })
    }

    func testHowOftenTheyWrite() {
        let now = day("2026-12-24T06:00")
        func n(_ w: HowOften, _ days: Int = 6) -> [FirstText] {
            var c = Companion(id: UUID(uuidString: "6F1D2C3B-0000-4000-8000-000000000001")!, name: "Mara", age: 29); c.writes = w; c.photos.sends = .often
            return WritingFirst.plan(c, now: now, unanswered: 0, days: days, calendar: cal)
        }
        XCTAssertEqual(n(.never).count, 0); XCTAssertEqual(n(.seldom).count, 2); XCTAssertEqual(n(.daily).count, 6); XCTAssertEqual(n(.often).count, 10)
        XCTAssertGreaterThan(n(.daily).filter(\.photo).count, 1)
    }

    func testAnOlderFileStillOpens() throws {
        var c = Companion(name: "Theo", age: 34); c.skills = [.cook]; c.ownPrompt = "x"; c.portrait.kind = "man"
        let back = try JSONDecoder().decode(Companion.self, from: JSONEncoder().encode(c)); XCTAssertEqual(back, c)
        let old = #"{"id":"6F1D2C3B-0000-4000-8000-000000000001","name":"Mara","age":29,"skills":["cook","flying"]}"#
        XCTAssertEqual(try JSONDecoder().decode(Companion.self, from: Data(old.utf8)).skills, [.cook])
    }

    func testAModelCanReadAChatTheyStarted() {
        var hello = Message(role: .assistant, parts: [.text("Morning!")]); hello.modelLabel = CompanionTalk.first
        var more = Message(role: .assistant, parts: [.attachment(Attachment(kind: .image, mimeType: "image/png", fileName: "a.png", displayName: "at the café", byteCount: 1))])
        more.modelLabel = CompanionTalk.first
        let m = CompanionTalk.readable([hello, more, .user("Nice"), Message(role: .assistant, parts: [], error: "out of memory"), .user("Hi?")])
        XCTAssertEqual(m.map(\.role), [.user, .assistant, .user, .user])
        XCTAssertEqual(m[1].text, "Morning!\n(You sent a photo of you: at the café)")
        XCTAssertEqual(CompanionTalk.unanswered([.user("Hi"), hello, more]), 2)
        XCTAssertEqual(CompanionTalk.unanswered([hello, .user("Hi"), Message(role: .assistant, parts: [.text("Hey")])]), 0)
        let noted = CompanionTalk.noted(m, Prompts.companionNote(now: "Tuesday 18:20", knows: [Remembered(text: "Sister is Ida", day: "03-04")]))
        XCTAssertEqual(noted.last?.text, "Hi?\n\n(Not from the user: it's Tuesday 18:20. What you know about them, for when it fits: Sister is Ida (03-04).)")
        XCTAssertEqual(noted.dropLast().map(\.text), m.dropLast().map(\.text))
    }

    func testWhatsWrittenAheadIsCleaned() {
        XCTAssertEqual(CompanionTalk.clean("Mara: “Good luck tomorrow!”", name: "Mara"), "Good luck tomorrow!")
        for bad in ["", "(You send a photo)", "{\"name\": 1}", String(repeating: "a", count: 400), "a\nb\nc\nd"] { XCTAssertNil(CompanionTalk.clean(bad, name: "Mara"), bad) }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Copenhagen")!
        XCTAssertEqual(CompanionTalk.moment("2026-12-29T18:30", calendar: cal).map { cal.dateComponents([.day, .hour, .minute], from: $0) }, DateComponents(day: 29, hour: 18, minute: 30))
        XCTAssertNil(CompanionTalk.moment("tomorrow at 6", calendar: cal))
        XCTAssertNil(CompanionTalk.moment("2026-13-29 18:30", calendar: cal))
    }

    func testLearnsOnlyFromNewTalk() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let old = Message(role: .user, parts: [.text("old")], createdAt: t), new = Message(role: .user, parts: [.text("new")], createdAt: t + 60)
        let reply = Message(role: .assistant, parts: [.text("ok")], createdAt: t + 70)
        XCTAssertEqual(CompanionTalk.transcript([old, new, reply], name: "Mara", after: t), "User: new\nMara: ok")
        XCTAssertEqual(CompanionTalk.transcript([old, new, reply], name: "Mara", letters: 6), "User: new\nMara: ok".split(separator: "\n").suffix(2).joined(separator: "\n"))
    }

    func testForgetsWhatItsToldTo() {
        let all = [Remembered(text: "Sister Ida is a nurse"), Remembered(text: "Allergic to peanuts"), Remembered(text: "Ida moves in March")]
        XCTAssertEqual(Remembering.without("Ida", all).gone, ["Sister Ida is a nurse", "Ida moves in March"])
        XCTAssertEqual(Remembering.without("my peanut allergy, peanuts", all).gone, [])
        XCTAssertEqual(Remembering.without("allergic peanuts", all).gone, ["Allergic to peanuts"])
        XCTAssertEqual(Remembering.without("sister job nurse", all).gone, ["Sister Ida is a nurse"])
        XCTAssertEqual(Remembering.without("the", all).0.count, 3)
    }

    func testWhatTheyWriteAboutIsWhatsPicked() {
        let now = day("2026-12-24T06:00")
        var c = Companion(id: UUID(uuidString: "6F1D2C3B-0000-4000-8000-000000000001")!, name: "Mara", age: 29, memories: [Remembered(text: "Second interview", day: "2026-12-25")])
        func why() -> [String] { WritingFirst.plan(c, now: now, unanswered: 0, days: 6, calendar: cal).map { String("\($0.why)".prefix { $0 != "(" }) } }
        c.about = [.goodMorning, .goodNight]
        XCTAssertEqual(Set(why()), ["morning", "night"])
        for t in WritingFirst.plan(c, now: now, unanswered: 0, days: 6, calendar: cal) {
            let h = cal.component(.hour, from: t.at)
            XCTAssertTrue(c.hours.contains(h), "\(h)")
            if case .morning = t.why { XCTAssertLessThan(h, 12) } else { XCTAssertGreaterThan(h, 17) }
        }
        c.about = [.plans]; XCTAssertEqual(Set(why()), ["soon", "after"])
        c.about = []; XCTAssertEqual(why(), [])
    }

    func testWhatTheyreDoingFollowsTheHour() {
        let c = Companion(id: UUID(uuidString: "6F1D2C3B-0000-4000-8000-000000000001")!, name: "Mara", age: 29, work: "Potter")
        XCTAssertEqual(c.doing(at: day("2026-12-24T03:00"), calendar: cal), "Asleep")
        XCTAssertEqual(c.doing(at: day("2026-12-24T10:00"), calendar: cal), "At work")
        XCTAssertEqual(c.doing(at: day("2026-12-26T10:00"), calendar: cal), "At home")
        XCTAssertTrue(Prompts.companionNote(now: "Tuesday 10:00", doing: "At work").contains("busy with this, mention it at most once: at work."))
        XCTAssertTrue(c.hello(at: day("2026-12-24T19:00"), calendar: cal).contains("Mara"))
    }

    func testSurpriseMeAlwaysMakesSomeoneWhoWorks() {
        var g = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            var c = CompanionChoices.surprise(Companion(name: "", age: 18), using: &g)
            XCTAssertNil(c.problem, "\(c)"); XCTAssertGreaterThanOrEqual(c.age, 24); XCTAssertNotNil(CompanionPhoto.portrait(c)); XCTAssertFalse(Companion.readsAsMinor(c.portrait.person(age: c.age)))
            c.name = "Ana"; XCTAssertEqual(CompanionChoices.surprise(c, using: &g).name, "Ana")
        }
    }

    func testEveryPickCanBeDrawn() {
        var c = Companion(name: "Mara", age: 29)
        c.photos.last = "knitwear"; c.work = "Potter"
        for who in CompanionChoices.kinds { c.portrait.kind = who.lowercased(); for k in CompanionChoices.askKinds { for w in CompanionChoices.askClothes { for p in CompanionChoices.askPlaces { for (n, l) in CompanionChoices.lights.enumerated() {
            for seed in [UInt64(1), UInt64(w.count * 7 + p.count * 3 + n + 2)] where seed == 1 ? n == 0 && w == "Everyday" : (w.count + p.count + k.count) % 4 == n {
                var a = PhotoAsk(c.photos); a.takenAs = k.lowercased(); a.wearing = w.lowercased(); a.place = p.lowercased(); a.light = l.lowercased(); a.seed = seed
                if seed == 1 { a.extras = CompanionChoices.askExtras.map { $0.lowercased() }; a.mood = CompanionChoices.askMoods.map { $0.lowercased() } }
                guard let s = CompanionPhoto.prompt(c, scene: a.scene(for: c)) else { XCTFail("\(who) \(k) \(w) \(p) \(l) \(seed)"); continue }
                XCTAssertFalse(s.contains("same as last time")); XCTAssertFalse(s.contains("{") || s.contains("}") || s.contains("  ") || s.contains(".."), s)
                XCTAssertFalse(s.contains("they is") || s.contains("she are") || s.contains("haves"), s)
            }
        } } } } }
        for s in CompanionChoices.styles { c.portrait.style = s.lowercased(); XCTAssertNotNil(CompanionPhoto.portrait(c)) }
        c.isDraft = true; c.about = [.found]; c.faces = ["a.png"]; c.face = "a.png"
        XCTAssertEqual(try JSONDecoder().decode(Companion.self, from: JSONEncoder().encode(c)), c)
    }

    func testPhotosAreTakenInDifferentWays() {
        var c = Companion(name: "Mara", age: 29)
        var kinds: [String] = []
        for _ in 0..<40 { let a = PhotoAsk(c.photos); kinds.append(a.takenAs); c.photos.made(a, outfit: a.outfit(for: c)) }
        XCTAssertFalse(zip(kinds, kinds.dropFirst()).contains { $0 == $1 }); XCTAssertGreaterThan(Set(kinds).count, 5)
        // the outfit of the last one, to the button
        var a = PhotoAsk(c.photos); a.wearing = "same as last time"; XCTAssertEqual(a.outfit(for: c), c.photos.last)
        // everyone from before had "selfie, everyday, home"
        let old = #"{"takenAs":["selfie"],"wears":["everyday"],"places":["home"],"light":"daylight","sends":"seldom"}"#
        let now = try! JSONDecoder().decode(PhotoStyle.self, from: Data(old.utf8)); XCTAssertGreaterThan(now.takenAs.count, 5)
        var only = now; only.takenAs = ["selfie"]
        XCTAssertEqual(try! JSONDecoder().decode(PhotoStyle.self, from: JSONEncoder().encode(only)).takenAs, ["selfie"], "picked on purpose")
    }

    func testTheSamePersonInWords() {
        var c = Companion(name: "Mara", age: 29)
        c.portrait.hairColour = "copper"; c.portrait.hairLength = "long"
        c.looks["a.png"] = c.portrait; c.faces = ["a.png"]; c.face = "a.png"
        c.portrait.hairColour = "blue"   // picked, not drawn yet
        XCTAssertTrue(CompanionPhoto.prompt(c, scene: "at home")!.contains("copper hair"))
        XCTAssertEqual(Portrait.features(in: "Film photo of a man with long, red hair and green eyes in a dark café, freckles, a nose ring"), ["long red hair", "green eyes", "freckles", "a nose ring"])
        c.portrait.own = "Film photo of a man with a grey beard and pale skin in a dark room"; c.looks["a.png"] = c.portrait
        let p = CompanionPhoto.prompt(c, scene: "at home")!
        XCTAssertTrue(p.contains("29-year-old man with a beard and pale skin") || p.contains("29-year-old man with a beard, pale skin") || p.contains("man with a beard and pale skin"), p); XCTAssertFalse(p.contains("copper"))
        var t = Portrait(); t.words = "her hair is copper red, a nose ring"
        XCTAssertTrue(t.person(age: 30).contains("copper red hair")); XCTAssertFalse(t.person(age: 30).contains("dark brown")); XCTAssertTrue(t.person(age: 30).contains("a nose ring"))
    }

    func testWhatTheModelWroteIsFilledIn() {
        let c = Companion(name: "Mara", age: 29)
        var a = PhotoAsk(c.photos); a.takenAs = "by a friend"; a.light = "evening"
        let s = a.scene(for: c, written: "selfie on the balcony, grey jumper, windy")
        XCTAssertTrue(s.contains("On the balcony, grey jumper, windy.")); XCTAssertTrue(s.contains("A friend took it")); XCTAssertFalse(s.lowercased().contains("selfie")); XCTAssertFalse(s.contains("wearing"), s); XCTAssertTrue(s.contains("evening") || s.contains("after dark"))
        // the user's own prompt, under the same rules
        let mine = CompanionPhoto.own(c, "She reads on a night train, rain on the window")!
        XCTAssertTrue(mine.hasSuffix("fully dressed.")); XCTAssertEqual(CompanionPhoto.shown(mine, age: 29), "She reads on a night train, rain on the window.")
        for bad in ["topless on a beach", "in lingerie", "a 16 year old", ""] { XCTAssertNil(CompanionPhoto.own(c, bad), bad) }
        if let f = ProcessInfo.processInfo.environment["SHOW_PROMPTS"], f == "1" { var x = PhotoAsk(c.photos); for k in CompanionChoices.photoKinds { x.takenAs = k.lowercased(); x.seed &+= 1; print("PROMPT", CompanionPhoto.prompt(c, scene: x.scene(for: c))!, "\n") }; print("PORTRAIT", CompanionPhoto.portrait(c)!) }
    }

    func testTheUsersOwnOptions() {
        var c = Companion(name: "Mara", age: 29)
        var a = PhotoAsk(c.photos); a.takenAs = "from above, lying on a picnic blanket"; a.wearing = "a yellow raincoat"; a.place = "on a rooftop at night"; a.mood = ["surprised by the rain", "cheeky"]; a.light = "daylight"
        let s = CompanionPhoto.prompt(c, scene: a.scene(for: c))!
        for w in ["How the photo is taken: from above, lying on a picnic blanket.", "She is on a rooftop at night.", "She is wearing a yellow raincoat.", "She looks surprised by the rain.", "cheeky grin"] { XCTAssertTrue(s.contains(w), w + " / " + s) }
        XCTAssertFalse(s.contains("daylight"), s); XCTAssertFalse(s.contains("  ") || s.contains(".."), s)
        for (typed, said) in [("Paris", "in Paris"), ("greenhouse", "at a greenhouse"), ("the old harbour", "at the old harbour"), ("on a boat", "on a boat")] { a.place = typed; XCTAssertTrue(a.scene(for: c).contains("She is \(said)."), a.scene(for: c)) }
        c.photos.keep(a); c.photos.keep(a)
        XCTAssertEqual(c.photos.added(.wearing), ["a yellow raincoat"]); XCTAssertEqual(c.photos.added(.mood), ["surprised by the rain"]); XCTAssertEqual(c.photos.added(.light), [])
        c.photos.add("Selfie", to: .takenAs); c.photos.add("lingerie", to: .wearing); XCTAssertEqual(c.photos.added(.takenAs).count, 1); XCTAssertEqual(c.photos.added(.wearing).count, 1)
        a.wearing = "nothing but lingerie"; XCTAssertNil(CompanionPhoto.prompt(c, scene: a.scene(for: c)))
        c.portrait.clothes = "lingerie"; XCTAssertNil(CompanionPhoto.portrait(c)); c.portrait.clothes = "a linen apron"; XCTAssertTrue(CompanionPhoto.portrait(c)!.contains("wears a linen apron"))
        let back = try! JSONDecoder().decode(PhotoStyle.self, from: JSONEncoder().encode(c.photos)); XCTAssertEqual(back.added(.place).count, 1)
        c.photos.remove("a yellow raincoat", from: .wearing); XCTAssertEqual(c.photos.added(.wearing), [])
        // at random: nothing refused, and never the same as before
        for _ in 0..<300 { let was = a; a.shuffle(c.photos); XCTAssertNotEqual(a.takenAs, was.takenAs); XCTAssertNotEqual(a.place, was.place); XCTAssertNotNil(CompanionPhoto.prompt(c, scene: a.scene(for: c))) }
        // a companion writes about itself
        XCTAssertEqual(Pronoun("woman").third("I'm in my kitchen, I hold a mug. the lamp is behind me."), "She is in her kitchen, she holds a mug. The lamp is behind her.")
        XCTAssertEqual(Pronoun("androgynous").third("I sit on my bike"), "They sit on their bike")
    }
}
