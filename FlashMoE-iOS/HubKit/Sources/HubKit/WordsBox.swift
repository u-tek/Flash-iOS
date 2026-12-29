/*
 * WordsBox.swift — a file of word data as the scripts in tools/language make it: who made the data and under which
 * licence, the licences' full texts, and tables that are read where they lie. It's mapped, not loaded: a
 * dictionary of 120,000 entries costs the few pages that are looked at.
 *
 * "FMWORDS1", the length of the head (4 bytes, little end first), the head as JSON, then the sections it names.
 */

import Foundation

public struct WordsBox: Sendable {
    /// Where a part of it is from.
    public struct Source: Codable, Hashable, Sendable {
        public var name: String, link: String, licence: String, licenceLink: String, credit: String, changed: String, load: String, sha256: String
        public init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            name = c.or(.name, ""); link = c.or(.link, ""); licence = c.or(.licence, ""); licenceLink = c.or(.licenceLink, ""); credit = c.or(.credit, "")
            changed = c.or(.changed, ""); load = c.or(.load, ""); sha256 = c.or(.sha256, "")
        }
    }
    public struct Head: Decodable, Sendable {
        public var part: String, language: String, version: String, licence: String, by: String
        public var sources: [Source]
        /// Each licence's text, by its name.
        public var licences: [String: String]
        public var counts: [String: Int]
        let sections: [String: [Int]]
        private enum CodingKeys: String, CodingKey { case part, language, version, licence, by, sources, licences, counts, sections }
        public init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            part = try c.decode(String.self, forKey: .part); sections = try c.decode([String: [Int]].self, forKey: .sections)
            language = c.or(.language, ""); version = c.or(.version, ""); licence = c.or(.licence, ""); by = c.or(.by, "")
            sources = c.each(.sources); licences = c.or(.licences, [:]); counts = c.or(.counts, [:])
        }
    }
    public enum Trouble: Error { case notOne, cutOff }

    public let head: Head
    private let data: Data
    private let base: Int

    /// `file`: one of the pack's files, once it's on the phone.
    public init(_ file: URL) throws { try self.init(data: Data(contentsOf: file, options: .mappedIfSafe)) }

    init(data d: Data) throws {
        let data = d.startIndex == 0 ? d : Data(d)
        guard data.count > 12, data.prefix(8).elementsEqual("FMWORDS1".utf8) else { throw Trouble.notOne }
        let size = data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self))) }
        guard 12 + size <= data.count else { throw Trouble.cutOff }
        head = try JSONDecoder().decode(Head.self, from: data[12..<(12 + size)])
        base = 12 + size
        for s in head.sections.values { guard s.count == 2, s[0] >= 0, s[1] >= 0, s[0] <= data.count, s[1] <= data.count, 12 + size + s[0] + s[1] <= data.count else { throw Trouble.cutOff } }
        self.data = data
    }

    /// A section: numbers of four bytes, or bytes.
    struct Part: Sendable {
        let from: Int, bytes: Int
        /// As numbers.
        var count: Int { bytes / 4 }
    }
    func part(_ name: String) -> Part { head.sections[name].map { Part(from: base + $0[0], bytes: $0[1]) } ?? Part(from: 0, bytes: 0) }

    func read<T>(_ f: (UnsafeRawBufferPointer) -> T) -> T { data.withUnsafeBytes(f) }
}

extension UnsafeRawBufferPointer {
    /// The number at place `i` of a section; 0 where there's none.
    func number(_ p: WordsBox.Part, _ i: Int) -> Int {
        guard i >= 0, i < p.count else { return 0 }
        return Int(UInt32(littleEndian: loadUnaligned(fromByteOffset: p.from + i * 4, as: UInt32.self)))
    }
    /// Row `i` of a section whose rows begin where `at` says.
    func row(_ at: WordsBox.Part, _ p: WordsBox.Part, _ i: Int) -> Range<Int> {
        let a = Swift.min(number(at, i), p.bytes), b = Swift.min(number(at, i + 1), p.bytes)
        return i >= 0 && i + 1 < at.count && b >= a ? (p.from + a)..<(p.from + b) : p.from..<p.from
    }
    func string(_ r: Range<Int>) -> String { String(decoding: self[r], as: UTF8.self) }
    /// A number in seven bits a byte. Moves `at` behind it.
    func short(_ at: inout Int, _ end: Int) -> Int {
        var n = 0, shift = 0
        while at < end, shift < 56 { let b = Int(self[at]); at += 1; n |= (b & 127) << shift; if b < 128 { return n }; shift += 7 }
        return n
    }
    /// A text with its length before it.
    func field(_ at: inout Int, _ end: Int) -> String {
        let n = short(&at, end), to = Swift.min(end, at + Swift.max(0, n))
        defer { at = to }
        return string(at..<to)
    }
}

/// Keys in order of their bytes, each with the numbers it leads to.
struct WordsKeys: Sendable {
    let at: WordsBox.Part, text: WordsBox.Part, to: WordsBox.Part, more: WordsBox.Part
    init(_ b: WordsBox) { at = b.part("keyAt"); text = b.part("keys"); to = b.part("keyTo"); more = b.part("keyMore") }
    var count: Int { max(0, at.count - 1) }

    /// The first key in `r` that doesn't come before `key`. `past`: neither does it begin with it.
    static func first(_ b: UnsafeRawBufferPointer, _ at: WordsBox.Part, _ text: WordsBox.Part, _ key: [UInt8], _ r: Range<Int>, past: Bool = false) -> Int {
        var lo = r.lowerBound, hi = r.upperBound
        while lo < hi {
            let mid = (lo + hi) / 2, row = b.row(at, text, mid)
            var isBefore: Bool?, i = 0
            while i < key.count {
                guard i < row.count else { isBefore = true; break }
                let x = b[row.lowerBound + i]
                if x != key[i] { isBefore = x < key[i]; break }
                i += 1
            }
            if isBefore ?? past { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
    func find(_ b: UnsafeRawBufferPointer, _ key: [UInt8]) -> Int? {
        let i = Self.first(b, at, text, key, 0..<count)
        return i < count && b.row(at, text, i).count == key.count && b[b.row(at, text, i)].elementsEqual(key) ? i : nil
    }
    func numbers(_ b: UnsafeRawBufferPointer, _ i: Int) -> [Int] {
        let n = b.number(to, i)
        guard n & 1 << 31 != 0 else { return [n] }
        let from = n & (1 << 31 - 1), count = min(b.number(more, from), 4096)
        return (0..<count).map { b.number(more, from + 1 + $0) }
    }
}
