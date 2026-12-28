import XCTest
@testable import HubKit

final class ExpertPictureTests: XCTestCase {
    private struct Dice {
        var seed: UInt64
        mutating func next() -> Double {
            seed &+= 0x9E37_79B9_7F4A_7C15
            var z = seed
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }
    }

    private let layers = 12, experts = 64

    /// A made-up model: each topic has a few experts of its own, one in twenty.
    private var topics: [Int] {
        var model = Dice(seed: 1)
        return (0..<layers * experts).map { _ in Int(model.next() * 20) }
    }

    /// A chat about a topic. Some experts are liked in every chat.
    private func chat(_ topic: Int, words: Int = 300, seed: UInt64) -> ExpertUse {
        var model = Dice(seed: 2), dice = Dice(seed: seed)
        var counts = [UInt32](repeating: 0, count: layers * experts)
        for (i, own) in topics.enumerated() {
            let much = (0.3 + 2 * model.next()) * (own == topic ? 5 : 1)
            // about four of them for each word
            counts[i] = UInt32(max(0, Double(words) * 4 / Double(experts) * much * (0.8 + 0.4 * dice.next())))
        }
        return ExpertUse(layers: layers, experts: experts, words: words, counts: counts)!
    }

    private func alike(_ a: ExpertPicture, _ b: ExpertPicture) -> Double {
        let x = a.levels.map { Double($0) }, y = b.levels.map { Double($0) }
        let mx = x.reduce(0, +) / Double(x.count), my = y.reduce(0, +) / Double(y.count)
        let xy = zip(x, y).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }
        let xx = x.reduce(0) { $0 + ($1 - mx) * ($1 - mx) }, yy = y.reduce(0) { $0 + ($1 - my) * ($1 - my) }
        return xy / (xx * yy).squareRoot()
    }

    private func isWhole(_ s: ExpertSpread) -> Bool {
        (0..<s.layers).allSatisfy { l in Set(s.place[l * s.experts..<(l + 1) * s.experts]).count == s.experts } && s.place.allSatisfy { Int($0) < s.experts }
    }

    func testCountsAreKeptExactly() throws {
        var counts = [UInt32](repeating: 0, count: 6)
        counts[0] = 1; counts[1] = 127; counts[2] = 128; counts[3] = 70_000; counts[5] = .max
        let use = try XCTUnwrap(ExpertUse(layers: 2, experts: 3, words: 9, counts: counts))
        let coder = PropertyListEncoder()
        coder.outputFormat = .binary
        XCTAssertEqual(try PropertyListDecoder().decode(ExpertUse.self, from: coder.encode(use)), use)
        XCTAssertEqual(try JSONDecoder().decode(ExpertUse.self, from: JSONEncoder().encode(use)), use)
    }

    func testAChatIsSmall() throws {
        let dice = (0..<40 * 256).map { UInt32($0 * 7919 % 400) }
        var tally = ExpertTally()
        tally.add(try XCTUnwrap(ExpertUse(layers: 40, experts: 256, words: 5000, counts: dice)), by: "a")
        let coder = PropertyListEncoder()
        coder.outputFormat = .binary
        XCTAssertLessThan(try coder.encode(tally).count, 21_000)
        XCTAssertEqual(try PropertyListDecoder().decode(ExpertTally.self, from: coder.encode(tally)), tally)
    }

    func testWrongCountsAreRefused() {
        XCTAssertNil(ExpertUse(layers: 2, experts: 3, words: 4, counts: [1, 2, 3]))
        XCTAssertNil(ExpertUse(layers: 2, experts: 2, words: 4, counts: [0, 0, 0, 0]))
        XCTAssertNil(ExpertUse(layers: 2, experts: 2, words: 0, counts: [1, 0, 0, 0]))
        XCTAssertNil(ExpertUse(layers: 0, experts: 2, words: 1, counts: []))
        let short = #"{"layers":2,"experts":2,"words":3,"counts":"AQID"}"#   // three counts of four
        XCTAssertThrowsError(try JSONDecoder().decode(ExpertUse.self, from: Data(short.utf8)))
        let open = #"{"layers":1,"experts":2,"words":3,"counts":"AYE="}"#   // ends in the middle of a number
        XCTAssertThrowsError(try JSONDecoder().decode(ExpertUse.self, from: Data(open.utf8)))
    }

    func testRepliesAddUp() throws {
        var tally = ExpertTally()
        XCTAssertNil(tally.main)
        tally.add(try XCTUnwrap(ExpertUse(layers: 1, experts: 3, words: 2, counts: [1, 0, 3])), by: "a")
        tally.add(try XCTUnwrap(ExpertUse(layers: 1, experts: 3, words: 3, counts: [1, 5, .max])), by: "a")
        tally.add(try XCTUnwrap(ExpertUse(layers: 1, experts: 2, words: 4, counts: [1, 1])), by: "b")
        XCTAssertEqual(tally.main?.model, "a")
        XCTAssertEqual(tally.main?.use.words, 5)
        XCTAssertEqual(tally.main?.use.counts, [2, 5, .max])
        // the other model wrote more by now
        tally.add(try XCTUnwrap(ExpertUse(layers: 1, experts: 2, words: 4, counts: [1, 1])), by: "b")
        XCTAssertEqual(tally.main?.model, "b")
    }

    func testStartsInAShuffleThatIsAlwaysTheSame() {
        let a = ExpertSpread(layers: 40, experts: 256)
        XCTAssertEqual(a, ExpertSpread(layers: 40, experts: 256))
        XCTAssertTrue(isWhole(a))
        XCTAssertNotEqual(Array(a.place[0..<256]), Array(a.place[256..<512]))
        XCTAssertEqual(Array(a.place[0..<6]), Array(ExpertSpread(layers: 1, experts: 256).place[0..<6]))
        // written down, so that no later change moves every picture there is
        XCTAssertEqual(Array(a.place[0..<6]), [141, 48, 159, 55, 174, 116])
    }

    func testMadeAnewAtFewNumbersOfChats() {
        XCTAssertFalse(ExpertSpread.isDue(chats: 1, learnedFrom: 0))
        XCTAssertTrue(ExpertSpread.isDue(chats: 2, learnedFrom: 0))
        XCTAssertFalse(ExpertSpread.isDue(chats: 2, learnedFrom: 2))
        XCTAssertTrue(ExpertSpread.isDue(chats: 9, learnedFrom: 7))
        XCTAssertFalse(ExpertSpread.isDue(chats: 12, learnedFrom: 8))
        XCTAssertFalse(ExpertSpread.isDue(chats: 9000, learnedFrom: 145))
        // chats were deleted: nothing moves
        XCTAssertFalse(ExpertSpread.isDue(chats: 3, learnedFrom: 8))
    }

    func testWhatIsUnusualIsBright() throws {
        let chats = (0..<6).map { chat($0 % 3, seed: UInt64($0 + 10)) }
        let spread = ExpertSpread(layers: layers, experts: experts).learned(from: chats)
        XCTAssertEqual(spread.learnedFrom, 6)
        // the ones every chat uses aren't what tells this one apart, however much it uses them
        let lean = spread.leaning(of: chats[0]), usual = spread.usual, topics = self.topics
        let own = lean.indices.filter { topics[$0] == 0 }.map { lean[$0] }, common = lean.indices.filter { topics[$0] > 2 }.map { abs(lean[$0]) }
        XCTAssertGreaterThan(own.reduce(0, +) / Float(own.count), 8 * common.reduce(0, +) / Float(common.count))
        for l in 0..<layers { XCTAssertEqual(usual[l * experts..<(l + 1) * experts].reduce(0, +), 1, accuracy: 0.001) }
    }

    func testEachChatHasItsOwnPicture() throws {
        let chats = (0..<12).map { chat($0 % 4, seed: UInt64($0 + 10)) }
        let start = ExpertSpread(layers: layers, experts: experts)
        for (spread, least) in [(start.learned(from: Array(chats[0..<5])), 0.3), (start.learned(from: chats), 0.6)] {
            XCTAssertTrue(isWhole(spread))
            let drawn = try chats.map { try XCTUnwrap(ExpertPicture.draw($0, on: spread)) }
            for p in drawn {
                XCTAssertEqual([p.large.rings, p.large.steps, p.large.levels.count], [layers, experts, layers * experts])
                XCTAssertEqual([p.small.rings, p.small.steps, p.small.levels.count], [8, 40, 320])
                for one in [p.large, p.small] {
                    let rest = Double(one.levels.filter { $0 == 0 }.count) / Double(one.levels.count)
                    XCTAssert((0.2...0.75).contains(rest), "\(rest) at rest")
                    XCTAssert(one.levels.contains(3))
                }
            }
            // the same topic looks alike, another one doesn't
            XCTAssertGreaterThan(alike(drawn[0].large, drawn[4].large), least)
            XCTAssertLessThan(alike(drawn[0].large, drawn[1].large), 0.2)
            XCTAssertLessThan(alike(drawn[0].small, drawn[1].small), 0.3)
        }
    }

    func testAPictureStaysAlikeWhenTheTableIsMadeAnew() throws {
        let chats = (0..<21).map { chat($0 % 4, seed: UInt64($0 + 10)) }
        let first = ExpertSpread(layers: layers, experts: experts).learned(from: Array(chats[0..<8]))
        let second = first.learned(from: chats)
        XCTAssertTrue(isWhole(second))
        for c in 0..<4 {
            let a = try XCTUnwrap(ExpertPicture.draw(chats[c], on: first)), b = try XCTUnwrap(ExpertPicture.draw(chats[c], on: second))
            XCTAssertGreaterThan(alike(a.large, b.large), 0.6)
        }
        // and when the chat goes on
        var longer = chats[0]
        XCTAssertTrue(longer.add(chat(0, words: 60, seed: 99)))
        XCTAssertGreaterThan(alike(try XCTUnwrap(ExpertPicture.draw(chats[0], on: first)).large, try XCTUnwrap(ExpertPicture.draw(longer, on: first)).large), 0.8)
    }

    func testShortChatsDontTeachIt() {
        let start = ExpertSpread(layers: layers, experts: experts)
        XCTAssertEqual(start.learned(from: (0..<9).map { chat($0, words: 40, seed: UInt64($0)) }), start)
        XCTAssertEqual(start.learned(from: []), start)
    }

    func testFewWordsStillMakeAPicture() throws {
        var counts = [UInt32](repeating: 0, count: 40 * 256)
        for l in 0..<40 { for k in 0..<8 { counts[l * 256 + k * 31] = 1 } }
        let use = try XCTUnwrap(ExpertUse(layers: 40, experts: 256, words: 1, counts: counts))
        let p = try XCTUnwrap(ExpertPicture.draw(use, on: ExpertSpread(layers: 40, experts: 256)))
        XCTAssertEqual(p.large.levels.count, 40 * 256)
        XCTAssertNil(ExpertPicture.draw(use, on: ExpertSpread(layers: 40, experts: 128)))
    }

    func testTableIsKept() throws {
        let spread = ExpertSpread(layers: layers, experts: experts).learned(from: (0..<9).map { chat($0 % 3, seed: UInt64($0)) })
        let coder = PropertyListEncoder()
        coder.outputFormat = .binary
        let data = try coder.encode(spread)
        XCTAssertEqual(try PropertyListDecoder().decode(ExpertSpread.self, from: data), spread)
        // a table with a place given twice is thrown away
        var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(spread)) as? [String: Any])
        json["place"] = Data(repeating: 0, count: layers * experts * 2).base64EncodedString()
        XCTAssertThrowsError(try JSONDecoder().decode(ExpertSpread.self, from: JSONSerialization.data(withJSONObject: json)))
    }

    func testPicturesArePacked() throws {
        let p = try XCTUnwrap(ExpertPicture.draw(chat(1, seed: 3), on: ExpertSpread(layers: layers, experts: experts))).small
        XCTAssertEqual(p.packed.count, 80)
        XCTAssertEqual(ExpertPicture(rings: 8, steps: 40, packed: p.packed), p)
        XCTAssertNil(ExpertPicture(rings: 8, steps: 41, packed: p.packed))
        let odd = ExpertPicture(rings: 1, steps: 5, levels: [3, 0, 2, 1, 3])
        XCTAssertEqual(ExpertPicture(rings: 1, steps: 5, packed: odd.packed), odd)
        XCTAssertEqual(odd[0, 4], 3)
    }

    func testTheListKeepsWhatItNeeds() throws {
        let p = try XCTUnwrap(ExpertPicture.draw(chat(1, seed: 3), on: ExpertSpread(layers: layers, experts: experts))).small
        var index = ExpertIndex()
        let now = Date(timeIntervalSince1970: 1_800_000_000), ids = (0..<4).map { _ in UUID() }
        for (i, id) in ids.enumerated() {
            index.chats[id] = .init(model: i == 3 ? "b" : "a", words: i == 1 ? 40 : 400, changed: now.addingTimeInterval(Double(i)), small: p)
        }
        XCTAssertEqual(index.teaching("a"), [ids[2], ids[0]])
        XCTAssertEqual(index.teaching("c"), [])
        let coder = PropertyListEncoder()
        coder.outputFormat = .binary
        XCTAssertEqual(try PropertyListDecoder().decode(ExpertIndex.self, from: coder.encode(index)), index)
        XCTAssertEqual(try JSONDecoder().decode(ExpertIndex.self, from: Data("{}".utf8)), ExpertIndex())
    }

    func testOnlyTheNewestChatsTeachItAndItIsntDueAgain() {
        let start = ExpertSpread(layers: layers, experts: experts), chats = (0..<4).map { chat($0, seed: UInt64($0)) }
        XCTAssertEqual(start.learned(from: chats, among: 90).learnedFrom, 90)
        XCTAssertEqual(start.learned(from: chats).learnedFrom, 4)
        // none of them could be read: it isn't tried again with every reply
        XCTAssertFalse(ExpertSpread.isDue(chats: 5, learnedFrom: start.learned(from: [], among: 5).learnedFrom))
    }
}
