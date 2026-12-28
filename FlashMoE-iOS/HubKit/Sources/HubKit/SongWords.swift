/*
 * SongWords.swift — which line of a song's lyrics is about being sung. The music model doesn't say
 * when it sings what, so it's worked out: the lines share the song by how long they are, with a
 * break before each part and some music at both ends. Good for reading along and for going near a
 * line, not to the word.
 */

import Foundation

public struct SongWords: Equatable, Sendable {
    /// Without [verse] and [chorus], and without empty ones.
    public let lines: [String]
    /// where each begins and the last one ends, 0 to 1 of the song
    private let begins: [Double]

    /// A break before a part is as long as so many letters, and no line is shorter than so many.
    private static let pause = 14.0, least = 10.0
    /// The music before the first line and after the last one, of the whole song.
    private static let ends = 0.06

    public init(_ lyrics: String) {
        var lines: [String] = [], starts: [Double] = [], at = 0.0, isPart = false
        for raw in lyrics.split(whereSeparator: \.isNewline) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { continue }
            if l.hasPrefix("[") && l.hasSuffix("]") { isPart = true; continue }
            if isPart, !lines.isEmpty { at += Self.pause }
            isPart = false
            lines.append(l)
            starts.append(at)
            at += max(Self.least, Double(l.count))
        }
        self.lines = lines
        let all = at, room = 1 - Self.ends * 2
        begins = lines.isEmpty ? [] : (starts + [at]).map { Self.ends + $0 / all * room }
    }

    /// The one that's sung then; nil before the first and when there are none.
    public func index(at time: Double, of long: Double) -> Int? {
        guard !lines.isEmpty, long > 0, time.isFinite else { return nil }
        let part = time / long
        guard part >= begins[0] else { return nil }
        return min(lines.count - 1, (begins.dropLast().lastIndex { $0 <= part }) ?? 0)
    }

    /// Where in the song a line begins.
    public func time(of line: Int, in long: Double) -> Double {
        guard lines.indices.contains(line) else { return 0 }
        return begins[line] * max(0, long)
    }
}
