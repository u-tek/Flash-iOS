// ACE Music V1 Flash's three models: the looped language model that writes the plan and 25 music
// tokens a second, the sound model (a diffusion transformer over the audio decoder's frames), and
// the decoder that turns those into 48 kHz stereo. Checked against mlx-audio's own code on tiny
// random weights in CI (tools/comfy/reference_music.py).
import Accelerate
import Foundation
import MLX

/// config.json as a dictionary.
func musicConfig(_ url: URL) throws -> [String: Any] {
    guard let d = try? Data(contentsOf: url), let c = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { throw EngineError.missingFile(url.lastPathComponent) }
    return c
}

// MARK: - the language model

final class MusicLanguage {
    static let context = 24_576
    private let tower: MusicTower
    private let embed: QEmbedding
    private let norm: MLXArray
    private let core: Int
    /// which layer each step of a pass runs: 0–7, 8–15 twice, 16–23
    private let visits: [Int]
    private let projection, scale, decay, first: MLXArray
    private let orthoEps: Float?
    private var caches: [MusicTower.Cache] = []
    private var used = 0

    init(folder: URL, dtype: DType) throws {
        let config = try musicConfig(folder.appendingPathComponent("config.json"))
        let text = (config["text_config"] as? [String: Any]) ?? config
        let store = try WeightStore(files: [folder.appendingPathComponent("model.safetensors")], dtype: dtype)
        store.applyMLXConfig(config)
        let prefix = "language_model.model."
        tower = try MusicTower(store: store, prefix: prefix + "layers.", config: text)
        embed = try store.embedding(prefix + "embed_tokens")
        norm = try store.raw(prefix + "norm.weight").asType(.float32)

        let loop = folder.appendingPathComponent("loop"), lc = try musicConfig(loop.appendingPathComponent("config.json"))
        guard let layout = lc["layout"] as? [Int], layout.count == 3, layout.reduce(0, +) == tower.layers.count else { throw EngineError.badModel("The language model's loop doesn't fit its layers") }
        core = layout[0]
        let middle = Array(layout[0]..<(layout[0] + layout[1]))
        var order: [Int] = Array(0..<layout[0])
        for _ in 0..<((lc["depth"] as? Int) ?? 2) { order += middle }
        order += Array((layout[0] + layout[1])..<tower.layers.count)
        visits = order
        orthoEps = lc["injection"] as? String == "orthoinj" ? Float((lc["ortho_eps"] as? NSNumber)?.doubleValue ?? 1e-6) : nil
        let w = try WeightStore(files: [loop.appendingPathComponent("weights.safetensors")], dtype: dtype)
        projection = try w.tensor("projection.weight")
        let step = softplus(try w.raw("dt_bias").asType(.float32))
        scale = step.asType(dtype)
        decay = exp(-step * exp(try w.raw("log_a").asType(.float32))).asType(dtype)
        let table = loop.appendingPathComponent("initial_state.safetensors")
        if FileManager.default.fileExists(atPath: table.path) {
            first = try WeightStore(files: [table], dtype: dtype).tensor("initial_state")
        } else {
            first = Self.start(width: projection.dim(0)).asType(dtype)
        }
        eval(tower.arrays + embed.table.arrays + [norm, projection, scale, decay, first])
    }

    /// The loop's first state isn't in the files: it was drawn once, with this seed.
    static func start(width: Int) -> MLXArray {
        MLXRandom.normal([context, width], dtype: .bfloat16, key: MLXRandom.key(42)) / Float(width).squareRoot()
    }

    func forget() { caches = visits.map { _ in MusicTower.Cache() }; used = 0 }

    /// The hidden states after these tokens, which follow what it has read since `forget`.
    func read(_ ids: [Int]) -> MLXArray {
        if caches.isEmpty { forget() }
        var x = embed(MLXArray(ids.map { Int32($0) })).expandedDimensions(axis: 0)
        let rope = tower.rope(from: used, count: ids.count)
        var write = x, isFirst = true
        for (n, i) in visits.enumerated() {
            if i == core {
                // the loop's door: what comes in is written once and stays, the rest fades
                let state: MLXArray
                if isFirst {
                    write = matmul(x, projection.T) * scale
                    state = first[used..<(used + ids.count)].expandedDimensions(axis: 0)
                    isFirst = false
                } else { state = x }
                var kept = state * decay
                if let orthoEps {
                    let v = kept.asType(.float32), a = write.asType(.float32)
                    let c = (v * a).sum(axis: -1, keepDims: true) / ((a * a).sum(axis: -1, keepDims: true) + orthoEps)
                    kept = (v - c * a).asType(kept.dtype)
                }
                x = kept + write
            }
            x = tower.run(i, x, rope: rope, cache: caches[n], causal: true)
        }
        used += ids.count
        return tower.rms(x, norm)
    }

    /// The scores for some tokens only (all when nil).
    func head(_ ids: [Int]?) -> QLinear {
        let t = embed.table
        guard let ids else { return t }
        let i = MLXArray(ids.map { Int32($0) })
        let h = QLinear(weight: t.weight[i], bias: nil, scales: t.scales.map { $0[i] }, biases: t.biases.map { $0[i] }, groupSize: t.groupSize, bits: t.bits)
        eval(h.arrays)
        return h
    }

    /// Writes until one of `stops` or `limit`. With `allow` only those tokens are scored; `not`
    /// is a range that's never drawn.
    func write(after prompt: [Int], allow: [Int]? = nil, not blocked: ClosedRange<Int>? = nil, stops: Set<Int>, limit: Int, dice: TokenDice,
               tick: (Int) throws -> Void) throws -> [Int] {
        guard prompt.count + limit <= Self.context else { throw EngineError.unsupported("That's too much text for one song.") }
        forget()
        let head = head(allow)
        var dice = dice, out: [Int] = [], played: [Int] = [], next = prompt
        while out.count < limit {
            let hidden = read(next)
            var scores = head(hidden[0, hidden.dim(1) - 1].expandedDimensions(axis: 0)).asType(.float32).reshaped([-1]).asArray(Float.self)
            if next.count > 1 { Memory.clearCache() }
            if let blocked { for i in blocked where i < scores.count { scores[i] = -.infinity } }
            let i = dice.pick(scores, played: played), token = allow?[i] ?? i
            if stops.contains(token) { break }
            out.append(token); played.append(i)
            next = [token]
            try tick(out.count)
        }
        return out
    }
}

// MARK: - the sound model

/// Reads the caption or the words for the sound model.
final class MusicReader {
    private let tower: MusicTower
    private let embed: QEmbedding
    private let norm: MLXArray

    init(file: URL, prefix: String, config: [String: Any], dtype: DType) throws {
        let store = try WeightStore(files: [file], dtype: dtype)
        tower = try MusicTower(store: store, prefix: prefix + "transformer.layers.", config: config)
        embed = try store.embedding(prefix + "embed_tokens")
        norm = try store.raw(prefix + "norm.weight").asType(.float32) + Float(1)
    }

    func callAsFunction(_ ids: [Int]) -> MLXArray {
        var x = embed(MLXArray(ids.map { Int32($0) })).expandedDimensions(axis: 0)
        let rope = tower.rope(from: 0, count: ids.count)
        for i in tower.layers.indices { x = tower.run(i, x, rope: rope, causal: true); eval(x) }
        let y = tower.rms(x, norm)[0]
        eval(y)
        return y
    }
}

final class MusicSound {
    private let tower: MusicTower
    private let norm: MLXArray
    private let target, source, prompt, lyric, time0, time2, into, out, flow: QLinear
    private let mask, marks, codes, codeProjection, noVoice, silence: MLXArray
    let dtype: DType
    /// For the comparison with the original: the evaluation's number, the place in it, what's there.
    var look: ((Int, String, MLXArray) -> Void)?

    init(file: URL, config: [String: Any], dtype: DType) throws {
        self.dtype = dtype
        let s = try WeightStore(files: [file], dtype: dtype)
        tower = try MusicTower(store: s, prefix: "model.transformer.layers.", config: config)
        norm = try s.raw("model.final_norm.weight").asType(.float32) + Float(1)
        // both are convolutions one frame wide: the way in is stored [out, in, 1], the way out is a
        // transposed one, [in, out, 1]. That one is square, so its shape doesn't tell.
        func flat(_ name: String, inFirst: Bool = false) throws -> QLinear {
            let w = try s.tensor("model.\(name).weight")
            guard w.ndim == 3, w.dim(2) == 1 else { throw EngineError.unsupported("This music model puts frames together in a way the app doesn't know.") }
            let m = w.squeezed(axis: 2)
            return QLinear(weight: inFirst ? m.T : m, bias: try s.tensor("model.\(name).bias"), scales: nil, biases: nil, groupSize: 0, bits: 0)
        }
        target = try s.linear("model.target_proj"); source = try s.linear("model.src_proj")
        prompt = try s.linear("model.prompt_proj"); lyric = try s.linear("model.lyric_proj")
        time0 = try s.linear("model.t_embed.mlp.0"); time2 = try s.linear("model.t_embed.mlp.2")
        flow = try s.linear("model.flow_head")
        into = try flat("proj_in"); out = try flat("proj_out", inFirst: true)
        mask = try s.tensor("model.embeddings.mask_embed.weight"); marks = try s.tensor("model.embeddings.time_embed.weight")
        codes = try s.tensor("model.embeddings.ace_music_token_embed.weight"); codeProjection = try s.tensor("model.embeddings.ace_music_token_proj.weight")
        noVoice = try s.tensor("model.vocal_ref_encoder.null_token").reshaped([1, -1])
        silence = try s.raw("silence_latents").asType(.float32)[0]
        eval(tower.arrays)
    }

    /// The frames of one window: `reference` holds the ones it shares with the window before.
    func frames(of w: MusicTimeline.Window, codes ids: [Int], caption: MLXArray, words: MLXArray, reference: [Float], seed: UInt64, steps: Int,
                noise given: MLXArray? = nil, tick: () throws -> Void) throws -> [Float] {
        let n = w.frames, channels = MusicTimeline.channels
        let text = concatenated([prompt(caption.asType(dtype)), lyric(words.asType(dtype)), noVoice], axis: 0)
        let count = n + text.dim(0) + 1, soundFrom = text.dim(0) + 1
        // the types are written out: left to work them out, the compiler sometimes gave up
        let mark = MLXArray((0..<n).map { (i: Int) -> Int32 in i % 5 == 0 ? Int32(i / 5 + 1) : 0 })
        let silent = silence.dim(0)
        let quiet = silence[MLXArray((0..<n).map { (i: Int) -> Int32 in Int32(i % silent) })]
        let still = concatenated([source(quiet.asType(dtype)), mask[MLXArray([Int32](repeating: 1, count: n))], marks[mark]], axis: 1)
        let here = ids[w.start..<w.end].map { (id: Int) -> Int32 in Int32(id) }
        let music = matmul(codes[MLXArray(here)], codeProjection.T)
        let rope = tower.rope(from: 0, count: count), backwards = MLXArray((0..<count).reversed().map { (i: Int) -> Int32 in Int32(i) })
        // drawn for a whole window, as the model's own code does, so a seed gives the same song
        let noise = given ?? MLXRandom.normal([MusicTimeline.window, channels], key: MLXRandom.key(seed &+ UInt64(w.start)))[0..<n]
        let shared = w.overlap > 0 ? MLXArray(reference, [w.overlap, channels]) : nil
        eval([text, still, music, noise])
        var evaluation = 0

        func velocity(_ x: MLXArray, _ t: Double) throws -> MLXArray {
            try tick()
            defer { evaluation += 1 }
            var x = x
            let t = Float(t)
            if w.locked > 0, let shared {
                let known: MLXArray = (1 - t) * shared[0..<w.locked]
                let start: MLXArray = known + t * noise[0..<w.locked]
                x = concatenated([start, x[w.locked...]], axis: 0)
            }
            let sound = into(concatenated([target(x.asType(dtype)), still], axis: 1)) + music
            let time = time2(silu(time0(timestepEmbedding([t], dim: 256).asType(dtype))))
            var h = concatenated([text, time, sound], axis: 0).expandedDimensions(axis: 0)
            look?(evaluation, "in", h[0])
            for i in tower.layers.indices {
                h = tower.run(i, h, rope: rope, causal: false, backwards: i % 2 == 1 ? backwards : nil, soundFrom: soundFrom)
                look?(evaluation, "layer \(i)", h[0])
                if i % 6 == 5 { eval(h) }
            }
            h = tower.rms(h, norm)[0]
            look?(evaluation, "hidden", h)
            h = out(h[soundFrom...])
            look?(evaluation, "out", h)
            let v = flow(h).asType(.float32)
            eval(v)
            look?(evaluation, "velocity", v)
            return v
        }
        var x = try MusicSolver.run(noise, steps: steps, velocity: velocity) { state, parts, h in
            var sum = parts[0].1 * Float(parts[0].0)
            for p in parts.dropFirst() { sum = sum + p.1 * Float(p.0) }
            let y = state - Float(h) * sum
            eval(y)
            return y
        }
        if let shared {
            let a = MLXArray((0..<w.redo).map { w.redo > 1 ? Float($0) / Float(w.redo - 1) : 0 }, [w.redo, 1])
            let blend = shared[w.locked...] * (1 - a) + x[w.locked..<w.overlap] * a
            x = concatenated([shared[0..<w.locked], blend, x[w.overlap...]], axis: 0)
        }
        return x.reshaped([-1]).asArray(Float.self)
    }
}

// MARK: - the decoder

/// Frames to sound: a 2-D convolution network that grows a spectrum, and the inverse transform.
final class MusicDecoder {
    private struct Phase { let weight: MLXArray; let low, high: (Int, Int); let times, bins: [Int] }
    private static let strides = [(2, 2), (2, 2), (1, 2), (1, 2), (1, 4), (1, 2), (1, 2)]
    private let w: [String: MLXArray]
    private let phases: [String: [Phase]]
    private let width: Int
    let chunk, overlap: Int
    let dtype: DType

    init(folder: URL, dtype: DType) throws {
        let c = try musicConfig(folder.appendingPathComponent("config.json"))
        guard let width = c["width"] as? Int, c["fft_size"] as? Int == 4096, c["hop_size"] as? Int == 480, c["samples_per_latent"] as? Int == MusicText.samplesPerFrame else {
            throw EngineError.unsupported("This music model's sound decoder is one the app doesn't know.")
        }
        self.width = width; self.dtype = dtype
        chunk = c["chunk_frames"] as? Int ?? 128; overlap = c["chunk_overlap"] as? Int ?? 32
        let store = try WeightStore(files: [folder.appendingPathComponent("weights.safetensors")], dtype: dtype)
        var w: [String: MLXArray] = [:], phases: [String: [Phase]] = [:]
        for key in store.tensors.keys {
            let a = try store.tensor(key)
            guard key.hasSuffix(".transposed_conv.weight") else { w[key] = a; continue }
            let name = String(key.dropLast(".transposed_conv.weight".count))
            let stride = name == "pre_split_block" ? (1, 1) : Self.strides[Int(name.split(separator: ".").last!)!]
            var all: [Phase] = []
            for t in Self.split(kernel: a.dim(1), stride: stride.0) {
                for f in Self.split(kernel: a.dim(2), stride: stride.1) {
                    let kernels = t.taps.flatMap { tt in f.taps.map { ff in
                        a[0..., MLXArray(tt.taps.map(Int32.init))][0..., 0..., MLXArray(ff.taps.map(Int32.init))]
                    } }
                    all.append(Phase(weight: concatenated(kernels, axis: 0), low: (t.low, f.low), high: (t.high, f.high),
                                     times: t.taps.map(\.phase), bins: f.taps.map(\.phase)))
                }
            }
            phases[name] = all
        }
        eval(Array(w.values)); eval(phases.values.flatMap { $0.map(\.weight) })
        self.w = w; self.phases = phases
    }

    /// A transposed convolution as ordinary ones, one for each place between two inputs.
    private static func split(kernel: Int, stride: Int) -> [(taps: [(phase: Int, taps: [Int])], low: Int, high: Int)] {
        let padding = (kernel - stride) / 2, count = kernel / stride
        var out: [(taps: [(phase: Int, taps: [Int])], low: Int, high: Int)] = []
        for phase in 0..<stride {
            let shift = (phase + padding) / stride, first = (phase + padding) % stride
            let taps = (0..<count).map { stride * (count - 1 - $0) + first }
            if let i = out.firstIndex(where: { $0.low == count - 1 - shift }) { out[i].taps.append((phase, taps)) }
            else { out.append(([(phase, taps)], count - 1 - shift, shift)) }
        }
        return out
    }

    private func linear(_ x: MLXArray, _ name: String) -> MLXArray { matmul(x, w[name + ".weight"]!.T) + w[name + ".bias"]! }

    private func snake(_ x: MLXArray, _ name: String) -> MLXArray {
        var a = w[name + ".alpha"]!, b = w[name + ".inverse_beta"]!
        if x.ndim == 4 { a = a.expandedDimensions(axis: 1); b = b.expandedDimensions(axis: 1) }
        let s = sin(x * a)
        return x + b * (s * s)
    }

    private func block(_ x: MLXArray, _ name: String, _ stride: (Int, Int)) -> MLXArray {
        let b = x.dim(0), t = x.dim(1), f = x.dim(2)
        let shortcut = linear(x, name + ".projection") + w[name + ".transposed_conv.bias"]!
        var y = snake(x, name + ".act")
        eval([shortcut, y])
        y = conv2d(y, w[name + ".conv1.weight"]!, stride: .init(1), padding: .init(1)) + w[name + ".conv1.bias"]!
        eval(y)
        y = snake(y, name + ".act")
        eval(y)
        let c = y.dim(3)
        var parts = [[MLXArray?]](repeating: [MLXArray?](repeating: nil, count: stride.1), count: stride.0)
        for p in phases[name]! {
            let wide = padded(y, widths: [IntOrPair(0), IntOrPair((p.low.0, p.high.0)), IntOrPair((p.low.1, p.high.1)), IntOrPair(0)])
            let z = conv2d(wide, p.weight, stride: .init(1), padding: .init(0)).reshaped([b, t, f, p.times.count, p.bins.count, c])
            eval(z)
            for (i, time) in p.times.enumerated() { for (j, bin) in p.bins.enumerated() { parts[time][bin] = z[0..., 0..., 0..., i, j, 0...] } }
        }
        let rows = parts.map { stacked($0.map { $0! }, axis: 3) + shortcut.expandedDimensions(axis: 3) }
        let all = (rows.count == 1 ? rows[0].expandedDimensions(axis: 2) : stacked(rows, axis: 2)).reshaped([b, t * stride.0, f * stride.1, c])
        eval(all)
        return all
    }

    /// [frames, 128] to left and right, each [4 · frames, 2048, 2].
    private func spectrum(_ x: MLXArray) -> [MLXArray] {
        let n = x.dim(0), x = x.asType(dtype).expandedDimensions(axis: 0), name = "bottleneck_block"
        var y = linear(snake(x, name + ".act"), name + ".conv1")
        y = linear(snake(y, name + ".act2"), name + ".conv2") + linear(x, name + ".shortcut")
        y = block(y.reshaped([1, n, 8 * width, 8]).transposed(0, 1, 3, 2), "pre_split_block", (1, 1))
        // one side at a time: these are the biggest arrays of the whole song
        return y.split(parts: 2, axis: -1).map { side in
            var z = side
            for (i, s) in Self.strides.enumerated() { z = block(z, "decoder_stream.\(i)", s); Memory.clearCache() }
            let o = (conv2d(z, w["output_conv.weight"]!, stride: .init(1), padding: .init(3)) + w["output_conv.bias"]!).asType(.float32)
            eval(o)
            return o[0]
        }
    }

    /// Left, right, left, … at 48 kHz.
    func sound(_ latent: [Float], tick: () throws -> Void = {}) throws -> [Float] {
        let total = latent.count / MusicTimeline.channels, spf = MusicText.samplesPerFrame
        let all = MLXArray(latent, [total, MusicTimeline.channels])
        var starts = Array(stride(from: 0, through: max(0, total - chunk), by: chunk - overlap))
        if starts.last! + chunk < total { starts.append(total - chunk) }
        if total < chunk { starts = [0] }
        let margin = overlap / 2 * spf
        var out = [Float](repeating: 0, count: total * spf * 2), at = 0
        for (i, start) in starts.enumerated() {
            try tick()
            let n = min(chunk, total - start), end = n * spf - (i < starts.count - 1 ? margin : 0)
            guard start * spf + end > at else { continue }
            let sides = spectrum(all[start..<(start + n)]).map { Self.inverse($0.asArray(Float.self), frames: 4 * n, samples: n * spf) }
            for s in (at - start * spf)..<end {
                out[2 * (start * spf + s)] = sides[0][s]
                out[2 * (start * spf + s) + 1] = sides[1][s]
            }
            at = start * spf + end
        }
        return out
    }

    private static let window: [Float] = (0..<4096).map { Float(0.5 - 0.5 * Foundation.cos(Double($0) * 2 * .pi / 4096)) }

    /// torch.istft(center: true): 2048 bins (the last, at 24 kHz, is silent), 4096 long, 480 apart.
    static func inverse(_ x: [Float], frames: Int, samples: Int) -> [Float] {
        let size = 4096, half = size / 2, hop = 480
        guard let setup = vDSP_create_fftsetup(12, FFTRadix(kFFTRadix2)) else { return [Float](repeating: 0, count: samples) }
        defer { vDSP_destroy_fftsetup(setup) }
        var sum = [Float](repeating: 0, count: size + hop * (frames - 1)), weight = sum
        var re = [Float](repeating: 0, count: half), im = re, line = [Float](repeating: 0, count: size)
        for f in 0..<frames {
            for k in 0..<half { re[k] = x[(f * half + k) * 2]; im[k] = x[(f * half + k) * 2 + 1] }
            im[0] = 0   // holds the last bin in this layout
            re.withUnsafeMutableBufferPointer { r in
                im.withUnsafeMutableBufferPointer { i in
                    var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                    vDSP_fft_zrip(setup, &split, 1, 12, FFTDirection(kFFTDirection_Inverse))
                    line.withUnsafeMutableBytes { p in
                        vDSP_ztoc(&split, 1, p.bindMemory(to: DSPComplex.self).baseAddress!, 2, vDSP_Length(half))
                    }
                }
            }
            let at = f * hop
            for j in 0..<size { sum[at + j] += line[j] * window[j]; weight[at + j] += window[j] * window[j] }
        }
        return (0..<samples).map { sum[$0 + half] / (weight[$0 + half] * Float(size)) }
    }
}
