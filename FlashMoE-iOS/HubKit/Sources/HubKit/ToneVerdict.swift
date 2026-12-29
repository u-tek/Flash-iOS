/*
 * ToneVerdict.swift — right, wrong or not sure. The lines are drawn where they are because of what real recordings
 * showed (tools/language/tones): of people who say a tone right only a few in a hundred may be corrected.
 */

/// What can be said about a tone somebody said.
public enum ToneVerdict: String, Codable, Hashable, Sendable {
    case right, wrong
    /// Too short, too noisy, or it could have been either.
    case unsure

    /// `p`: how likely each tone is. `want`: the ones that are right. `clear`: decibels above the noise. `heard`: moments with a pitch.
    static func of(_ p: [Double], want: [Int], clear: Double, heard: Int) -> ToneVerdict {
        guard clear >= 8, heard >= 5, let best = p.indices.max(by: { p[$0] < p[$1] }) else { return .unsure }
        let mine = want.reduce(0) { $0 + p[$1] }
        if want.contains(best) && p[best] >= 0.4 || mine >= 0.45 { return .right }
        return mine < 0.04 && p[best] > 0.85 ? .wrong : .unsure
    }
}
