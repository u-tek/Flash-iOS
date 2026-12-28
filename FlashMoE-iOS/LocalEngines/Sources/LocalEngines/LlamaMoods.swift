/*
 * LlamaMoods.swift — the inside of a GGUF model, for the mood sliders. Reads what its middle
 * layers pass on for a given answer (HubKit's MoodMaking finds the directions in that), and
 * writes short replies with a direction added, to find out how much the model can take
 * (HubKit's MoodMeasure). LlamaRunner adds the same way while it writes a chat's reply.
 *
 * llama.cpp adds one row of numbers after each layer it's asked to (its "control vector").
 * With none set, its graph has no step for it at all: a model left alone runs as before.
 * Only models whose graph hands out its layers can be read; any other stops the app, so
 * MoodVectors.engines has to be asked first.
 */

import Foundation
import llama

/// A mood for a GGUF model's answers: what's added after some of its layers.
public struct LocalSteering: Sendable, Equatable {
    /// The same for the same rows: what the model wrote with others, it reads again.
    public var id: String
    /// Numbers in a row; the model's own width.
    public var width: Int
    public var layers: ClosedRange<Int>
    /// One row per layer, one after another.
    public var rows: [Float]
    public init(id: String, width: Int, layers: ClosedRange<Int>, rows: [Float]) {
        self.id = id; self.width = width; self.layers = layers; self.rows = rows
    }

    /// The rows from the first layer that can have one, as llama.cpp takes them.
    fileprivate var table: [Float]? {
        guard width > 0, layers.lowerBound >= 1, rows.count == layers.count * width else { return nil }
        return [Float](repeating: 0, count: (layers.lowerBound - 1) * width) + rows
    }

    /// Adds these rows to everything `ctx` decodes from now on.
    func add(to ctx: OpaquePointer) -> Bool {
        guard let table else { return false }
        llama_synchronize(ctx)
        return table.withUnsafeBufferPointer {
            llama_set_adapter_cvec(ctx, $0.baseAddress, $0.count, Int32(width), Int32(layers.lowerBound), Int32(layers.upperBound)) == 0
        }
    }

    static func stop(_ ctx: OpaquePointer) {
        llama_synchronize(ctx)
        _ = llama_set_adapter_cvec(ctx, nil, 0, 0, 0, 0)
    }
}

/// The part of a reply that gets the mood: the answer, not the thinking before it.
struct SteeredPart {
    private(set) var isOn: Bool
    /// The tags have been and gone: nothing changes any more.
    private var isSettled = false
    private var tail = ""

    /// `opened`: the prompt ends inside a think block.
    init(opened: Bool) { isOn = !opened }

    mutating func wrote(_ bytes: @autoclosure () -> [UInt8]) {
        if isSettled { return }
        tail += String(decoding: bytes(), as: UTF8.self)
        if isOn {   // some models open their thinking themselves
            let start = String(tail.drop(while: \.isWhitespace))
            if start.hasPrefix("<think>") { (isOn, tail) = (false, "") } else if !"<think>".hasPrefix(start) { isSettled = true }
        } else if tail.contains("</think>") {
            (isOn, isSettled) = (true, true)
        } else {
            tail = String(tail.suffix(12))
        }
    }
}

/// A small context of its own on a loaded model: what the chat's context has read stays as it is.
final class LlamaMoods {
    /// Tokens read in one pass, and how many of them can be scored: each takes a row of all words.
    private static let atOnce = 96, scored = 32
    private static let room = 768

    private let model: OpaquePointer
    private let vocab: OpaquePointer
    private let ctx: OpaquePointer
    private var batch: llama_batch
    /// Tokens this context holds.
    private var held = 0
    private var watched: ClosedRange<Int>?

    init?(model: OpaquePointer, vocab: OpaquePointer, threads: Int32) {
        var cp = llama_context_default_params()
        cp.n_ctx = UInt32(Self.room)
        cp.n_batch = UInt32(Self.atOnce)
        cp.n_ubatch = UInt32(Self.atOnce)
        cp.n_threads = threads
        cp.n_threads_batch = threads
        cp.n_outputs_max = UInt32(Self.scored)
        guard memoryLeft() > 500 << 20, let c = llama_init_from_model(model, cp) else { return nil }
        self.model = model
        self.vocab = vocab
        ctx = c
        batch = llama_batch_init(Int32(Self.atOnce), 0, 1)
    }

    deinit {
        llama_batch_free(batch)
        llama_free(ctx)
    }

    /// What `layers` pass on for the tokens from `from` on, averaged: a row per layer.
    func rows(_ tokens: [llama_token], from: Int, layers: ClosedRange<Int>) throws -> [Float] {
        let width = Int(llama_model_n_embd(model))
        guard layers.lowerBound >= 1, layers.upperBound < Int(llama_model_n_layer(model)) - 1, tokens.count > from, tokens.count < Self.room else {
            throw LocalEngineError("This model’s layers can’t be read.")
        }
        watch(layers)
        restart()
        var sums = [Double](repeating: 0, count: layers.count * width)
        try read(tokens) { first, count in
            for (k, l) in layers.enumerated() {
                // what a layer passes on is what the next one takes in
                guard let row = llama_get_embeddings_layer_inp(ctx, UInt32(l + 1)) else { continue }
                for t in first..<(first + count) where t >= from {
                    let one = row + (t - first) * width
                    for i in 0..<width { sums[k * width + i] += Double(one[i]) }
                }
            }
        }
        let n = Double(tokens.count - from)
        return sums.map { Float($0 / n) }
    }

    /// A reply to `prompt` with `steering` added, and how likely its words are to the model left
    /// alone: the natural logarithm of each one's chance.
    func reply(to prompt: [llama_token], steering: LocalSteering?, most: Int,
               settings: NextToken.Settings) throws -> (tokens: [llama_token], likelihoods: [Double]) {
        guard let last = prompt.last, prompt.count + most < Self.room else { throw LocalEngineError("The prompt came out too long.") }
        watch(nil)
        restart()
        var next = NextToken(settings), out: [llama_token] = []
        try read(Array(prompt.dropLast()))
        if let steering, !steering.add(to: ctx) { throw LocalEngineError("This model’s layers can’t be added to.") }
        do {
            defer { if steering != nil { LocalSteering.stop(ctx) } }
            try read([last])
            while out.count < most {
                guard let row = scores(-1) else { break }
                let t = llama_token(next.pick(row))
                if llama_vocab_is_eog(vocab, t) { break }
                next.wrote(Int(t))
                out.append(t)
                if out.count < most { try read([t]) }
            }
        }
        guard !out.isEmpty else { return ([], []) }

        restart()
        try read(Array(prompt.dropLast()))
        var likelihoods: [Double] = [], at = 0
        let before = [last] + out.dropLast()   // the token each one came after
        while at < out.count {
            let n = min(Self.scored, out.count - at)
            try read(Array(before[at..<(at + n)]), scoring: true)
            for i in 0..<n {
                guard let row = scores(Int32(i)) else { throw LocalEngineError("The reply couldn’t be scored.") }
                next.look(row)
                likelihoods.append(next.logarithm(Int(out[at + i])))
            }
            at += n
        }
        return (out, likelihoods)
    }

    private func scores(_ row: Int32) -> UnsafeBufferPointer<Float>? {
        llama_get_logits_ith(ctx, row).map { UnsafeBufferPointer(start: $0, count: Int(llama_vocab_n_tokens(vocab))) }
    }

    private func restart() {
        llama_memory_clear(llama_get_memory(ctx), true)
        held = 0
    }

    /// Which layers hand out what they pass on.
    private func watch(_ layers: ClosedRange<Int>?) {
        guard watched != layers else { return }
        if let watched { for l in watched { llama_set_embeddings_layer_inp(ctx, UInt32(l + 1), false) } }
        if let layers { for l in layers { llama_set_embeddings_layer_inp(ctx, UInt32(l + 1), true) } }
        watched = layers
    }

    /// `scoring`: every token's scores are kept, not just the last one's. `each` is told after
    /// every pass where it began in `tokens`, and how many it read.
    private func read(_ tokens: [llama_token], scoring: Bool = false, each: (Int, Int) -> Void = { _, _ in }) throws {
        for first in stride(from: 0, to: tokens.count, by: Self.atOnce) {
            try Task.checkCancellation()
            LocalEngineHooks.pausePoint()
            let n = min(Self.atOnce, tokens.count - first)
            batch.n_tokens = Int32(n)
            for i in 0..<n {
                batch.token[i] = tokens[first + i]
                batch.pos[i] = llama_pos(held + i)
                batch.n_seq_id[i] = 1
                batch.seq_id[i]![0] = 0
                batch.logits[i] = scoring || first + i == tokens.count - 1 ? 1 : 0
            }
            let rc = llama_decode(ctx, batch)
            guard rc == 0 else { throw LocalEngineError("llama.cpp couldn’t read this (error \(rc)).") }
            llama_synchronize(ctx)
            held += n
            each(first, n)
        }
    }
}

extension LlamaRunner {
    /// What a mood's directions depend on: the loaded model's kind, its layers and how wide they are.
    public struct Inside: Sendable {
        public var architecture: String
        public var layers: Int
        public var width: Int
    }
}
