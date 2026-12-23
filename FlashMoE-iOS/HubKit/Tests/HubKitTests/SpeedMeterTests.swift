import XCTest
@testable import HubKit

final class SpeedMeterTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    func testSpeed() {
        let m = SpeedMeter()
        m.start(100, now: t0)
        XCTAssertNil(m.read(500, now: t0.addingTimeInterval(1)))
        XCTAssertEqual(m.read(4_100, now: t0.addingTimeInterval(2)), 2_000)
        XCTAssertNil(m.read(4_200, now: t0.addingTimeInterval(3)))
        XCTAssertEqual(m.read(8_100, now: t0.addingTimeInterval(4)), 2_000)
    }

    /// A small model right after a big one: this crashed the app two seconds into the download.
    func testTotalDrops() {
        let m = SpeedMeter()
        m.start(29_985_000_000, now: t0)
        XCTAssertNil(m.read(5_000_000, now: t0.addingTimeInterval(2.5)))
        XCTAssertEqual(m.read(25_000_000, now: t0.addingTimeInterval(4.5)), 10_000_000)
    }

    /// After a relaunch the download is already running when the first reading comes.
    func testNeverStarted() {
        let m = SpeedMeter()
        XCTAssertNil(m.read(1_000, now: t0))
        XCTAssertEqual(m.read(5_000, now: t0.addingTimeInterval(4)), 1_000)
    }

    func testClockGoesBack() {
        let m = SpeedMeter(every: 0)
        m.start(0, now: t0)
        XCTAssertNil(m.read(10, now: t0.addingTimeInterval(-5)))
        XCTAssertNil(m.read(10, now: t0))
    }
}
