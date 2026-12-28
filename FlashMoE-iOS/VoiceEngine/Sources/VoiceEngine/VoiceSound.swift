/*
 * VoiceSound.swift: codes to sound, a few frames at a time and without a seam. One frame is a 15th of a
 * second. A port of models/codec_decoder.py and codec/stream_host.py in Zyphra's MLX server.
 */

import Foundation
import MLX

/// The network that draws the sound. It holds nothing of a text; that's in `VoiceSound`.
final class VoiceDrawer {
    struct Stage { let heads: Int, layers: Int, reach: Int, patch: Int, out: Bool }

    static let rate = 44_100.0
    let hop: Int, books: Int, codes: Int
    let gain: Float
    fileprivate let firstDepth: Int, headDepth: Int, headHop: Int, sizes: [Int], loudest: Float
    fileprivate let eps: Float, blockEps: Float, stages: [Stage]
    fileprivate let from: Int, to: Int, reach: Int
    fileprivate let windows: [[Float]], mixer: [[Float]], filter: MLXArray, windowArrays: [MLXArray]
    private var w: [String: Weight] = [:]
    private var t: [String: MLXArray] = [:]

    init(_ url: URL) throws {
        let f = try VoiceFile(url)
        func int(_ k: String) throws -> Int { try f.int("mossdual_istft." + k) }
        func list(_ k: String) throws -> [Int] { try f.ints("mossdual_istft." + k) }
        guard f.values["general.architecture"]?.text == "mossdual_istft", try int("sample_rate") == Int(Self.rate) else {
            throw VoiceError("\(f.name) isn't a voice this app knows")
        }
        hop = try int("hop")
        books = try int("n_codebooks")
        codes = try int("codebook_size")
        firstDepth = try int("sem_head.depth")
        headDepth = try int("head.depth")
        headHop = try int("head.hop")
        sizes = try list("head.n_fft")
        loudest = Float(try f.real("mossdual_istft.head.max_log_magnitude"))
        gain = Float(pow(10, -(try f.real("mossdual_istft.headroom_db")) / 20))
        eps = Float(try f.real("mossdual_istft.ln_eps"))
        blockEps = Float(try f.real("mossdual_istft.convnext_eps"))
        from = try int("resample.orig")
        to = try int("resample.new")
        reach = try int("resample.width")
        let heads = try list("stage.n_head"), layers = try list("stage.n_layer"), reaches = try list("stage.context")
        let patch = try list("stage.patch"), out = try list("stage.out_dim")
        stages = heads.indices.map { Stage(heads: heads[$0], layers: layers[$0], reach: reaches[$0], patch: patch[$0], out: out[$0] > 0) }
        windows = try [f.floats("head.window.0"), f.floats("head.window.1")]
        windowArrays = windows.map { MLXArray($0) }
        let mix = try f.floats("head.mixer.weight"), half = mix.count / 2
        mixer = [Array(mix[..<half]), Array(mix[half...])]
        filter = try f.f32("resample.kernel")
        let own = ["head.window.0", "head.window.1", "head.mixer.weight", "resample.kernel"]
        for (name, tensor) in f.tensors where !own.contains(name) && !(name.hasPrefix("res.") && name.hasSuffix(".bias") && name != "res.bias") {
            if tensor.shape.count == 2, name.hasSuffix(".weight"), !name.contains(".dw.") { w[name] = try f.weight(name) }
            else { t[name] = try f.f32(name) }
        }
        eval(Array(t.values) + w.values.flatMap(\.arrays) + windowArrays + [filter])
    }

    private func gelu(_ x: MLXArray) -> MLXArray { 0.5 * x * (1 + erf(x * Float(0.5).squareRoot())) }

    private func norm(_ x: MLXArray, _ p: String, _ e: Float) -> MLXArray {
        MLXFast.layerNorm(x, weight: t[p + ".weight"]!, bias: t[p + ".bias"]!, eps: e)
    }

    private func linear(_ x: MLXArray, _ p: String) -> MLXArray {
        let y = w[p + ".weight"]!(x)
        return t[p + ".bias"].map { y + $0 } ?? y
    }

    /// One ConvNeXt block. It only looks back; `before` holds the inputs it still needs.
    fileprivate func block(_ x: MLXArray, _ p: String, _ before: inout MLXArray?) -> MLXArray {
        let taps = t[p + ".dw.weight"]!, k = taps.dim(1), n = x.dim(0)
        let line = concatenated([before ?? MLXArray.zeros([k - 1, x.dim(1)]), x], axis: 0)
        before = line[n...]
        var h = line[0..<n] * taps[0..., 0]
        for j in 1..<k { h = h + line[j..<(j + n)] * taps[0..., j] }
        h = norm(h + t[p + ".dw.bias"]!, p + ".norm", blockEps)
        return x + linear(gelu(linear(h, p + ".pw1")), p + ".pw2")
    }

    fileprivate func layer(_ x: MLXArray, _ p: String, _ s: Stage, at: Int, _ before: inout (MLXArray, MLXArray)?) -> MLXArray {
        let n = x.dim(0), d = x.dim(1), hd = d / s.heads
        let qkv = w[p + ".qkv.weight"]!(norm(x, p + ".norm1", eps)).reshaped(n, 3, s.heads, hd).transposed(1, 2, 0, 3)
        let q = MLXFast.RoPE(qkv[0], dimensions: hd, traditional: true, base: 10_000, scale: 1, offset: at)
        var k = MLXFast.RoPE(qkv[1], dimensions: hd, traditional: true, base: 10_000, scale: 1, offset: at)
        var v = qkv[2]
        if let b = before {
            k = concatenated([b.0, k], axis: 1)
            v = concatenated([b.1, v], axis: 1)
        }
        let old = k.dim(1) - n
        let gap = MLXArray(0..<n)[0..., .newAxis] - (MLXArray(0..<(old + n)) - old)[.newAxis, 0...]
        let mask = (gap .>= 0) .&& (gap .< s.reach)
        let o = MLXFast.scaledDotProductAttention(queries: q[.newAxis], keys: k[.newAxis], values: v[.newAxis],
                                                  scale: 1 / Float(hd).squareRoot(), mask: .array(mask))[0]
        let keep = min(s.reach - 1, old + n)
        before = (k[0..., (old + n - keep)...], v[0..., (old + n - keep)...])
        let y = x + w[p + ".wo.weight"]!(o.transposed(1, 0, 2).reshaped(n, d)) * t[p + ".attn_scale"]!
        let h = w[p + ".ffn2.weight"]!(gelu(w[p + ".ffn1.weight"]!(norm(y, p + ".norm2", eps))))
        return y + h * t[p + ".ffn_scale"]!
    }

    fileprivate func first(_ ids: MLXArray) -> MLXArray { t["sem.table"]![ids[0..., 0]] + t["sem.bias"]! }

    fileprivate func rest(_ x: MLXArray, _ ids: MLXArray) -> MLXArray {
        var y = linear(x, "sem_head.out")
        for c in 1..<books { y = y + t["res.\(c - 1).table"]![ids[0..., c]] }
        return y + t["res.bias"]!
    }

    fileprivate func enter(_ x: MLXArray, _ s: Int) -> MLXArray { w["stage.\(s).in.weight"]!(x) }

    fileprivate func leave(_ x: MLXArray, _ s: Int) -> MLXArray {
        let y = stages[s].out ? w["stage.\(s).out.weight"]!(x) : x, h = stages[s].patch
        guard h > 1 else { return y }
        return y.reshaped(y.dim(0), y.dim(1) / h, h).transposed(0, 2, 1).reshaped(y.dim(0) * h, y.dim(1) / h)
    }

    /// The short pieces of sound each head frame adds, for both window sizes.
    fileprivate func waves(_ x: MLXArray) -> [MLXArray] {
        let y = norm(x, "head.norm", blockEps)
        return sizes.indices.map { i in
            let n = sizes[i], bins = n / 2 + 1, spec = linear(y, "head.out.\(i)")
            let size = exp(minimum(spec[0..., ..<bins], loudest)), turn = spec[0..., bins...]
            var edge = [Float](repeating: 1, count: bins)
            edge[0] = 0
            edge[bins - 1] = 0
            let wave = (size * cos(turn)).asType(.complex64) + (size * sin(turn) * MLXArray(edge)).asType(.complex64) * MLXArray(real: 0, imaginary: 1)
            return irfft(wave, n: n, axis: -1).asType(.float32) * windowArrays[i]
        }
    }
}

/// One text's sound as it grows.
final class VoiceSound {
    private let d: VoiceDrawer
    private var frames = 0
    private var firstBefore: [MLXArray?], headBefore: [MLXArray?]
    private var stageBefore: [[(MLXArray, MLXArray)?]]
    // the pieces laid over each other, per window size: their sum and the windows' own
    private var sum: [[Float]] = [[], []], weight: [[Float]] = [[], []], sumStart = [0, 0], headFrames = 0
    // mixing the two, with a short filter
    private var mixIn: [[Float]]
    // 44,160 to 44,100 Hz
    private var line: [Float] = [], lineStart = 0, lineCount = 0, blocks = 0

    init(_ d: VoiceDrawer) {
        self.d = d
        firstBefore = Array(repeating: nil, count: d.firstDepth)
        headBefore = Array(repeating: nil, count: d.headDepth)
        stageBefore = d.stages.map { Array(repeating: nil, count: $0.layers) }
        mixIn = Array(repeating: [Float](repeating: 0, count: (d.mixer[0].count - 1) / 2), count: 2)
    }

    /// `codes`: `books` numbers for each frame. Gives the sound that's certain by now, a little less than all of it.
    func add(_ codes: [Int32]) -> [Float] {
        let n = codes.count / d.books
        guard n > 0 else { return [] }
        let ids = MLXArray(codes.map { min(max($0, 0), Int32(d.codes - 1)) }, [n, d.books])
        var x = d.first(ids)
        for b in firstBefore.indices { x = d.block(x, "sem_head.\(b)", &firstBefore[b]) }
        x = d.rest(x, ids)
        var each = 1
        for (s, stage) in d.stages.enumerated() {
            x = d.enter(x, s)
            for l in 0..<stage.layers { x = d.layer(x, "stage.\(s).l\(l)", stage, at: frames * each, &stageBefore[s][l]) }
            x = d.leave(x, s)
            each *= stage.patch
        }
        for b in headBefore.indices { x = d.block(x, "head.\(b)", &headBefore[b]) }
        let waves = d.waves(x)
        eval(waves + (firstBefore + headBefore).compactMap { $0 } + stageBefore.flatMap { $0 }.compactMap { $0 }.flatMap { [$0.0, $0.1] })
        frames += n
        return loud(resample(lay(waves.map { $0.asArray(Float.self) }, x.dim(0)), last: false))
    }

    /// What's left at the end.
    func finish() -> [Float] {
        guard headFrames > 0 else { return [] }
        let end = headFrames * d.headHop
        for i in 0..<2 {
            // every piece reaches past the end, and nothing after the end counts
            settle(i, end + d.sizes[i] / 2)
        }
        return loud(resample(mix(last: true), last: true))
    }

    private func lay(_ waves: [[Float]], _ count: Int) -> [Float] {
        let hop = d.headHop
        for i in 0..<2 {
            let n = d.sizes[i], win = d.windows[i], at = headFrames * hop - sumStart[i], need = at + (count - 1) * hop + n
            if sum[i].count < need {
                sum[i] += [Float](repeating: 0, count: need - sum[i].count)
                weight[i] += [Float](repeating: 0, count: need - weight[i].count)
            }
            for f in 0..<count {
                let o = at + f * hop, p = f * n
                for j in 0..<n {
                    sum[i][o + j] += waves[i][p + j]
                    weight[i][o + j] += win[j] * win[j]
                }
            }
        }
        headFrames += count
        for i in 0..<2 { settle(i, headFrames * hop) }
        return mix(last: false)
    }

    /// Moves what no later piece can change on to the mixing. The first half window lies before the start.
    private func settle(_ i: Int, _ end: Int) {
        let n = min(end - sumStart[i], sum[i].count)
        guard n > 0 else { return }
        let skip = min(n, max(0, d.sizes[i] / 2 - sumStart[i]))
        for j in skip..<n { mixIn[i].append(sum[i][j] / weight[i][j]) }
        sum[i].removeFirst(n)
        weight[i].removeFirst(n)
        sumStart[i] += n
    }

    private func mix(last: Bool) -> [Float] {
        let taps = d.mixer[0].count
        if last { for i in 0..<2 { mixIn[i] += [Float](repeating: 0, count: (taps - 1) / 2) } }
        let n = min(mixIn[0].count, mixIn[1].count) - taps + 1
        guard n > 0 else { return [] }
        var out = [Float](repeating: 0, count: n)
        for i in 0..<2 {
            mixIn[i].withUnsafeBufferPointer { x in
                d.mixer[i].withUnsafeBufferPointer { h in
                    for m in 0..<n {
                        var s: Float = 0
                        for k in 0..<taps { s += h[k] * x[m + k] }
                        out[m] += s
                    }
                }
            }
            mixIn[i].removeFirst(n)
        }
        return out
    }

    private func resample(_ x: [Float], last: Bool) -> [Float] {
        line += x
        lineCount += x.count
        let long = 2 * d.reach + d.from
        let total = (d.to * lineCount + d.from - 1) / d.from
        let end: Int
        if last { end = (total + d.to - 1) / d.to }
        else {
            let have = lineCount + d.reach - long
            end = have >= 0 ? have / d.from + 1 : 0
        }
        guard end > blocks else { return [] }
        var rows = [Float]()
        rows.reserveCapacity((end - blocks) * long)
        for b in blocks..<end {
            let from = b * d.from - d.reach
            for p in from..<(from + long) { rows.append(p >= lineStart && p < lineCount ? line[p - lineStart] : 0) }
        }
        var out = matmul(MLXArray(rows, [end - blocks, long]), d.filter.T).asArray(Float.self)
        if last { out = Array(out.prefix(total - blocks * d.to)) }
        blocks = end
        let keep = min(lineCount, max(0, blocks * d.from - d.reach))
        if keep > lineStart {
            line.removeFirst(keep - lineStart)
            lineStart = keep
        }
        return out
    }

    /// The loudness it was made for. What would be too loud bends instead of breaking.
    private func loud(_ x: [Float]) -> [Float] {
        let knee = Float(pow(10.0, -1.0 / 20))
        return x.map { v in
            let y = v * d.gain, a = abs(y)
            guard a > knee else { return y }
            let bent = knee + (1 - knee) * Float(tanh(Double((a - knee) / (1 - knee))))
            return y < 0 ? -bent : bent
        }
    }
}
