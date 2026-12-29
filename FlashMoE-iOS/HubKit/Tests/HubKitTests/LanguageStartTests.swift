import XCTest
@testable import HubKit

/// Dice that fall the same way every time.
struct LanguageDice: RandomNumberGenerator {
    var s: UInt64
    init(_ seed: UInt64) { s = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s &* 0x2545_F491_4F6C_DD1D }
    mutating func chance() -> Double { Double(next() >> 11) / Double(1 << 53) }
}

/// Somebody who knows certain words and answers like a person: now and then wrongly, or guessing.
struct PretendLearner {
    var known: Set<Int>
    /// How often they say yes to a word they don't know, and no to one they do.
    var guesses = 0.03, slips = 0.03
    static let all = 11_000

    /// Half of the words at `middle` are known; `edge`: how gradually it falls off.
    init(middle: Double, edge: Double, dice: inout LanguageDice) {
        known = Set((1...Self.all).filter { r in middle > 0 && dice.chance() < 1 / (1 + pow(Double(r) / middle, 1 / edge)) })
    }
    init(known: Set<Int>) { self.known = known }
    func says(_ rank: Int?, _ dice: inout LanguageDice) -> Bool { rank.map(known.contains) == true ? dice.chance() >= slips : dice.chance() < guesses }
}

final class LanguageStartTests: XCTestCase {
    static let words = LanguageWordList((1...PretendLearner.all).map { (n: Int) in LanguageWord("w\(n)", meanings: ["thing \(n)"], rank: n) })
    static let madeUp = (1...16).map { "x\($0)" }

    private struct Outcome { var taps: [Int] = [], far: [Double] = [], inside = 0, off: [Double] = [], words: [Int] = [] }

    /// How many taps it takes and how far off it is (1: right, 2: twice or half), over many made-up people of one kind.
    /// LANGUAGE_PEOPLE=120 measures it better; that takes a minute.
    private func run(_ name: String, _ count: Int = ProcessInfo.processInfo.environment["LANGUAGE_PEOPLE"].flatMap(Int.init) ?? 20, _ make: (inout LanguageDice) -> PretendLearner) -> Outcome {
        var out = Outcome()
        for n in 1...count {
            var dice = LanguageDice(UInt64(n))
            let who = make(&dice)
            var s = LanguageStart(Self.words, madeUp: Self.madeUp, seed: UInt64(n))
            while let a = s.ask { s.answer(who.says(a.isMadeUp ? nil : a.word.rank, &dice)) }
            let l = s.level, real = who.known.count
            out.taps.append(s.answers.count); out.far.append(exp(abs(log(Double(l.words + 10) / Double(real + 10))))); out.words.append(l.words); out.off.append(Double(real))
            if real >= l.from - 5, real <= l.to + 5 { out.inside += 1 }
        }
        out.taps.sort(); out.far.sort(); out.off.sort(); out.words.sort()
        let n = count
        print(String(format: "START %@: taps %d in the middle, %d at most of nine in ten, %d at most; off by a factor of %.2f in the middle, %.2f at most of nine in ten; inside its own bounds %d%%; says %d words in the middle, really %d",
                     name, out.taps[n / 2], out.taps[n * 9 / 10], out.taps[n - 1], out.far[n / 2], out.far[n * 9 / 10], out.inside * 100 / n, out.words[n / 2], Int(out.off[n / 2])))
        return out
    }

    func testSomebodyWhoKnowsNothingIsThroughAfterAFewTaps() {
        let o = run("nothing") { _ in PretendLearner(known: []) }
        XCTAssertLessThanOrEqual(o.taps[o.taps.count / 2], 3); XCTAssertLessThanOrEqual(o.taps[o.taps.count * 9 / 10], 9); XCTAssertLessThan(o.words[o.words.count * 9 / 10], 12)
        // nobody slipping: always the same few
        var s = LanguageStart(Self.words, madeUp: Self.madeUp)
        while s.ask != nil { s.answer(false) }
        XCTAssertLessThanOrEqual(s.answers.count, 3); XCTAssertFalse(s.answers.contains { $0.ask.isMadeUp }); XCTAssertTrue(s.level.isNew)
        XCTAssertLessThanOrEqual(s.answers[0].ask.word.rank!, 10, "the first word is a common one")
    }

    func testSomeWords() {
        let o = run("some") { PretendLearner(middle: 250, edge: 0.5, dice: &$0) }
        XCTAssertLessThanOrEqual(o.taps[o.taps.count / 2], 16); XCTAssertLessThan(o.far[o.far.count / 2], 1.5); XCTAssertLessThan(o.far[o.far.count * 9 / 10], 2.4)
    }

    func testManyWords() {
        let o = run("much") { PretendLearner(middle: 3500, edge: 0.45, dice: &$0) }
        XCTAssertLessThanOrEqual(o.taps[o.taps.count / 2], 16); XCTAssertLessThan(o.far[o.far.count / 2], 1.45); XCTAssertLessThan(o.far[o.far.count * 9 / 10], 2.2)
    }

    func testUnevenKnowledge() {
        // most of the first hundred, then only four in ten, and all of one corner that's rare: somebody who only ever read about cooking
        let o = run("uneven") { d in
            var k = Set((1...3000).filter { d.chance() < ($0 <= 100 ? 0.9 : 0.4) }); k.formUnion(3500...3750)
            return PretendLearner(known: k)
        }
        XCTAssertLessThan(o.far[o.far.count / 2], 6, "too low at first; what they read and answer moves it")
    }

    func testSomebodyWhoGuesses() {
        // says yes to more than half of what they don't know
        let o = run("guesses (yes to 60% of what they don't know)") { d in var p = PretendLearner(middle: 170, edge: 0.45, dice: &d); p.guesses = 0.6; return p }
        XCTAssertLessThan(o.far[o.far.count / 2], 5)
        let all = run("says yes to everything, knows nothing") { _ in var p = PretendLearner(known: []); p.guesses = 1; p.slips = 0; return p }
        XCTAssertLessThan(all.words[all.words.count / 2], 60, "a yes to every made-up word is worth little")
    }

    func testItCanBeSkippedAndGoesFromCommonToRare() {
        var s = LanguageStart(Self.words, madeUp: Self.madeUp)
        s.answer(true); s.skip()
        XCTAssertNil(s.ask); XCTAssertEqual(s.answers.count, 1)
        s.answer(true); XCTAssertEqual(s.answers.count, 1, "nothing is asked any more")
        var t = LanguageStart(Self.words, madeUp: Self.madeUp), ranks: [Int] = []
        while let a = t.ask, ranks.count < 4 { if !a.isMadeUp { ranks.append(a.word.rank!) }; t.answer(!a.isMadeUp) }
        XCTAssertEqual(ranks, ranks.sorted(), "from common to rare for somebody who knows them")
        XCTAssertEqual(Set(t.answers.map(\.ask.word.text)).count, t.answers.count, "none twice")
        XCTAssertNil(LanguageStart(LanguageWordList()).ask, "no list, no start")
    }

    func testMadeUpWordsFromRealOnes() {
        let words = LanguageWordList(["casa", "perro", "ventana", "camino", "cuchara", "noche", "zapato", "puerta", "lluvia", "cabeza", "tierra", "montes", "trabajo", "escuela", "mercado", "familia", "caballo",
                                      "montaña", "ciudad", "amigo", "hermano", "silencio", "pregunta", "respuesta", "sonrisa", "verano", "invierno", "corazón", "estrella", "pescado"].enumerated().map { LanguageWord($0.element, rank: $0.offset + 40) })
        let m = LanguageStart.mixed(words, seed: 3, count: 6)
        XCTAssertEqual(m.count, 6, "\(m)"); XCTAssertEqual(Set(m).count, 6); XCTAssertFalse(m.contains { words.has($0) })
        XCTAssertEqual(m, LanguageStart.mixed(words, seed: 3, count: 6), "the same every time")
    }

    func testReadingAndAnsweringPutItRight() {
        // after the start they read sixty different words a day, common ones more often, tap most of those they don't know (or few), and answer twelve cards
        func far(_ name: String, taps: Double = 0.9, _ make: (inout LanguageDice) -> PretendLearner) -> [Double] {
            var out: [[Double]] = [[], [], []]
            let count = ProcessInfo.processInfo.environment["LANGUAGE_PEOPLE"].flatMap(Int.init) ?? 5
            for n in 1...count {
                var dice = LanguageDice(UInt64(n))
                let who = make(&dice), real = Double(who.known.count)
                var s = LanguageStart(Self.words, madeUp: Self.madeUp, seed: UInt64(n)), l = LanguageLearner("xx")
                while let a = s.ask { s.answer(who.says(a.isMadeUp ? nil : a.word.rank, &dice)) }
                l.take(s, at: Date(timeIntervalSince1970: 0))
                for day in 0...14 {
                    let now = Date(timeIntervalSince1970: Double(day) * 86_400)
                    let level = l.level(most: PretendLearner.all, at: now).words
                    if day % 7 == 0 { out[day / 7].append(exp(abs(log(Double(level + 10) / (real + 10))))) }
                    let top = log(Double(min(PretendLearner.all, level * 4 + 300)))
                    var signs: [LanguageSign] = []
                    for r in Set((0..<60).map { _ in max(1, Int(exp(dice.chance() * top))) }).sorted() {
                        signs.append(LanguageSign(.word("w\(r)"), .meaning, !who.known.contains(r) && dice.chance() < taps ? .lookedUp : .readPast, rank: r))
                    }
                    for _ in 0..<12 {
                        let r = min(PretendLearner.all, max(1, Int(Double(level + 50) * (0.3 + dice.chance()))))
                        signs.append(LanguageSign(.word("w\(r)"), .meaning, who.known.contains(r) || dice.chance() < 0.25 ? .right(guess: 0.25) : .wrong, rank: r))
                    }
                    l.take(signs, at: now)
                }
            }
            let mid = out.map { $0.sorted()[$0.count / 2] }, most = out.map { $0.sorted()[$0.count * 9 / 10] }
            print(String(format: "START later, %@: off by a factor of %.2f after the start, %.2f after a week, %.2f after two; of nine in ten at most %.2f, %.2f, %.2f", name, mid[0], mid[1], mid[2], most[0], most[1], most[2]))
            return mid
        }
        let some = far("some") { PretendLearner(middle: 250, edge: 0.5, dice: &$0) }
        XCTAssertLessThan(some[2], 1.6)
        let much = far("much") { PretendLearner(middle: 3500, edge: 0.45, dice: &$0) }
        XCTAssertLessThan(much[2], 1.7)
        let uneven = far("uneven") { d in
            var k = Set((1...3000).filter { d.chance() < ($0 <= 100 ? 0.9 : 0.4) }); k.formUnion(3500...3750)
            return PretendLearner(known: k)
        }
        XCTAssertLessThan(uneven[2], 3)
        let seldom = far("some, who tap only three in ten of what they don't know", taps: 0.3) { PretendLearner(middle: 250, edge: 0.5, dice: &$0) }
        XCTAssertLessThan(seldom[2], 2)
    }

    func testTheStartGoesOnInTheLearner() {
        var dice = LanguageDice(5)
        let who = PretendLearner(middle: 600, edge: 0.4, dice: &dice)
        var s = LanguageStart(Self.words, madeUp: Self.madeUp, seed: 5)
        while let a = s.ask { s.answer(who.says(a.isMadeUp ? nil : a.word.rank, &dice)) }
        var l = LanguageLearner("xx")
        XCTAssertNil(l.started)
        l.take(s, at: Date(timeIntervalSince1970: 0))
        XCTAssertNotNil(l.started); XCTAssertEqual(l.madeUp, s.answers.filter(\.ask.isMadeUp).count)
        let after = l.level(most: PretendLearner.all, at: Date(timeIntervalSince1970: 0)).words, said = s.level.words
        XCTAssertLessThan(abs(log(Double(after) / Double(said))), 0.6, "\(after) and \(said)")
        // and the estimate moves with what's read: everything up to 3000 read past, nothing looked up
        var signs: [LanguageSign] = []
        for r in stride(from: 10, to: 3000, by: 10) { signs.append(LanguageSign(.word("w\(r)"), .meaning, .readPast, rank: r)) }
        l.take(signs, at: Date(timeIntervalSince1970: 86_400))
        XCTAssertGreaterThan(l.level(most: PretendLearner.all, at: Date(timeIntervalSince1970: 86_400)).words, after + 300)
    }

    func testItDoesntTakeSomebodyForKnowingItAllAfterAFewWords() {
        // knows the first half and nothing beyond, of a long list and of short ones; answers without a slip
        for (most, edge, far) in [(11_000, 5_000, 1.8), (11_000, 2_000, 1.8), (1_000, 500, 1.7), (300, 150, 1.7), (300, 75, 1.7)] as [(Int, Int, Double)] {
            let list = LanguageWordList((1...most).map { (n: Int) in LanguageWord("w\(n)", rank: n) })
            var off: [Double] = []
            for seed in 1...9 {
                var s = LanguageStart(list, madeUp: Self.madeUp, seed: UInt64(seed))
                while let a = s.ask { s.answer(!a.isMadeUp && a.word.rank! <= edge) }
                off.append(exp(abs(log(Double(s.level.words + 10) / Double(edge + 10)))))
            }
            XCTAssertLessThan(off.sorted()[4], far, "\(edge) of \(most)")
        }
        // and somebody who does know it all is told about so
        var s = LanguageStart(LanguageWordList((1...300).map { (n: Int) in LanguageWord("w\(n)", rank: n) }), madeUp: Self.madeUp)
        while let a = s.ask { s.answer(!a.isMadeUp) }
        XCTAssertGreaterThan(s.level.words, 220)
        // a list whose places have gaps
        XCTAssertGreaterThan(LanguageStudy(LanguagePacks.pack("es")!, words: LanguageWordList((1...30).map { (n: Int) in LanguageWord("w\(n)", rank: n * 100) })).level.known(900), 0.02)
    }

    func testWhoComesBackAfterAYearIsntABeginner() {
        var dice = LanguageDice(7)
        let who = PretendLearner(middle: 600, edge: 0.4, dice: &dice), start = Date(timeIntervalSince1970: 1_772_359_200)
        var s = LanguageStart(Self.words, madeUp: Self.madeUp, seed: 7), l = LanguageLearner("xx")
        while let a = s.ask { s.answer(who.says(a.isMadeUp ? nil : a.word.rank, &dice)) }
        l.take(s, at: start)
        let then = l.level(most: PretendLearner.all, at: start).words
        for days in [90.0, 180, 365] {
            let now = l.level(most: PretendLearner.all, at: start.addingTimeInterval(days * 86_400)).words
            XCTAssertLessThan(abs(log(Double(now) / Double(then))), 0.5, "\(now) after \(days) days, \(then) before")
        }
        // with two weeks of cards in between, words they got wrong too
        for day in 0..<14 {
            l.take((0..<12).map { _ in let r = 1 + Int(dice.chance() * 1_200); return LanguageSign(.word("w\(r)"), .meaning, who.known.contains(r) ? .right(guess: 0.25) : .wrong, rank: r) }, at: start.addingTimeInterval(Double(day) * 86_400))
        }
        let before = l.level(most: PretendLearner.all, at: start.addingTimeInterval(14 * 86_400)).words, after = l.level(most: PretendLearner.all, at: start.addingTimeInterval(379 * 86_400)).words
        XCTAssertLessThan(abs(log(Double(after) / Double(before))), 0.5, "\(after) after a year, \(before) before")
    }
}
