/*
 * VoiceModel.swift: the network that turns text into sound codes, ten for every 15th of a second.
 * Eleven layers: three with a gated delta memory, then one with attention, and so on. Each part of a
 * layer picks what it reads from everything made so far ("sources"), and that is where a mood is
 * added. A port of models/lm.py in Zyphra's MLX server.
 */

import Foundation
import MLX

/// What the network remembers of one text.
final class VoiceMemory {
    var position = 0
    var keys: [Int: (MLXArray, MLXArray)] = [:]
    var delta: [Int: MLXArray] = [:]
    var heard: [Int: MLXArray] = [:]

    var arrays: [MLXArray] { keys.values.flatMap { [$0.0, $0.1] } + Array(delta.values) + Array(heard.values) }
}

final class VoiceModel {
    let layers: Int, width: Int, context: Int
    let heads: Int, keyHeads: Int, headWidth: Int
    let deltaHeads: Int, deltaWidth: Int, deltaKernel: Int, period: Int
    let picked: Int
    let books: Int, codes: Int, soundWords: Int, endCode: Int, padCode: Int, textPad: Int
    let speakerWidth: Int
    /// How many steps each of loudness, brightness and pace has. The step after the last means "not said".
    let conditions: [Int]
    let silence: [Int]
    let words: VoiceWords
    private let base: Float, eps: Float, headEps: Float, cap: Float
    private var w: [String: Weight] = [:]
    private var t: [String: MLXArray] = [:]

    init(_ url: URL) throws {
        let f = try VoiceFile(url)
        func int(_ k: String) throws -> Int { try f.int("zonos3." + k) }
        guard f.values["general.architecture"]?.text == "zonos3", f.values["zonos3.residual.type"]?.text == "full_attnres",
              let pattern = f.values["zonos3.attention.pattern"]?.text, pattern.hasPrefix("gdn"), pattern.hasSuffix("_global1"),
              let run = Int(pattern.dropFirst(3).dropLast(8)) else { throw VoiceError("\(f.name) isn't a voice this app knows") }
        period = run + 1
        layers = try int("block_count")
        width = try int("embedding_length")
        context = try int("context_length")
        heads = try int("attention.head_count")
        keyHeads = try int("attention.head_count_kv")
        headWidth = try int("head_dim")
        deltaHeads = try int("gdn.head_count")
        deltaWidth = try int("gdn.head_dim")
        deltaKernel = try int("gdn.conv_kernel")
        picked = try f.ints("zonos3.expert_used_count_per_layer").last ?? 2
        books = try int("n_codebooks")
        codes = try int("codebook_size")
        soundWords = try int("audio_vocab")
        endCode = try int("eoa_id")
        padCode = try int("audio_pad_id")
        textPad = try int("text_vocab")
        speakerWidth = try int("speaker.embedding_length")
        conditions = try f.ints("zonos3.condition.bucket_counts")
        silence = try f.ints("zonos3.silence_frame")
        base = Float(try f.real("zonos3.rope.freq_base"))
        eps = Float(try f.real("zonos3.attention.layer_norm_rms_epsilon"))
        headEps = Float(try f.real("zonos3.attention.qk_norm_epsilon"))
        cap = Float(try f.real("zonos3.logit_softcap"))
        words = try VoiceWords(json: try f.text("zonos3.tokenizer.json"), offset: try int("tokenizer.offset"),
                               first: try int("tokenizer.bos"), last: try int("tokenizer.eos"))
        for (name, tensor) in f.tensors {
            if name.hasPrefix("audio_embd.") || name.hasPrefix("text_embd.") || name.hasPrefix("cond_embd.") {
                t[name] = try f.array(name)   // stays half precision: a row is widened when it's read
            } else if tensor.shape.count == 1 || name.hasSuffix(".gdn_conv.weight") || name == "attnres_q.weight" {
                t[name] = try f.f32(name)
            } else if name == "output.weight", tensor.kind == .f16 {
                w[name] = try f.packed8(name)
            } else {
                w[name] = try f.weight(name)
            }
        }
        eval(Array(t.values) + w.values.flatMap(\.arrays))
    }

    // MARK: the parts

    private func rms(_ x: MLXArray, _ weight: MLXArray? = nil, _ e: Float? = nil) -> MLXArray {
        MLXFast.rmsNorm(x, weight: weight ?? MLXArray.mlxNone, eps: e ?? eps)
    }

    private func silu(_ x: MLXArray) -> MLXArray { x * sigmoid(x) }

    private func attention(_ x: MLXArray, _ layer: Int, _ m: VoiceMemory) -> MLXArray {
        let p = "blk.\(layer).", n = x.dim(0), from = m.position, to = from + n
        let gate = sigmoid(w[p + "attn_gate.weight"]!(x))
        var q = w[p + "attn_q.weight"]!(x).reshaped(n, heads, headWidth)
        var k = w[p + "attn_k.weight"]!(x).reshaped(n, keyHeads, headWidth)
        let v = w[p + "attn_v.weight"]!(x).reshaped(n, keyHeads, headWidth).transposed(1, 0, 2)
        q = rms(q, nil, headEps) * t[p + "attn_temp"]![0..., .newAxis]
        k = rms(k, nil, headEps)
        q = MLXFast.RoPE(q.transposed(1, 0, 2), dimensions: headWidth, traditional: true, base: base, scale: 1, offset: from)
        k = MLXFast.RoPE(k.transposed(1, 0, 2), dimensions: headWidth, traditional: true, base: base, scale: 1, offset: from)
        var (ks, vs) = m.keys[layer] ?? (MLXArray.zeros([keyHeads, 0, headWidth]), MLXArray.zeros([keyHeads, 0, headWidth]))
        if ks.dim(1) < to {
            let room = (to + 255) / 256 * 256 - ks.dim(1)
            ks = concatenated([ks, MLXArray.zeros([keyHeads, room, headWidth])], axis: 1)
            vs = concatenated([vs, MLXArray.zeros([keyHeads, room, headWidth])], axis: 1)
        }
        ks[0..., from..<to] = k
        vs[0..., from..<to] = v
        m.keys[layer] = (ks, vs)
        var mask = MLXFast.ScaledDotProductAttentionMaskMode.none
        if n > 1 {
            mask = .array(MLXArray(0..<to)[.newAxis, 0...] .<= (MLXArray(0..<n) + from)[0..., .newAxis])
        }
        let out = MLXFast.scaledDotProductAttention(
            queries: q[.newAxis], keys: ks[0..., ..<to][.newAxis], values: vs[0..., ..<to][.newAxis],
            scale: 1 / Float(headWidth).squareRoot(), mask: mask)[0]
        return w[p + "attn_output.weight"]!((out.transposed(1, 0, 2) * gate[0..., 0..., .newAxis]).reshaped(n, heads * headWidth))
    }

    private func memory(_ x: MLXArray, _ layer: Int, _ m: VoiceMemory) -> MLXArray {
        let p = "blk.\(layer).", n = x.dim(0), h = deltaHeads, s = deltaWidth, inner = h * s
        let all = w[p + "gdn_in.weight"]!(x)
        let z = all[0..., (3 * inner)..<(4 * inner)]
        let a = all[0..., (4 * inner)..<(4 * inner + h)]
        let b = all[0..., (4 * inner + h)..<(4 * inner + 2 * h)]
        let before = m.heard[layer] ?? MLXArray.zeros([deltaKernel - 1, 3 * inner])
        let line = concatenated([before, all[0..., ..<(3 * inner)]], axis: 0)   // oldest first
        let taps = t[p + "gdn_conv.weight"]!
        var c = line[0..<n] * taps[0..., 0]
        for j in 1..<deltaKernel { c = c + line[j..<(j + n)] * taps[0..., j] }
        c = silu(c)
        m.heard[layer] = line[n...]
        var q = c[0..., ..<inner].reshaped(n, h, s)
        var k = c[0..., inner..<(2 * inner)].reshaped(n, h, s)
        let v = c[0..., (2 * inner)...].reshaped(n, h, s)
        q = q * rsqrt((q * q).sum(axis: -1, keepDims: true) + 1e-6)
        k = k * rsqrt((k * k).sum(axis: -1, keepDims: true) + 1e-6)
        let slow = a + t[p + "gdn_dt_bias"]!
        let keep = exp(-exp(t[p + "gdn_A_log"]!) * logAddExp(slow, MLXArray.zeros(like: slow)))
        let start = m.delta[layer] ?? MLXArray.zeros([1, h, s, s])
        let y: MLXArray
        if n > 1 {
            let r = MLXFast.gatedDeltaUpdate(
                queries: (q / Float(s).squareRoot())[.newAxis], keys: k[.newAxis], values: v[.newAxis],
                gamma: keep[.newAxis], beta: sigmoid(b)[.newAxis], initialState: start)
            y = r.output[0]
            m.delta[layer] = r.state
        } else {
            // one step, written out
            var state = start * keep.reshaped(1, h, 1, 1)
            let key = k.reshaped(1, h, 1, s)
            let miss = (v - (state * key).sum(axis: -1)) * sigmoid(b).reshaped(1, h, 1)
            state = state + key * miss[0..., 0..., 0..., .newAxis]
            y = (state * (q / Float(s).squareRoot()).reshaped(1, h, 1, s)).sum(axis: -1)
            m.delta[layer] = state
        }
        let gated = rms(y, t[p + "gdn_norm.weight"]!, 1e-5) * silu(z.reshaped(n, h, s))
        return w[p + "attn_output.weight"]!(gated.reshaped(n, inner))
    }

    /// `x` times the experts each row picked.
    private func experts(_ x: MLXArray, _ e: Weight, _ who: MLXArray) -> MLXArray {
        guard let scales = e.scales else {
            return matmul(x, e.w[who].asType(.float32).swappedAxes(-1, -2))
        }
        return gatherQuantizedMM(x, e.w, scales: scales, biases: e.biases, rhsIndices: who, transpose: true, groupSize: 32, bits: e.bits)
    }

    private func think(_ x: MLXArray, _ layer: Int) -> MLXArray {
        let p = "blk.\(layer)."
        if let up = w[p + "ffn_up.weight"] {
            return w[p + "ffn_down.weight"]!(up(x) * silu(w[p + "ffn_gate.weight"]!(x)))
        }
        let score = w[p + "router.weight"]!(rms(x, t[p + "router_norm.weight"]!))
        let who = argPartition(t[p + "router_bias"]! - score, kth: picked - 1, axis: -1)[0..., ..<picked]
        let share = softmax(takeAlong(score, who, axis: -1), axis: -1)
        let z = w[p + "ffn_latent_down.weight"]!(x)[0..., .newAxis, .newAxis, 0...]
        let hidden = silu(experts(z, w[p + "ffn_gate_exps.weight"]!, who)) * experts(z, w[p + "ffn_up_exps.weight"]!, who)
        let down = experts(hidden, w[p + "ffn_down_exps.weight"]!, who)
        return w[p + "ffn_latent_up.weight"]!((down[0..., 0..., 0] * share[0..., 0..., .newAxis]).sum(axis: 1))
    }

    // MARK: a step

    /// The next codes' scores after the last of `ids`, [books, soundWords].
    /// - ids: [rows, books + 1], the last column is text.
    /// - speaker: who talks. It takes the place of the first row, and `steps` of the rows after it.
    /// - mood: what to add to which source.
    func callAsFunction(_ ids: MLXArray, _ m: VoiceMemory, speaker: MLXArray? = nil, steps: [Int] = [], mood: [Int: MLXArray] = [:]) -> MLXArray {
        let n = ids.dim(0)
        var x = t["text_embd.weight"]![ids[0..., books]].asType(.float32)
        for b in 0..<books { x = x + t["audio_embd.\(b).weight"]![ids[0..., b]].asType(.float32) }
        if let speaker {
            var top = [w["speaker_proj.weight"]!(speaker.reshaped(1, -1)) + t["speaker_proj.bias"]!]
            for (i, s) in steps.enumerated() { top.append(t["cond_embd.\(i).weight"]![s..<(s + 1)].asType(.float32)) }
            x = concatenated(top + [x[top.count...]], axis: 0)
        }
        x = rms(x)

        let ask = t["attnres_q.weight"]!
        var sources: [MLXArray] = [], scores: [MLXArray] = []
        func read(_ made: MLXArray, _ index: Int, for query: Int) -> MLXArray {
            let s = mood[index].map { made + $0 } ?? made
            sources.append(s)
            scores.append(matmul(rms(s), ask.T))
            if sources.count == 1 { return s }
            let share = softmax(stacked(scores.map { $0[0..., query] }), axis: 0)
            return (stacked(sources) * share[0..., 0..., .newAxis]).sum(axis: 0)
        }
        for layer in 0..<layers {
            let p = "blk.\(layer)."
            let heard = rms(read(x, 2 * layer, for: 2 * layer), t[p + "attn_norm.weight"]!)
            let a = (layer + 1) % period == 0 ? attention(heard, layer, m) : memory(heard, layer, m)
            x = think(rms(read(a, 2 * layer + 1, for: 2 * layer + 1), t[p + "ffn_norm.weight"]!), layer)
        }
        let end = read(x, 2 * layers, for: 2 * layers)[(n - 1)...]
        m.position += n
        let logits = w["output.weight"]!(rms(end, t["output_norm.weight"]!)).reshaped(books, soundWords)
        return cap * tanh(logits / cap)
    }
}
