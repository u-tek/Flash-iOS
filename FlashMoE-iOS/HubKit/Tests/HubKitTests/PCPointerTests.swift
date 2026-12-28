import XCTest
@testable import HubKit

final class PCPointerTests: XCTestCase {
    func testAFingerMovesIt() {
        var p = PCPointer()
        p.move(60, 0, across: 600, shape: 16.0 / 9)
        XCTAssertEqual(p.x, 0.59, accuracy: 0.0001)
        XCTAssertEqual(p.y, 0.5)
        // as far down as across on the screen, which is lower than it's wide
        var q = PCPointer(x: 0.2, y: 0.2)
        q.move(60, 60, across: 600, shape: 2)
        XCTAssertEqual((q.y - 0.2) / 2, q.x - 0.2, accuracy: 0.0001)
    }

    func testFastGoesFurtherAndItStaysOnTheScreen() {
        var slow = PCPointer(), fast = PCPointer()
        slow.move(30, 0, across: 600, shape: 1.6, speed: 40)
        fast.move(30, 0, across: 600, shape: 1.6, speed: 1500)
        XCTAssertGreaterThan(fast.x, slow.x)
        fast.move(9000, -9000, across: 600, shape: 1.6, speed: 90_000)
        XCTAssertEqual(fast, PCPointer(x: 1, y: 0))
        fast.move(10, 10, across: 0, shape: 1.6)
        XCTAssertEqual(fast, PCPointer(x: 1, y: 0))
    }
}
