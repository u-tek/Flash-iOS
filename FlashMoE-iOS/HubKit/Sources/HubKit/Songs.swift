import Foundation

/// A song the phone made: what was asked for, what came out, and how loud it is along the way.
public struct Song: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var date: Date
    public var title: String
    public var style: String
    /// with [verse] and [chorus]; empty: nobody sings
    public var lyrics: String
    /// what there is, which is less than what was asked for when it was stopped
    public var seconds: Double
    public var bpm: String?
    public var key: String?
    public var seed: UInt64
    /// 0 to 1, evenly along the song
    public var bars: [Float]

    public init(date: Date, title: String, style: String, lyrics: String, seconds: Double, bpm: String? = nil, key: String? = nil, seed: UInt64, bars: [Float]) {
        self.date = date; self.title = title; self.style = style; self.lyrics = lyrics; self.seconds = seconds
        self.bpm = bpm; self.key = key; self.seed = seed; self.bars = bars
    }

    public var file: String { id.uuidString + ".m4a" }

    /// "2:40 · 96 BPM · A minor"
    public var line: String {
        ([Songs.clock(seconds)] + [bpm.map { $0 + " BPM" }, key].compactMap { $0 }.filter { !$0.isEmpty && $0 != "N/A BPM" && $0 != "N/A" }).joined(separator: " · ")
    }
}

public enum Songs {
    /// what can be picked, in seconds; the model makes up to ten minutes
    public static let lengths = [30, 60, 120, 180, 300, 600]
    public static let longest = 600

    public static func name(length s: Int) -> String { s < 60 ? "\(s) s" : "\(s / 60) min" }
    public static func nearest(_ s: Int) -> Int { lengths.min { abs($0 - s) < abs($1 - s) } ?? 120 }

    public static func clock(_ seconds: Double) -> String {
        let s = seconds.isFinite ? max(0, Int(seconds)) : 0
        return "\(s / 60):" + (s % 60 < 10 ? "0" : "") + "\(s % 60)"
    }

    /// The first words of what was asked for, without "a song about".
    public static func title(for asked: String) -> String {
        var words = asked.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        let lead = #"^(please )?((make|write|create|compose|sing) )?(me )?((a|an|the) )?((short|long|new) )?(song|track|piece of music|tune)( (about|of|for|with|on))?\s+"#
        if let r = words.range(of: lead, options: [.regularExpression, .caseInsensitive]), r.upperBound < words.endIndex { words.removeSubrange(r) }
        if let cut = words.firstIndex(where: { ",.;:!?(".contains($0) }), cut > words.startIndex { words = String(words[..<cut]) }
        let few = words.split(separator: " ").prefix(6).joined(separator: " ")
        guard let first = few.first else { return "Song" }
        return first.uppercased() + few.dropFirst()
    }

    /// The words with a new part begun at the end.
    public static func adding(_ part: String, to lyrics: String) -> String {
        let before = lyrics.trimmingCharacters(in: .whitespacesAndNewlines)
        return (before.isEmpty ? "" : before + "\n\n") + "[\(part)]\n"
    }

    public enum Stage: String, Sendable, Codable { case planning, composing, sound }

    /// How far the whole song is, 0 to 1: the sound takes the longest.
    public static func whole(_ stage: Stage, _ done: Double) -> Double {
        let d = min(1, max(0, done))
        switch stage {
        case .planning: return 0.05 * d
        case .composing: return 0.05 + 0.3 * d
        case .sound: return 0.35 + 0.65 * d
        }
    }
}

/// How loud a song is along the way, measured while its parts arrive (left, right, left, …).
public struct SongBars: Sendable {
    public static let count = 80
    private let perBar: Double
    private var sums: [Double], heard: [Int]
    private var at = 0

    public init(seconds: Double, rate: Int) {
        perBar = max(1, seconds * Double(rate) / Double(Self.count))
        sums = Array(repeating: 0, count: Self.count); heard = Array(repeating: 0, count: Self.count)
    }

    public mutating func take(_ sound: [Float]) {
        var i = 0
        while i + 1 < sound.count {
            let bar = min(Self.count - 1, Int(Double(at) / perBar))
            let v = (Double(sound[i]) + Double(sound[i + 1])) / 2
            if v.isFinite { sums[bar] += v * v }
            heard[bar] += 1
            at += 1; i += 2
        }
    }

    /// The bars there are so far, the loudest at 1.
    public var bars: [Float] {
        let filled = heard.firstIndex(of: 0) ?? Self.count
        let level = (0..<filled).map { (sums[$0] / Double(heard[$0])).squareRoot() }
        let top = level.max() ?? 0
        return level.map { top > 0 ? Float(max(0.03, $0 / top)) : 0.03 }
    }
}
