/*
 * Circles.swift — notices when a model on the phone goes round in circles: the same words
 * again and again, or the same thoughts in nearly the same words. The reply is stopped there
 * and what was only said again is taken off (Agent.run).
 *
 * Code and tables say the same line many times for good reasons, so only long, exact
 * repeats count in them.
 */

import Foundation

public struct Circles: Sendable {
    /// It was the answer that went round, not the thinking.
    public private(set) var inAnswer = false
    /// Bytes at the end of the answer that only say again what's before them.
    public private(set) var extra = 0
    public private(set) var found = false
    private var thinking = Track(), answer = Track()

    public init() {}

    /// Takes in what the model puts out next. True once it goes round in circles.
    public mutating func goes(_ ev: ChatEvent) -> Bool {
        switch ev {
        case .text(let t):
            if let e = answer.add(t) { (extra, inAnswer, found) = (e, true, true) }
        case .reasoning(let t):
            if thinking.add(t) != nil { found = true }
        case .startOver, .toolCall: self = Circles()
        default: break
        }
        return found
    }

    /// The answer without what was only said again.
    public func kept(of text: String) -> String {
        inAnswer ? String(decoding: text.utf8.dropLast(extra), as: UTF8.self) : text
    }

    /// One text, word by word.
    private struct Track: Sendable {
        /// Each word, and where in the text it ends.
        private var words: [UInt64] = [], ends: [Int] = []
        private var bytes = 0
        private var word: [UInt8] = []
        private var startsLine = true, inCode = false, inTable = false
        private var next = 48

        // For the same thoughts in other words: every five words in a row, letters only.
        private static let run = 5, window = 240
        private var last: [UInt64] = []
        private var seen: [UInt64: Int] = [:]
        /// How often each run had been there before, and its last word.
        private var before: [Int] = [], at: [Int] = []

        /// Bytes at the end that are said again, once there are enough of them.
        mutating func add(_ s: String) -> Int? {
            for b in s.utf8 {
                bytes += 1
                if b > 32 { word.append(b); continue }
                close(at: bytes - 1)
                if b == 10 { startsLine = true; inTable = false }
            }
            guard words.count >= next else { return nil }
            next = words.count + 24
            return exact() ?? nearly()
        }

        private mutating func close(at end: Int) {
            guard !word.isEmpty else { return }
            defer { word.removeAll(keepingCapacity: true); startsLine = false }
            if startsLine {
                if word.starts(with: "```".utf8) { inCode.toggle() }
                inTable = word[0] == UInt8(ascii: "|")
            }
            words.append(Self.hash(word))
            ends.append(end)
            guard !inCode, !inTable else { return }
            let letters = word.compactMap { b -> UInt8? in
                if b >= 65, b <= 90 { return b + 32 }
                return b >= 97 && b <= 122 || b >= 128 ? b : nil
            }
            guard !letters.isEmpty else { return }
            last.append(Self.hash(letters))
            if last.count > Self.run { last.removeFirst() }
            guard last.count == Self.run else { return }
            let key = last.reduce(14_695_981_039_346_656_037) { ($0 ^ $1) &* 1_099_511_628_211 }
            before.append(seen[key, default: 0])
            at.append(words.count - 1)
            seen[key, default: 0] += 1
        }

        private static func hash(_ w: [UInt8]) -> UInt64 {
            w.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        }

        /// The same words in the same order, over and over up to here.
        private func exact() -> Int? {
            let n = words.count, strict = inCode || inTable
            for p in 1...min(600, n / 4) {
                let need = strict ? (p < 40 ? max(400, p * 5) : p * 5) : (p < 12 ? max(40, p * 8) : p * 4)
                guard need <= n else { continue }
                var same = 0
                while same + p < n, words[n - 1 - same] == words[n - 1 - same - p] { same += 1 }
                // the first time stays
                if same + p >= need { return bytes - ends[n - same - 1] }
            }
            return nil
        }

        /// Most of the last few hundred words were there three times or more.
        private func nearly() -> Int? {
            guard !inCode, !inTable, before.count >= Self.window * 2 else { return nil }
            guard before.suffix(Self.window).filter({ $0 >= 3 }).count * 10 >= Self.window * 6 else { return nil }
            var from = before.count   // back to where it began to say things again
            while from >= 80, before[(from - 40)..<from].filter({ $0 > 0 }).count >= 20 { from -= 40 }
            // and to the very word
            while from > 0, before[from - 1] > 0 { from -= 1 }
            while from < before.count - 1, before[from] == 0 { from += 1 }
            return bytes - ends[max(0, at[from] - Self.run)]
        }
    }
}
