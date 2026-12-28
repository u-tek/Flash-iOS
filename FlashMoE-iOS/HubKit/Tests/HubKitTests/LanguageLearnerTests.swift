import XCTest
@testable import HubKit

final class LanguageLearnerTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private func on(_ day: Double, _ h: Double = 10) -> Date { cal.date(from: DateComponents(year: 2026, month: 3, day: 1))!.addingTimeInterval((day - 1) * 86_400 + h * 3_600) }
    private let zh = LanguagePacks.pack("zh-Hans")!
    private let a = LanguageItem.word("天气"), b = LanguageItem.word("车站")

    private func learner(_ signs: [(Double, LanguageItem, LanguageSide, LanguageSign.What)]) -> LanguageLearner {
        var l = LanguageLearner("zh-Hans")
        for (d, i, s, w) in signs { l.take([LanguageSign(i, s, w)], at: on(d), calendar: cal) }
        return l
    }
    private func study(_ l: LanguageLearner? = nil, _ phone: Set<LanguageNeed> = [.voice, .microphone, .listener, .model, .finger], at: Date? = nil) -> LanguageStudy {
        LanguageStudy(zh, words: LanguageTextTests.some, learner: l, phone: phone, now: at ?? on(1))
    }

    // MARK: signs

    func testAnAnswerSaysMoreThanAGuess() {
        func weight(_ w: LanguageSign.What, slow: Bool = false) -> Double { var l = LanguageLearner("zh-Hans"); l.take([LanguageSign(a, .meaning, w, isSlow: slow)], at: on(1)); return l.mark(a)!.weight }
        XCTAssertGreaterThan(weight(.right(guess: 0.05)), weight(.right(guess: 0.25)), "coming up with it says more than picking it from four")
        XCTAssertGreaterThan(weight(.right(guess: 0.05)), weight(.right(guess: 0.05), slow: true), "hesitating says less")
        XCTAssertGreaterThan(weight(.used), weight(.readPast)); XCTAssertGreaterThan(weight(.readPast), 0)
        XCTAssertLessThan(weight(.wrong), weight(.helped)); XCTAssertLessThan(weight(.helped), 0); XCTAssertLessThan(weight(.lookedUp), -1.5); XCTAssertLessThan(weight(.misused), 0)
        XCTAssertGreaterThan(weight(.almost), 0); XCTAssertEqual(weight(.met), 0)
    }

    func testEachSideIsKnownByItself() {
        let l = learner([(1, a, .meaning, .right(guess: 0.05)), (1, a, .tone, .wrong)])
        let s = study(l)
        XCTAssertGreaterThan(s.known(a, .meaning, at: on(1)).chance, 0.6); XCTAssertLessThan(s.known(a, .tone, at: on(1)).chance, 0.2)
        XCTAssertGreaterThan(s.known(a, .meaning, at: on(1)).sure, 0.8); XCTAssertEqual(s.known(b, .meaning, at: on(1)).sure, 0, "never seen: only guessed from how common it is")
    }

    func testOldSignsFade() {
        let l = learner([(1, a, .meaning, .right(guess: 0.05))]), m = l.mark(a)!
        XCTAssertGreaterThan(m.left(on(2)), m.left(on(20))); XCTAssertLessThan(m.left(on(60)), 0.05)
        // what came right again and again over weeks holds for longer
        let long = learner([(1, a, .meaning, .met), (2, a, .meaning, .right(guess: 0.05)), (5, a, .meaning, .right(guess: 0.05)), (12, a, .meaning, .right(guess: 0.05)), (33, a, .meaning, .right(guess: 0.05))])
        XCTAssertGreaterThan(long.mark(a)!.left(on(93)), 1.5, "two months on it's still there"); XCTAssertLessThan(long.mark(a)!.left(on(400)), 0.3, "after a year nobody knows")
        // also what was wrong is forgiven
        XCTAssertGreaterThan(learner([(1, a, .meaning, .wrong)]).mark(a)!.left(on(60)), -0.2)
    }

    func testWhatWasMetComesBackLikeAMissedQuizQuestion() {
        var l = learner([(1, a, .meaning, .met)])
        XCTAssertEqual(l.mark(a)!.recall, Recall().answered(false, at: on(1), calendar: cal), "the same timetable the quizzes have")
        XCTAssertTrue(l.due(on(1, 23)).isEmpty); XCTAssertEqual(l.due(on(2)).map(\.item), [a])
        l.take([LanguageSign(a, .meaning, .right(guess: 0.25))], at: on(1, 11), calendar: cal)
        XCTAssertEqual(l.due(on(2)).count, 1, "practice on the same day changes nothing")
        l.take([LanguageSign(a, .meaning, .right(guess: 0.25))], at: on(2), calendar: cal)
        XCTAssertTrue(l.due(on(4)).isEmpty); XCTAssertEqual(l.due(on(5)).count, 1)
        // known without ever having been taught: nothing to bring back
        l.take([LanguageSign(b, .meaning, .right(guess: 0.25))], at: on(2), calendar: cal); XCTAssertTrue(l.due(on(300)).allSatisfy { $0.item == a })
        // used in a talk counts as remembered; looked up counts as forgotten
        l.take([LanguageSign(a, .meaning, .used)], at: on(5), calendar: cal); XCTAssertEqual(l.mark(a)!.recall.step, 2)
        l.take([LanguageSign(a, .meaning, .lookedUp)], at: on(6), calendar: cal); XCTAssertEqual(l.mark(a)!.recall.step, 0)
        l.take([LanguageSign(a, .meaning, .claimed(true))], at: on(6), calendar: cal); XCTAssertNil(l.mark(a)!.recall.due, "they said they know it")
        XCTAssertEqual(l.back(in: 0, from: on(6), calendar: cal), 0)
    }

    func testAnUnknownWordThatWasTappedIsntPutOnTheTimetable() {
        let l = learner([(1, b, .meaning, .lookedUp)])
        XCTAssertNil(l.mark(b)!.recall.due); XCTAssertEqual(l.mark(b)!.looked, 1); XCTAssertTrue(l.due(on(9)).isEmpty)
    }

    func testAResultWithHowLongItTook() {
        var l = LanguageLearner("zh-Hans")
        for d in 1...6 { l.take(LanguageResult("recall", .word("w\(d)"), .meaning, .right, seconds: 4, at: on(Double(d))), rank: d, calendar: cal) }
        XCTAssertEqual(l.pace["recall"]!, 4, accuracy: 0.01)
        l.take(LanguageResult("recall", a, .meaning, .right, seconds: 15, at: on(7)), calendar: cal); l.take(LanguageResult("recall", b, .meaning, .right, seconds: 4, at: on(7)), calendar: cal)
        XCTAssertLessThan(l.mark(a)!.weight, l.mark(b)!.weight, "a long hesitation")
        XCTAssertLessThan(l.pace["recall"]!, 6)
        l.take(LanguageResult("recall", a, .meaning, .wrong, said: "tired", want: "weather", at: on(8)), calendar: cal)
        XCTAssertEqual(l.slips.last?.said, "tired"); XCTAssertEqual(l.slips.last?.item, a)
        let before = l
        l.take(LanguageResult("recall", b, .meaning, .skipped, at: on(8)), calendar: cal); XCTAssertEqual(l, before, "skipping says nothing")
    }

    // MARK: texts and talks

    func testReadingATextMovesWhatIsKnown() {
        var s = study()
        s.read("今天天气很好。我和小明是车站。", looked: ["天气"], at: on(1), calendar: cal)
        XCTAssertEqual(s.learner.mark(a)?.looked, 1); XCTAssertLessThan(s.learner.mark(a)!.weight, 0)
        XCTAssertGreaterThan(s.learner.mark(.word("今天"))!.weight, 0); XCTAssertNil(s.learner.mark(.word("小明")), "a name says nothing"); XCTAssertNil(s.learner.mark(.word("好")), "not in the dictionary")
        let once = s.learner.mark(.word("今天"))!.weight
        s.read("今天天气很好。", at: on(1, 12), calendar: cal); XCTAssertLessThanOrEqual(s.learner.mark(.word("今天"))!.weight, once, "the same page again isn't twice as much")
        for d in 2...30 { s.read("今天", at: on(Double(d)), calendar: cal) }
        XCTAssertLessThanOrEqual(s.learner.mark(.word("今天"))!.weight, 2.3, "reading past it never makes it certain")
        var t = study(); t.read("今天天气很好", upTo: 2, at: on(1), calendar: cal)
        XCTAssertEqual(Set(t.learner.marks.keys), [.word("今天")], "only as far as they got")
    }

    func testWhatWasSaidInATalk() {
        var s = study()
        s.said("我不很长", better: "我过得很长", wasSpoken: true, at: on(1), calendar: cal)
        XCTAssertGreaterThan(s.learner.mark(.word("我"))!.weight, 1); XCTAssertGreaterThan(s.learner.mark(.word("我"), .sound)!.weight, 1)
        XCTAssertLessThan(s.learner.mark(.word("过"))!.weight, 0, "it belonged there and wasn't said"); XCTAssertNil(s.learner.mark(.word("不")), "said where it didn't belong: no sign")
    }

    func testALanguageWithoutAnyWordData() {
        let it = LanguagePacks.pack("Italian")!
        var s = LanguageStudy(it, phone: [.model, .voice], now: on(1))
        XCTAssertFalse(s.hasList); XCTAssertEqual(s.size, 0); XCTAssertEqual(s.possible.map(\.id), ["read", "talk"])
        XCTAssertFalse(s.fit("Il gatto dorme.").isMeasured)
        let text = "Il gatto dorme sul divano. La bambina guarda il gatto e ride perché il gatto sogna. Fuori piove ma in casa fa caldo."
        for d in 1...3 { s.read(text, looked: ["divano"], at: on(Double(d)), calendar: cal) }
        XCTAssertGreaterThan(s.known(.word("gatto"), at: on(3)).chance, 0.5, "read past again and again, hardly anything looked up"); XCTAssertLessThan(s.known(.word("divano"), at: on(3)).chance, 0.3)
        XCTAssertGreaterThan(s.size, 8)
        // what the translator said about a tapped word makes it something to learn
        s.change(at: on(3)) { $0.found(LanguageWord("divano", meanings: ["sofa"], source: .translator)) }
        XCTAssertTrue(s.there.contains(.model)); XCTAssertEqual(s.word(.word("divano"))?.meaning, "sofa")
        let again = LanguageStudy(it, learner: s.learner, phone: [.model, .voice], now: on(3))
        XCTAssertTrue(again.possible.map(\.id).contains("recall")); XCTAssertEqual(again.fresh([.word], 3, at: on(3)), [.word("divano")])
    }

    // MARK: how far they are

    func testTheLevelComesFromWords() {
        var l = LanguageLearner("xx")
        XCTAssertTrue(l.level(most: 11_000, at: on(1)).isNew, "nothing known about them: treated as new")
        l.take((1...40).map { LanguageSign(.word("w\($0 * 20)"), .meaning, .right(guess: 0.05), rank: $0 * 20) } + (1...20).map { LanguageSign(.word("w\($0 * 200 + 1500)"), .meaning, .wrong, rank: $0 * 200 + 1500) }, at: on(1), calendar: cal)
        let v = l.level(most: 11_000, at: on(1))
        XCTAssertGreaterThan(v.words, 700); XCTAssertLessThan(v.words, 2200); XCTAssertGreaterThan(v.known(100), 0.9); XCTAssertLessThan(v.known(6000), 0.2)
        XCTAssertLessThanOrEqual(v.from, v.words); XCTAssertGreaterThanOrEqual(v.to, v.words); XCTAssertEqual(v.seen, 60)
        XCTAssertTrue(v.line.hasSuffix("0 of the most common words"))
        XCTAssertEqual(l.level(most: 11_000, at: on(1)), v, "the same every time")
        // what was learned here counts word by word, and says nothing about others
        var n = LanguageLearner("xx")
        for d in [1.0, 2] { n.take((1...60).map { (i: Int) in LanguageSign(.word("w\(i)"), .meaning, d == 1 ? .met : .right(guess: 0.25), rank: i) }, at: on(d), calendar: cal) }
        let taught = n.level(most: 11_000, at: on(2))
        XCTAssertGreaterThan(taught.words, 50); XCTAssertLessThan(taught.words, 75); XCTAssertLessThan(taught.known(150), 0.2)
    }

    // MARK: notes

    func testNotesAreShortAndCanBeForgotten() {
        var l = LanguageLearner("zh-Hans")
        XCTAssertNotNil(l.note("Going to Taiwan in March", at: on(1))); XCTAssertNil(l.note("Going to Taiwan in March", at: on(1)), "it's there already")
        XCTAssertNil(l.note("a")); XCTAssertNil(l.note(String(repeating: "long ", count: 60))); XCTAssertNil(l.note("card number 4111 1111 1111 1111")); XCTAssertNil(l.note("my password is swordfish"))
        XCTAssertNotNil(l.note("Finds the third tone hard", at: on(2))); XCTAssertNotNil(l.note("Going to Taiwan in early March", at: on(3)))
        XCTAssertEqual(l.notes.map(\.text), ["Finds the third tone hard", "Going to Taiwan in early March"], "the newer takes the older one's place")
        XCTAssertEqual(l.forgetNotes(about: "Taiwan"), ["Going to Taiwan in early March"]); XCTAssertEqual(l.notes.count, 1)
        l.forget(note: l.notes[0].id); XCTAssertTrue(l.notes.isEmpty)
        for n in 0..<50 { l.note("Likes thing number\(n) quite\(n) much\(n)", at: on(4)) }
        XCTAssertEqual(l.notes.count, 30)
    }

    // MARK: the file

    func testTheFileSurvives() throws {
        var s = study(learner([(1, a, .meaning, .met), (2, a, .meaning, .right(guess: 0.25)), (2, a, .tone, .wrong), (2, .word("长", of: "zhǎng"), .meaning, .lookedUp)]))
        s.finish(LanguageStep("read", minutes: 5, about: "a bird"), seconds: 200, at: on(2), calendar: cal)
        s.change(at: on(2)) { $0.note("Likes tea", at: self.on(2)); $0.found(LanguageWord("茶馆", meanings: ["teahouse"], source: .model)); $0.without = ["write"] }
        let l = s.learner, d = try l.data()
        XCTAssertEqual(try LanguageLearner.read(d).marks.keys.map(\.id).sorted(), ["word|zhǎng|长", "word||天气"])
        let back = try LanguageLearner.read(d)
        XCTAssertEqual(back.due(on(9)), l.due(on(9))); XCTAssertEqual(back.notes, l.notes); XCTAssertEqual(back.found, l.found); XCTAssertEqual(back.topics.first?.title, "a bird"); XCTAssertEqual(back.without, ["write"])
        XCTAssertEqual(try back.data(), d, "the same bytes again")
        // from another version: things missing, things nobody here knows, one entry broken
        let old = #"{"language":"zh-Hans","someday":[1],"marks":{"word||天气":{"meaning":{"w":2.5,"t":1772359200},"smell":{"w":1,"t":1772359200}},"word||坏":{"meaning":"broken"},"nonsense":{}},"done":[{"activity":"read"},{"nothing":true}],"notes":[{"text":"Likes tea"}]}"#
        let o = try LanguageLearner.read(Data(old.utf8))
        XCTAssertEqual(o.marks.count, 1); XCTAssertEqual(o.mark(a)?.weight, 2.5); XCTAssertEqual(o.mark(a, "smell")?.weight, 1); XCTAssertEqual(o.done.count, 1); XCTAssertEqual(o.notes.count, 1)
        XCTAssertThrowsError(try LanguageLearner.read(Data("{}".utf8)))
    }

    func testItsFolder() throws {
        let f = LanguageFiles(FileManager.default.temporaryDirectory.appendingPathComponent("language-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: f.folder) }
        XCTAssertNil(try f.read("zh-Hans")); XCTAssertEqual(f.all, [])
        let l = learner([(1, a, .meaning, .met)])
        try f.write(l); try f.write(LanguageLearner("es"))
        XCTAssertEqual(try f.read("zh-Hans")?.marks.count, 1); XCTAssertEqual(f.all, ["es", "zh-Hans"])
        f.delete("es"); XCTAssertEqual(f.all, ["zh-Hans"])
        try Data("rubbish".utf8).write(to: f.file("zh-Hans"))
        XCTAssertNil(try f.read("zh-Hans")); XCTAssertTrue(FileManager.default.fileExists(atPath: f.file("zh-Hans").path + ".unreadable"), "put aside, not lost")
        XCTAssertEqual(LanguageFiles(f.folder).file("../../etc").lastPathComponent, "language-etc.json")
    }

    func testAFileThatCantBeReadNowOrIsFromALaterVersion() throws {
        let f = LanguageFiles(FileManager.default.temporaryDirectory.appendingPathComponent("language-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: f.folder) }
        // there, but it can't be opened now (a locked phone; here a folder in its place): not the same as none
        try FileManager.default.createDirectory(at: f.file("es"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try f.read("es")); XCTAssertTrue(FileManager.default.fileExists(atPath: f.file("es").path), "nothing was touched")
        // half of one is never taken for all of it
        let whole = try learner([(1, a, .meaning, .met), (1, b, .meaning, .met)]).data()
        for part in [0, 1, whole.count / 2, whole.count - 1] {
            try whole.prefix(part).write(to: f.file("zh-Hans"))
            XCTAssertNil(try f.read("zh-Hans")); XCTAssertEqual(try Data(contentsOf: f.file("zh-Hans").appendingPathExtension("unreadable")), whole.prefix(part)); XCTAssertFalse(FileManager.default.fileExists(atPath: f.file("zh-Hans").path))
        }
        // a later version kept more: that survives this one writing over it
        let later = Data(#"{"version":2,"language":"zh-Hans","marks":{"word||天气":{"meaning":{"w":2.5,"t":1772359200}}},"dreams":["one"]}"#.utf8)
        try later.write(to: f.file("zh-Hans"))
        let l = try XCTUnwrap(try f.read("zh-Hans"))
        XCTAssertEqual(l.marks.count, 1); try f.write(l)
        XCTAssertFalse(try String(contentsOf: f.file("zh-Hans"), encoding: .utf8).contains("dreams")); XCTAssertEqual(try Data(contentsOf: f.file("zh-Hans").appendingPathExtension("newer")), later)
        XCTAssertEqual(try f.read("zh-Hans"), l); XCTAssertEqual(f.all, ["zh-Hans"])
        f.delete("zh-Hans"); XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: f.folder.path), ["language-es.json"], "deleted is deleted")
    }

    func testIKnowThisOneIsntAskedTwice() {
        // from somebody who says so to made-up words as well
        var s = LanguageStart(LanguageStartTests.words, madeUp: LanguageStartTests.madeUp), l = LanguageLearner("zh-Hans")
        while s.ask != nil { s.answer(true) }
        l.take(s, at: on(1), calendar: cal)
        XCTAssertGreaterThan(l.fooled, 2)
        var t = LanguageStudy(zh, words: LanguageStartTests.words, learner: l, now: on(1)), shown: [LanguageItem] = []
        for _ in 0..<6 {
            let f = t.fresh([.word], 5, at: on(1))
            shown += f; t.take(f.map { LanguageResult("meet", $0, .meaning, .known, at: on(1)) }, calendar: cal)
        }
        XCTAssertEqual(Set(shown).count, shown.count)
        // unless it turns out they didn't
        guard let w = shown.first else { return XCTFail("nothing was new") }
        t.take([LanguageResult("recall", w, .meaning, .wrong, at: on(2))], calendar: cal); XCTAssertEqual(t.learner.due(on(3)).map(\.item), [w])
    }

    func testHowManyWordsWithoutAList() {
        var s = LanguageStudy(LanguagePacks.pack("sw")!, now: on(1))
        XCTAssertEqual(s.size, 0)
        s.change(at: on(1)) { l in l.take((0..<20).map { LanguageSign(.word("neno\($0)"), .meaning, $0 < 15 ? .right(guess: 0.05) : .wrong) }, at: self.on(1), calendar: self.cal) }
        XCTAssertEqual(s.size, 15, "as of the time that was given, not of the clock on the wall")
    }

    func testItsSizeAndTidying() throws {
        var l = LanguageLearner("zh-Hans")
        for n in 1...3000 {
            let i = LanguageItem.word("词\(n)")
            l.take([LanguageSign(i, .meaning, .met, rank: n), LanguageSign(i, .sound, .readPast, rank: n)], at: on(1), calendar: cal)
            l.take([LanguageSign(i, .meaning, .right(guess: 0.25), rank: n)], at: on(2), calendar: cal)
        }
        let kept = try l.data().count
        print("LEARNER 3,000 words with two sides: \(kept / 1024) KB")
        XCTAssertLessThan(kept, 700_000)
        l.tidy(on(200))
        XCTAssertEqual(l.marks.count, 3000, "what's to come back stays"); XCTAssertTrue(l.marks.values.allSatisfy { $0[.sound] == nil }, "what faded to nothing is let go")
    }
}
