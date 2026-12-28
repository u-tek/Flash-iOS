/*
 * PCPointer.swift — the arrow on the PC's screen when the half folded phone's lower half is a
 * trackpad: where it is (0 to 1, the way PCAct counts), and how far a finger moves it. The PC
 * hears of it only when something is clicked there.
 */

import Foundation

public struct PCPointer: Equatable, Sendable {
    public private(set) var x: Double
    public private(set) var y: Double

    public init(x: Double = 0.5, y: Double = 0.5) {
        self.x = min(1, max(0, x)); self.y = min(1, max(0, y))
    }

    /// A finger went that far on a pad `width` wide. The screen is `shape` times as wide as high.
    /// Slowly it's as exact as the finger; quickly one stroke goes right across.
    public mutating func move(_ dx: Double, _ dy: Double, across width: Double, shape: Double, speed: Double = 0) {
        guard width > 0, shape > 0 else { return }
        let far = 0.9 + min(1.8, max(0, speed) / 700)
        self = PCPointer(x: x + dx / width * far, y: y + dy / width * shape * far)
    }
}
