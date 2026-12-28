// MoodVectors — what a mood slider adds to a model while it writes. Inside a model a text is a
// row of numbers that goes from layer to layer. Sentences in two moods, about the same things,
// give rows that differ in one direction above all, and adding a little of that direction moves
// what is written towards one mood or the other. Nothing is added to what the model is told.
//
// Here is the arithmetic: directions from the sentences (MoodLessons), what to add for where
// the sliders stand, and the file it's kept in. Which layers can be read and added to is the
// engine's business (LocalEngines' LlamaMoods).

import Foundation

/// The directions of one model, for a run of its middle layers.
public struct MoodVectors: Sendable, Equatable {
    /// Numbers in one layer's row.
    public let width: Int
    /// The layers it's added after, one after another.
    public let layers: ClosedRange<Int>
    /// For each mood, then each layer: a direction as long as the moods are apart there.
    var directions: [Float]
    /// How strong each slider is at its stop, to the left and to the right.
    public internal(set) var ends: [MoodAxis: MoodEnds] = [:]

    /// Whether the end stops were measured: it isn't used before.
    public var isMeasured: Bool { MoodAxis.allCases.allSatisfy { ends[$0] != nil } }

    func start(_ m: MoodAxis, _ layer: Int) -> Int { (m.place * layers.count + layer - layers.lowerBound) * width }

    public mutating func measured(_ e: [MoodAxis: MoodEnds]) { ends = e }

    /// What's added after each layer, one row after another. `strengths`: how much of each mood,
    /// 1 being as much as lies between its two ends in the sentences.
    public func sum(_ strengths: [MoodAxis: Double]) -> [Float] {
        var out = [Float](repeating: 0, count: layers.count * width)
        for (m, s) in strengths where s != 0 && s.isFinite {
            // each layer passes on what the one before it was given, so each adds only its part
            let part = Float(s) / Float(layers.count), from = start(m, layers.lowerBound)
            for i in out.indices { out[i] += part * directions[from + i] }
        }
        return out
    }

    /// What the sliders add where they stand. Nil: nothing.
    public func sum(_ levels: MoodLevels) -> [Float]? {
        guard !levels.isResting, isMeasured else { return nil }
        return sum(strengths(levels))
    }

    func strengths(_ levels: MoodLevels) -> [MoodAxis: Double] {
        Dictionary(uniqueKeysWithValues: MoodAxis.allCases.map { m in
            let v = levels[m], e = ends[m] ?? MoodEnds(low: 0, high: 0)
            return (m, v / MoodLevels.end * (v < 0 ? e.low : e.high))
        })
    }

    // MARK: Which layers

    /// The middle of a model, where a mood can be told apart and there's still a way to go to the words.
    public static func middle(of layers: Int) -> ClosedRange<Int>? {
        guard layers >= 8 else { return nil }
        let low = Int((Double(layers) * 0.35).rounded()), high = Int((Double(layers) * 0.7).rounded())
        return low...min(layers - 2, max(low, high))
    }

    /// Architectures whose layers this app's llama.cpp (b13361) lets be read and added to, one
    /// after another. The others stop the app when they're read, so nothing else may be tried:
    /// look for both `t_layer_inp` and `build_cvec` in its src/models before adding one.
    public static let engines: Set<String> = [
        "qwen35", "qwen35moe", "qwen3", "qwen3moe", "qwen3vl", "llama", "granite", "granitehybrid", "lfm2", "lfm3",
        "gemma4", "minicpm5_moe", "nanbeige", "zaya1",
    ]
}

/// How strong one slider is at its two stops.
public struct MoodEnds: Codable, Hashable, Sendable {
    public var low: Double, high: Double
    public init(low: Double, high: Double) { self.low = low; self.high = high }
}

/// Makes the directions, one question after another.
public struct MoodMaking: Sendable {
    public let width: Int
    public let layers: ClosedRange<Int>
    /// The sums of the differences, by mood and layer.
    private var sums: [Double]
    public private(set) var taught = 0

    public init(width: Int, layers: ClosedRange<Int>) {
        self.width = width; self.layers = layers
        sums = [Double](repeating: 0, count: MoodAxis.allCases.count * layers.count * width)
    }

    /// One question's answers in the two moods, as the model reads them: the rows of all
    /// `layers`, each the average over the answer's words.
    public mutating func add(_ m: MoodAxis, low: [Float], high: [Float]) {
        let n = layers.count * width
        guard low.count == n, high.count == n else { return }
        let from = m.place * n
        for i in 0..<n {
            let d = Double(high[i]) - Double(low[i])
            if d.isFinite { sums[from + i] += d }
        }
    }

    /// All three moods of one question are in.
    public mutating func finishedQuestion() { taught += 1 }

    /// Nil when the model can't tell the moods apart (or there was nothing to learn from).
    public func vectors() -> MoodVectors? {
        guard taught > 0 else { return nil }
        let moods = MoodAxis.allCases.count, per = layers.count * width
        var out = [Float](repeating: 0, count: sums.count)
        for l in 0..<layers.count {
            var rows = (0..<moods).map { m in Array(sums[(m * per + l * width)..<(m * per + (l + 1) * width)]).map { $0 / Double(taught) } }
            let sizes = rows.map { Self.length($0) }
            guard sizes.allSatisfy({ $0 > 1e-9 }) else { return nil }
            for m in 0..<moods { rows[m] = rows[m].map { $0 / sizes[m] } }
            guard let own = Self.apart(rows) else { return nil }
            // as long as the moods are apart in this layer, the same for all three: the limit is shared
            let size = sizes.reduce(0, +) / Double(moods)
            for m in 0..<moods { for i in 0..<width { out[m * per + l * width + i] = Float(own[m][i] * size) } }
        }
        return MoodVectors(width: width, layers: layers, directions: out)
    }

    static func length(_ v: [Double]) -> Double { v.reduce(0) { $0 + $1 * $1 }.squareRoot() }
    static func dot(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }

    /// The directions at right angles to each other and as close to `rows` (each of length 1) as
    /// can be: playful answers are lively too, and without this one slider would move another.
    /// It also makes the shared limit true, as three at right angles add up by their squares.
    /// Nil when two of them are nearly the same.
    static func apart(_ rows: [[Double]]) -> [[Double]]? {
        let n = rows.count
        var g = rows.map { a in rows.map { dot(a, $0) } }        // turned into its eigenvalues (Jacobi)
        var v = (0..<n).map { i in (0..<n).map { $0 == i ? 1.0 : 0.0 } }
        for _ in 0..<60 {
            var p = 0, q = 1, most = 0.0
            for i in 0..<n { for j in (i + 1)..<n where abs(g[i][j]) > most { (p, q, most) = (i, j, abs(g[i][j])) } }
            if most < 1e-13 { break }
            let turn = 0.5 * atan2(2 * g[p][q], g[q][q] - g[p][p]), c = cos(turn), s = sin(turn)
            for k in 0..<n { (g[k][p], g[k][q]) = (c * g[k][p] - s * g[k][q], s * g[k][p] + c * g[k][q]) }
            for k in 0..<n { (g[p][k], g[q][k]) = (c * g[p][k] - s * g[q][k], s * g[p][k] + c * g[q][k]) }
            for k in 0..<n { (v[k][p], v[k][q]) = (c * v[k][p] - s * v[k][q], s * v[k][p] + c * v[k][q]) }
        }
        guard (0..<n).allSatisfy({ g[$0][$0] > 0.05 }) else { return nil }
        let width = rows[0].count
        return (0..<n).map { i in
            var out = [Double](repeating: 0, count: width)
            for j in 0..<n {
                let w = (0..<n).reduce(0.0) { $0 + v[i][$1] * v[j][$1] / g[$1][$1].squareRoot() }
                for k in 0..<width { out[k] += w * rows[j][k] }
            }
            return out
        }
    }
}

/// A model's directions and end stops, kept in one small file.
public enum MoodFile {
    /// Goes up when the sentences, the layers or the arithmetic change: files made before are made again.
    public static let version = 1
    private static let mark = Array("MOOD".utf8)

    private struct Head: Codable {
        var width: Int, first: Int, last: Int
        var ends: [String: MoodEnds]
    }

    public static func data(_ v: MoodVectors) -> Data? {
        let ends = Dictionary(uniqueKeysWithValues: v.ends.map { ($0.key.rawValue, $0.value) })
        guard v.isMeasured, let head = try? JSONEncoder().encode(Head(width: v.width, first: v.layers.lowerBound, last: v.layers.upperBound, ends: ends)) else { return nil }
        var out = Data(mark)
        for n in [version, head.count] { withUnsafeBytes(of: UInt32(n).littleEndian) { out.append(contentsOf: $0) } }
        out.append(head)
        v.directions.withUnsafeBytes { out.append(contentsOf: $0) }
        return out
    }

    /// Nil when it's from another version, cut off or not one of these at all.
    public static func read(_ d: Data) -> MoodVectors? {
        let d = Data(d)   // from 0
        guard d.count > 12, Array(d.prefix(4)) == mark else { return nil }
        func number(_ at: Int) -> Int { (0..<4).reduce(0) { $0 | Int(d[at + $1]) << (8 * $1) } }
        let size = number(8)
        guard number(4) == version, size > 0, 12 + size <= d.count,
              let head = try? JSONDecoder().decode(Head.self, from: d.subdata(in: 12..<(12 + size))),
              head.width > 0, head.width <= 65_536, head.first >= 1, head.last >= head.first, head.last < 1000 else { return nil }
        let count = MoodAxis.allCases.count * (head.last - head.first + 1) * head.width, body = d.subdata(in: (12 + size)..<d.count)
        guard body.count == count * 4 else { return nil }
        let numbers = body.withUnsafeBytes { b in (0..<count).map { b.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self) } }
        var ends: [MoodAxis: MoodEnds] = [:]
        for m in MoodAxis.allCases {
            guard let e = head.ends[m.rawValue], e.low.isFinite, e.high.isFinite, e.low >= 0, e.high >= 0 else { return nil }
            ends[m] = e
        }
        guard numbers.allSatisfy(\.isFinite) else { return nil }
        return MoodVectors(width: head.width, layers: head.first...head.last, directions: numbers, ends: ends)
    }
}
