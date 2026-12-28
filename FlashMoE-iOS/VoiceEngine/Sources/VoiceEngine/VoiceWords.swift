/*
 * VoiceWords.swift: text as the numbers the voice reads. A byte-level BPE whose words may run across
 * spaces ("in the" can be one), so only digits, signs and trailing spaces cut the text beforehand.
 */

import Foundation

struct VoiceWords {
    private let ids: [String: Int]
    private let rank: [Pair: Int]
    private let special: [(String, Int)]
    /// The numbers 0...3 are the voice's own.
    private let offset: Int
    private let first: Int, last: Int

    private struct Pair: Hashable { let a: String, b: String }

    /// Each byte as the sign the vocabulary writes it with (GPT-2's table).
    private static let signs: [String] = {
        var plain = Array(33...126) + Array(161...172) + Array(174...255)
        var out = [String](repeating: "", count: 256), extra = 256
        for b in plain { out[b] = String(UnicodeScalar(UInt32(b))!) }
        plain = []
        for b in 0..<256 where out[b].isEmpty {
            out[b] = String(UnicodeScalar(UInt32(extra))!)
            extra += 1
        }
        return out
    }()

    init(json: String, offset: Int, first: Int, last: Int) throws {
        guard let d = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any], let model = d["model"] as? [String: Any],
              let vocab = model["vocab"] as? [String: Int], let merges = model["merges"] as? [[String]] else {
            throw VoiceError("The voice's word list is damaged")
        }
        ids = vocab
        var rank: [Pair: Int] = [:]
        for (i, m) in merges.enumerated() where m.count == 2 { rank[Pair(a: m[0], b: m[1])] = i }
        self.rank = rank
        special = (d["added_tokens"] as? [[String: Any]] ?? []).compactMap { t in
            guard let c = t["content"] as? String, let id = t["id"] as? Int else { return nil }
            return (c, id)
        }
        self.offset = offset
        self.first = first
        self.last = last
    }

    func encode(_ text: String) -> [Int] {
        var clean = text
        for (s, _) in special { clean = clean.replacingOccurrences(of: s, with: " ") }
        return [first] + Self.cut(clean).flatMap(merge) + [last]
    }

    /// `\p{N}{1,3}| ?[^\s\p{L}\p{N}]{2,}[\r\n/]*| +(?!\S)`: what matches stands alone, and so does what's between.
    static func cut(_ text: String) -> [String] {
        let s = Array(text.unicodeScalars)
        func digit(_ c: UnicodeScalar) -> Bool {
            switch c.properties.generalCategory { case .decimalNumber, .letterNumber, .otherNumber: return true; default: return false }
        }
        func letter(_ c: UnicodeScalar) -> Bool {
            switch c.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return true
            default: return false
            }
        }
        func space(_ c: UnicodeScalar) -> Bool { c.properties.isWhitespace }
        func sign(_ c: UnicodeScalar) -> Bool { !space(c) && !letter(c) && !digit(c) }
        /// Where a match that starts at `i` ends.
        func match(_ i: Int) -> Int? {
            if digit(s[i]) {
                var e = i
                while e < s.count, e < i + 3, digit(s[e]) { e += 1 }
                return e
            }
            let from = s[i] == " " ? i + 1 : i
            var e = from
            while e < s.count, sign(s[e]) { e += 1 }
            if e - from >= 2 {
                while e < s.count, s[e] == "\r" || s[e] == "\n" || s[e] == "/" { e += 1 }
                return e
            }
            guard s[i] == " " else { return nil }
            e = i
            while e < s.count, s[e] == " " { e += 1 }
            // the last space belongs to a word that follows
            if e < s.count, !space(s[e]) { e -= 1 }
            return e > i ? e : nil
        }
        var out: [String] = [], open = 0, i = 0
        func take(_ a: Int, _ b: Int) {
            guard b > a else { return }
            var u = String.UnicodeScalarView()
            u.append(contentsOf: s[a..<b])
            out.append(String(u))
        }
        while i < s.count {
            if let e = match(i) {
                take(open, i)
                take(i, e)
                i = e
                open = e
            } else { i += 1 }
        }
        take(open, s.count)
        return out
    }

    private func merge(_ word: String) -> [Int] {
        var parts = word.utf8.map { Self.signs[Int($0)] }
        while parts.count > 1 {
            var best = Int.max
            for i in 0..<parts.count - 1 { if let r = rank[Pair(a: parts[i], b: parts[i + 1])], r < best { best = r } }
            guard best < Int.max else { break }
            var next: [String] = [], i = 0
            next.reserveCapacity(parts.count)
            while i < parts.count {
                if i + 1 < parts.count, rank[Pair(a: parts[i], b: parts[i + 1])] == best {
                    next.append(parts[i] + parts[i + 1])
                    i += 2
                } else {
                    next.append(parts[i])
                    i += 1
                }
            }
            parts = next
        }
        return parts.compactMap { ids[$0] }.map { $0 + offset }
    }
}
