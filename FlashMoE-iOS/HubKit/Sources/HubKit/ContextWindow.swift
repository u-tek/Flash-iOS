/*
 * ContextWindow.swift — how much of a chat an on-device model can hold at once.
 *
 * Every token of context takes memory (the KV cache), so what a model can have depends on
 * its layout, its own limit and the phone: the sizes offered are the ones that fit, and
 * the automatic one leaves room to spare. The layout comes from config.json (MLX,
 * Flash-MoE) or from the first few KB of a GGUF file.
 */

import Foundation

public enum ContextWindow {
    public static let sizes = [4096, 8192, 16_384, 32_768, 65_536, 131_072, 262_144]

    public struct Option: Sendable, Equatable, Identifiable {
        public var tokens: Int
        /// Memory the full context takes.
        public var bytes: UInt64
        public var id: Int { tokens }
        public init(tokens: Int, bytes: UInt64) { self.tokens = tokens; self.bytes = bytes }
    }

    /// The sizes this model can have on this phone, smallest first; never empty.
    /// `longest`: the model's own limit, when it's known.
    public static func options(_ model: ModelSpec, longest: Int?, on device: DeviceSpec) -> [Option] {
        let top = max(1024, longest ?? 32_768)   // nothing says how far it goes: stay modest
        var out = sizes.filter { $0 <= top && (model.runtime != .forge || $0 >= 8192) }
        if out.isEmpty { out = [top] }
        let limit = device.most(model.runtime, share: 0.9)
        return out.enumerated().filter { $0.offset == 0 || need(model, $0.element) <= limit }.map { cost(model, $0.element) }
    }

    /// The biggest one that leaves the phone room to spare. Up to 32K: a longer chat takes a
    /// phone minutes to read, so that's a choice to make, not a default.
    public static func automatic(_ model: ModelSpec, longest: Int?, on device: DeviceSpec) -> Int {
        let all = options(model, longest: longest, on: device)
        let streams = model.runtime == .flashMoE || model.runtime == .forge   // memory left over is what makes it fast
        let limit = Double(device.appMemoryLimitBytes) * (streams ? 0.6 : 0.7)
        let most = streams ? 16_384 : 32_768, least = streams ? 8192 : 4096
        return all.last { $0.tokens <= most && ($0.tokens <= least || need(model, $0.tokens) <= limit) }?.tokens ?? all[0].tokens
    }

    /// What's used when `chosen` was picked (0: automatic) and the model or phone changed since.
    public static func resolve(_ chosen: Int, _ model: ModelSpec, longest: Int?, on device: DeviceSpec) -> Int {
        guard chosen > 0 else { return automatic(model, longest: longest, on: device) }
        let all = options(model, longest: longest, on: device)
        return all.last { $0.tokens <= chosen }?.tokens ?? all[0].tokens
    }

    /// The longest reply that still leaves most of the context to the chat.
    public static func replyTokens(_ context: Int) -> Int { min(8192, max(2048, context / 4)) }

    /// "32K"
    public static func label(_ tokens: Int) -> String {
        tokens >= 1024 ? "\(tokens / 1024)K" : "\(tokens)"
    }

    private static func need(_ model: ModelSpec, _ tokens: Int) -> Double {
        var m = model
        m.contextTokens = tokens
        return ModelFit.ramNeeded(m) ?? 0
    }

    private static func cost(_ model: ModelSpec, _ tokens: Int) -> Option {
        var m = model
        m.contextTokens = tokens
        return Option(tokens: tokens, bytes: UInt64(ModelFit.kvBytes(m)))
    }
}

/// The settings at the start of a GGUF file (not its tokenizer or weights).
public struct GGUFHeader: Sendable, Equatable {
    public var values: [String: JSONValue]

    /// Reads as much as `data` (the start of the file) holds; nil when it isn't GGUF.
    public init?(_ data: Data) {
        var r = Reader(bytes: [UInt8](data))
        guard r.u32() == 0x4655_4747, let version = r.u32(), version >= 2, r.u64() != nil, let count = r.u64() else { return nil }
        var out: [String: JSONValue] = [:]
        for _ in 0..<min(count, 4096) {
            guard let key = r.string(), let type = r.u32(), let v = r.value(type) else { break }   // ran past `data`
            out[key] = v
        }
        values = out
    }

    public init?(file: URL) {
        guard let h = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? h.close() }
        guard let d = try? h.read(upToCount: 64 * 1024) else { return nil }
        self.init(d)
    }

    /// A setting of the model's own architecture ("block_count" of "qwen35.block_count").
    public func own(_ name: String) -> JSONValue? {
        values["general.architecture"]?.stringValue.flatMap { values["\($0).\(name)"] }
    }

    /// The longest context the model was made for.
    public var contextLength: Int? { own("context_length")?.intValue }

    /// Set when the model's middle layers can be run as many times over as it's told.
    public var looping: Looping? {
        guard let first = own("input_layer_count")?.intValue, let again = own("recurrent_layer_count")?.intValue, again > 0,
              let last = own("output_layer_count")?.intValue, let pattern = own("layer_pattern")?.stringValue.map(Array.init),
              first >= 0, last >= 0, pattern.count == first + again + last,
              let most = own("loop_conditioning.max_loops")?.intValue, most > 1, most < 100,
              let heads = own("attention.head_count_kv")?.intValue, let dim = own("attention.key_length")?.intValue,
              let arch = values["general.architecture"]?.stringValue
        else { return nil }
        // "*" is an attention layer, "M" one with running state
        let inner = pattern[first..<(first + again)], outer = pattern[..<first] + pattern[(first + again)...]
        func count(_ c: Character, _ l: ArraySlice<Character>) -> Int { l.filter { $0 == c }.count }
        let state = (own("ssm.state_size")?.intValue ?? 0) * (own("ssm.inner_size")?.intValue ?? 0) * 4
        return Looping(key: arch + ".num_loops", most: most, layers: outer.count, looped: inner.count,
                       attention: count("*", outer), loopedAttention: count("*", inner), kvHeads: heads, headDim: dim,
                       stateBytes: count("M", outer) * state, loopedStateBytes: count("M", inner) * state)
    }

    private struct Reader {
        let bytes: [UInt8]
        var at = 0

        mutating func raw(_ n: Int) -> UInt64? {
            guard at + n <= bytes.count else { return nil }
            var v: UInt64 = 0
            for i in 0..<n { v |= UInt64(bytes[at + i]) << UInt64(8 * i) }
            at += n
            return v
        }
        mutating func u32() -> UInt32? { raw(4).map { UInt32($0) } }
        mutating func u64() -> UInt64? { raw(8) }

        mutating func string() -> String? {
            guard let n = u64(), n <= UInt64(bytes.count - at) else { return nil }
            defer { at += Int(n) }
            return String(decoding: bytes[at..<(at + Int(n))], as: UTF8.self)
        }

        mutating func value(_ type: UInt32) -> JSONValue? {
            switch type {
            case 0, 7: return raw(1).map { type == 7 ? .bool($0 != 0) : .number(Double($0)) }
            case 1: return raw(1).map { .number(Double(Int8(truncatingIfNeeded: $0))) }
            case 2: return raw(2).map { .number(Double($0)) }
            case 3: return raw(2).map { .number(Double(Int16(truncatingIfNeeded: $0))) }
            case 4: return raw(4).map { .number(Double($0)) }
            case 5: return raw(4).map { .number(Double(Int32(truncatingIfNeeded: $0))) }
            case 6: return raw(4).map { .number(Double(Float(bitPattern: UInt32($0)))) }
            case 8: return string().map { .string($0) }
            case 9:
                guard let of = u32(), let n = u64(), n <= 65_536 else { return nil }   // a vocabulary: far past what's wanted
                var list: [JSONValue] = []
                for _ in 0..<n {
                    guard let v = value(of) else { return nil }
                    list.append(v)
                }
                return .array(list)
            case 10: return raw(8).map { .number(Double($0)) }
            case 11: return raw(8).map { .number(Double(Int64(bitPattern: $0))) }
            case 12: return raw(8).map { .number(Double(bitPattern: $0)) }
            default: return nil
            }
        }
    }
}

/// A model whose middle layers run as many times over as it's told: more is smarter and
/// slower (NVIDIA's Dory 2.0). Every time round keeps a cache and a state of its own.
public struct Looping: Sendable, Equatable {
    /// The setting in its file that says how often.
    public var key: String
    public var most: Int
    /// Layers outside the loop and in it, and how many of them are attention layers.
    public var layers: Int, looped: Int
    public var attention: Int, loopedAttention: Int
    public var kvHeads: Int, headDim: Int
    public var stateBytes: Int, loopedStateBytes: Int

    /// What its makers recommend.
    public var usual: Int { min(2, most) }

    public init(key: String, most: Int, layers: Int, looped: Int, attention: Int, loopedAttention: Int, kvHeads: Int, headDim: Int,
                stateBytes: Int = 0, loopedStateBytes: Int = 0) {
        self.key = key; self.most = most; self.layers = layers; self.looped = looped
        self.attention = attention; self.loopedAttention = loopedAttention; self.kvHeads = kvHeads; self.headDim = headDim
        self.stateBytes = stateBytes; self.loopedStateBytes = loopedStateBytes
    }

    /// How often a token runs through the weights, going round `loops` times.
    public func passes(_ loops: Int) -> Double { Double(layers + looped * loops) / Double(max(1, layers + looped)) }

    public func attention(_ loops: Int) -> AttentionLayout {
        AttentionLayout(fullLayers: attention + loopedAttention * loops, kvHeads: kvHeads, headDim: headDim,
                        stateBytes: Double(stateBytes + loopedStateBytes * loops))
    }
}

public extension AttentionLayout {
    /// The layout a GGUF file describes; nil when it doesn't say enough.
    init?(gguf h: GGUFHeader) {
        if let l = h.looping { self = l.attention(l.usual); return }
        guard let layers = h.own("block_count")?.intValue, layers > 0, layers < 1000,
              let heads = h.own("attention.head_count")?.intValue ?? h.own("attention.head_count")?.arrayValue?.compactMap(\.intValue).max(),
              heads > 0, h.own("attention.kv_lora_rank") == nil, h.own("attention.key_length_mla") == nil,
              let dim = h.own("attention.key_length")?.intValue ?? h.own("embedding_length")?.intValue.map({ $0 / heads }), dim > 0
        else { return nil }
        // KV heads of each layer: none on convolution and linear-attention layers
        var kv = h.own("attention.head_count_kv")?.arrayValue?.compactMap(\.intValue) ?? []
        if kv.count != layers { kv = Array(repeating: h.own("attention.head_count_kv")?.intValue ?? heads, count: layers) }
        if let every = h.own("full_attention_interval")?.intValue, every > 1 {
            for i in kv.indices where (i + 1) % every != 0 { kv[i] = 0 }
        }
        let most = kv.max() ?? 0
        guard most > 0 else { return nil }
        let window = h.own("attention.sliding_window")?.intValue ?? 0
        let pattern = window > 0 ? h.own("attention.sliding_window_pattern")?.arrayValue?.compactMap(\.boolValue) ?? [] : []
        var full = 0, windowed = 0
        // looped models run some layers several times, each time with a cache of its own
        let from = h.own("loop.start")?.intValue ?? 0
        let again = from..<max(from, h.own("loop.end")?.intValue ?? 0)
        let times = max(1, h.own("loop.count")?.intValue ?? 1)
        let whole = max(1, h.own("num_loops")?.intValue ?? 1)   // all of them, again
        for (i, n) in kv.enumerated() where n > 0 {
            let runs = (again.contains(i) ? times : 1) * whole
            if pattern.count == layers, pattern[i] { windowed += runs } else { full += runs }
        }
        self.init(fullLayers: full, windowLayers: windowed, window: window, kvHeads: most, headDim: dim)
    }
}
