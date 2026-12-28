// ACE Music V1 Flash, the parts that need no GPU: the prompts its language model was trained
// on, the plan it writes, how the next token is drawn, the windows a song is made in, and the
// solver's weights. Ported from mlx-audio's MIT-licensed ace_music (itself from
// ACE-Music/ACE-Music-V1-Flash, Apache 2.0) and checked against it: tools/comfy/reference_music.py.
import Foundation

public enum MusicText {
    public static let tokensPerSecond = 25
    public static let sampleRate = 48_000
    public static let samplesPerFrame = 1920
    public static let longest = 600.0

    static let system = "# Instruction\nGenerate audio semantic tokens based on the given conditions:"

    /// Nothing to sing: empty, or only [section] marks.
    public static func isInstrumental(_ lyrics: String) -> Bool {
        lyrics.components(separatedBy: .newlines).allSatisfy {
            let l = $0.trimmingCharacters(in: .whitespaces)
            return l.isEmpty || l.range(of: #"^(?:\[\d{1,2}:\d{2}\]\s*)*(?:\[[^\]]+\]\s*)+$"#, options: .regularExpression) != nil
        }
    }

    /// What the language model reads before it writes its plan.
    public static func chat(style: String, lyrics: String) -> String {
        var words = lyrics.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        while words.last == "" { words.removeLast() }
        let sung = isInstrumental(lyrics) ? "[Instrumental]" : words.joined(separator: "\n")
        let user = "# Caption\n\(style.trimmingCharacters(in: .whitespacesAndNewlines))\n\n# Lyric\n\(sung)\n"
        let cut = String(String.UnicodeScalarView(user.unicodeScalars.prefix(4096))) + "\n\n# Reference\nnone\nuse_abc: false"
        return "<|im_start|>system\n\(system)<|im_end|>\n<|im_start|>user\n\(cut)<|im_end|>\n<|im_start|>assistant\n"
    }

    // MARK: the plan

    /// `<think>` … `</think>`: a few "key: value" lines (YAML as the model was taught to write it).
    public struct Plan: Equatable, Sendable {
        public var text: String
        public var fields: [String: String]

        /// Nil when it isn't closed or has nothing in it.
        public init?(_ written: String) {
            guard let end = written.range(of: "</think>") else { return nil }
            text = String(written[..<end.lowerBound]) + "</think>"
            fields = Self.read(text)
            if fields.isEmpty { return nil }
        }

        /// The length asked for in place of the one it planned.
        public mutating func set(seconds: Double) {
            let v = seconds == seconds.rounded() ? String(Int(seconds)) : String(seconds)
            var lines = text.components(separatedBy: "\n")
            if let i = lines.firstIndex(where: { $0.hasPrefix("duration:") }) { lines[i] = "duration: \(v)" }
            else { lines.insert("duration: \(v)", at: lines.lastIndex { $0.hasPrefix("</think>") } ?? lines.count) }
            text = lines.joined(separator: "\n")
            fields["duration"] = v
        }

        public func value(_ key: String) -> String? {
            guard let v = fields[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty,
                  !["n/a", "none", "null", "~"].contains(v.lowercased()) else { return nil }
            return v
        }

        static func read(_ text: String) -> [String: String] {
            var out: [String: String] = [:], key: String?, held: [String] = []
            func close() {
                if let k = key { out[k] = value(held) }
                key = nil; held = []
            }
            for line in text.replacingOccurrences(of: "<think>", with: "").replacingOccurrences(of: "</think>", with: "").components(separatedBy: "\n") {
                if let c = line.firstIndex(of: ":"), line[..<c].range(of: "^[A-Za-z_]+$", options: .regularExpression) != nil {
                    close()
                    key = String(line[..<c])
                    held = [line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)]
                } else if key != nil { held.append(line.trimmingCharacters(in: .whitespaces)) }
            }
            close()
            return out
        }

        /// A YAML value over one or more lines: as it is, quoted, or a block after | or >.
        private static func value(_ lines: [String]) -> String {
            var lines = lines
            while lines.count > 1, lines.last == "" { lines.removeLast() }
            let first = lines[0]
            if first.first == "|" { return lines.dropFirst().joined(separator: "\n") }
            if first.first == ">" { lines.removeFirst() }
            var folded = "", gap = false
            for l in lines {
                if l.isEmpty { folded += "\n"; gap = true; continue }
                folded += (folded.isEmpty || gap ? "" : " ") + l
                gap = false
            }
            let t = folded.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.count > 1, t.first == "'", t.last == "'" { return t.dropFirst().dropLast().replacingOccurrences(of: "''", with: "'") }
            if t.count > 1, t.first == "\"", t.last == "\"" {
                return t.dropFirst().dropLast().replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
            }
            return t
        }
    }

    // MARK: what the sound model reads

    public struct Condition: Equatable, Sendable {
        public var caption: String
        public var lyrics: String
        public var seconds: Double
        public var bpm: String?
        public var meter: String?
        public var key: String?
        /// one code, "zxx" when nobody sings
        public var language: String

        public init(caption: String, lyrics: String, seconds: Double, bpm: String? = nil, meter: String? = nil, key: String? = nil, language: String) {
            self.caption = caption; self.lyrics = lyrics; self.seconds = seconds
            self.bpm = bpm; self.meter = meter; self.key = key; self.language = language
        }

        var captionText: String {
            let meter = meter?.replacingOccurrences(of: "time signature", with: "").trimmingCharacters(in: .whitespaces)
            return "# Instruction\nGenerate audio semantic tokens based on the given conditions:\n\n# Caption\n\(caption)\n\n# Metas\n"
                + "- bpm: \(Self.or(bpm))\n- timesignature: \(Self.or(meter))\n- keyscale: \(Self.or(key))\n- duration: \(Int(seconds.rounded(.up))) seconds\n<|endoftext|>\n"
        }
        var lyricText: String { "# Languages\n\(language)\n\n# Lyric\n\(lyrics)<|endoftext|>\n" }
        private static func or(_ s: String?) -> String { s.flatMap { $0.isEmpty || $0 == "-1" ? nil : $0 } ?? "N/A" }
    }

    /// The first code in the plan, else what the words look like.
    static func language(planned: String?, lyrics: String, guess: (String) -> String?) -> String {
        let words = lyrics.replacingOccurrences(of: #"\[[^\]]*\]"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        if words.isEmpty { return "zxx" }
        let first = planned?.components(separatedBy: ",")[0].trimmingCharacters(in: .whitespaces) ?? ""
        if !first.isEmpty, !["unknown", "und", "zxx", "none", "null", "n/a"].contains(first.lowercased()) { return first }
        return guess(words) ?? "en"
    }
}

/// Draws a token: a penalty for what was just played, the `topK` likeliest, of those the first
/// that make up `topP`, then by chance. Same rules as the model's own code; its own dice.
public struct TokenDice {
    public var temperature: Float = 1
    public var topK = 100
    public var topP: Float = 0.95
    public var penalty: Float = 1
    public var window = 0
    private var state: UInt64

    public init(seed: UInt64, temperature: Float, topK: Int, topP: Float, penalty: Float = 1, window: Int = 0) {
        state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 0xD1B5_4A32_D192_ED03
        self.temperature = temperature; self.topK = topK; self.topP = topP; self.penalty = penalty; self.window = window
    }

    mutating func roll() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }

    /// What it chooses from: index and probability, likeliest first. `played` holds indices.
    func choices(_ scores: [Float], played: [Int]) -> [(index: Int, p: Double)] {
        var scores = scores
        if window > 0, penalty != 1 {
            var counts: [Int: Int] = [:]
            for t in played.suffix(window) where scores.indices.contains(t) { counts[t, default: 0] += 1 }
            for (t, n) in counts {
                let m = pow(penalty, Float(n))
                scores[t] = scores[t] < 0 ? scores[t] * m : scores[t] / m
            }
        }
        let k = topK > 0 ? min(topK, scores.count) : scores.count
        // the k best, kept in order as they're found
        var best: [Int] = []
        best.reserveCapacity(k + 1)
        for i in scores.indices where scores[i].isFinite {
            if best.count == k, scores[i] <= scores[best[k - 1]] { continue }
            var lo = 0, hi = best.count
            while lo < hi { let m = (lo + hi) / 2; if scores[best[m]] >= scores[i] { lo = m + 1 } else { hi = m } }
            best.insert(i, at: lo)
            if best.count > k { best.removeLast() }
        }
        guard let top = best.first else { return [] }
        let weights = best.map { exp(Double(scores[$0] - scores[top]) / Double(temperature)) }
        let sum = weights.reduce(0, +)
        var out: [(Int, Double)] = [], before = 0.0
        for (i, w) in zip(best, weights) {
            if topP < 1, before >= Double(topP) * sum { break }
            out.append((i, w)); before += w
        }
        return out.map { ($0.0, $0.1 / before) }
    }

    public mutating func pick(_ scores: [Float], played: [Int]) -> Int {
        let all = choices(scores, played: played)
        var left = roll()
        for c in all { left -= c.p; if left < 0 { return c.index } }
        return all.last?.index ?? 0
    }
}

/// A song is made in windows of 30.72 seconds that share 10.24 with the one before: all but the
/// last frames of that are kept as they were, the sound is faded over.
public struct MusicTimeline {
    public static let context = 256, hop = 512, redo = 16
    public static var window: Int { context + hop }
    public static let channels = 128

    public struct Window: Equatable, Sendable {
        public var start: Int, end: Int, overlap: Int, redo: Int, isLast: Bool
        public var locked: Int { overlap - redo }
        public var frames: Int { end - start }
    }

    /// frames × 128 so far
    public private(set) var latent: [Float] = []
    private var pending: [Float] = []
    /// samples given out so far
    public private(set) var given = 0
    var frames: Int { latent.count / Self.channels }

    public init() {}

    public func next(available: Int, closed: Bool) -> Window? {
        guard available > frames else { return nil }
        let overlap = min(frames, Self.context), target = frames - overlap + Self.window
        if !closed, available < target { return nil }
        let end = min(available, target)
        return Window(start: frames - overlap, end: end, overlap: overlap, redo: min(overlap, Self.redo), isLast: closed && end == available)
    }

    /// The frames a window shares with the one before.
    public func reference(_ w: Window) -> [Float] { Array(latent[(w.start * Self.channels)..<((w.start + w.overlap) * Self.channels)]) }

    /// Takes a window's frames and sound (left, right, left, …) and gives the sound that's final.
    public mutating func accept(_ w: Window, latent new: [Float], sound: [Float]) -> [Float] {
        let spf = MusicText.samplesPerFrame
        var rest = Array(sound[min(sound.count, (given - w.start * spf) * 2)...])
        let fade = min(pending.count, rest.count) / 2
        if fade > 0 {
            for i in 0..<fade {
                let a = fade > 1 ? Float(i) / Float(fade - 1) : 0
                rest[2 * i] = (1 - a) * pending[2 * i] + a * rest[2 * i]
                rest[2 * i + 1] = (1 - a) * pending[2 * i + 1] + a * rest[2 * i + 1]
            }
        }
        let sure = (w.isLast ? w.end : max(0, w.end - Self.context)) * spf
        let n = min(rest.count / 2, max(0, sure - given))
        given += n
        pending = Array(rest[(2 * n)...])
        latent = Array(latent[..<(w.start * Self.channels)]) + new
        return Array(rest[..<(2 * n)])
    }

    /// What's left when the song ends exactly on a window.
    public mutating func finish() -> [Float] {
        defer { given += pending.count / 2; pending = [] }
        return pending
    }
}

/// The third-order Adams–Bashforth solver for the sound model: a midpoint step to start with.
enum MusicSolver {
    static func weights(_ nodes: [Double], from start: Double, to end: Double) -> [Double] {
        let middle = (start + end) / 2, half = (start - end) / 2
        let points = [middle - half / 3.0.squareRoot(), middle + half / 3.0.squareRoot()]
        return nodes.indices.map { i in
            points.map { p in nodes.indices.filter { $0 != i }.reduce(1.0) { $0 * (p - nodes[$1]) / (nodes[i] - nodes[$1]) } }.reduce(0, +) / 2
        }
    }

    /// `velocity(state, time)`; `step(state, [(weight, velocity)], h)` gives state − h·Σ w·v.
    static func run<A>(_ initial: A, steps: Int, velocity: (A, Double) throws -> A, step: (A, [(Double, A)], Double) throws -> A) rethrows -> A {
        var state = initial, past: [(t: Double, v: A)] = []
        for i in 0..<steps {
            let t = 1 - Double(i) / Double(steps), after = 1 - Double(i + 1) / Double(steps), h = t - after
            let v = try velocity(state, t)
            past = [(t, v)] + past.prefix(2)
            if i == 0 {
                let mid = try step(state, [(1, v)], h / 2)
                state = try step(state, [(1, try velocity(mid, t - h / 2))], h)
            } else {
                let w = weights(past.map(\.t), from: t, to: after)
                state = try step(state, zip(w, past).map { ($0, $1.v) }, h)
            }
        }
        return state
    }
}
