/*
 * HingeControl.swift — the iPhone Duo's hinge as something to turn: how far a song is muffled by
 * the phone closing over it (`HingeLid`), which of a picture's versions it stands at
 * (`HingeVersions`), and who decides when a finger does the same thing (`HingeHold`).
 *
 * It only counts while the phone is partly open. Flat, and shut, everything is as it was before:
 * folding the phone to put it away changes nothing that lasts.
 */

import Foundation

/// The hinge leads once it's moved, and until a finger decides something else. Where the phone
/// happens to stand when it begins (on a table, like a book) is nobody's wish.
public struct HingeHold: Equatable, Sendable {
    /// How far it has to be moved before it counts, in degrees.
    public static let slack = 5.0

    /// The hinge is what decides now.
    public private(set) var leads = false
    /// Where it stood when a finger last decided, or when it was first seen partly open.
    public private(set) var start: Double?
    private var now: Double?

    public init() {}

    public mutating func moves(_ h: Hinge) {
        guard h.isPartly else { self = HingeHold(); return }
        now = h.degrees
        guard let start else { self.start = h.degrees; return }
        if abs(h.degrees - start) >= Self.slack { leads = true }
    }

    /// A finger decided: that stays until the hinge is moved again.
    public mutating func touched() {
        leads = false
        start = now
    }
}

/// A song under the phone's lid. 0: open, nothing is changed; 1: as muffled as it gets.
public enum HingeLid {
    /// From here on up it's as clear as ever: a phone put down like a laptop, with the song's controls
    /// on its lower half, is at 95 degrees or more.
    public static let clear = 95.0
    public static let shut = 55.0

    /// `start`: where the phone stood when the hinge got to decide. It was clear there, so opening
    /// it from there never muffles anything.
    public static func closed(at degrees: Double, from start: Double = 180) -> Double {
        let top = min(clear, max(start, shut + 20))
        return 1 - min(1, max(0, (degrees - shut) / (top - shut)))
    }

    /// What's left of the sound's height, in hertz: from all of it down to a thud through a wall.
    public static func cutoff(_ closed: Double) -> Double { 170 * pow(20_000 / 170, 1 - min(1, max(0, closed))) }

    /// And how much quieter it is, in decibels.
    public static func quieter(_ closed: Double) -> Double { -4 * min(1, max(0, closed)) }

    /// One step of `seconds` from what's heard to what it should be: fast enough to follow a hand,
    /// slow enough not to crackle.
    public static func eased(_ heard: Double, to closed: Double, after seconds: Double) -> Double {
        let next = heard + (closed - heard) * (1 - exp(-max(0, seconds) / 0.07))
        return abs(next - closed) < 0.004 ? closed : next
    }
}

/// A picture's versions along the hinge: where it was at first is the one that's shown, and shutting
/// the phone goes back to the first.
public enum HingeVersions {
    /// Here it's at the first one. Under it the phone is being put away.
    public static let first = 74.0

    /// Which one it stands at. `last`: the one that's shown. `now`: the one it stood at before, which
    /// it holds on to a little, so that a trembling hand doesn't flicker between two.
    public static func at(_ degrees: Double, from start: Double, last: Int, now: Int? = nil) -> Int {
        let top = min(178, start), room = top - first
        guard last > 0, room >= 10, degrees < top else { return max(0, last) }
        let exact = Double(last) * max(0, (degrees - first) / room)
        if let now, (0...last).contains(now), abs(exact - Double(now)) < 0.6 { return now }
        return min(last, Int(exact.rounded()))
    }
}

extension SongWave {
    /// The bars as they look under the lid: lower, and one like the other.
    public static func muffled(_ bars: [Float?], by closed: Double) -> [Float?] {
        guard closed > 0, !bars.isEmpty else { return bars }
        let k = Float(min(1, closed))
        return bars.indices.map { i in
            guard let own = bars[i] else { return nil }
            let near = bars[max(0, i - 4)...min(bars.count - 1, i + 4)].compactMap { $0 }
            let soft = near.reduce(0, +) / Float(near.count) * 0.42
            return own * (1 - k) + soft * k
        }
    }
}
