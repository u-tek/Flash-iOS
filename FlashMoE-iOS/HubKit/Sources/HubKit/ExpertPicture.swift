/*
 * ExpertPicture.swift — the picture of a chat, drawn from which of the model's experts wrote it.
 *
 * `ExpertUse`     how often each expert of each layer was used while a model wrote.
 * `ExpertSpread`  what is usual for this model on this phone, and where on its ring each expert
 *                 stands. Expert numbers have no order, so they start out in a fixed shuffle and
 *                 move, as chats come in, towards the ones that are used along with them.
 * `ExpertPicture` a ring for each layer, a step for each expert: bright is used more than usual.
 *
 * A picture only shows counts: nothing of what was written can be read from it.
 */

import Foundation

// MARK: - Counts

/// How often each expert was used, over the words a model wrote.
public struct ExpertUse: Sendable, Equatable {
    public let layers: Int, experts: Int
    public private(set) var words: Int
    /// Layer after layer.
    public private(set) var counts: [UInt32]

    /// Nil when the counts don't fit the model, or nothing was written.
    public init?(layers: Int, experts: Int, words: Int, counts: [UInt32]) {
        guard layers > 0, experts > 0, layers <= 1024, experts <= 4096, words > 0, counts.count == layers * experts,
              counts.contains(where: { $0 > 0 }) else { return nil }
        self.layers = layers; self.experts = experts; self.words = words; self.counts = counts
    }

    /// Adds another reply. False when it's of a model of another shape.
    @discardableResult
    public mutating func add(_ more: ExpertUse) -> Bool {
        guard more.layers == layers, more.experts == experts else { return false }
        words += more.words
        for i in counts.indices {
            let (sum, over) = counts[i].addingReportingOverflow(more.counts[i])
            counts[i] = over ? .max : sum
        }
        return true
    }
}

extension ExpertUse: Codable {
    private enum Keys: String, CodingKey { case layers, experts, words, counts }

    /// The counts as they are, small ones in one byte: 40 layers of 256 take 10 to 20 KB.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(layers, forKey: .layers)
        try c.encode(experts, forKey: .experts)
        try c.encode(words, forKey: .words)
        var bytes = Data(capacity: counts.count * 2)
        for n in counts {
            var n = n
            while n > 127 { bytes.append(UInt8(n & 127) | 128); n >>= 7 }
            bytes.append(UInt8(n))
        }
        try c.encode(bytes, forKey: .counts)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let layers = try c.decode(Int.self, forKey: .layers), experts = try c.decode(Int.self, forKey: .experts)
        var counts: [UInt32] = [], n: UInt64 = 0, shift: UInt64 = 0
        for b in try c.decode(Data.self, forKey: .counts) {
            if shift < 35 { n |= UInt64(b & 127) << shift }
            shift += 7
            if b < 128 { counts.append(UInt32(clamping: n)); n = 0; shift = 0 }
        }
        guard shift == 0, let use = ExpertUse(layers: layers, experts: experts, words: try c.decode(Int.self, forKey: .words), counts: counts) else {
            throw DecodingError.dataCorruptedError(forKey: .counts, in: c, debugDescription: "Counts of another shape")
        }
        self = use
    }
}

/// What a chat has used so far, for each model that wrote in it.
public struct ExpertTally: Sendable, Equatable, Codable {
    public private(set) var uses: [String: ExpertUse] = [:]

    public init() {}

    public mutating func add(_ use: ExpertUse, by model: String) {
        if uses[model]?.add(use) != true { uses[model] = use }
    }

    /// The model that wrote the most of it: its picture is the chat's.
    public var main: (model: String, use: ExpertUse)? {
        uses.max { ($0.value.words, $0.key) < ($1.value.words, $1.key) }.map { ($0.key, $0.value) }
    }
}

/// Every chat with a picture, and what the list needs of each: read once when the app starts.
public struct ExpertIndex: Sendable, Equatable, Codable {
    public struct Entry: Sendable, Equatable, Codable {
        /// The model it's drawn from, and how many words that wrote.
        public var model: String, words: Int
        public var changed: Date
        public var small: ExpertPicture

        public init(model: String, words: Int, changed: Date, small: ExpertPicture) {
            self.model = model; self.words = words; self.changed = changed; self.small = small
        }
    }
    public var chats: [UUID: Entry] = [:]

    public init() {}

    public init(from decoder: Decoder) throws {
        chats = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent([UUID: Entry].self, forKey: .chats) ?? [:]
    }

    /// The chats a model's table is made from, the newest first: long enough, and all by that model.
    public func teaching(_ model: String) -> [UUID] {
        chats.filter { $0.value.model == model && $0.value.words >= ExpertSpread.leastWords }.sorted { $0.value.changed > $1.value.changed }.map(\.key)
    }
}

// MARK: - The table

/// What's usual for a model, and where on its ring each of its experts stands.
public struct ExpertSpread: Sendable, Equatable {
    public let layers: Int, experts: Int
    /// The share of its layer's work each expert usually has.
    public private(set) var usual: [Float]
    /// The place of each expert on its layer's ring. Every layer has each place once.
    public private(set) var place: [UInt16]
    /// How many chats it was made from.
    public private(set) var learnedFrom = 0

    /// A chat counts from this many words on: before that it's mostly chance.
    public static let leastWords = 120
    /// So many chats at the most, the newest.
    public static let mostChats = 60
    /// Experts move from this many chats on. With fewer, each would only be told apart by whose chat it was in.
    static let ordersFrom = 8
    /// It's made anew at these numbers of chats, and stays as it is in between and after:
    /// a chat keeps its picture.
    static let steps = [2, 3, 5, 8, 13, 21, 34, 55, 90, 145]

    /// The one to start with: every expert as usual as the next, in a shuffle that's always the same.
    public init(layers: Int, experts: Int) {
        self.layers = layers; self.experts = experts
        usual = Array(repeating: 1 / Float(max(1, experts)), count: layers * experts)
        place = []
        place.reserveCapacity(layers * experts)
        for l in 0..<layers {
            var order = (0..<experts).map { UInt16($0) }, seed = UInt64(l) &* 0x9E37_79B9_7F4A_7C15 &+ 0x51_7C_C1_B7
            for i in stride(from: experts - 1, to: 0, by: -1) {
                seed &+= 0x9E37_79B9_7F4A_7C15   // splitmix64
                var z = seed
                z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
                z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
                order.swapAt(i, Int((z ^ (z >> 31)) % UInt64(i + 1)))
            }
            place += order
        }
    }

    /// Whether there are enough chats by now to make it anew.
    public static func isDue(chats: Int, learnedFrom: Int) -> Bool {
        steps.contains { $0 > learnedFrom && $0 <= chats }
    }

    /// Made anew from these chats, starting from what it was, so that pictures stay alike.
    /// `among`: how many chats there are, when these are only the newest.
    public func learned(from chats: [ExpertUse], among: Int? = nil, rounds: Int = 10) -> ExpertSpread {
        let chats = chats.filter { $0.layers == layers && $0.experts == experts && $0.words >= Self.leastWords }
        var new = self
        new.learnedFrom = max(among ?? 0, chats.count > 1 ? chats.count : learnedFrom)
        guard chats.count > 1 else { return new }
        // one more chat that uses all of them alike: none is ever quite unusual
        var sum = [Float](repeating: 1 / Float(experts), count: layers * experts)
        for c in chats { for (i, s) in Self.shares(c, usual: nil).enumerated() { sum[i] += s } }
        new.usual = sum.map { $0 / Float(chats.count + 1) }
        guard chats.count >= Self.ordersFrom else { return new }

        // each expert's leaning in each chat; every chat counts as much as the next
        let all = layers * experts, n = chats.count
        var leaning = [Float](repeating: 0, count: all * n)   // expert after expert
        for (c, chat) in chats.enumerated() {
            let d = new.leaning(of: chat)
            let size = max(1e-9, (d.reduce(0) { $0 + $1 * $1 } / Float(all)).squareRoot())
            for i in 0..<all { leaning[i * n + c] = d[i] / size }
        }
        // once they have found their places they only move a little, so that a chat can be known by its picture
        let settled = learnedFrom >= Self.ordersFrom, pull: Float = settled ? 6 : 3
        let nodes = min(64, experts)
        for round in 0..<rounds {
            let wide = settled ? 0.05 : 0.05 + 0.03 * (1 - Float(round) / Float(max(1, rounds - 1)))
            // what each part of each ring leans to
            var field = [[Float]]()
            for c in 0..<n {
                var ring = [Float](repeating: 0, count: layers * nodes)
                for l in 0..<layers { for e in 0..<experts {
                    let i = l * experts + e
                    ring[l * nodes + Int(new.place[i]) * nodes / experts] += leaning[i * n + c]
                } }
                field.append(Self.smooth(ring, rings: layers, steps: nodes, turn: wide, depth: 0.12))
            }
            var near = [Float](repeating: 0, count: layers * nodes * n)
            for l in 0..<layers { for k in 0..<nodes {
                var size: Float = 1e-12
                for c in 0..<n { size += field[c][l * nodes + k] * field[c][l * nodes + k] }
                size = size.squareRoot()
                for c in 0..<n { near[(l * nodes + k) * n + c] = field[c][l * nodes + k] / size }
            } }
            // each expert goes to the part of its ring that leans its way, not too far from where it was
            leaning.withUnsafeBufferPointer { x in near.withUnsafeBufferPointer { f in
                var fit = [Float](repeating: 0, count: nodes)
                for l in 0..<layers {
                    var wish: [(at: Float, from: UInt16, expert: Int)] = []
                    wish.reserveCapacity(experts)
                    for e in 0..<experts {
                        let i = l * experts + e, from = (Float(new.place[i]) + 0.5) / Float(experts)
                        var size: Float = 1e-12
                        for c in 0..<n { size += x[i * n + c] * x[i * n + c] }
                        size = size.squareRoot()
                        for k in 0..<nodes {
                            var s: Float = 0
                            let at = (l * nodes + k) * n
                            for c in 0..<n { s += x[i * n + c] * f[at + c] }
                            var far = abs((Float(k) + 0.5) / Float(nodes) - from)
                            far = min(far, 1 - far)
                            fit[k] = s / size - pull * far * far
                        }
                        let k = fit.indices.max { fit[$0] < fit[$1] }!
                        let a = fit[(k + nodes - 1) % nodes], b = fit[(k + 1) % nodes], bend = a - 2 * fit[k] + b
                        let between = bend < -1e-9 ? max(-0.5, min(0.5, 0.5 * (a - b) / bend)) : 0
                        wish.append(((Float(k) + 0.5 + between) / Float(nodes), new.place[i], e))
                    }
                    wish.sort { ($0.at, $0.from) < ($1.at, $1.from) }
                    // in that order round the ring, turned to where most of them wanted to be
                    var x = 0.0, y = 0.0
                    for (r, w) in wish.enumerated() {
                        let off = (Double(w.at) - (Double(r) + 0.5) / Double(experts)) * 2 * .pi
                        x += cos(off); y += sin(off)
                    }
                    let turn = Int((atan2(y, x) / (2 * .pi) * Double(experts)).rounded())
                    for (r, w) in wish.enumerated() { new.place[l * experts + w.expert] = UInt16(((r + turn) % experts + experts) % experts) }
                }
            } }
        }
        return new
    }

    /// The share of its layer's work each expert had. With few words it stays close to what's usual.
    static func shares(_ use: ExpertUse, usual: [Float]?) -> [Float] {
        var out = [Float](repeating: 0, count: use.counts.count)
        let held: Float = usual == nil ? 0 : 64
        for l in 0..<use.layers {
            let from = l * use.experts
            var all: Float = held
            for e in 0..<use.experts { all += Float(use.counts[from + e]) }
            for e in 0..<use.experts {
                out[from + e] = all > 0 ? (Float(use.counts[from + e]) + (usual.map { held * $0[from + e] } ?? 0)) / all : 1 / Float(use.experts)
            }
        }
        return out
    }

    /// How much more (or less) than usual each expert was used.
    func leaning(of use: ExpertUse) -> [Float] {
        zip(Self.shares(use, usual: usual), usual).map { $0.squareRoot() - $1.squareRoot() }
    }

    /// Each step along with what's around it: `turn` along the ring (a whole one is 1), `depth` across the rings.
    static func smooth(_ v: [Float], rings: Int, steps: Int, turn: Float, depth: Float) -> [Float] {
        func bell(_ sd: Float, _ most: Int) -> [Float] {
            let r = min(most, max(0, Int((sd * 2.6).rounded(.up))))
            return (0...r).map { sd > 0 ? exp(-Float($0 * $0) / (2 * sd * sd)) : 1 }
        }
        let along = bell(turn * Float(steps), (steps - 1) / 2), across = bell(depth * Float(rings), rings - 1)
        let whole = 2 * along.reduce(0, +) - along[0]
        var once = [Float](repeating: 0, count: v.count), out = once
        v.withUnsafeBufferPointer { v in
            for l in 0..<rings { for s in 0..<steps {
                var sum = v[l * steps + s] * along[0]
                for k in 1..<max(1, along.count) where k < along.count {
                    let a = s + k < steps ? s + k : s + k - steps, b = s >= k ? s - k : s - k + steps
                    sum += along[k] * (v[l * steps + a] + v[l * steps + b])
                }
                once[l * steps + s] = sum / whole
            } }
        }
        once.withUnsafeBufferPointer { v in
            for l in 0..<rings { for s in 0..<steps {
                var sum = v[l * steps + s] * across[0], weight = across[0]
                for k in 1..<max(1, across.count) where k < across.count {
                    if l >= k { sum += across[k] * v[(l - k) * steps + s]; weight += across[k] }
                    if l + k < rings { sum += across[k] * v[(l + k) * steps + s]; weight += across[k] }
                }
                out[l * steps + s] = sum / weight
            } }
        }
        return out
    }
}

extension ExpertSpread: Codable {
    private enum Keys: String, CodingKey { case layers, experts, usual, place, learnedFrom }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(layers, forKey: .layers)
        try c.encode(experts, forKey: .experts)
        try c.encode(learnedFrom, forKey: .learnedFrom)
        var u = Data(capacity: usual.count * 4), p = Data(capacity: place.count * 2)
        for x in usual { let b = x.bitPattern; for k in 0..<4 { u.append(UInt8(truncatingIfNeeded: b >> (8 * UInt32(k)))) } }
        for x in place { p.append(UInt8(x & 255)); p.append(UInt8(x >> 8)) }
        try c.encode(u, forKey: .usual)
        try c.encode(p, forKey: .place)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        layers = try c.decode(Int.self, forKey: .layers)
        experts = try c.decode(Int.self, forKey: .experts)
        learnedFrom = try c.decodeIfPresent(Int.self, forKey: .learnedFrom) ?? 0
        let u = [UInt8](try c.decode(Data.self, forKey: .usual)), p = [UInt8](try c.decode(Data.self, forKey: .place))
        let bad = DecodingError.dataCorruptedError(forKey: .place, in: c, debugDescription: "A table of another shape")
        guard layers > 0, experts > 0, layers <= 1024, experts <= 4096, u.count == layers * experts * 4, p.count == layers * experts * 2 else { throw bad }
        usual = (0..<layers * experts).map { i in
            Float(bitPattern: UInt32(u[i * 4]) | UInt32(u[i * 4 + 1]) << 8 | UInt32(u[i * 4 + 2]) << 16 | UInt32(u[i * 4 + 3]) << 24)
        }
        place = (0..<layers * experts).map { UInt16(p[$0 * 2]) | UInt16(p[$0 * 2 + 1]) << 8 }
        guard usual.allSatisfy({ $0.isFinite && $0 >= 0 }) else { throw bad }
        for l in 0..<layers where Set(place[l * experts..<(l + 1) * experts]) != Set((0..<experts).map { UInt16($0) }) { throw bad }
    }
}

// MARK: - The picture

/// Rings of steps, each at rest (0), low, mid or high (3). The first ring is the innermost.
public struct ExpertPicture: Sendable, Equatable {
    public let rings: Int, steps: Int
    public let levels: [UInt8]

    public subscript(ring: Int, step: Int) -> UInt8 { levels[ring * steps + step] }

    /// The large one has a ring for every layer and a step for every expert; the small one is the
    /// same picture, with fewer of both.
    public static func draw(_ use: ExpertUse, on spread: ExpertSpread) -> (large: ExpertPicture, small: ExpertPicture)? {
        guard use.layers == spread.layers, use.experts == spread.experts else { return nil }
        let layers = use.layers, experts = use.experts
        let lean = spread.leaning(of: use)
        var ring = [Float](repeating: 0, count: lean.count)
        for i in lean.indices { ring[i / experts * experts + Int(spread.place[i])] = lean[i] }
        let around = ExpertSpread.smooth(ring, rings: layers, steps: experts, turn: 0.055, depth: 0.12)
        let own = ranks(zip(ring, around).map { $0 - $1 }), sorted = around.sorted()
        let low = sorted[Int(Double(sorted.count - 1) * 0.33)], high = sorted[Int(Double(sorted.count - 1) * 0.95)]
        let glow = around.map { min(1.2, pow(max(0, ($0 - low) / max(1e-12, high - low)), 0.75)) }

        func made(_ rings: Int, _ steps: Int) -> ExpertPicture {
            var g = [Float](repeating: 0, count: rings * steps), o = g, n = g
            for l in 0..<layers { for e in 0..<experts {
                let i = l * rings / layers * steps + e * steps / experts
                g[i] += glow[l * experts + e]; o[i] += own[l * experts + e]; n[i] += 1
            } }
            // what a step of the small one stands for differs less than single experts do
            if n.contains(where: { $0 > 1 }) { o = ranks(zip(o, n).map { $0 / max(1, $1) }) }
            return ExpertPicture(rings: rings, steps: steps, levels: g.indices.map { i in
                let v = g[i] / max(1, n[i]) * (0.35 + 0.95 * o[i]) + 0.2 * o[i]
                return v > 0.72 ? 3 : v > 0.42 ? 2 : v > 0.2 ? 1 : 0
            })
        }
        return (made(layers, min(256, experts)), made(min(8, layers), min(40, experts)))
    }

    /// Where each value stands among all, 0 to 1. The same values stand in the same place.
    private static func ranks(_ v: [Float]) -> [Float] {
        let order = v.indices.sorted { v[$0] < v[$1] }
        var out = [Float](repeating: 0.5, count: v.count), i = 0
        while i < order.count {
            var j = i
            while j + 1 < order.count, v[order[j + 1]] == v[order[i]] { j += 1 }
            for k in i...j { out[order[k]] = (Float(i + j) / 2 + 0.5) / Float(order.count) }
            i = j + 1
        }
        return out
    }

    init(rings: Int, steps: Int, levels: [UInt8]) { self.rings = rings; self.steps = steps; self.levels = levels }

    /// Four steps to a byte.
    public var packed: Data {
        var out = Data(repeating: 0, count: (levels.count + 3) / 4)
        for (i, v) in levels.enumerated() { out[i / 4] |= (v & 3) << UInt8(i % 4 * 2) }
        return out
    }

    public init?(rings: Int, steps: Int, packed: Data) {
        guard rings > 0, steps > 0, rings <= 1024, steps <= 4096, packed.count == (rings * steps + 3) / 4 else { return nil }
        let bytes = [UInt8](packed)
        self.init(rings: rings, steps: steps, levels: (0..<rings * steps).map { bytes[$0 / 4] >> UInt8($0 % 4 * 2) & 3 })
    }
}

extension ExpertPicture: Codable {
    private enum Keys: String, CodingKey { case rings, steps, levels }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(rings, forKey: .rings)
        try c.encode(steps, forKey: .steps)
        try c.encode(packed, forKey: .levels)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        guard let p = ExpertPicture(rings: try c.decode(Int.self, forKey: .rings), steps: try c.decode(Int.self, forKey: .steps),
                                    packed: try c.decode(Data.self, forKey: .levels)) else {
            throw DecodingError.dataCorruptedError(forKey: .levels, in: c, debugDescription: "A picture of another shape")
        }
        self = p
    }
}
