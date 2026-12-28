// MoodLevels — where a chat's three mood sliders stand, and how far each may still go. They
// share one limit: a push on one takes room from the others, whose stops come closer.

import Foundation

/// One mood slider, from its left end to its right.
public enum MoodAxis: String, CaseIterable, Codable, Sendable, Identifiable {
    case kind, lively, playful
    public var id: String { rawValue }

    public var low: String {
        switch self {
        case .kind: "Blunt"
        case .lively: "Calm"
        case .playful: "Serious"
        }
    }
    public var high: String {
        switch self {
        case .kind: "Kind"
        case .lively: "Lively"
        case .playful: "Playful"
        }
    }
    var place: Int { MoodAxis.allCases.firstIndex(of: self) ?? 0 }
}

/// The three sliders: -1 is a track's left end, 1 its right, 0 the model as it came.
public struct MoodLevels: Hashable, Sendable, Codable {
    /// How far along its track a slider gets while the others rest. The stop is there on every
    /// model; how strong it is there was measured for each (MoodMeasure).
    public static let end = 0.7
    /// From here on a slider's word counts as said.
    static let heard = 0.18
    /// Closer to the middle than this, it's in the middle.
    static let rest = 0.04

    private var values: [Double]

    public init() { values = [0, 0, 0] }

    /// `kind`, `lively` and `playful` as asked, each no further than its stop.
    public init(kind: Double = 0, lively: Double = 0, playful: Double = 0) {
        self.init()
        move(.kind, to: kind); move(.lively, to: lively); move(.playful, to: playful)
    }

    public subscript(_ m: MoodAxis) -> Double { values[m.place] }

    /// All in the middle: the model writes as it always does.
    public var isResting: Bool { values.allSatisfy { $0 == 0 } }

    /// All three together, 1 at the limit.
    public var strength: Double { (values.reduce(0) { $0 + $1 * $1 }).squareRoot() / Self.end }

    /// How far this slider can go either way, with the others where they are.
    public func stop(_ m: MoodAxis) -> Double {
        let others = MoodAxis.allCases.reduce(0.0) { $1 == m ? $0 : $0 + self[$1] * self[$1] }
        // rounded down to a hundredth, so three sliders at their stops never add up to more than one
        return (max(0, Self.end * Self.end - others).squareRoot() * 100 + 1e-6).rounded(.down) / 100
    }

    /// Moves one slider, no further than its stop. A touch beside the middle is the middle.
    public mutating func move(_ m: MoodAxis, to asked: Double) {
        guard asked.isFinite else { return }
        let end = stop(m)
        values[m.place] = abs(asked) < Self.rest ? 0 : (min(end, max(-end, asked)) * 100).rounded() / 100
    }

    /// Far enough from the middle that its word is said.
    public func isHeard(_ m: MoodAxis) -> Bool { abs(self[m]) >= Self.heard }

    /// It stands at its stop: it can't go on that way.
    public func isAtStop(_ m: MoodAxis) -> Bool { self[m] != 0 && abs(self[m]) >= stop(m) - 0.005 }

    /// "Blunt, Playful"; nil while none is far enough from the middle to say.
    public var name: String? {
        let said = MoodAxis.allCases.compactMap { m in !isHeard(m) ? nil : self[m] < 0 ? m.low : m.high }
        return said.isEmpty ? nil : said.joined(separator: ", ")
    }

    /// For VoiceOver: "42 percent kind", "in the middle", "at the stop".
    public func spoken(_ m: MoodAxis) -> String {
        let v = self[m]
        guard v != 0 else { return "In the middle" }
        let word = (v < 0 ? m.low : m.high).lowercased()
        return "\(Int((abs(v) / Self.end * 100).rounded())) percent \(word)" + (isAtStop(m) ? ", at the stop" : "")
    }

    // MARK: Saved with the chat

    private enum CodingKeys: String, CodingKey { case kind, lively, playful }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(kind: try c.decodeIfPresent(Double.self, forKey: .kind) ?? 0,
                  lively: try c.decodeIfPresent(Double.self, forKey: .lively) ?? 0,
                  playful: try c.decodeIfPresent(Double.self, forKey: .playful) ?? 0)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(self[.kind], forKey: .kind)
        try c.encode(self[.lively], forKey: .lively)
        try c.encode(self[.playful], forKey: .playful)
    }
}
