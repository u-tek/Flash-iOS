// SpeedMeter: bytes a second of a transfer, from its running total. The total can drop (the
// next model's download starts at nothing, a file starts over), so it's never subtracted blindly.

import Foundation

public final class SpeedMeter: @unchecked Sendable {
    private let lock = NSLock()
    private let every: TimeInterval
    private var at: Date?
    private var bytes: UInt64 = 0

    public init(every: TimeInterval = 2) { self.every = every }

    /// Measures from here on.
    public func start(_ total: UInt64, now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        at = now
        bytes = total
    }

    /// The speed since the last reading, once enough time has passed; nil in between.
    public func read(_ total: UInt64, now: Date = Date()) -> Double? {
        lock.lock(); defer { lock.unlock() }
        guard let from = at, total >= bytes else {
            at = now
            bytes = total
            return nil
        }
        let t = now.timeIntervalSince(from)
        guard t >= every, t > 0 else { return nil }
        let speed = Double(total - bytes) / t
        at = now
        bytes = total
        return speed
    }
}
