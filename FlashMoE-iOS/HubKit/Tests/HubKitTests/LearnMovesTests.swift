import XCTest
@testable import HubKit

final class LearnMovesTests: XCTestCase {
    private let tones = LanguagePacks.pack("zh")!.askedTones.map(\.course)

    func testACurveGoesWhereItsToneGoes() {
        for c in tones {
            let l = LearnCurve.line(c)
            XCTAssertEqual(l.count, 25); XCTAssertEqual(l[0].x, 0); XCTAssertEqual(l[24].x, 1)
            XCTAssertEqual(l[0].y, 1 - (c[0] - 1) / 4, accuracy: 0.001); XCTAssertEqual(l[24].y, 1 - (c[c.count - 1] - 1) / 4, accuracy: 0.001)
            XCTAssertTrue(l.allSatisfy { $0.y > -0.02 && $0.y < 1.02 })
        }
        XCTAssertTrue(LearnCurve.line([]).isEmpty); XCTAssertEqual(LearnCurve.line([3]).map(\.y), Array(repeating: 0.5, count: 25))
        let two = LearnCurve.lines([[5, 5], [5, 1]])
        XCTAssertLessThan(two[0].last!.x, two[1][0].x); XCTAssertEqual(two[1].last!.x, 1, accuracy: 0.001)
    }

    func testACurveIsSaidInWords() {
        XCTAssertEqual(tones.map(LearnCurve.how), ["stays high", "rises", "dips low", "falls"])
        XCTAssertEqual(LearnCurve.how([[3, 5], [2, 1, 4]]), "rises, then dips low"); XCTAssertEqual(LearnCurve.how([2, 1]), "stays low"); XCTAssertEqual(LearnCurve.how([Double]()), "is light")
    }

    func testAWordStandsBesideTheCurves() {
        let box = CGSize(width: 312, height: 394), word = CGSize(width: 108, height: 148)
        func drawn(_ c: [Double]) -> [CGPoint] { LearnCurve.line(c).map { CGPoint(x: $0.x * 312, y: $0.y * 394) } }
        for a in tones { for b in tones where a != b {
            let (at, scale) = LearnCurve.places([word, word], in: box, lines: [drawn(a), drawn(b)], near: [0, 1])
            XCTAssertEqual(at.count, 2)
            let r = at.map { CGRect(x: $0.x, y: $0.y, width: word.width * scale, height: word.height * scale) }
            XCTAssertFalse(r[0].intersects(r[1]), "\(a) \(b)")
            for p in drawn(a) + drawn(b) { XCTAssertFalse(r[0].insetBy(dx: -8, dy: -8).contains(p) || r[1].insetBy(dx: -8, dy: -8).contains(p), "\(a) \(b) at \(p), \(scale)") }
            for x in r { XCTAssertTrue(x.minX >= 0 && x.minY >= 0 && x.maxX <= box.width + 0.01 && x.maxY <= box.height + 0.01) }
        } }
    }

    func testACharacterPartsAlongTheFold() {
        let p = LearnParting(.init(0.02, 0.1, 0.42, 0.95), .init(0.45, 0.1, 0.98, 0.9))
        // shut and together it's the character as it's written
        let l = p.shut(false, 0, width: 466, side: 356, top: 8), r = p.shut(true, 0, width: 466, side: 356, top: 8)
        XCTAssertEqual(l.side, 356); XCTAssertEqual(LearnParting.at(.init(0.02, 0.1), of: p.left, l).x, 55 + 0.02 * 356, accuracy: 0.01)
        XCTAssertEqual(LearnParting.at(.init(0.45, 0.1), of: p.right, r).x - LearnParting.at(.init(0.42, 0.1), of: p.left, l).x, 0.03 * 356, accuracy: 0.01)
        // apart they stand at the edges, and never past them
        var last = -1.0
        for q in stride(from: 0.0, through: 1, by: 0.1) {
            let a = p.shut(false, q, width: 466, side: 356, top: 8), b = p.shut(true, q, width: 466, side: 356, top: 8)
            let gap = (b.x - 0.53 * b.side / 2) - (a.x + 0.4 * a.side / 2)
            XCTAssertGreaterThan(gap, last); last = gap
            XCTAssertGreaterThanOrEqual(a.x - 0.4 * a.side / 2, 17.9); XCTAssertLessThanOrEqual(b.x + 0.53 * b.side / 2, 448.1)
        }
        // open: neither ever lies on the fold
        for q in stride(from: 0.0, through: 1, by: 0.1) {
            let a = p.open(false, q, fold: 470...481, pages: (237, 682), y: 226, small: 277, room: CGSize(width: 330, height: 286)), b = p.open(true, q, fold: 470...481, pages: (237, 682), y: 226, small: 277, room: CGSize(width: 330, height: 286))
            XCTAssertLessThan(a.x + 0.4 * a.side / 2, 470); XCTAssertGreaterThan(b.x - 0.53 * b.side / 2, 481)
        }
        XCTAssertEqual(LearnParting.shut(0), 0); XCTAssertEqual(LearnParting.shut(88), 1); XCTAssertEqual(LearnParting.open(92), 0); XCTAssertEqual(LearnParting.open(180), 1)
    }

    func testRainNeverFallsOnTheFold() {
        let ground = [30.0...464, 487...890]
        for k in 0...100 { for wide in [60.0, 152, 230] {
            let x = LearnFalling.x(Double(k) / 100, wide: wide, on: ground)
            XCTAssertTrue(ground.contains { $0.lowerBound <= x - wide / 2 + 0.001 && x + wide / 2 <= $0.upperBound + 0.001 }, "\(k) \(wide): \(x)")
        } }
        XCTAssertEqual(LearnFalling.x(0.5, wide: 500, on: [30...380]), 280, "wider than there's room: it begins at the left")
        XCTAssertEqual(LearnFalling.x(0, wide: 100, on: ground), 80); XCTAssertEqual(LearnFalling.x(1, wide: 100, on: ground), 840)
    }
}
