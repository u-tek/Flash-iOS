/*
 * VoiceRate.swift: 44,100 numbers a second to the 24,000 the app's player takes, as they come.
 */

import Foundation

public struct VoiceRate {
    private static let up = 80, down = 147, half = 32
    /// For each of the 80 places between two samples, the weights of the 64 around it.
    private static let table: [Float] = {
        let cut = 0.94 * Double(up) / Double(down)   // of half the old rate: what's above can't be told apart later
        var out: [Float] = []
        for p in 0..<up {
            var row = (0..<2 * half).map { k -> Double in
                let x = Double(k - half + 1) - Double(p) / Double(up), w = x / Double(half)
                guard abs(w) < 1 else { return 0 }
                let sinc = x == 0 ? 1 : sin(.pi * cut * x) / (.pi * cut * x)
                return cut * sinc * (0.42 + 0.5 * cos(.pi * w) + 0.08 * cos(2 * .pi * w))
            }
            let sum = row.reduce(0, +)
            row = row.map { $0 / sum }
            out += row.map(Float.init)
        }
        return out
    }()

    private var line = [Float](repeating: 0, count: half - 1), start = -(half - 1), next = 0

    public init() {}

    public mutating func add(_ x: [Float]) -> [Float] {
        line += x
        return take(until: start + line.count - Self.half)
    }

    /// What was still waiting for the samples after it.
    public mutating func finish() -> [Float] {
        let end = start + line.count
        line += [Float](repeating: 0, count: Self.half)
        return take(until: end - 1)
    }

    /// Every new sample whose place is at or before the old sample `last`.
    private mutating func take(until last: Int) -> [Float] {
        var out: [Float] = []
        let taps = 2 * Self.half
        line.withUnsafeBufferPointer { x in
            Self.table.withUnsafeBufferPointer { h in
                while next * Self.down / Self.up <= last {
                    let at = next * Self.down / Self.up, row = next * Self.down % Self.up * taps, from = at - Self.half + 1 - start
                    var s: Float = 0
                    for k in 0..<taps { s += h[row + k] * x[from + k] }
                    out.append(s)
                    next += 1
                }
            }
        }
        let keep = next * Self.down / Self.up - Self.half + 1 - start
        if keep > 0 {
            line.removeFirst(min(keep, line.count))
            start += keep
        }
        return out
    }
}
