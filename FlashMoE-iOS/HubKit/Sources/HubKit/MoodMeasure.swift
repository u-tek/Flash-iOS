// MoodMeasure — finds how far each mood slider of a model can go. Every model takes something
// else: the same push that makes one chatty makes another talk nonsense. So each slider's two
// sides are tried with growing strength on a few short replies until one falls apart
// (FallingApart), and the stop goes well below that. Then all three are pushed together, as
// far as their shared limit lets them, and a bit more: that has to hold too.

import Foundation

public struct MoodMeasure: Sendable {
    /// What to try next: a strength for each slider (minus is to the left).
    public struct Trial: Sendable, Hashable {
        public var strengths: [MoodAxis: Double]
        /// What the model answers, and how much of each answer it writes.
        public var questions: [String]
        public var tokens: Int
    }
    /// The model as it is, to compare with.
    public static let usual = Trial(strengths: [:], questions: MoodLessons.trials, tokens: 32)

    /// The strengths that are tried. 1 is as much as lies between the two moods in the sentences
    /// the directions were made from.
    static let steps = [0.5, 0.75, 1, 1.35, 1.8, 2.4, 3.2, 4.3, 5.7, 7.5]
    /// The stop, as a share of the strength where the text fell apart.
    static let share = 0.55
    /// How far past the limit all three together are tried.
    static let beyond = 1.25

    private enum Side: CaseIterable { case low, high }
    private let sides = MoodAxis.allCases.flatMap { m in Side.allCases.map { (m, $0) } }
    private var side = 0
    /// The step being tried, and the smallest one that fell apart on this side.
    private var step = 4
    private var held = -1, fell = MoodMeasure.steps.count
    private var broke: [Double] = []

    /// Which of the sliders go left, in the trials of all three together.
    private static let corners: [[Double]] = [[1, 1, 1], [-1, -1, -1], [-1, 1, 1], [1, -1, 1]]
    private var corner = 0
    /// What the measured strengths are cut down to when all three together don't hold.
    private var cut = 1.0
    public private(set) var isDone = false
    /// Trials so far.
    public private(set) var tried = 0

    public init() {}

    /// Nil once everything is measured.
    public var next: Trial? {
        if isDone { return nil }
        if side < sides.count {
            let (m, s) = sides[side]
            return Trial(strengths: [m: s == .low ? -Self.steps[step] : Self.steps[step]], questions: MoodLessons.trials, tokens: 32)
        }
        // at the shared limit the three are pushed by the same share of their own stop; one longer
        // reply, as what's written so far pushes too
        let part = Self.beyond / Double(MoodAxis.allCases.count).squareRoot(), ends = ends
        return Trial(strengths: Dictionary(uniqueKeysWithValues: MoodAxis.allCases.map { m in
            let sign = Self.corners[corner][m.place], e = ends[m] ?? MoodEnds(low: 0, high: 0)
            return (m, sign * part * (sign < 0 ? e.low : e.high))
        }), questions: [MoodLessons.trials[corner % MoodLessons.trials.count]], tokens: 96)
    }

    /// How the replies of the last trial came out.
    public mutating func result(fellApart: Bool) {
        guard !isDone else { return }
        tried += 1
        if side < sides.count {
            if fellApart { fell = min(fell, step) } else { held = max(held, step) }
            if fell - held <= 1 {
                // past the last step it held everywhere: as if the next one had been too much
                broke.append(fell < Self.steps.count ? Self.steps[fell] : Self.steps[Self.steps.count - 1])
                side += 1
                // the other sides are likely to give way near here
                step = max(0, min(Self.steps.count - 1, fell - 1))
                (held, fell) = (-1, Self.steps.count)
            } else {
                step = fellApart ? step - 1 : step + 1
            }
        } else if fellApart, cut > 0.3 {
            cut *= 0.8
        } else {
            corner += 1
            if corner == Self.corners.count { isDone = true }
        }
    }

    /// About how far along it is, 0...1: how many trials there will be isn't known.
    public var progress: Double {
        if isDone { return 1 }
        if side < sides.count { return 0.8 * Double(side) / Double(sides.count) }
        return 0.8 + 0.2 * Double(corner) / Double(Self.corners.count)
    }

    /// The strengths at the stops, as measured so far.
    public var ends: [MoodAxis: MoodEnds] {
        var out: [MoodAxis: MoodEnds] = [:]
        for (i, b) in broke.enumerated() {
            let (m, s) = sides[i], v = b * Self.share * cut
            var e = out[m] ?? MoodEnds(low: 0, high: 0)
            if s == .low { e.low = v } else { e.high = v }
            out[m] = e
        }
        return out
    }
}
