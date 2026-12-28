/*
 * VoiceFile.swift: reads the model's GGUF files. Its Q4_0 and Q8_0 blocks are laid out anew as MLX's
 * own quantized weights, which hold exactly the same numbers.
 */

import Foundation
import MLX

public struct VoiceError: LocalizedError {
    public let text: String
    init(_ text: String) { self.text = text }
    public var errorDescription: String? { text }
}

/// A weight as MLX multiplies with it: plain, or in groups of 32 with a scale and an offset each.
struct Weight {
    var w: MLXArray
    var scales: MLXArray?
    var biases: MLXArray?
    var bits = 0

    var arrays: [MLXArray] { [w, scales, biases].compactMap { $0 } }

    /// `x` times this weight's transpose, as in a linear layer.
    func callAsFunction(_ x: MLXArray) -> MLXArray {
        guard let scales else { return matmul(x, w.T.asType(.float32)) }
        return quantizedMM(x, w, scales: scales, biases: biases, transpose: true, groupSize: 32, bits: bits)
    }
}

final class VoiceFile {
    enum Value {
        case int(Int), real(Double), text(String), ints([Int]), reals([Double]), texts([String])

        var int: Int? { if case .int(let v) = self { return v }; return nil }
        var real: Double? {
            switch self {
            case .real(let v): return v
            case .int(let v): return Double(v)
            default: return nil
            }
        }
        var text: String? { if case .text(let v) = self { return v }; return nil }
        var ints: [Int]? { if case .ints(let v) = self { return v }; return nil }
        var texts: [String]? { if case .texts(let v) = self { return v }; return nil }
    }

    enum Kind: Int { case f32 = 0, f16 = 1, q4 = 2, q8 = 8 }

    struct Tensor {
        /// Outermost first.
        let shape: [Int]
        let kind: Kind
        let start: Int
        let bytes: Int
    }

    let name: String
    private let data: Data
    private(set) var values: [String: Value] = [:]
    private(set) var tensors: [String: Tensor] = [:]

    init(_ url: URL) throws {
        name = url.lastPathComponent
        data = try Data(contentsOf: url, options: .alwaysMapped)
        var at = 0
        let bad = VoiceError("\(name) is damaged")

        func number<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
            let n = MemoryLayout<T>.size
            guard at + n <= data.count else { throw bad }
            defer { at += n }
            return data.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: T.self)) }
        }
        func count() throws -> Int {
            let n = try number(UInt64.self)
            guard n <= UInt64(data.count) else { throw bad }
            return Int(n)
        }
        func string() throws -> String {
            let n = try count()
            guard at + n <= data.count else { throw bad }
            defer { at += n }
            return data.withUnsafeBytes { String(decoding: $0[at..<at + n], as: UTF8.self) }
        }
        func value(_ type: UInt32) throws -> Value {
            switch type {
            case 0, 7: return .int(Int(try number(UInt8.self)))
            case 1: return .int(Int(try number(Int8.self)))
            case 2: return .int(Int(try number(UInt16.self)))
            case 3: return .int(Int(try number(Int16.self)))
            case 4: return .int(Int(try number(UInt32.self)))
            case 5: return .int(Int(try number(Int32.self)))
            case 6: return .real(Double(Float(bitPattern: try number(UInt32.self))))
            case 8: return .text(try string())
            case 9:
                let inner = try number(UInt32.self), n = try count()
                var ints: [Int] = [], reals: [Double] = [], texts: [String] = []
                for _ in 0..<n {
                    switch try value(inner) {
                    case .int(let v): ints.append(v)
                    case .real(let v): reals.append(v)
                    case .text(let v): texts.append(v)
                    default: throw bad
                    }
                }
                if inner == 8 { return .texts(texts) }
                return reals.isEmpty ? .ints(ints) : .reals(reals)
            case 10: return .int(Int(truncatingIfNeeded: try number(UInt64.self)))
            case 11: return .int(Int(try number(Int64.self)))
            case 12: return .real(Double(bitPattern: try number(UInt64.self)))
            default: throw bad
            }
        }

        guard try number(UInt32.self) == 0x4655_4747 else { throw bad }   // "GGUF"
        guard (2...3).contains(try number(UInt32.self)) else { throw bad }
        let tensorCount = try count(), valueCount = try count()
        for _ in 0..<valueCount {
            let key = try string(), type = try number(UInt32.self)
            values[key] = try value(type)
        }
        var found: [(String, [Int], Kind, Int)] = []
        for _ in 0..<tensorCount {
            let name = try string(), dims = Int(try number(UInt32.self))
            guard (1...4).contains(dims) else { throw bad }
            var shape: [Int] = []
            for _ in 0..<dims { shape.insert(try count(), at: 0) }
            guard let kind = Kind(rawValue: Int(try number(UInt32.self))) else { throw bad }
            found.append((name, shape, kind, try count()))
        }
        let step = max(1, values["general.alignment"]?.int ?? 32)
        let base = (at + step - 1) / step * step
        for (name, shape, kind, offset) in found {
            var size = 1
            for n in shape {
                let (next, over) = size.multipliedReportingOverflow(by: n)
                guard !over, next <= data.count * 4 else { throw bad }
                size = next
            }
            let bytes: Int
            switch kind {
            case .f32: bytes = size * 4
            case .f16: bytes = size * 2
            case .q4, .q8:
                guard shape.last! % 32 == 0 else { throw bad }
                bytes = size / 32 * (kind == .q4 ? 18 : 34)
            }
            guard base + offset + bytes <= data.count else { throw bad }
            tensors[name] = Tensor(shape: shape, kind: kind, start: base + offset, bytes: bytes)
        }
    }

    func int(_ key: String) throws -> Int {
        guard let v = values[key]?.int else { throw VoiceError("\(name) has no \(key)") }
        return v
    }
    func real(_ key: String) throws -> Double {
        guard let v = values[key]?.real else { throw VoiceError("\(name) has no \(key)") }
        return v
    }
    func text(_ key: String) throws -> String {
        guard let v = values[key]?.text else { throw VoiceError("\(name) has no \(key)") }
        return v
    }
    func ints(_ key: String) throws -> [Int] {
        guard let v = values[key]?.ints else { throw VoiceError("\(name) has no \(key)") }
        return v
    }

    private func tensor(_ name: String) throws -> Tensor {
        guard let t = tensors[name] else { throw VoiceError("\(self.name) has no \(name)") }
        return t
    }

    /// The numbers as they are, F32 or F16.
    func array(_ name: String) throws -> MLXArray {
        let t = try tensor(name)
        return try data.withUnsafeBytes { all in
            let part = UnsafeRawBufferPointer(rebasing: all[t.start..<t.start + t.bytes])
            switch t.kind {
            case .f32: return MLXArray(part, t.shape, type: Float.self)
            // as bytes first: Float16 isn't there on every Mac this may be built on
            case .f16: return MLXArray(part, [t.bytes], type: UInt8.self).view(dtype: .float16).reshaped(t.shape)
            default: throw VoiceError("\(name) is packed")
            }
        }
    }

    func f32(_ name: String) throws -> MLXArray { try array(name).asType(.float32) }

    func floats(_ name: String) throws -> [Float] { try f32(name).asArray(Float.self) }

    func weight(_ name: String) throws -> Weight {
        let t = try tensor(name)
        guard t.kind == .q4 || t.kind == .q8 else { return Weight(w: try array(name)) }
        let q4 = t.kind == .q4, blocks = t.bytes / (q4 ? 18 : 34), body = q4 ? 16 : 32
        var packed = [UInt8](repeating: 0, count: blocks * body), scales = [UInt16](repeating: 0, count: blocks)
        data.withUnsafeBytes { all in
            packed.withUnsafeMutableBufferPointer { out in
                scales.withUnsafeMutableBufferPointer { scale in
                    let from = all.baseAddress!.advanced(by: t.start).assumingMemoryBound(to: UInt8.self)
                    for b in 0..<blocks {
                        let block = from + b * (body + 2), to = out.baseAddress! + b * body
                        scale[b] = UInt16(block[0]) | UInt16(block[1]) << 8
                        if q4 {
                            // theirs: number j in the low half of byte j, number j + 16 in its high half; MLX's: two neighbours a byte
                            for k in 0..<8 {
                                let a = block[2 + 2 * k], c = block[3 + 2 * k]
                                to[k] = a & 0x0F | c << 4
                                to[k + 8] = a >> 4 | c & 0xF0
                            }
                        } else {
                            for k in 0..<32 { to[k] = block[2 + k] ^ 0x80 }
                        }
                    }
                }
            }
        }
        let lead = Array(t.shape.dropLast()), columns = t.shape.last!
        let w = packed.withUnsafeBytes { MLXArray($0, lead + [columns / 32 * body], type: UInt8.self) }.view(dtype: .uint32)
        let d = scales.withUnsafeBytes { MLXArray($0, lead + [columns / 32 * 2], type: UInt8.self) }.view(dtype: .float16).asType(.float32)
        return Weight(w: w, scales: d, biases: d * Float(q4 ? -8 : -128), bits: q4 ? 4 : 8)
    }

    /// An F16 table packed to 8 bits, as the original does with its last layer: half as much to read at every step.
    func packed8(_ name: String) throws -> Weight {
        let x = try f32(name), shape = x.shape
        let groups = x.reshaped(Array(shape.dropLast()) + [shape.last! / 32, 32])
        let d = abs(groups).max(axis: -1, keepDims: true) / 127
        let scaled = groups * MLX.where(d .== 0, MLXArray(Float(0)), 1 / d)
        let q = sign(scaled) * floor(abs(scaled) + 0.5)
        let half = d.asType(.float16).asType(.float32).squeezed(axis: -1)
        let w = (q + 128).asType(.uint8).reshaped(shape).view(dtype: .uint32)
        eval(w, half)
        return Weight(w: w, scales: half, biases: half * Float(-128), bits: 8)
    }
}
