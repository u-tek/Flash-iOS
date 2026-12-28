import XCTest
@testable import HubKit

final class FindingTests: XCTestCase {
    // MARK: A stand-in for the phone's own model

    /// One direction per subject. Like the real ones, all its vectors lie close together.
    private static let subjects: [[String]] = [
        ["heating", "boiler", "radiator", "plumber", "warm", "valve"],
        ["train", "railway", "station", "ticket", "platform"],
        ["dog", "puppy", "vet", "leash", "bark"],
        ["bread", "dough", "oven", "bake", "flour"],
        ["invoice", "payment", "bank", "tax", "refund"],
    ]
    private static let size = 24
    private func vector(_ text: String) -> [Float]? {
        let words = Finding.words(text)
        guard !words.isEmpty else { return nil }
        var v = [Float](repeating: 1, count: Self.size)
        for w in words {
            for (i, s) in Self.subjects.enumerated() where s.contains(where: { BookNotes.stem($0) == w }) { v[i] += 1.5 }
            // every word pulls a little somewhere
            let h = Int(Finding.hash(w))
            v[Self.subjects.count + h % (Self.size - Self.subjects.count)] += 0.12
        }
        return v
    }
    private func index(_ things: [(id: String, text: String)], dated: [String: Date] = [:]) -> FindIndex {
        var x = FindIndex(maker: "stand-in", dimension: Self.size)
        _ = x.putOrdinary(Finding.ordinary.map(vector))
        for t in things { _ = x.put(worked(t.id, [.init("m", t.text)], date: dated[t.id] ?? .distantPast)) }
        return x
    }
    private func worked(_ id: String, _ parts: [FindIndex.Part], name: String = "", date: Date = .distantPast, before: FindIndex.Source? = nil) -> FindIndex.Source {
        var s = FindIndex.source(id, stamp: Finding.mark(parts.map(\.text).joined()), date: date, name: name, parts: parts, before: before)
        for i in s.open {
            let p = parts.first { $0.spot == s.rows[i].spot }!
            FindIndex.set(Finding.text(s.rows[i].place, of: p.text).flatMap(vector), in: &s.rows[i])
        }
        return s
    }

    // MARK: Passages

    private func pieces(_ t: String) -> [String] { Finding.passages(t).compactMap { Finding.text($0, of: t) } }

    func testAShortTextIsOnePassage() {
        XCTAssertEqual(pieces("  Hello there, Zoë.\n"), ["Hello there, Zoë."])
        XCTAssertEqual(pieces(""), [])
        XCTAssertEqual(pieces(" \n\n "), [])
    }

    func testPassagesEndWhereSentencesDo() {
        let sentence = "The quick brown fox jumps over the lazy dog near the old stone bridge. "   // 14 words
        let all = pieces(String(repeating: sentence, count: 20))
        XCTAssertEqual(all.count, 4)
        for p in all {
            XCTAssertTrue(p.hasPrefix("The quick") && p.hasSuffix("bridge."), p)
            XCTAssertLessThanOrEqual(p.split(separator: " ").count, 135)
        }
    }

    func testParagraphsStayTogether() {
        let one = String(repeating: "word ", count: 60), two = String(repeating: "other ", count: 60)
        let all = pieces(one + "\n\n" + two)
        XCTAssertEqual(all.count, 2)
        XCTAssertFalse(all[0].contains("other"))
    }

    func testATextWithoutAnEndIsCut() {
        let all = pieces(String(repeating: "word ", count: 500))
        XCTAssertEqual(all.map { $0.split(separator: " ").count }.max(), 120)
        XCTAssertEqual(all.reduce(0) { $0 + $1.split(separator: " ").count }, 500)
    }

    func testTheLastFewWordsGoWithTheOnesBefore() {
        let all = pieces(String(repeating: "word ", count: 80) + "end.\n\nBye now.")
        XCTAssertEqual(all.count, 1)
        XCTAssertTrue(all[0].hasSuffix("Bye now."))
    }

    func testJapaneseIsCutAtItsSentences() {
        let t = String(repeating: "今日は天気がいいので公園へ散歩に行きました。", count: 30)
        let all = pieces(t)
        XCTAssertGreaterThan(all.count, 2)
        XCTAssertTrue(all.allSatisfy { $0.hasSuffix("。") })
        XCTAssertEqual(all.joined(), t)
    }

    func testNothingIsLost() {
        let t = "“Is it?” he said. Yes!\nDon't know… Then:\n- one\n- two é ü 😀 done"
        XCTAssertEqual(pieces(t).joined(separator: " ").split(whereSeparator: \.isWhitespace), t.split(whereSeparator: \.isWhitespace))
    }

    func testAPlaceThatIsGoneGivesNothing() {
        XCTAssertNil(Finding.text(.init(start: 4, length: 20), of: "short"))
        XCTAssertNil(Finding.text(.init(start: 40, length: 2), of: "short"))
    }

    // MARK: Words

    func testWordsAreComparedWithoutEndingsAndAccents() {
        XCTAssertEqual(Finding.words("Cafés"), Finding.words("cafe"))
        XCTAssertEqual(Finding.words("Changing"), Finding.words("changes"))
        XCTAssertEqual(Finding.words("Nr. 4711-B"), ["nr", "4711", "b"])
        XCTAssertEqual(Finding.words("東京駅"), ["東京", "京駅"])
    }

    func testOnlyWhatTellsSomethingIsSearched() {
        XCTAssertEqual(Finding.telling("Where did we talk about the boiler?"), Finding.words("boiler"))
        XCTAssertEqual(Finding.telling("wo haben wir über die Heizung gesprochen").prefix(1), Finding.words("Heizung").prefix(1))
        // nothing else to go by
        XCTAssertEqual(Finding.telling("what is it"), Finding.words("what is it"))
        XCTAssertTrue(Finding.telling("flight 7").contains("7"))
    }

    func testMarkdownIsNotShown() {
        XCTAssertEqual(Finding.plain("## Plan\n- **Buy** the [tickets](https://example.com/a) for `Rome`\n> soon"), "Plan Buy the tickets for Rome soon")
        XCTAssertEqual(Finding.plain("state-of-the-art #1"), "state-of-the-art #1")
    }

    // MARK: What's shown

    func testTheLineShowsTheSentenceWithTheWords() {
        let t = "We talked for a while. The plumber comes on Tuesday to replace the valve. Then we had lunch."
        XCTAssertEqual(Finding.snippet(t, "valve plumber"), "The plumber comes on Tuesday to replace the valve.")
        XCTAssertTrue(Finding.snippet(t, "comes on Tuesday").contains("comes on Tuesday"))
        XCTAssertTrue(Finding.snippet(t, "railway").hasPrefix("We talked"))
        let long = String(repeating: "and so it went on ", count: 20) + "until the valve broke"
        XCTAssertTrue(Finding.snippet(long, "broken valve pipe").contains("valve"), Finding.snippet(long, "broken valve pipe"))
    }

    func testTheWordsAreMarked() {
        let s = "The plumbers replaced a Valve."
        XCTAssertEqual(Finding.marks(in: s, "valve the plumber").map { String(s[$0]) }, ["plumbers", "Valve"])
        XCTAssertEqual(Finding.marks(in: s, "replaced a").map { String(s[$0]) }, ["replaced a"])
        XCTAssertEqual(Finding.marks(in: s, "train").count, 0)
    }

    func testTheBestLineOfMany() {
        XCTAssertEqual(Finding.best(["one", "the valve", "the plumber and the valve"], for: "plumber valve"), 2)
        XCTAssertNil(Finding.best(["one", "two"], for: "plumber"))
        XCTAssertTrue(Finding.has("boiler manual", in: "Manual.pdf", "the boilers"))
        XCTAssertFalse(Finding.has("boiler manual", in: "Manual.pdf"))
    }

    func testWhatIsTooNewForAnIndexIsFoundByAllItsWords() {
        let long = String(repeating: "Nothing much happened and the afternoon went by as every other one did here. ", count: 14)
        let texts = ["The plumber called.", "A valve was started on.", long + "The plumbers brought the valve. " + long, "The plumber and the valve."]
        let hit = Finding.first(texts, with: "when was it that the plumber brought a valve?")
        XCTAssertEqual(hit?.index, 2)
        XCTAssertTrue(hit?.passage.contains("brought the valve") ?? false)
        XCTAssertLessThan(hit?.passage.count ?? .max, 1200)
        // whole words: "start" isn't "art"
        XCTAssertNil(Finding.first(texts, with: "art valve"))
        XCTAssertNil(Finding.first(texts, with: "railway"))
        XCTAssertNil(Finding.first([], with: "valve"))
    }

    // MARK: Finding

    private let things: [(id: String, text: String)] = [
        ("heat", "The radiator in the hall stays cold. The plumber will replace a valve next week."),
        ("rail", "We take the train from the central station, platform four, with a day ticket."),
        ("pup", "The puppy pulls on the leash and has to see the vet about her ear."),
        ("loaf", "Let the dough rest, then put it in a hot oven until it smells of bread."),
        ("bill", "Invoice 4711 was sent twice, the bank promised a refund."),
    ]

    func testFoundByWhatItMeans() {
        let x = index(things), hits = x.search("boiler heating", vector: vector("boiler heating"))
        XCTAssertEqual(hits.map(\.id), ["heat"])
        XCTAssertFalse(hits[0].hasWords)
    }

    func testAboutNothingThatIsThere() {
        XCTAssertEqual(index(things).search("saxophone lessons", vector: vector("saxophone lessons")), [])
    }

    func testOneThingAloneIsNotAMatchForEverything() {
        let x = index([things[2]])
        XCTAssertEqual(x.search("railway ticket", vector: vector("railway ticket")), [])
        XCTAssertEqual(x.search("dog bark", vector: vector("dog bark")).map(\.id), ["pup"])
    }

    func testANumberOrANameThatIsThereComesFirst() {
        let more = things + [("name", "Yesterday Marguerite brought the keys back."), ("pay", "The tax payment and the refund went through the bank."),
                             ("pay2", "A payment to the bank for the tax invoice and one more invoice.")]
        let x = index(more)
        XCTAssertEqual(x.search("payment 4711 bank refund tax", vector: vector("payment 4711 bank refund tax")).first?.id, "bill")
        let named = x.search("Marguerite tax payment", vector: vector("Marguerite tax payment"))
        XCTAssertTrue(named.map(\.id).contains("name") && named.map(\.id).contains("pay"), "\(named.map(\.id))")
        XCTAssertEqual(x.search("marguerite", vector: vector("bank payment tax")).first?.id, "name")
        XCTAssertTrue(x.search("marguerite", vector: nil)[0].hasAll)
    }

    func testTheNameOfAThingCounts() {
        var x = index(things)
        _ = x.put(worked("trip", [.init("1", "Bring good shoes and a map of the old town.")], name: "Lisbon"))
        XCTAssertEqual(x.search("shoes for lisbon", vector: nil).map(\.id), ["trip"])
        XCTAssertTrue(x.search("shoes for lisbon", vector: nil)[0].hasAll)
    }

    func testWithoutAModelTheWordsStillWork() {
        var x = FindIndex(maker: "", dimension: 0)
        for t in things { _ = x.put(FindIndex.source(t.id, stamp: 1, date: .distantPast, name: "", parts: [.init("m", t.text)])) }
        XCTAssertFalse(x.needsOrdinary)
        XCTAssertEqual(x.search("the puppies leash", vector: nil).map(\.id), ["pup"])
    }

    func testTheNewestFirstWhenBothFitAsWell() {
        let same = "The puppy has to see the vet."
        let x = index([("old", same), ("new", same)], dated: ["old": Date(timeIntervalSince1970: 1), "new": Date(timeIntervalSince1970: 2)])
        XCTAssertEqual(x.search("puppy vet", vector: vector("puppy vet")).map(\.id), ["new", "old"])
    }

    func testOnlyAmongWhatIsAllowed() {
        let x = index(things)
        XCTAssertEqual(x.search("dough oven", vector: vector("dough oven"), among: { $0 != "loaf" }), [])
    }

    func testTheBestPassageOfALongText() {
        let filler = String(repeating: "Nothing much happened and the afternoon went by as every other one did here. ", count: 14)
        var x = index(things)
        _ = x.put(worked("diary", [.init("1", filler), .init("2", "The boiler broke, the heating is off and the plumber is ill."), .init("3", filler)]))
        let hit = x.search("no warm radiator", vector: vector("no warm radiator")).first { $0.id == "diary" }
        XCTAssertEqual(hit?.row.spot, "2")
    }

    func testRanksShareAPlace() {
        XCTAssertEqual(FindIndex.ranks([0.5, nil, 0.9, 0.5]), [2, nil, 1, 2])
    }

    // MARK: What's kept

    func testAVectorInOneByteANumberStaysCloseToItself() {
        var g = SystemRandomNumberGenerator()
        for _ in 0..<20 {
            let v = (0..<512).map { _ in Float.random(in: -1...1, using: &g) }, s = FindIndex.small(v)
            let a = v.reduce(0) { $0 + $1 * $1 }.squareRoot(), b = s.reduce(Float(0)) { $0 + Float($1) * Float($1) }.squareRoot()
            let dot = zip(v, s).reduce(Float(0)) { $0 + $1.0 * Float($1.1) }
            XCTAssertGreaterThan(dot / (a * b), 0.999)
        }
        XCTAssertEqual(FindIndex.small([0, 0]), [])
        XCTAssertEqual(FindIndex.small([.infinity, 0]), [])
    }

    func testOnlyWhatIsNewIsWorkedOutAgain() {
        let was = worked("c", [.init("m1", things[0].text), .init("m2", things[1].text)])
        XCTAssertEqual(was.open, [])
        let now = FindIndex.source("c", stamp: 2, date: .distantPast, name: "", parts: [.init("m1", things[0].text), .init("m2", things[1].text), .init("m3", things[2].text)], before: was)
        XCTAssertEqual(now.open, [2])
        XCTAssertEqual(now.rows[1].vector, was.rows[1].vector)
        // the same words in another place
        let moved = FindIndex.source("c", stamp: 3, date: .distantPast, name: "", parts: [.init("m9", things[1].text)], before: was)
        XCTAssertEqual(moved.open, [])
        XCTAssertEqual(moved.rows[0].spot, "m9")
    }

    func testABookIsKeptUpToAPoint() {
        let page = String(repeating: "word ", count: 100)
        let s = FindIndex.source("b", stamp: 1, date: .distantPast, name: "", parts: (1...50).map { .init("\($0)", page) }, most: 20)
        XCTAssertEqual(s.rows.count, 20)
    }

    func testARecordingIsFoundAtItsSecond() {
        let lines = (0..<40).map { RecordingReading.Line(start: Double($0) * 6.5, text: $0 == 30 ? "The boiler needs a new valve." : "We went on about the plans for the summer party.") }
        let parts = FindIndex.parts(of: lines)
        XCTAssertGreaterThan(parts.count, 3)
        XCTAssertEqual(parts[0].spot, "0.0")
        XCTAssertEqual(parts.map(\.text).joined(separator: " "), lines.map(\.text).joined(separator: " "))
        var x = index([])
        _ = x.put(worked("r", parts))
        let at = x.search("boiler valve", vector: vector("boiler valve")).first.flatMap { Double($0.row.spot) } ?? -1
        XCTAssertLessThanOrEqual(at, 30 * 6.5)
        XCTAssertGreaterThan(at, 18 * 6.5)
        XCTAssertEqual(FindIndex.parts(of: []).count, 0)
        XCTAssertEqual(FindIndex.parts(of: [.init(start: 3, text: String(repeating: "word ", count: 300))]).count, 1)
    }

    // MARK: The file

    func testItComesBackFromItsFile() {
        var x = index(things)
        let data = x.whole(), back = FindIndex(data)
        XCTAssertEqual(back?.sources, x.sources)
        XCTAssertEqual(back?.isCut, false)
        XCTAssertEqual(back?.maker, "stand-in")
        XCTAssertEqual(back?.dimension, Self.size)
        XCTAssertEqual(back?.passages, 5)
        XCTAssertEqual(back?.search("boiler heating", vector: vector("boiler heating")).map(\.id), ["heat"])
        XCTAssertFalse(data.range(of: Data("radiator".utf8)) != nil)
        XCTAssertNil(FindIndex(Data("something else".utf8)))
        XCTAssertNil(FindIndex(Data()))
    }

    func testWhatIsAddedAtTheEndCounts() {
        var x = index(things), file = x.whole()
        file.append(x.put(worked("pup", [.init("m", "The puppy has a new collar and hates it.")])))
        file.append(x.remove(["rail", "nothing"]))
        file.append(x.put(worked("cat", [.init("m", "A cat came in through the window last night.")])))
        let back = FindIndex(file)
        XCTAssertEqual(back?.sources, x.sources)
        XCTAssertEqual(back?.ids, ["heat", "pup", "loaf", "bill", "cat"])
    }

    func testARecordCutOffIsLeftOut() {
        var x = index(things)
        let file = x.whole(), more = x.put(worked("cat", [.init("m", "A cat came in through the window last night.")]))
        for cut in [1, 7, 9, more.count / 2, more.count - 1] {
            var back = FindIndex(file + more.prefix(cut))
            XCTAssertEqual(back?.ids.count, 5, "\(cut)")
            XCTAssertEqual(back?.isCut, true, "\(cut)")
            _ = back?.whole()
            XCTAssertEqual(back?.isCut, false)
        }
        // damage inside a record ends it there
        var bad = file + more
        bad[file.count + 20] ^= 0xFF
        XCTAssertEqual(FindIndex(bad)?.ids.count, 5)
    }

    func testAnotherModelStartsAnew() {
        var x = index(things)
        x.change(maker: "other", dimension: 3)
        XCTAssertTrue(x.needsOrdinary)
        XCTAssertEqual(x["pup"]?.open, [0])
        XCTAssertEqual(x.search("puppy leash", vector: nil).map(\.id), ["pup"])
        // and a vector of the wrong size never gets in
        _ = x.put(worked("cat", [.init("m", "A cat came in through the window.")]))
        XCTAssertEqual(x["cat"]?.open, [0])
        XCTAssertEqual(FindIndex(x.whole())?.sources, x.sources)
    }

    func testAFileFullOfOldThingsIsWrittenAnew() {
        var x = index(things)
        XCTAssertFalse(x.isWasteful)
        let long = String(repeating: things[0].text + " ", count: 60)
        for i in 0..<100 { _ = x.put(worked("c", [.init("m", long + "\(i)")])) }
        XCTAssertTrue(x.isWasteful)
        _ = x.whole()
        XCTAssertFalse(x.isWasteful)
    }

    func testManyThingsAreSearchedQuickly() {
        var x = FindIndex(maker: "stand-in", dimension: Self.size)
        _ = x.putOrdinary(Finding.ordinary.map(vector))
        for i in 0..<400 { _ = x.put(worked("n\(i)", [.init("m", things[i % 5].text + " Number \(i).")])) }
        let hits = x.search("Number 217", vector: vector("Number 217"))
        XCTAssertEqual(hits.first?.id, "n217")
        XCTAssertLessThanOrEqual(x.search("train station", vector: vector("train station"), limit: 10).count, 10)
    }
}
