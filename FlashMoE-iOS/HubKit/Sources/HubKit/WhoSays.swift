/*
 * WhoSays.swift — who says which line of a recording. The speaker model hears when each voice
 * talks; a line belongs to the voice that's heard most while it's said. They're "Speaker 1",
 * "Speaker 2" until someone gives them a name, which then counts everywhere. With one voice
 * there are no names at all.
 */

import Foundation

extension RecordingReading {
    /// A stretch of sound one voice was heard in.
    public struct Heard: Hashable, Sendable {
        public var voice: String
        public var start: Double
        public var end: Double
        public init(voice: String, start: Double, end: Double) { self.voice = voice; self.start = start; self.end = end }
    }

    public struct Speakers: Codable, Hashable, Sendable {
        /// Who says each line of the transcript: 0 spoke first. nil: nobody was heard there.
        public private(set) var lines: [Int?]
        /// The names they were given.
        public private(set) var names: [Int: String]

        public init(lines: [Int?] = [], names: [Int: String] = [:]) { self.lines = lines; self.names = names }

        public var count: Int { Set(lines.compactMap { $0 }).count }

        public func name(_ who: Int) -> String { names[who] ?? "Speaker \(who + 1)" }

        /// Who says a line; nil when there's only one voice.
        public func who(_ line: Int) -> Int? { count > 1 && lines.indices.contains(line) ? lines[line] : nil }

        /// For each of `n` lines the name of who says it.
        public func each(of n: Int) -> [String?] {
            guard count > 1 else { return Array(repeating: nil, count: n) }
            return (0..<n).map { i in lines.indices.contains(i) ? lines[i].map(name) : nil }
        }

        /// Whose name stands over a line: someone else than in the line before it.
        public func turn(at line: Int) -> Int? {
            guard let w = who(line) else { return nil }
            return line > 0 && lines[line - 1] == w ? nil : w
        }

        /// One more line at the end.
        public mutating func add(_ who: Int?) { lines.append(who) }

        /// Another name for someone: what they were called, and what they're called now. The name
        /// someone else here has makes them one person; an empty one takes the name away.
        public mutating func rename(_ who: Int, _ name: String) -> (old: String, new: String)? {
            guard lines.contains(who) else { return nil }
            let old = self.name(who), new = Self.tidy(name)
            if let same = Set(lines.compactMap { $0 }).sorted().first(where: { $0 != who && self.name($0).lowercased() == new.lowercased() }) {
                lines = lines.map { $0 == who ? same : $0 }
                names[who] = nil
                return (old, self.name(same))
            }
            names[who] = new.isEmpty || new == "Speaker \(who + 1)" ? nil : new
            return self.name(who) == old ? nil : (old, self.name(who))
        }

        /// The names someone gave before, on the same voices heard again: `from` stood over `old` lines, `now` are these.
        public func named(like from: Speakers, _ old: [Line], _ now: [Line]) -> Speakers {
            guard count > 1, !from.names.isEmpty else { return self }
            func end(_ i: Int, _ l: [Line]) -> Double { i + 1 < l.count ? l[i + 1].start : l[i].start + 3 }
            // how long each of these spoke while each of those did
            var both: [Int: [Int: Double]] = [:], j = 0
            for i in now.indices {
                guard lines.indices.contains(i), let me = lines[i] else { continue }
                while j < old.count, end(j, old) <= now[i].start { j += 1 }
                var k = j
                while k < old.count, old[k].start < end(i, now) {
                    if from.lines.indices.contains(k), let them = from.lines[k] {
                        both[me, default: [:]][them, default: 0] += min(end(k, old), end(i, now)) - max(old[k].start, now[i].start)
                    }
                    k += 1
                }
            }
            let all = both.flatMap { me, them in them.map { (me: me, them: $0.key, long: $0.value) } }.sorted { ($0.long, $1.me) > ($1.long, $0.me) }
            var out = self, mine = Set<Int>(), theirs = Set<Int>()
            for a in all where !mine.contains(a.me) && !theirs.contains(a.them) {
                mine.insert(a.me); theirs.insert(a.them)
                if let n = from.names[a.them] { out.names[a.me] = n }
            }
            return out
        }

        /// A text written with the names of `old`, with the ones that count now.
        public func caughtUp(_ text: String, from old: Speakers) -> String {
            let all = Set(lines.compactMap { $0 }).sorted()
            // by way of a character nobody writes: one may have the name another had
            func mark(_ who: Int) -> String { UnicodeScalar(0xE000 + who % 6_000).map { String(Character($0)) } ?? "" }
            let marked = all.reduce(text) { RecordingReading.renamed($0, from: old.name($1), to: mark($1)) }
            return all.reduce(marked) { $0.replacingOccurrences(of: mark($1), with: name($1)) }
        }

        static func tidy(_ name: String) -> String {
            String(name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(40)).trimmingCharacters(in: CharacterSet(charactersIn: " :"))
        }

        /// Names from other recordings to pick from while one is typed: none that somebody here has.
        public func offers(_ known: [String], typed: String, most: Int = 4) -> [String] {
            let t = Self.tidy(typed).lowercased(), here = Set(lines.compactMap { $0 }.map { name($0).lowercased() })
            var seen = Set<String>()
            return Array(known.filter { n in
                let l = n.lowercased()
                return !here.contains(l) && l != t && (t.isEmpty || l.hasPrefix(t) || l.contains(" " + t)) && seen.insert(l).inserted
            }.prefix(most))
        }
    }

    /// Who says each line. A line lasts until the next one starts, and belongs to the voice heard
    /// most in it; where nobody was heard, to the voice right beside it. A voice that's hardly there
    /// (a cough, a radio) doesn't count.
    public static func speakers(_ lines: [Line], heard: [Heard]) -> Speakers {
        let real = heard.filter { $0.start.isFinite && $0.end.isFinite && $0.end > $0.start }
        var long: [String: Double] = [:]
        for h in real { long[h.voice, default: 0] += h.end - h.start }
        let least = min(5, max(1.5, long.values.reduce(0, +) * 0.02))
        let all = real.filter { long[$0.voice]! >= least }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        guard Set(all.map(\.voice)).count > 1 else { return Speakers() }

        var numbers: [String: Int] = [:]
        let out = lines.indices.map { i -> Int? in
            let from = lines[i].start, to = i + 1 < lines.count ? max(from, lines[i + 1].start) : .infinity
            var share: [String: Double] = [:], near: (voice: String, gap: Double)?
            for h in all {
                if h.start >= to + 3 { break }
                let both = min(to, h.end) - max(from, h.start)
                if both > 0 { share[h.voice, default: 0] += both }
                else if -both <= 3, near.map({ -both < $0.gap }) ?? true { near = (h.voice, -both) }
            }
            // alike: the one with the first name, so it's the same every time
            guard let v = share.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key ?? near?.voice else { return nil }
            if let n = numbers[v] { return n }
            numbers[v] = numbers.count
            return numbers[v]
        }
        return numbers.count > 1 ? Speakers(lines: out) : Speakers()
    }

    /// Everything that was said, without the times.
    public static func words(_ lines: [Line]) -> String {
        lines.map(\.said).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// A text with somebody's old name replaced by the new one, wherever it stands on its own.
    public static func renamed(_ text: String, from old: String, to new: String) -> String {
        guard !old.isEmpty, old != new else { return text }
        // a model may write "speaker 1"; somebody's own name only counts as it's written ("will" isn't Will)
        let options: String.CompareOptions = old.wholeMatch(of: #/Speaker \d+/#) == nil ? [] : .caseInsensitive
        var out = "", at = text.startIndex
        while let r = text.range(of: old, options: options, range: at..<text.endIndex) {
            let inWord = r.lowerBound > text.startIndex && isWord(text[text.index(before: r.lowerBound)]) || r.upperBound < text.endIndex && isWord(text[r.upperBound])
            out += text[at..<r.lowerBound]
            out += inWord ? String(text[r]) : new
            at = r.upperBound
        }
        return out + text[at...]
    }

    private static func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber }
}
