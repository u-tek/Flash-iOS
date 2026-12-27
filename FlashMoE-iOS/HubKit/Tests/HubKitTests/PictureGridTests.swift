import XCTest
@testable import HubKit

final class PictureGridTests: XCTestCase {
    func testThePictureUnderTheFingers() {
        let g = PictureGrid(across: 3, width: 306, gap: 3)
        XCTAssertEqual(g.side, 100, accuracy: 0.001)
        XCTAssertEqual(g.index(x: 10, y: 10, count: 20), 0)
        XCTAssertEqual(g.index(x: 210, y: 110, count: 20), 5)
        XCTAssertEqual(g.index(x: 900, y: 0, count: 20), 2)      // beside them
        XCTAssertEqual(g.index(x: -5, y: -40, count: 20), 0)
        XCTAssertEqual(g.index(x: 0, y: 5000, count: 20), 19)    // under the last
        XCTAssertNil(g.index(x: 0, y: 0, count: 0))
    }

    func testWhatAPinchDoes() {
        XCTAssertEqual(PictureGrid.pinch(1.2, across: 3, levels: [3, 5]), .scale(1.2))
        XCTAssertEqual(PictureGrid.pinch(1.6, across: 3, levels: [3, 5]), .one)
        XCTAssertEqual(PictureGrid.pinch(1.6, across: 5, levels: [3, 5]), .across(3))
        XCTAssertEqual(PictureGrid.pinch(0.6, across: 3, levels: [3, 5]), .across(5))
        // no more than there are: it gives a little
        guard case .scale(let k) = PictureGrid.pinch(0.5, across: 6, levels: [3, 6]) else { return XCTFail() }
        XCTAssertEqual(k, 0.9, accuracy: 0.001)
    }
}
