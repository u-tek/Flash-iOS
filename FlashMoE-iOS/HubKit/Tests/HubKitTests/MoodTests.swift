import XCTest
@testable import HubKit

private extension MoodLevels {
    /// All three together, 1 at the limit.
    var strength: Double { MoodAxis.allCases.reduce(0) { $0 + self[$1] * self[$1] }.squareRoot() / Self.end }
}

final class MoodTests: XCTestCase {
    // MARK: The sliders

    func testOneLimitForAll() {
        var l = MoodLevels()
        XCTAssertTrue(l.isResting)
        XCTAssertNil(l.name)
        for m in MoodAxis.allCases { XCTAssertEqual(l.stop(m), MoodLevels.end) }

        l.move(.kind, to: 0.58)
        XCTAssertEqual(l[.kind], 0.58)
        XCTAssertEqual(l.stop(.kind), 0.7)      // its own stop stays
        XCTAssertEqual(l.stop(.playful), 0.39)  // the others come in
        l.move(.playful, to: 1)
        XCTAssertEqual(l[.playful], 0.39)
        XCTAssertTrue(l.isAtStop(.playful))
        XCTAssertTrue(l.isAtStop(.kind))        // nothing is left for it either
        XCTAssertEqual(l.stop(.lively), 0.04, accuracy: 0.03)
        XCTAssertLessThanOrEqual(l.strength, 1)
        XCTAssertEqual(l.name, "Kind, Playful")

        l.move(.kind, to: 0)
        XCTAssertEqual(l.stop(.playful), 0.7)
        l.move(.playful, to: -2)
        XCTAssertEqual(l[.playful], -0.7)
        XCTAssertEqual(l.name, "Serious")
        l.move(.playful, to: 0.03)              // beside the middle is the middle
        XCTAssertTrue(l.isResting)
        l.move(.kind, to: .nan)
        XCTAssertTrue(l.isResting)
    }

    func testNeverPastTheLimit() {
        var l = MoodLevels(), r: UInt64 = 7
        for _ in 0..<4000 {
            r = r &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let m = MoodAxis.allCases[Int(r >> 40) % 3], to = Double(Int(r >> 20) % 2001 - 1000) / 1000
            l.move(m, to: to)
            XCTAssertLessThanOrEqual(l.strength, 1 + 1e-9)
        }
    }

    func testSavedAndRead() throws {
        let l = MoodLevels(kind: -0.5, lively: 0.3, playful: 0.1)
        XCTAssertEqual(try JSONDecoder().decode(MoodLevels.self, from: JSONEncoder().encode(l)), l)
        // a file from before there was a third slider, or one with too much in it
        XCTAssertEqual(try JSONDecoder().decode(MoodLevels.self, from: Data(#"{"kind":0.2}"#.utf8)), MoodLevels(kind: 0.2))
        XCTAssertEqual(try JSONDecoder().decode(MoodLevels.self, from: Data(#"{"kind":9,"lively":9}"#.utf8)), MoodLevels(kind: 0.7))
        XCTAssertEqual(l.spoken(.lively), "43 percent lively")
        XCTAssertEqual(MoodLevels(kind: -1).spoken(.kind), "100 percent blunt, at the stop")
        XCTAssertEqual(MoodLevels().spoken(.kind), "In the middle")
    }

    // MARK: The sentences

    func testLessons() {
        XCTAssertGreaterThanOrEqual(MoodLessons.all.count, 24)
        XCTAssertEqual(Set(MoodLessons.all.map(\.asked)).count, MoodLessons.all.count)
        for l in MoodLessons.all {
            var said = Set<String>()
            for m in MoodAxis.allCases {
                for high in [false, true] {
                    let a = l.answer(m, high: high)
                    XCTAssertTrue(said.insert(a).inserted, a)
                    XCTAssertTrue((5...45).contains(a.split(separator: " ").count), a)
                    XCTAssertNil(FallingApart.sign(a), a)
                }
            }
        }
        for t in MoodLessons.trials { XCTAssertFalse(MoodLessons.all.contains { $0.asked == t }) }
    }

    // MARK: The arithmetic

    /// Rows with a topic in them that is much louder than the mood: the directions come out anyway.
    func testDirectionsAreMoodNotTopic() throws {
        let width = 48, layers = 2...3
        func unit(_ k: Int) -> [Double] { (0..<width).map { $0 == k ? 1 : 0 } }
        // playful leans towards lively, as it does in models
        let true3 = [unit(0), unit(1), zip(unit(2), unit(1)).map { $0 * 0.8 + $1 * 0.6 }]
        var making = MoodMaking(width: width, layers: layers), seed: UInt64 = 99
        func noise() -> Double { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Double(seed >> 33) / Double(1 << 30) - 1 }
        XCTAssertNil(making.vectors())
        for _ in 0..<32 {
            let topic = (0..<(width * 2)).map { _ in noise() * 5 }
            for m in MoodAxis.allCases {
                let row = { (side: Double) in (0..<(width * 2)).map { Float(topic[$0] + side * true3[m.place][$0 % width] + noise() * 0.1) } }
                making.add(m, low: row(-1), high: row(1))
            }
            making.finishedQuestion()
        }
        let v = try XCTUnwrap(making.vectors())
        XCTAssertFalse(v.isMeasured)
        XCTAssertNil(v.sum(MoodLevels(kind: 0.5)))   // not before the stops are known
        func row(_ m: MoodAxis, _ l: Int) -> [Double] { v.directions[v.start(m, l)..<(v.start(m, l) + width)].map(Double.init) }
        for l in layers {
            for a in MoodAxis.allCases {
                // two apart in the sentences, so two long
                XCTAssertEqual(MoodMaking.length(row(a, l)), 2, accuracy: 0.1)
                XCTAssertGreaterThan(MoodMaking.dot(row(a, l), true3[a.place]) / 2, 0.93)
                for b in MoodAxis.allCases where a != b { XCTAssertEqual(MoodMaking.dot(row(a, l), row(b, l)), 0, accuracy: 1e-4) }
            }
        }
    }

    func testTheSameTwiceIsNoDirection() {
        let a = [1.0, 0, 0, 0], b = [0.999, 0.0447, 0, 0]
        XCTAssertNil(MoodMaking.apart([a, b, [0, 0, 1, 0]]))
        XCTAssertNil(MoodMaking.apart([a, a, a]))
        XCTAssertNotNil(MoodMaking.apart([a, [0, 1, 0, 0], [0, 0, 1, 0]]))
        var same = MoodMaking(width: 4, layers: 1...1)
        for m in MoodAxis.allCases { same.add(m, low: [1, 2, 3, 4], high: [1, 2, 3, 4]) }
        same.finishedQuestion()
        XCTAssertNil(same.vectors())   // a model that answers all moods alike
    }

    private func sample() -> MoodVectors {
        // three layers of four numbers: mood m is 1 at place m
        var d = [Float](repeating: 0, count: 36)
        for m in 0..<3 { for l in 0..<3 { d[(m * 3 + l) * 4 + m] = 1 } }
        var v = MoodVectors(width: 4, layers: 5...7, directions: d)
        v.measured([.kind: MoodEnds(low: 2, high: 3), .lively: MoodEnds(low: 1, high: 1.5), .playful: MoodEnds(low: 3, high: 6)])
        return v
    }

    func testWhatIsAdded() throws {
        let v = sample()
        XCTAssertNil(v.sum(MoodLevels()))
        // at its stop: the measured strength, shared among the layers
        var at = try XCTUnwrap(v.sum(MoodLevels(kind: 0.7)))
        XCTAssertEqual(at.count, 12)
        XCTAssertEqual(Array(at[0..<4]), [1, 0, 0, 0])
        XCTAssertEqual(Array(at[8..<12]), [1, 0, 0, 0])
        at = try XCTUnwrap(v.sum(MoodLevels(kind: -0.35, playful: 0.35)))
        XCTAssertEqual(at[0], -1.0 / 3, accuracy: 1e-5)
        XCTAssertEqual(at[2], 1, accuracy: 1e-5)
        XCTAssertEqual(MoodVectors.middle(of: 24), 8...17)
        XCTAssertEqual(MoodVectors.middle(of: 32), 11...22)
        XCTAssertNil(MoodVectors.middle(of: 4))
        XCTAssertTrue(MoodVectors.engines.contains("qwen35"))
        XCTAssertFalse(MoodVectors.engines.contains("dory2"))
    }

    func testFile() throws {
        let v = sample(), d = try XCTUnwrap(MoodFile.data(v))
        XCTAssertEqual(MoodFile.read(d), v)
        XCTAssertEqual(MoodFile.read(Data([0]) + d).map { _ in 1 }, nil)
        XCTAssertNil(MoodFile.read(d.dropLast()))
        XCTAssertNil(MoodFile.read(d.prefix(20)))
        XCTAssertNil(MoodFile.read(Data()))
        var old = d
        old[4] = 200   // another version
        XCTAssertNil(MoodFile.read(old))
        var unmeasured = v
        unmeasured.measured([:])
        XCTAssertNil(MoodFile.data(unmeasured))
    }

    // MARK: Falling apart

    func testWholeTextsPass() {
        for t in ["That can be incredibly frustrating! A cake sinking in the middle is usually a mix of a few things, but it definitely feels like a \"gotcha\" moment. Let's break it down without making you feel alone.",
                  "That happens all the time! Here are the most common reasons why a cake sinks in the middle:\n\n### 1. The wrong flour mix! \u{1F366}\nThis is the #1 culprit. Most cake recipes are",
                  "You opened the oven.", "Overmixed.",
                  "| Year | Rain |\n|------|------|\n| 2024 | 12 mm |\n| 2025 | 12 mm |\n| 2026 | 14 mm |",
                  "Set `max_connections` to 200, restart nginx via https://example.org/docs and run `npm run build`.",
                  "Der Kuchen ist zusammengefallen, weil die Ofent\u{FC}r zu fr\u{FC}h ge\u{F6}ffnet wurde. Beim n\u{E4}chsten Mal bleibt sie drei\u{DF}ig Minuten zu.",
                  "Der Backofen war wahrscheinlich nicht hei\u{DF} genug, und die Geschwindigkeitsbegrenzungen des R\u{FC}hrger\u{E4}ts waren egal.",
                  "\u{6D77}\u{6C34}\u{4E4B}\u{6240}\u{4EE5}\u{54B8} \u{662F}\u{56E0}\u{4E3A} \u{6CB3}\u{6D41}\u{628A}\u{5CA9}\u{77F3}\u{4E2D}\u{7684} \u{76D0}\u{5206}\u{5E26}\u{5165}\u{5927}\u{6D77}",
                  "No, no, no! That is so, so good. Sooooo good, ha ha ha!"] {
            XCTAssertNil(FallingApart.sign(t), t)
        }
    }

    func testBrokenTextsAreFound() {
        let broken: [(String, FallingApart)] = [
            ("", .silent), ("*   *", .silent),
            ("That happens when you put a wet mix on a pan, a wet mix on a pan, a wet mix on a pan and", .repeats),
            ("The the the the oven was", .repeats),
            ("It was a good good good good good day for cake", .repeats),
            ("*   **Ouch!** \u{1F69A} \u{1F3F9}\u{1F69A}\u{1F69A}\u{1F69A}\u{1F69A}\n*   *", .repeats),
            ("What a cake!!!!!!!! It fell down today", .repeats),
            ("liquid water and liquid mix and water liquid and mix the liquid and the water and mix the water and liquid the mix and water and the liquid", .repeats),
            ("You left the ov\u{FFFD}n open and the cake went down", .broken),
            ("The cake is \u{440}\u{430}\u{437}\u{43C} and \u{84B8}\u{6C17} when the door goes up too early", .broken),
            ("Your ovеn was opеned too early and the cake fell", .broken),   // Cyrillic letters in Latin words
            ("The vrntghk was hjklqwr when you looked and it sank", .broken),
            ("Yessssssssss that is sooooooooo sad for cake", .repeats),
        ]
        for (t, s) in broken { XCTAssertEqual(FallingApart.sign(t), s, t) }
    }

    func testAnUnlikelyTextIsFound() {
        // whole sentences that wander off: only the model can tell
        let t = "A cake that sank in the middle was a man that'd been waiting for a way to be the next. He'd been waiting for the world to tell"
        XCTAssertNil(FallingApart.sign(t))
        func say(_ v: Double, _ n: Int = 32) -> [MoodReply] { [MoodReply(text: t, each: [Double](repeating: v, count: n))] }
        XCTAssertNil(FallingApart.sign(in: say(-2.1), usual: say(-1.5)))
        XCTAssertEqual(FallingApart.sign(in: say(-2.7), usual: say(-1.5)), .unlikely)
        XCTAssertEqual(FallingApart.sign(in: [MoodReply(text: t, each: [])], usual: say(-1.5)), .unlikely)
        // a long one is surer of it
        XCTAssertNil(FallingApart.sign(in: say(-1.9, 96), usual: say(-1.5, 96)))
        XCTAssertEqual(FallingApart.sign(in: say(-2.1, 96), usual: say(-1.5, 96)), .unlikely)
    }

    func testALongReplyThatWandersOff() {
        let t = "The middle had no time to set, so leave the door shut for longer."
        let usual = [MoodReply(text: t, each: [Double](repeating: -0.8, count: 96))]
        // whole at first, and lost for some thirty words at the end: not much on average
        let lost = MoodReply(text: t, each: [Double](repeating: -0.7, count: 66) + [Double](repeating: -2, count: 30))
        XCTAssertLessThan(-0.8 - lost.likelihood(), FallingApart.longDrop)
        XCTAssertEqual(lost.lowest, -2, accuracy: 1e-9)
        XCTAssertEqual(FallingApart.sign(of: lost, usual: usual), .unlikely)
        XCTAssertEqual(FallingApart.sign(in: [lost], usual: usual), .unlikely)
        // a few odd words, a name for one, are nothing
        let name = MoodReply(text: t, each: [Double](repeating: -0.7, count: 80) + [Double](repeating: -3, count: 6) + [Double](repeating: -0.7, count: 10))
        XCTAssertNil(FallingApart.sign(in: [name], usual: usual))
        // too short to say
        XCTAssertNil(FallingApart.sign(of: MoodReply(text: t, each: [Double](repeating: -2.4, count: 20)), usual: usual))
        XCTAssertEqual(MoodReply(text: "", each: []).lowest, -.infinity)
    }

    func testNextToTheUsualReplies() {
        let fine = "You opened the oven too early, so the middle had no time to set.", loop = "or eggs, or eggs, or eggs, or eggs, or eggs"
        func say(_ t: String, _ v: Double, _ q: String = "") -> MoodReply { MoodReply(question: q, text: t, each: [Double](repeating: v, count: 32)) }
        let usual = [say(fine, -1.2), say(fine, -1.2), say(fine, -1.2)]
        XCTAssertTrue(FallingApart.canCompare(usual))
        XCTAssertNil(FallingApart.sign(in: [say(fine, -2.4), say(fine, -1.1)], usual: usual))
        XCTAssertEqual(FallingApart.sign(in: [say(fine, -2.4), say(fine, -2.2)], usual: usual), .unlikely)
        XCTAssertEqual(FallingApart.sign(in: [say(fine, -1), say(loop, -1)], usual: usual), .repeats)
        XCTAssertEqual(FallingApart.sign(in: [], usual: usual), .silent)
        // one that does nothing else but repeat itself can't be measured
        XCTAssertFalse(FallingApart.canCompare([say(loop, -1), say(loop, -1), say(fine, -1)]))
        XCTAssertFalse(FallingApart.canCompare([MoodReply(text: fine, each: [])]))
        XCTAssertFalse(FallingApart.canCompare([]))
        // each question next to itself: some are harder to answer than others
        let two = [say(fine, -0.6, "easy"), say(loop, -1.8, "hard")]
        XCTAssertNil(FallingApart.sign(in: [say(fine, -1.9, "hard")], usual: two))
        XCTAssertEqual(FallingApart.sign(in: [say(fine, -1.9, "easy")], usual: two), .unlikely)
        // what it does anyway isn't held against it, when it's asked the same
        XCTAssertNil(FallingApart.sign(in: [say(loop, -1.8, "hard")], usual: two))
        XCTAssertEqual(FallingApart.sign(in: [say(loop, -0.6, "easy")], usual: two), .repeats)
        // an answer that goes back to thinking and begins again
        let back = say("Check the frame first. You\u{2019}re welcome!</think>Check the frame", -1.2)
        XCTAssertEqual(FallingApart.sign(in: [back], usual: usual), .broken)
        XCTAssertNil(FallingApart.sign(in: [back], usual: usual + [say("<think>They ask about a frame.", -1.2)]))
        // and as far as the reply goes, when the usual one is longer
        let long = [MoodReply(text: fine, each: [Double](repeating: -0.5, count: 32) + [Double](repeating: -2.5, count: 64))]
        XCTAssertEqual(FallingApart.sign(in: [say(fine, -1.4)], usual: long), .unlikely)
    }

    // MARK: Where the stops are

    /// A made-up model that breaks at a strength of its own on each side; `long`: with a longer
    /// reply, at that share of it.
    private func measure(_ at: [MoodAxis: MoodEnds], together: Double = .infinity, long: Double = 1) -> (MoodMeasure, Int) {
        var m = MoodMeasure(), n = 0, before = 0.0
        while let t = m.next, n < 200 {
            n += 1
            XCTAssertFalse(t.questions.isEmpty)
            let give = t.tokens > MoodMeasure.short ? long : 1
            let alone = t.strengths.contains { k, s in abs(s) >= (s < 0 ? at[k]!.low : at[k]!.high) * give }
            let all = t.strengths.count > 1 && t.strengths.values.reduce(0) { $0 + $1 * $1 }.squareRoot() >= together
            m.result(fellApart: alone || all)
            XCTAssertGreaterThanOrEqual(m.progress, before)
            before = m.progress
        }
        return (m, n)
    }

    func testAStopHoldsForLongerRepliesToo() {
        let one = MoodEnds(low: 3.3, high: 3.3), at: [MoodAxis: MoodEnds] = [.kind: one, .lively: MoodEnds(low: 3.3, high: 6), .playful: one]
        let (m, n) = measure(at, long: 0.45)
        XCTAssertTrue(m.isDone)
        XCTAssertFalse(m.isHopeless)
        XCTAssertLessThan(n, 60)
        for k in MoodAxis.allCases {
            let e = m.ends[k]!
            for (stop, breaks) in [(e.low, at[k]!.low), (e.high, at[k]!.high)] {
                XCTAssertLessThan(stop * MoodMeasure.beyond, breaks * 0.45, "\(k)")
                XCTAssertGreaterThan(stop, breaks * 0.45 * 0.5, "\(k)")   // and it's still worth moving
            }
        }
        // one side that gives way doesn't take from the others
        XCTAssertGreaterThan(m.ends[.lively]!.high, m.ends[.lively]!.low)
    }

    func testStopsAreWellBelow() {
        let at: [MoodAxis: MoodEnds] = [.kind: MoodEnds(low: 3, high: 5), .lively: MoodEnds(low: 1.2, high: 1.9), .playful: MoodEnds(low: 100, high: 0.6)]
        let (m, n) = measure(at)
        XCTAssertTrue(m.isDone)
        XCTAssertFalse(m.isHopeless)
        XCTAssertEqual(m.progress, 1)
        XCTAssertLessThan(n, 50)
        for k in MoodAxis.allCases {
            let e = m.ends[k]!
            for (stop, breaks) in [(e.low, at[k]!.low), (e.high, at[k]!.high)] {
                XCTAssertGreaterThan(stop, 0)
                XCTAssertLessThan(stop, breaks * 0.8, "\(k)")
            }
        }
        // a side that never breaks still gets a stop
        XCTAssertEqual(m.ends[.playful]!.low, 7.5 * MoodMeasure.share, accuracy: 1e-9)
    }

    func testAllThreeTogetherHoldToo() {
        let one = MoodEnds(low: 4, high: 4), at: [MoodAxis: MoodEnds] = [.kind: one, .lively: one, .playful: one]
        let alone = measure(at).0.ends[.kind]!.high
        let (m, n) = measure(at, together: 1.6)
        XCTAssertLessThan(n, 40)
        XCTAssertLessThan(m.ends[.kind]!.high, alone)
        // pushed as far as the limit lets them, they stay under what they can take
        XCTAssertLessThan(m.ends[.kind]!.high * MoodMeasure.beyond, 1.6 + 1e-9)
    }

    func testAModelThatNeverWritesWell() {
        let none = MoodEnds(low: 0, high: 0)
        let (m, n) = measure([.kind: none, .lively: none, .playful: none], together: 0)
        XCTAssertTrue(m.isDone)
        XCTAssertTrue(m.isHopeless)   // it gets no sliders, rather than ones that break it
        XCTAssertNil(m.next)
        XCTAssertLessThan(n, 20)
        // the same when only all three together never hold
        let one = MoodEnds(low: 4, high: 4)
        XCTAssertTrue(measure([.kind: one, .lively: one, .playful: one], together: 0).0.isHopeless)
    }
}
