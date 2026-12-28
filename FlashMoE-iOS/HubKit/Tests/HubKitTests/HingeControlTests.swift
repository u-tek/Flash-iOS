import XCTest
@testable import HubKit

final class HingeControlTests: XCTestCase {
    private func hold(_ degrees: Double...) -> HingeHold {
        var h = HingeHold()
        for d in degrees { h.moves(d >= 180 ? .flat : Hinge(partly: d)) }
        return h
    }

    // MARK: who decides

    func testAPhoneThatOnlyStandsThereDecidesNothing() {
        XCTAssertFalse(HingeHold().leads)
        XCTAssertFalse(hold(127).leads)                 // the page came up with the phone like a book
        XCTAssertFalse(hold(127, 124, 129).leads)       // it trembles
        XCTAssertTrue(hold(127, 121).leads)
        XCTAssertTrue(hold(127, 133).leads)
        XCTAssertTrue(hold(180, 178, 170).leads)
    }

    func testFlatOrShutItsAsItWas() {
        var h = hold(178, 100)
        XCTAssertTrue(h.leads)
        h.moves(.flat)   // iOS's "shut" comes as flat, too
        XCTAssertEqual(h, HingeHold())
        // asked again while it stands at an angle (a model was at work meanwhile): not moved yet
        h.moves(Hinge(partly: 100))
        XCTAssertFalse(h.leads)
    }

    func testAFingerWinsUntilItsMovedAgain() {
        var h = hold(178, 100)
        h.touched()
        XCTAssertFalse(h.leads)
        XCTAssertEqual(h.start, 100)
        h.moves(Hinge(partly: 98))
        XCTAssertFalse(h.leads)
        h.moves(Hinge(partly: 90))
        XCTAssertTrue(h.leads)
    }

    // MARK: the lid

    func testTheLid() {
        XCTAssertEqual(HingeLid.closed(at: 180), 0)
        XCTAssertEqual(HingeLid.closed(at: 128), 0)      // like a laptop, it's clear
        XCTAssertEqual(HingeLid.closed(at: 120), 0)
        XCTAssertEqual(HingeLid.closed(at: 87.5), 0.5, accuracy: 0.001)
        XCTAssertEqual(HingeLid.closed(at: 55), 1)
        XCTAssertEqual(HingeLid.closed(at: 10), 1)
        XCTAssertEqual(HingeLid.cutoff(0), 20_000, accuracy: 0.5)
        XCTAssertEqual(HingeLid.cutoff(1), 170, accuracy: 0.001)
        XCTAssertEqual(HingeLid.cutoff(2), 170, accuracy: 0.001)
        XCTAssertLessThan(HingeLid.cutoff(0.5), 2_000)
        XCTAssertEqual(HingeLid.quieter(0), 0)
        XCTAssertLessThan(HingeLid.quieter(1), 0)
    }

    /// It stands on a table less than a laptop's width open, and somebody touches it.
    func testOpeningItNeverMuffles() {
        XCTAssertEqual(HingeLid.closed(at: 96, from: 90), 0)
        XCTAssertEqual(HingeLid.closed(at: 90, from: 90), 0)
        XCTAssertEqual(HingeLid.closed(at: 72.5, from: 90), 0.5, accuracy: 0.001)
        XCTAssertEqual(HingeLid.closed(at: 55, from: 90), 1)
        XCTAssertEqual(HingeLid.closed(at: 87.5, from: 178), HingeLid.closed(at: 87.5))
        // nearly shut already: opening it lifts the lid
        XCTAssertGreaterThan(HingeLid.closed(at: 60, from: 50), HingeLid.closed(at: 70, from: 50))
        XCTAssertEqual(HingeLid.closed(at: 80, from: 50), 0)
    }

    func testTheSoundFollowsTheHandAndGetsThere() {
        var heard = 0.0
        for _ in 0..<60 { heard = HingeLid.eased(heard, to: 1, after: 0.02) }
        XCTAssertEqual(heard, 1)
        XCTAssertLessThan(HingeLid.eased(0, to: 1, after: 0.02), 0.3)   // no jump
        XCTAssertEqual(HingeLid.eased(0.4, to: 0.4, after: 0.02), 0.4)
        XCTAssertEqual(HingeLid.eased(0.4, to: 1, after: -1), 0.4)
    }

    func testTheWaveUnderTheLid() {
        let bars: [Float?] = [0.1, 1, 0.1, 1, 0.1, 1, nil, nil]
        XCTAssertEqual(SongWave.muffled(bars, by: 0), bars)
        let m = SongWave.muffled(bars, by: 1)
        XCTAssertEqual(m.count, bars.count)
        XCTAssertNil(m[6])
        XCTAssertLessThan(m[1]!, 0.5)
        XCTAssertLessThan(abs(m[1]! - m[2]!), 0.1)
        XCTAssertEqual(SongWave.muffled([], by: 1), [])
    }

    // MARK: a picture's versions

    func testThroughTheVersions() {
        // five of them, from flat
        XCTAssertEqual([178, 152, 126, 100, 74].map { HingeVersions.at($0, from: 180, last: 4) }, [4, 3, 2, 1, 0])
        XCTAssertEqual(HingeVersions.at(40, from: 180, last: 4), 0)
        // from where the phone stood like a book: all of them on the way that's left, and no later one the other way
        XCTAssertEqual(HingeVersions.at(127, from: 127, last: 4), 4)
        XCTAssertEqual(HingeVersions.at(160, from: 127, last: 4), 4)
        XCTAssertEqual(HingeVersions.at(74, from: 127, last: 4), 0)
        XCTAssertEqual(HingeVersions.at(100, from: 127, last: 4), 2)
    }

    func testNothingToGoThrough() {
        XCTAssertEqual(HingeVersions.at(90, from: 180, last: 0), 0)
        XCTAssertEqual(HingeVersions.at(60, from: 80, last: 3), 3)   // it's nearly shut already
    }

    func testItHoldsOnToOneInATremblingHand() {
        XCTAssertEqual(HingeVersions.at(139.5, from: 180, last: 4), 3)          // halfway between two of them, just above
        XCTAssertEqual(HingeVersions.at(138, from: 180, last: 4, now: 3), 3)    // and just below
        XCTAssertEqual(HingeVersions.at(138, from: 180, last: 4), 2)
        XCTAssertEqual(HingeVersions.at(130, from: 180, last: 4, now: 3), 2)
        XCTAssertEqual(HingeVersions.at(100, from: 180, last: 4, now: 9), 1)    // one that isn't there
    }
}
