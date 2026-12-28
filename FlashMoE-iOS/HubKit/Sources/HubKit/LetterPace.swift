import Foundation

/// How the newest letters of a reply come in. A slow model writes a word every quarter of a
/// second: its letters take that long to come, one after the other, so the line moves on
/// evenly instead of jumping with each word. A quick one's are there almost at once.
/// Times are in seconds, on any clock.
public struct LetterPace: Sendable, Equatable {
    private var from = 0.0, to = 0.0
    private var fromTail = 4.0, toTail = 4.0
    private var start = 0.0, takes = 0.0
    private var last: Double?
    private var gap = 0.12
    private var perSecond = 60.0

    public init() {}

    private func part(_ now: Double) -> Double { takes > 0 ? min(1, max(0, (now - start) / takes)) : 1 }

    /// When everything there is has come in.
    public var ends: Double { start + takes }

    /// How many of the `letters` there are now haven't come in yet.
    public func waiting(_ letters: Int, at now: Double) -> Double {
        guard last != nil else { return letters > 40 ? 0 : Double(letters) }
        return max(0, Double(letters) - (from + (to - from) * part(now)))
    }

    /// How many of the last ones that came in are still faint: about a fifth of a second's worth.
    public func tail(at now: Double) -> Double { fromTail + (toTail - fromTail) * part(now) }

    /// There are `letters` letters now.
    public mutating func arrived(_ letters: Int, at now: Double) {
        guard let before = last else {
            last = now
            // a reply that was there already doesn't come in again
            (from, to, start, takes) = (letters > 40 ? Double(letters) : 0, Double(letters), now, 0.15)
            return
        }
        let new = Double(letters) - to, out = from + (to - from) * part(now), soft = tail(at: now)
        guard new > 0 else {   // a mark became bold type: nothing new to read
            to = Double(letters)
            from = min(from, to)
            return
        }
        last = now
        let waited = min(0.6, max(0.02, now - before))
        gap += (waited - gap) * 0.35
        perSecond += (new / waited - perSecond) * 0.35
        (from, to, start, takes) = (out, Double(letters), now, min(0.5, max(0.05, gap * 1.15)))
        (fromTail, toTail) = (soft, min(22, max(4, perSecond * 0.2)))
    }

    /// That was the last of it.
    public mutating func ended(_ letters: Int, at now: Double) {
        let out = from + (to - from) * part(now), soft = tail(at: now)
        (from, to, start, takes) = (min(out, Double(letters)), Double(letters), now, 0.25)
        (fromTail, toTail) = (soft, 0)
        last = now
    }
}

public enum ThinkingEnd {
    /// The end of a text that's being written, for a few lines at the foot of it. It starts
    /// where a paragraph does, or at a word that stays the first for a while: the lines don't
    /// break anew with every word that comes.
    public static func of(_ text: String, least: Int = 500) -> String {
        let count = text.count
        guard count > least else { return text }
        let edge = text.index(text.endIndex, offsetBy: -least)
        let early = text.index(edge, offsetBy: -min(900, count - least))
        if let line = text[early..<edge].lastIndex(where: \.isNewline) { return String(text[text.index(after: line)...]) }
        let start = text.index(text.startIndex, offsetBy: max(0, count - least - 40) / 400 * 400)   // with room for a space after it
        guard start > text.startIndex, let space = text[start..<edge].firstIndex(where: \.isWhitespace) else { return String(text[start...]) }
        return String(text[text.index(after: space)...])
    }
}
