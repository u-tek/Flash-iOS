import XCTest
@testable import HubKit

/// Drawn by hand for these tests: the real shapes are a download with a licence of their own. tools/language/strokes/check.sh
/// runs the same check over every character there is.
final class StrokeTests: XCTestCase {
    private typealias P = (Int, Int)
    private let middles: [Character: [[P]]] = [
        "三": [[(280, 260), (740, 240)], [(320, 500), (700, 480)], [(180, 790), (860, 770)]],
        "十": [[(150, 460), (870, 430)], [(500, 120), (505, 900)]],
        "口": [[(260, 300), (330, 760)], [(280, 310), (750, 280), (690, 740)], [(330, 720), (700, 700)]],
        "小": [[(510, 130), (515, 850), (420, 790)], [(330, 420), (190, 680)], [(680, 420), (840, 620)]],
        "二": [[(300, 320), (720, 300)], [(170, 740), (870, 720)]],
    ]
    private let dots: Set<String> = ["小2"]

    /// The same form strokes.py writes.
    private func file() -> Data {
        func number(_ n: Int) -> [UInt8] { var n = n, o: [UInt8] = []; repeat { o.append(UInt8(n & 127 | (n > 127 ? 128 : 0))); n >>= 7 } while n > 0; return o }
        func points(_ p: [P]) -> [UInt8] {
            var x = 0, y = 0, o: [UInt8] = []
            for q in p { for v in [q.0 - x, q.1 - y] { o += number(v >= 0 ? 2 * v : -2 * v - 1) }; (x, y) = q }
            return o
        }
        func four(_ n: Int) -> [UInt8] { (0..<4).map { UInt8(n >> ($0 * 8) & 255) } }
        var index: [UInt8] = [], body: [UInt8] = []
        for c in middles.keys.sorted(by: { $0.unicodeScalars.first!.value < $1.unicodeScalars.first!.value }) {
            index += four(Int(c.unicodeScalars.first!.value)) + four(body.count)
            body += number(middles[c]!.count)
            for (i, m) in middles[c]!.enumerated() {
                body.append(dots.contains("\(c)\(i)") ? 1 : 0)
                // an outline with every kind of step: along one side and back on the other
                let a = m[0], b = m[m.count - 1], shape = [(a.0, a.1 - 20), (b.0, b.1 - 20), (b.0 + 25, b.1), (b.0, b.1 + 20), (b.0 - 5, b.1 + 22), (a.0 + 5, a.1 + 22), (a.0, a.1 + 20)]
                body += number(5) + number(1 * 8 + 0) + number(1 * 8 + 1) + number(1 * 8 + 2) + number(1 * 8 + 3) + number(1 * 8 + 4)
                // the kinds come first here, so the points are put behind each
                body.removeLast(5)
                var x = 0, y = 0
                func put(_ kind: Int, _ p: [P]) { body += number(8 + kind); for q in p { for v in [q.0 - x, q.1 - y] { body += number(v >= 0 ? 2 * v : -2 * v - 1) }; (x, y) = q } }
                put(0, [shape[0]]); put(1, [shape[1]]); put(2, [shape[2], shape[3]]); put(3, [shape[4], shape[5], shape[6]]); put(4, [])
                body += number(m.count) + points(m)
            }
        }
        let head = Data(#"{"name":"Test","made":"2026-12-28","count":\#(middles.count),"changed":"drawn anew","credit":"nobody","source":"","licenceName":"none","licence":"all of it"}"#.utf8)
        return Data([0x53, 0x54, 0x52, 0x4B, 1] + four(head.count)) + head + Data(index + body)
    }
    private func character(_ c: Character) throws -> StrokeCharacter { try XCTUnwrap(try StrokeBook(file())[c]) }

    func testReadsTheFile() throws {
        let book = try StrokeBook(file())
        XCTAssertEqual(book.count, 5); XCTAssertEqual(book.about.licence, "all of it"); XCTAssertEqual(Set(book.all), Set(middles.keys))
        XCTAssertTrue(book.has("三")); XCTAssertFalse(book.has("四")); XCTAssertNil(book["a"]); XCTAssertNil(book["👩‍👩‍👧"])
        let small = try XCTUnwrap(book["小"])
        XCTAssertEqual(small.strokes.count, 3); XCTAssertEqual(small.dots, [2])
        XCTAssertEqual(small.strokes[0].middle.count, 3); XCTAssertEqual(small.strokes[0].middle[0], StrokePoint(510 / 1024, 130 / 1024))
        XCTAssertEqual(small.strokes[1].outline.count, 5); XCTAssertEqual(small.strokes[1].outline.last, .close)
        XCTAssertEqual(small.strokes[1].outline[2], .quad(StrokePoint(190 / 1024, 700 / 1024), control: StrokePoint(215 / 1024, 680 / 1024)))
        // a piece of a larger Data doesn't begin at 0
        let part = (Data([1, 2, 3]) + file()).dropFirst(3)
        XCTAssertEqual(try StrokeBook(part)["十"], book["十"])
    }

    func testABrokenFileIsRefused() throws {
        XCTAssertThrowsError(try StrokeBook(Data())); XCTAssertThrowsError(try StrokeBook(Data("not strokes at all".utf8)))
        let d = file()
        XCTAssertThrowsError(try StrokeBook(d.prefix(40)))
        // cut off anywhere: what's there can be read, nothing crashes
        for n in stride(from: 60, to: d.count, by: 7) { if let b = try? StrokeBook(d.prefix(n)) { for c in middles.keys { _ = b[c] } } }
    }

    func testAStrokeCanBeCoveredAlongItsMiddle() throws {
        for s in try character("口").strokes {
            let line = Stroke.along(s.middle, 60)
            for p in s.outline.compactMap(\.end) { XCTAssertLessThanOrEqual(line.map { $0.distance(p) }.min()!, s.width / 2 + 0.01) }
        }
        let b = try character("十").strokes[1].bounds
        XCTAssertLessThan(b.low.y, 0.12); XCTAssertGreaterThan(b.high.y, 0.86)
    }

    /// A finger that shakes and is a little off.
    private func finger(_ p: [StrokePoint], _ dx: Double = 0, _ dy: Double = 0, scale: Double = 1, shake: Double = 0.012) -> [StrokePoint] {
        Stroke.along(p, 24).enumerated().map { i, q in
            StrokePoint((q.x - 0.5) * scale + 0.5 + dx + shake * sin(Double(i) * 0.9), (q.y - 0.5) * scale + 0.5 + dy + shake * cos(Double(i) * 1.3))
        }
    }

    func testWritesACharacterStrokeByStroke() throws {
        for c in middles.keys {
            for (dx, dy, k) in [(0.0, 0.0, 1.0), (0.05, -0.04, 1), (-0.05, 0.05, 0.88), (0, 0, 1.12)] {
                var pen = StrokeWriting(try character(c))
                for (i, s) in pen.character.strokes.enumerated() {
                    XCTAssertEqual(pen.next, i); XCTAssertEqual(pen.missing.count, pen.character.strokes.count - i)
                    XCTAssertEqual(pen.draw(finger(s.middle, dx, dy, scale: k)), .right, "\(c) \(i) \(dx) \(dy) \(k)")
                }
                XCTAssertTrue(pen.isDone); XCTAssertTrue(pen.missing.isEmpty)
                XCTAssertEqual(pen.result().how, .right); XCTAssertEqual(pen.result().side, .writing); XCTAssertEqual(pen.result().item, .init(.character, String(c)))
            }
        }
    }

    func testTellsWhatWasWrong() throws {
        let three = try character("三"), m = three.strokes.map(\.middle)
        var pen = StrokeWriting(three)
        XCTAssertEqual(pen.draw(finger(m[1])), .early(1)); XCTAssertEqual(pen.next, 0)
        XCTAssertEqual(pen.draw(finger(m[2])), .early(2))
        XCTAssertEqual(pen.draw(finger(m[0].reversed())), .backwards)
        XCTAssertEqual(pen.draw(finger(m[0])), .right)
        XCTAssertEqual(pen.draw(finger(m[0])), .again(0))
        XCTAssertEqual(pen.draw([StrokePoint(0.3, 0.2), StrokePoint(0.32, 0.8)]), .shape)
        XCTAssertEqual(pen.draw([StrokePoint(0.32, 0.485), StrokePoint(0.44, 0.48)]), .short)
        XCTAssertEqual(pen.slips.count, 6); XCTAssertEqual(pen.slips[3].at, 1)
        XCTAssertEqual(StrokeFound.early(2).words(0), "That's stroke 3. Stroke 1 comes first.")
        XCTAssertEqual(pen.draw([]), .shape); XCTAssertEqual(pen.draw([StrokePoint(.nan, 0.3)]), .shape)
        pen.show(); XCTAssertEqual(pen.shown, [1]); pen.draw(finger(m[2])); XCTAssertTrue(pen.isDone)
        XCTAssertNotEqual(pen.result().how, .right)
        XCTAssertEqual(pen.draw(finger(m[2])), .again(2))
        pen.again(); XCTAssertEqual(pen.next, 0); XCTAssertTrue(pen.slips.isEmpty)
    }

    func testABendCountsAndADotCanBeATap() throws {
        var pen = StrokeWriting(try character("口"))
        pen.draw(pen.character.strokes[0].middle)
        XCTAssertNotEqual(pen.judge([StrokePoint(0.28, 0.3), StrokePoint(0.68, 0.72)]), .right)   // straight across, without the corner
        XCTAssertEqual(pen.judge(finger(pen.character.strokes[1].middle)), .right)
        var small = StrokeWriting(try character("小"))
        small.draw(small.character.strokes[0].middle); small.draw(small.character.strokes[1].middle)
        XCTAssertEqual(small.judge([StrokePoint(0.74, 0.5)]), .right)
        XCTAssertNotEqual(small.judge([StrokePoint(0.2, 0.2)]), .right)
        XCTAssertEqual(StrokeWriting(try character("十")).judge([StrokePoint(0.5, 0.45)]), .short)
    }

    func testACornerIsNoSlantedLine() {
        func pen(_ m: [StrokePoint], isDot: Bool = false) -> StrokeWriting { StrokeWriting(StrokeCharacter("日", [Stroke(outline: [], middle: m, isDot: isDot)])) }
        // both arms as long: straight across it's only a little off everywhere
        let corner = [StrokePoint(0.3, 0.25), StrokePoint(0.7, 0.25), StrokePoint(0.7, 0.68)]
        XCTAssertEqual(pen(corner).judge([corner[0], corner[2]]), .shape)
        XCTAssertEqual(pen(corner).judge(finger(corner)), .right)
        XCTAssertEqual(pen(corner).judge(finger([corner[0], StrokePoint(0.6, 0.23), StrokePoint(0.7, 0.33), corner[2]])), .right)   // rounded
        // a hook may be left out, and a falling stroke may be straight
        let hook = [StrokePoint(0.5, 0.12), StrokePoint(0.505, 0.83), StrokePoint(0.41, 0.77)], fall = [StrokePoint(0.6, 0.2), StrokePoint(0.55, 0.5), StrokePoint(0.3, 0.8)]
        XCTAssertEqual(pen(hook).judge([hook[0], hook[1]]), .right); XCTAssertEqual(pen(fall).judge([fall[0], fall[2]]), .right)
        // a long dot has to be drawn
        XCTAssertEqual(pen([StrokePoint(0.6, 0.47), StrokePoint(0.86, 0.68)], isDot: true).judge([StrokePoint(0.73, 0.57)]), .short)
    }

    func testBrokenDrawingsAndAnEmptyCharacter() throws {
        let c = try character("口"), odd: [[StrokePoint]] = [[], [StrokePoint(.nan, 0.2)], [StrokePoint(.infinity, 0), StrokePoint(0.2, 0.2)], [StrokePoint](repeating: StrokePoint(0.5, 0.5), count: 9000), [StrokePoint(-5, 3), StrokePoint(900, -1e300)]]
        for o in odd { XCTAssertNotEqual(StrokeWriting(c).judge(o), .right) }
        XCTAssertEqual(StrokeWriting.whole(odd, of: c).missing, [0, 1, 2])
        let none = StrokeCharacter("x", [])
        XCTAssertTrue(StrokeWriting(none).isDone); XCTAssertEqual(StrokeWriting.whole([[StrokePoint(0, 0), StrokePoint(1, 1)]], of: none).missing, [])
    }

    func testStricterOnceItIsKnown() throws {
        let c = try character("十"), off = c.strokes[0].middle.map { StrokePoint($0.x + 0.05, $0.y - 0.2) }
        XCTAssertEqual(StrokeWriting(c, strict: 0).judge(off), .right)
        XCTAssertEqual(StrokeWriting(c, strict: 1).judge(off), .place)
        XCTAssertLessThan(StrokeWriting.strict(LanguageKnown(chance: 0.1, sure: 0.1)), 0.1)
        XCTAssertGreaterThan(StrokeWriting.strict(LanguageKnown(chance: 0.95, sure: 0.9)), 0.8)
    }

    func testAWholeCharacterAtOnce() throws {
        let c = try character("口"), all = c.strokes.map { finger($0.middle, shake: 0.006).map { StrokePoint($0.x * 0.5 + 0.4, $0.y * 0.5 + 0.1) } }   // small, in a corner
        XCTAssertTrue(StrokeWriting.whole(all, of: c).isRight)
        XCTAssertEqual(StrokeWriting.whole([all[0], all[2]], of: c).missing, [1])
        let order = StrokeWriting.whole([all[0], all[2], all[1]], of: c)
        XCTAssertEqual(order.missing, []); XCTAssertEqual(order.early.count, 1); XCTAssertFalse(order.isRight)
        XCTAssertEqual(StrokeWriting.whole([all[0], all[1], all[2].reversed()], of: c).backwards, [2])
        XCTAssertEqual(StrokeWriting.whole([], of: c).missing, [0, 1, 2])
    }

    func testOnlyForALanguageWithCharacters() throws {
        let book = try StrokeBook(file()), list = LanguageWordList([LanguageWord("三十", reading: "sān shí", meanings: ["thirty"], rank: 1), LanguageWord("人口", reading: "rén kǒu", meanings: ["population"], rank: 2)])
        var zh = LanguageStudy(LanguagePacks.pack("zh")!, words: list, phone: [.finger, .strokes], activities: LanguageActivity.all + [.trace])
        zh.take(["三十", "人口"].map { LanguageResult("recall", .word($0), .meaning, .right) })
        XCTAssertEqual(zh.charactersToWrite(book).map(\.text), ["三", "十", "口"])
        XCTAssertTrue(zh.possible.contains { $0.id == "trace" })
        let es = LanguageStudy(LanguagePacks.pack("es")!, words: list, phone: [.finger, .strokes], activities: LanguageActivity.all + [.trace])
        XCTAssertFalse(es.possible.contains { $0.id == "trace" }); XCTAssertEqual(es.charactersToWrite(book), [])
    }
}
