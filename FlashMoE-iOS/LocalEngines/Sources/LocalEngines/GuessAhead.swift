/*
 * GuessAhead.swift — a small helper model guesses the next few tokens, the chosen model
 * checks them all in one pass (DFlash2 speculative decoding). A checked guess costs little
 * more than one token, and the text comes from the chosen model's own choices either way.
 *
 * The helper reads the chosen model's inner layers, not the text: read(rows:at:) hands it
 * the layers of the tokens just decoded, guess(after:at:) returns what may come next.
 * Only llama.h's own calls are used (llama.cpp's version of this isn't in its framework).
 */

import Foundation
import llama

final class GuessAhead {
    /// One guess: the token, and what the helper gave each candidate (empty: always its best).
    struct Guess {
        var token: llama_token
        var odds: [(token: llama_token, p: Float)] = []
    }

    private let model: OpaquePointer
    private var ctx: OpaquePointer?
    private var batch: OpaquePointer?
    private var target: OpaquePointer?
    private var layers: [UInt32] = []
    private var fromDevice = false
    private var rows: [Float] = []
    private var random = SystemRandomNumberGenerator()
    private let maskToken: llama_token
    private let candidates: Int
    /// The most tokens guessed at once; the chosen model's context needs n_rs_seq this large.
    let most: Int

    /// Opens the helper's weights. Nil when the file isn't a DFlash2 helper.
    init?(path: String, gpu: Bool = true, most limit: Int = .max) {
        var mp = llama_model_default_params()
        mp.n_gpu_layers = gpu ? 999 : 0
        guard let m = llama_model_load_from_file(path, mp) else { return nil }
        let k = Int(llama_model_dflash_selector_top_k(m))
        let mask = llama_vocab_mask(llama_model_get_vocab(m))
        guard k > 0, llama_model_target_layer_ids_n(m) > 0, mask >= 0,
              let block = Self.number(m, "dflash.block_size"), block > 1 else {
            llama_model_free(m)
            return nil
        }
        model = m
        candidates = k
        maskToken = mask
        most = max(1, min(block - 1, limit))
    }

    deinit { stop(); llama_model_free(model) }

    /// Pairs the helper with the chosen model's context. False when they don't belong together.
    func start(with target: OpaquePointer) -> Bool {
        stop()
        guard let chosen = llama_get_model(target),
              llama_vocab_n_tokens(llama_model_get_vocab(chosen)) == llama_vocab_n_tokens(llama_model_get_vocab(model)) else { return false }
        var cp = llama_context_default_params()
        cp.n_ctx = llama_n_ctx(target)
        cp.n_batch = llama_n_batch(target)
        cp.n_ubatch = llama_n_ubatch(target)
        cp.n_threads = llama_n_threads(target)
        cp.n_threads_batch = llama_n_threads_batch(target)
        cp.ctx_other = target
        cp.n_outputs_max = UInt32(most + 1)
        guard let c = llama_init_from_model(model, cp), let b = llama_batch_ext_init(c) else { return false }
        ctx = c
        batch = b
        self.target = target

        let ids = llama_model_target_layer_ids(model)!
        layers = (0..<Int(llama_model_target_layer_ids_n(model))).map { UInt32(ids[$0]) }
        for l in layers { llama_set_embeddings_layer_inp(target, l, true) }
        // the layers can stay on the GPU when the helper takes them in the order they are kept
        if zip(layers, layers.dropFirst()).allSatisfy({ $0 < $1 }) {
            llama_set_embeddings_layer_inp_dev(target, true)
            fromDevice = llama_supports_embd_row(c)
            if !fromDevice { llama_set_embeddings_layer_inp_dev(target, false) }
        }
        llama_set_embeddings_nextn(c, true, false)
        llama_set_causal_attn(c, Self.text(model, "dflash.attention.causal") == "true")
        return true
    }

    func stop() {
        if let batch { llama_batch_ext_free(batch) }
        if let ctx { llama_free(ctx) }
        batch = nil
        ctx = nil
        target = nil
        fromDevice = false
    }

    /// Hands the helper the layers of the chosen model's last batch: `count` tokens from `pos`.
    @discardableResult
    func read(_ count: Int, at pos: Int) -> Bool {
        guard let ctx, let batch, let target else { return false }
        let step = Int(llama_n_ubatch(ctx))
        var from = 0
        while from < count {
            let n = min(step, count - from)
            llama_batch_ext_clear(batch)
            if fromDevice {
                for i in from..<(from + n) { place(llama_batch_ext_add_embd_row(batch, 0, Int32(i)), at: pos + i) }
            } else {
                let width = Int(llama_model_n_embd(llama_get_model(target)))
                let row = width * layers.count
                rows = [Float](repeating: 0, count: n * row)
                for (k, l) in layers.enumerated() {
                    guard let from0 = llama_get_embeddings_layer_inp(target, l) else { return false }
                    rows.withUnsafeMutableBufferPointer { out in
                        for i in 0..<n {
                            (out.baseAddress! + i * row + k * width).update(from: from0 + (from + i) * width, count: width)
                        }
                    }
                }
                rows.withUnsafeBufferPointer { b in
                    for i in 0..<n {
                        let e = llama_embd(data: b.baseAddress! + i * row, n_rows: 1, n_embd: row)
                        place(llama_batch_ext_add_embd(batch, 0, e), at: pos + from + i)
                    }
                }
            }
            if llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch) != 0 { return false }
            from += n
        }
        return true
    }

    /// What may follow `last`, which stands at `pos`. `temperature` 0: the helper's best guess
    /// each time; more: drawn, with the odds, for a check by `accepts`.
    func guess(after last: llama_token, at pos: Int, most limit: Int, temperature: Float) -> [Guess] {
        guard let ctx, let batch, limit > 0 else { return [] }
        llama_batch_ext_clear(batch)
        for i in 0...most { place(llama_batch_ext_add_token(batch, 0, i == 0 ? last : maskToken), at: pos + i) }
        let ok = llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch) == 0
        defer { forget(from: pos) }   // the masks aren't text
        guard ok, let table = llama_get_embeddings_nextn(ctx) else { return [] }

        // each row: the candidates' ids, then their scores after each candidate of the row before
        let width = Int(llama_model_n_embd(model))
        var out: [Guess] = []
        var before = 0
        for i in 1...min(most, limit) {
            let row = table + i * width
            let scores = UnsafeBufferPointer(start: row + candidates + before * candidates, count: candidates)
            let best = scores.indices.max { scores[$0] < scores[$1] }!
            if temperature <= 0 {
                before = best
                out.append(Guess(token: llama_token(row[best])))
                continue
            }
            var p = scores.map { exp(($0 - scores[best]) / temperature) }
            let sum = p.reduce(0, +)
            for k in p.indices { p[k] /= sum }
            var u = Float.random(in: 0..<1, using: &random)
            before = best
            for k in p.indices {
                u -= p[k]
                if u < 0 { before = k; break }
            }
            out.append(Guess(token: llama_token(row[before]), odds: p.indices.map { (llama_token(row[$0]), p[$0]) }))
        }
        return out
    }

    /// Drops what the helper has read from `pos` on.
    func forget(from pos: Int) {
        guard let ctx else { return }
        let mem = llama_get_memory(ctx)
        if !llama_memory_seq_rm(mem, 0, llama_pos(pos), -1) { llama_memory_clear(mem, true) }
    }

    private func place(_ index: Int32, at pos: Int) {
        guard let batch, index >= 0 else { return }
        let p = llama_pos(pos)
        withUnsafePointer(to: (p, p, p, llama_pos(0))) {
            $0.withMemoryRebound(to: llama_pos.self, capacity: 4) { _ = llama_batch_ext_set_pos(batch, index, $0) }
        }
    }

    private static func text(_ m: OpaquePointer, _ key: String) -> String? {
        var buf = [CChar](repeating: 0, count: 64)
        return llama_model_meta_val_str(m, key, &buf, buf.count) >= 0 ? String(cString: buf) : nil
    }

    private static func number(_ m: OpaquePointer, _ key: String) -> Int? { text(m, key).flatMap { Int($0) } }
}
