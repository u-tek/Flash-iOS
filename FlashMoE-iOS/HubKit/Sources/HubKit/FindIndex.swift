/*
 * FindIndex.swift — what's kept about texts so they can be found by what they mean: for each
 * passage where it stands, which words are in it (as numbers) and what it means (a vector of
 * small numbers). The texts themselves aren't in it.
 *
 * It lives in a file that's added to at its end: a change to one chat writes that chat again and
 * nothing else. Of two records for one thing the later counts, and a record that was cut off
 * while it was written is left out.
 */

import Foundation

public struct FindIndex: Sendable {
    public struct Row: Equatable, Sendable {
        /// Which part of the thing it's in: a message, a page, a second. The app knows how to read it.
        public var spot: String
        public var place: Finding.Passage
        /// a number for its words as they were
        public var mark: UInt64
        public var words: [UInt32]
        /// Empty: not worked out yet, or it can't be (`isTried`).
        public var vector: [Int8] = []
        public var isTried = false
        var needsVector: Bool { vector.isEmpty && !isTried }
    }

    /// A chat, a file, a recording, a picture or an entry.
    public struct Source: Equatable, Sendable {
        public var id: String
        /// a number for the thing as it was read
        public var stamp: UInt64
        public var date: Date
        /// the words of its name
        public var name: [UInt32]
        public var rows: [Row]

        /// Passages whose meaning hasn't been worked out.
        public var open: [Int] { rows.indices.filter { rows[$0].needsVector } }
    }

    /// Part of a thing as it's read: a message, a page.
    public struct Part: Sendable {
        public var spot: String
        public var text: String
        public init(_ spot: String, _ text: String) { self.spot = spot; self.text = text }
    }

    /// What turned the passages into vectors. Those of another one can't be compared.
    public private(set) var maker: String
    public private(set) var dimension: Int
    public private(set) var sources: [String: Source] = [:]
    /// bytes of records that no longer count
    private var dead = 0
    private var sizes: [String: Int] = [:]
    /// The file it was read from ends in the middle of a record: nothing may be added behind that.
    public private(set) var isCut = false
    /// kept under this id, and never found
    static let ordinaryId = ""

    public init(maker: String, dimension: Int) { self.maker = maker; self.dimension = dimension }

    public var passages: Int { sources.values.reduce(0) { $0 + ($1.id == Self.ordinaryId ? 0 : $1.rows.count) } }
    public subscript(_ id: String) -> Source? { sources[id] }
    public var ids: Set<String> { Set(sources.keys.filter { $0 != Self.ordinaryId }) }

    // MARK: Reading a thing

    /// A thing's passages, with the meaning of those that were there before: only what's new in a
    /// chat has to be worked out again.
    public static func source(_ id: String, stamp: UInt64, date: Date, name: String, parts: [Part], before: Source? = nil, most: Int = 2000) -> Source {
        var known: [UInt64: Row] = [:]
        for r in before?.rows ?? [] where !r.needsVector { known[r.mark] = r }
        var rows: [Row] = []
        for p in parts {
            for place in Finding.passages(p.text) {
                guard rows.count < most, let text = Finding.text(place, of: p.text) else { break }
                let words = Finding.words(text)
                guard !words.isEmpty else { continue }
                let mark = Finding.mark(text)
                var row = Row(spot: p.spot, place: place, mark: mark, words: numbers(words))
                if let k = known[mark] { row.vector = k.vector; row.isTried = k.isTried }
                // a word or two don't mean enough to be compared
                else if words.count < 3 { row.isTried = true }
                rows.append(row)
            }
            if rows.count >= most { break }
        }
        return Source(id: id, stamp: stamp, date: date, name: numbers(Finding.words(name)), rows: rows)
    }

    private static func numbers(_ words: [String]) -> [UInt32] { Set(words.map(Finding.hash)).sorted() }

    /// The plain sentences a search is measured against, when they aren't in yet.
    public var needsOrdinary: Bool { dimension > 0 && (sources[Self.ordinaryId].map { $0.stamp != Self.ordinaryStamp || !$0.open.isEmpty } ?? true) }
    private static let ordinaryStamp = Finding.mark(Finding.ordinary.joined())
    public mutating func putOrdinary(_ vectors: [[Float]?]) -> Data {
        let parts = Finding.ordinary.enumerated().map { Part("\($0.offset)", $0.element) }
        var s = Self.source(Self.ordinaryId, stamp: Self.ordinaryStamp, date: .distantPast, name: "", parts: parts)
        for (i, v) in vectors.enumerated() where i < s.rows.count { Self.set(v, in: &s.rows[i]) }
        return put(s)
    }

    /// Writes down what a passage means; nil: it can't be worked out.
    public static func set(_ v: [Float]?, in row: inout Row) {
        row.vector = v.map(small) ?? []
        row.isTried = true
    }

    /// A vector in whole numbers of one byte: its direction, which is all that's compared.
    static func small(_ v: [Float]) -> [Int8] {
        let top = v.reduce(0) { max($0, abs($1)) }
        guard top > 0, top.isFinite else { return [] }
        return v.map { Int8(max(-127, min(127, ($0 / top * 127).rounded()))) }
    }

    /// What was said in a recording, in parts of about a passage. A part's spot is the second it begins at.
    public static func parts(of lines: [RecordingReading.Line], words most: Int = 80) -> [Part] {
        var out: [Part] = [], text = "", start = 0.0, n = 0
        for l in lines {
            let t = l.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { continue }
            if n > 0, n + t.utf8.count / 5 > most * 5 / 4 { out.append(Part("\(start)", text)); text = ""; n = 0 }
            if n == 0 { start = l.start } else { text += " " }
            text += t
            n += max(1, t.split(separator: " ").count)
            if n >= most { out.append(Part("\(start)", text)); text = ""; n = 0 }
        }
        if n > 0 { out.append(Part("\(start)", text)) }
        return out
    }

    // MARK: Changing it

    /// Puts a thing in, in place of what was there under its id. What it gives is added to the file.
    public mutating func put(_ s: Source) -> Data {
        var s = s
        for i in s.rows.indices where !s.rows[i].vector.isEmpty && s.rows[i].vector.count != dimension { s.rows[i].vector = []; s.rows[i].isTried = false }
        let d = Self.record(s)
        dead += sizes[s.id] ?? 0
        sizes[s.id] = d.count
        sources[s.id] = s
        return d
    }

    public mutating func remove(_ ids: some Sequence<String>) -> Data {
        var out = Data()
        for id in ids where sources.removeValue(forKey: id) != nil {
            let d = Self.record(gone: id)
            dead += (sizes.removeValue(forKey: id) ?? 0) + d.count
            out.append(d)
        }
        return out
    }

    /// Another maker of vectors: the words stay, what they mean is worked out again.
    public mutating func change(maker: String, dimension: Int) {
        self.maker = maker
        self.dimension = dimension
        for id in sources.keys {
            for i in sources[id]!.rows.indices {
                sources[id]!.rows[i].vector = []
                sources[id]!.rows[i].isTried = sources[id]!.rows[i].words.count < 3
            }
        }
        sources[Self.ordinaryId] = nil
    }

    /// More than a third of the file is of no use: time to write it anew.
    public var isWasteful: Bool { dead > 64_000 && dead * 3 > dead + sizes.values.reduce(0, +) }

    // MARK: The file

    private static let magic = Array("FIND".utf8), version: UInt8 = 1

    /// The whole file. `mutating`: what was of no use is gone from it.
    public mutating func whole() -> Data {
        var w = Writer()
        w.data.append(contentsOf: Self.magic)
        w.put(Self.version)
        w.put(UInt16(clamping: dimension))
        w.put(maker)
        sizes = [:]
        dead = 0
        isCut = false
        for s in sources.values.sorted(by: { $0.id < $1.id }) {
            let d = Self.record(s)
            sizes[s.id] = d.count
            w.data.append(d)
        }
        return w.data
    }

    /// nil: that isn't such a file, or one of another version.
    public init?(_ data: Data) {
        var found: FindIndex?
        data.withUnsafeBytes { p in
            var r = Reader(p)
            guard r.bytes(4) == Self.magic, r.number(UInt8.self) == Self.version, let dim = r.number(UInt16.self), let maker = r.text() else { return }
            var x = FindIndex(maker: maker, dimension: Int(dim))
            var end = r.i
            while let size = r.number(UInt32.self), let sum = r.number(UInt32.self), let body = r.part(Int(size)), Self.sum(body) == sum {
                x.read(body)
                end = r.i
            }
            x.isCut = end < p.count
            found = x
        }
        guard let found else { return nil }
        self = found
    }

    private mutating func read(_ body: UnsafeRawBufferPointer) {
        var r = Reader(body)
        guard let kind = r.number(UInt8.self), let id = r.text() else { return }
        let size = body.count + 8
        guard kind == 1 else {
            sources[id] = nil
            dead += (sizes.removeValue(forKey: id) ?? 0) + size
            return
        }
        guard let stamp = r.number(UInt64.self), let date = r.number(UInt64.self), let name = r.numbers(), let n = r.number(UInt32.self) else { return }
        var rows: [Row] = []
        rows.reserveCapacity(Int(min(n, 4000)))
        for _ in 0..<n {
            guard let spot = r.text(), let start = r.number(UInt32.self), let length = r.number(UInt32.self), let mark = r.number(UInt64.self),
                  let words = r.numbers(), let state = r.number(UInt8.self) else { return }
            var row = Row(spot: spot, place: .init(start: Int(start), length: Int(length)), mark: mark, words: words, isTried: state > 0)
            if state == 2 {
                guard let v = r.part(dimension) else { return }
                row.vector = Array(v.bindMemory(to: Int8.self))
            }
            rows.append(row)
        }
        dead += sizes[id] ?? 0
        sizes[id] = size
        sources[id] = Source(id: id, stamp: stamp, date: Date(timeIntervalSince1970: Double(bitPattern: date)), name: name, rows: rows)
    }

    private static func record(_ s: Source) -> Data {
        var w = Writer()
        w.put(UInt8(1))
        w.put(s.id)
        w.put(s.stamp)
        w.put(s.date.timeIntervalSince1970.bitPattern)
        w.put(s.name)
        w.put(UInt32(s.rows.count))
        for r in s.rows {
            w.put(r.spot)
            w.put(UInt32(clamping: r.place.start))
            w.put(UInt32(clamping: r.place.length))
            w.put(r.mark)
            w.put(r.words)
            w.put(UInt8(r.vector.isEmpty ? (r.isTried ? 1 : 0) : 2))
            r.vector.withUnsafeBytes { w.data.append(contentsOf: $0) }
        }
        return framed(w.data)
    }

    private static func record(gone id: String) -> Data {
        var w = Writer()
        w.put(UInt8(0))
        w.put(id)
        return framed(w.data)
    }

    private static func framed(_ body: Data) -> Data {
        var w = Writer()
        w.put(UInt32(body.count))
        w.put(body.withUnsafeBytes { sum($0) })
        w.data.append(body)
        return w.data
    }

    private static func sum(_ b: UnsafeRawBufferPointer) -> UInt32 {
        var h: UInt32 = 2_166_136_261
        for x in b { h = (h ^ UInt32(x)) &* 16_777_619 }
        return h
    }

    private struct Writer {
        var data = Data()
        mutating func put<T: FixedWidthInteger>(_ n: T) { withUnsafeBytes(of: n.littleEndian) { data.append(contentsOf: $0) } }
        mutating func put(_ s: String) {
            let b = Array(s.utf8.prefix(60_000))
            put(UInt16(b.count))
            data.append(contentsOf: b)
        }
        mutating func put(_ a: [UInt32]) {
            let a = a.prefix(60_000)
            put(UInt16(a.count))
            for n in a { put(n) }
        }
    }

    private struct Reader {
        let p: UnsafeRawBufferPointer
        var i = 0
        init(_ p: UnsafeRawBufferPointer) { self.p = p }
        mutating func number<T: FixedWidthInteger>(_ t: T.Type) -> T? {
            let n = MemoryLayout<T>.size
            guard p.count - i >= n else { return nil }
            defer { i += n }
            return T(littleEndian: p.loadUnaligned(fromByteOffset: i, as: T.self))
        }
        mutating func part(_ n: Int) -> UnsafeRawBufferPointer? {
            guard n >= 0, p.count - i >= n else { return nil }
            defer { i += n }
            return UnsafeRawBufferPointer(rebasing: p[i..<(i + n)])
        }
        mutating func bytes(_ n: Int) -> [UInt8]? { part(n).map(Array.init) }
        mutating func text() -> String? {
            guard let n = number(UInt16.self), let b = part(Int(n)) else { return nil }
            return String(decoding: b, as: UTF8.self)
        }
        mutating func numbers() -> [UInt32]? {
            guard let n = number(UInt16.self), p.count - i >= Int(n) * 4 else { return nil }
            var out: [UInt32] = []
            out.reserveCapacity(Int(n))
            for _ in 0..<n { if let x = number(UInt32.self) { out.append(x) } }
            return out
        }
    }

    // MARK: Searching

    public struct Hit: Equatable, Sendable {
        public var id: String
        /// its best passage
        public var row: Row
        public var date: Date
        /// Every word that tells something is really there.
        public var hasAll: Bool
        /// Found by words at all, not only by what it means.
        public var hasWords: Bool
        var score: Double
    }

    /// The things that match a search, the best first: by their words and by what they mean, both
    /// counted. One that has all the words, or its number or a rare name, always comes before one
    /// that's only about the same.
    public func search(_ query: String, vector: [Float]?, limit: Int = 60, among: (String) -> Bool = { _ in true }) -> [Hit] {
        struct Try { let source: Int, row: Int; var found: UInt64; var cover = 0.0, near = -1.0 }
        let want = Array(Finding.telling(query).prefix(64)), hashes = want.map(Finding.hash)
        guard !hashes.isEmpty else { return [] }
        let all = sources.values.filter { $0.id != Self.ordinaryId && among($0.id) }
        var tries: [Try] = [], had = [Int](repeating: 0, count: hashes.count)
        for (n, s) in all.enumerated() {
            if Task.isCancelled { return [] }
            var named: UInt64 = 0
            for (k, h) in hashes.enumerated() where s.name.contains(h) { named |= 1 << UInt64(k) }
            for i in s.rows.indices {
                var found = named
                for (k, h) in hashes.enumerated() where Self.has(s.rows[i].words, h) { found |= 1 << UInt64(k) }
                if found != 0 { for k in hashes.indices where found & (1 << UInt64(k)) != 0 { had[k] += 1 } }
                tries.append(Try(source: n, row: i, found: found))
            }
        }
        guard !tries.isEmpty else { return [] }

        // words: a rare one counts for more, a number most
        let count = Double(tries.count)
        let worth = want.indices.map { k in log(1 + count / Double(max(1, had[k]))) * (Finding.isNumber(want[k]) ? 1.5 : 1) }
        let total = worth.reduce(0, +)
        var numbers: UInt64 = 0, rare: UInt64 = 0
        for k in want.indices {
            if Finding.isNumber(want[k]) { numbers |= 1 << UInt64(k) } else if had[k] <= max(3, tries.count / 100) { rare |= 1 << UInt64(k) }
        }
        let every: UInt64 = hashes.count == 64 ? .max : (1 << UInt64(hashes.count)) - 1
        for i in tries.indices where tries[i].found != 0 {
            tries[i].cover = want.indices.reduce(0) { $0 + (tries[i].found & (1 << UInt64($1)) != 0 ? worth[$1] : 0) } / total
        }

        // meaning: only what stands out from how near everything is
        var least = Double.infinity
        if let q = vector, q.count == dimension, let near = Nearness(q, self) {
            for i in tries.indices {
                if i % 2000 == 0, Task.isCancelled { return [] }
                let v = all[tries[i].source].rows[tries[i].row].vector
                if !v.isEmpty { tries[i].near = near.of(v) }
            }
            least = near.least(tries.lazy.filter { $0.near > -1 }.map(\.near))
        }

        func tier(_ t: Try) -> Int { t.found == every ? 3 : t.found & numbers != 0 ? 2 : t.found & rare != 0 ? 1 : 0 }
        let kept = tries.filter { $0.near >= least || $0.cover >= 0.5 || tier($0) > 0 }
        let byWords = Self.ranks(kept.map { $0.found == 0 ? nil : $0.cover })
        let byMeaning = Self.ranks(kept.map { $0.near < least ? nil : $0.near })
        var best: [String: (hit: Hit, tier: Int)] = [:]
        for (i, t) in kept.enumerated() {
            let score = (byWords[i].map { 1 / Double(20 + $0) } ?? 0) + (byMeaning[i].map { 1 / Double(20 + $0) } ?? 0), level = tier(t)
            let id = all[t.source].id, row = all[t.source].rows[t.row]
            if let b = best[id], (b.tier, b.hit.score, -b.hit.row.place.start) >= (level, score, -row.place.start) { continue }
            best[id] = (Hit(id: id, row: row, date: all[t.source].date, hasAll: level == 3, hasWords: t.found != 0, score: score), level)
        }
        let sorted = best.values.sorted {
            if $0.tier != $1.tier { return $0.tier > $1.tier }
            if $0.hit.score != $1.hit.score { return $0.hit.score > $1.hit.score }
            return $0.hit.date == $1.hit.date ? $0.hit.id < $1.hit.id : $0.hit.date > $1.hit.date
        }
        return sorted.prefix(limit).map(\.hit)
    }

    /// The words of a passage are in order.
    private static func has(_ words: [UInt32], _ h: UInt32) -> Bool {
        var lo = 0, hi = words.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if words[mid] == h { return true }
            if words[mid] < h { lo = mid + 1 } else { hi = mid }
        }
        return false
    }

    /// The first, the second, …: the same number for the same value.
    static func ranks(_ values: [Double?]) -> [Int?] {
        var out = [Int?](repeating: nil, count: values.count)
        var rank = 0, last: Double?
        for i in values.indices.filter({ values[$0] != nil }).sorted(by: { values[$0]! > values[$1]! }) {
            if values[i] != last { rank += 1; last = values[i] }
            out[i] = rank
        }
        return out
    }

    /// How near passages are to a search. What all texts have in common is taken off first:
    /// otherwise every text looks near to every other.
    private struct Nearness {
        let q: [Float], middle: [Float], middleSquare: Float, qNorm: Float, qMiddle: Float
        private var usual: (mean: Double, spread: Double) = (0, 0)

        init?(_ vector: [Float], _ index: FindIndex) {
            let d = vector.count
            guard d > 0, let u = Self.unit(vector) else { return nil }
            var sum = [Float](repeating: 0, count: d), n: Float = 0
            for s in index.sources.values {
                for r in s.rows where r.vector.count == d {
                    let k = 1 / Self.norm(r.vector)
                    guard k.isFinite else { continue }
                    sum.withUnsafeMutableBufferPointer { a in r.vector.withUnsafeBufferPointer { b in for i in 0..<d { a[i] += Float(b[i]) * k } } }
                    n += 1
                }
            }
            guard n > 0 else { return nil }
            middle = sum.map { $0 / n }
            middleSquare = middle.reduce(0) { $0 + $1 * $1 }
            q = zip(u, middle).map { $0 - $1 }
            qNorm = q.reduce(0) { $0 + $1 * $1 }.squareRoot()
            qMiddle = zip(q, middle).reduce(0) { $0 + $1.0 * $1.1 }
            guard qNorm > 0.0001 else { return nil }
            // how near the plain sentences are
            let ordinary = (index.sources[FindIndex.ordinaryId]?.rows ?? []).filter { $0.vector.count == d }.map { of($0.vector) }
            usual = Self.spread(ordinary)
        }

        func of(_ v: [Int8]) -> Double {
            var a: Float = 0, m: Float = 0, s: Float = 0
            v.withUnsafeBufferPointer { v in
                q.withUnsafeBufferPointer { q in
                    middle.withUnsafeBufferPointer { c in
                        for i in 0..<v.count { let x = Float(v[i]); a += x * q[i]; m += x * c[i]; s += x * x }
                    }
                }
            }
            let n = s.squareRoot()
            guard n > 0 else { return -1 }
            // (v/|v| - middle) · q, over the length of both
            let length = max(0.0001, 1 - 2 * m / n + middleSquare).squareRoot()
            return Double((a / n - qMiddle) / (length * qNorm))
        }

        /// The least that counts as a match: clearly nearer than plain sentences and than most of what's kept.
        func least(_ all: some Sequence<Double>) -> Double {
            let a = Array(all), kept = Self.spread(a)
            // with a few things only, how they lie among themselves says little
            let own = a.count < 30 ? 0.25 : kept.mean + 1.8 * kept.spread
            return max(0.25, usual.mean + 2 * usual.spread, own)
        }

        private static func spread(_ a: [Double]) -> (mean: Double, spread: Double) {
            guard !a.isEmpty else { return (0, 0) }
            let mean = a.reduce(0, +) / Double(a.count)
            return (mean, (a.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(a.count)).squareRoot())
        }

        private static func norm(_ v: [Int8]) -> Float {
            var s: Float = 0
            for x in v { s += Float(x) * Float(x) }
            return s.squareRoot()
        }

        private static func unit(_ v: [Float]) -> [Float]? {
            let n = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
            return n > 0 && n.isFinite ? v.map { $0 / n } : nil
        }
    }
}
