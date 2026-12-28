// The Qwen3.5 layers ACE Music is made of: Gated DeltaNet and gated full attention, with a
// cache for writing one token at a time, and for the sound model layers that read backwards
// and a small "refiner" in the last ones. The loop language model runs its middle layers twice.
import Foundation
import MLX

/// One step after another through S ← γS, S ← S + β(v − Sk)kᵀ, y = Sq, giving the state back.
/// The kernel is mlx-lm's (MIT, Apple): MLX's own doesn't promise its final state in Swift.
private let deltaKernel = MLXFast.metalKernel(
    name: "music_delta_step",
    inputNames: ["q", "k", "v", "g", "beta", "state_in", "T"],
    outputNames: ["y", "state_out"],
    source: """
        auto hv_idx = thread_position_in_grid.z;
        auto hk_idx = hv_idx / (Hv / Hk);
        constexpr int n_per_t = Dk / 32;
        auto q_ = q + hk_idx * Dk;
        auto k_ = k + hk_idx * Dk;
        auto v_ = v + hv_idx * Dv;
        auto y_ = y + hv_idx * Dv;
        auto dk_idx = thread_position_in_threadgroup.x;
        auto dv_idx = thread_position_in_grid.y;
        auto i_state = state_in + (hv_idx * Dv + dv_idx) * Dk;
        auto o_state = state_out + (hv_idx * Dv + dv_idx) * Dk;
        float state[n_per_t];
        for (int i = 0; i < n_per_t; ++i) { state[i] = i_state[n_per_t * dk_idx + i]; }
        for (int t = 0; t < T; ++t) {
          float decay = g[t * Hv + hv_idx];
          float held = 0.0f;
          for (int i = 0; i < n_per_t; ++i) {
            state[i] = state[i] * decay;
            held += state[i] * k_[n_per_t * dk_idx + i];
          }
          held = simd_sum(held);
          float delta = (v_[dv_idx] - held) * beta[t * Hv + hv_idx];
          float out = 0.0f;
          for (int i = 0; i < n_per_t; ++i) {
            state[i] = state[i] + k_[n_per_t * dk_idx + i] * delta;
            out += state[i] * q_[n_per_t * dk_idx + i];
          }
          out = simd_sum(out);
          if (thread_index_in_simdgroup == 0) { y_[dv_idx] = out; }
          q_ += Hk * Dk; k_ += Hk * Dk; v_ += Hv * Dv; y_ += Hv * Dv;
        }
        for (int i = 0; i < n_per_t; ++i) { o_state[n_per_t * dk_idx + i] = state[i]; }
        """)

final class MusicTower {
    struct Linear {
        let inQKV, inZ, inA, inB, out: QLinear
        let conv: MLXArray      // [C, K]
        let rate, dtBias: MLXArray
        let norm: MLXArray
    }
    struct Full {
        let q, k, v, o: QLinear
        let qNorm, kNorm: MLXArray
    }
    struct Refiner {
        let key, value: MLXArray   // [1, heads, 16, dim]
        let scale: MLXArray
    }
    struct Layer {
        let linear: Linear?
        let full: Full?
        let inputNorm, postNorm: MLXArray
        let gate, up, down: QLinear
        let refiner: Refiner?
    }

    /// What a layer remembers of the tokens before.
    final class Cache {
        var conv: MLXArray?
        var state: MLXArray?
        private var keys: MLXArray?
        private var values: MLXArray?
        private(set) var used = 0

        func add(_ k: MLXArray, _ v: MLXArray) -> (MLXArray, MLXArray) {
            let need = used + k.dim(1)
            if keys == nil || need > keys!.dim(1) {
                let more = (need + 255) / 256 * 256 - used
                let nk = MLXArray.zeros([1, more, k.dim(2), k.dim(3)], dtype: k.dtype), nv = MLXArray.zeros([1, more, v.dim(2), v.dim(3)], dtype: v.dtype)
                if let old = keys, let oldV = values, used > 0 {
                    keys = concatenated([old[0..., 0..<used], nk], axis: 1); values = concatenated([oldV[0..., 0..<used], nv], axis: 1)
                } else { keys = nk; values = nv }
            }
            keys![0..., used..<need] = k
            values![0..., used..<need] = v
            used = need
            return (keys![0..., 0..<need], values![0..., 0..<need])
        }

        var arrays: [MLXArray] { [conv, state, keys, values].compactMap { $0 } }
    }

    let layers: [Layer]
    let eps: Float, theta: Float
    let headDim, heads, kvHeads, rotary: Int
    let keyDim, keyHeads, valueDim, valueHeads: Int

    /// `config` is the tower's own part of config.json.
    init(store: WeightStore, prefix: String, config: [String: Any]) throws {
        let rope = (config["rope_parameters"] as? [String: Any]) ?? config
        eps = Float((config["rms_norm_eps"] as? NSNumber)?.doubleValue ?? 1e-6)
        theta = Float((rope["rope_theta"] as? NSNumber)?.doubleValue ?? 10_000_000)
        let partial = (rope["partial_rotary_factor"] as? NSNumber)?.doubleValue ?? 0.25
        let kd = (config["linear_key_head_dim"] as? NSNumber)?.intValue ?? 128
        let count = store.count(prefix)
        guard count > 0 else { throw EngineError.missingTensor(prefix + "0.input_layernorm.weight") }
        let firstConv = (0..<count).lazy.map { "\(prefix)\($0).linear_attn.conv1d.weight" }.first { store.has($0) }
        // MLX's layout has the 1 added to the norms and the conv as [C, K, 1]
        let plusOne = try firstConv.map { try store.raw($0).dim(-1) != 1 } ?? true
        func norm(_ key: String) throws -> MLXArray {
            let w = try store.raw(key).asType(.float32)
            return plusOne ? w + Float(1) : w
        }
        var all: [Layer] = []
        for i in 0..<count {
            let p = "\(prefix)\(i)."
            var linear: Linear?, full: Full?
            if store.has(p + "linear_attn.A_log") {
                let raw = try store.tensor(p + "linear_attn.conv1d.weight")
                linear = Linear(inQKV: try store.linear(p + "linear_attn.in_proj_qkv"), inZ: try store.linear(p + "linear_attn.in_proj_z"),
                                inA: try store.linear(p + "linear_attn.in_proj_a"), inB: try store.linear(p + "linear_attn.in_proj_b"),
                                out: try store.linear(p + "linear_attn.out_proj"),
                                conv: raw.dim(-1) == 1 ? raw.squeezed(axis: -1) : raw.squeezed(axis: 1),
                                rate: -exp(try store.raw(p + "linear_attn.A_log").asType(.float32)),
                                dtBias: try store.raw(p + "linear_attn.dt_bias").asType(.float32),
                                norm: try store.raw(p + "linear_attn.norm.weight").asType(.float32))
            } else {
                full = Full(q: try store.linear(p + "self_attn.q_proj"), k: try store.linear(p + "self_attn.k_proj"),
                            v: try store.linear(p + "self_attn.v_proj"), o: try store.linear(p + "self_attn.o_proj"),
                            qNorm: try norm(p + "self_attn.q_norm.weight"), kNorm: try norm(p + "self_attn.k_norm.weight"))
            }
            var refiner: Refiner?
            if store.has(p + "refiner_key") {
                let dim = full?.qNorm.dim(0) ?? kd
                func split(_ key: String) throws -> MLXArray {
                    let a = try store.tensor(key)
                    return a.reshaped([a.dim(0), a.dim(1) / dim, dim]).transposed(1, 0, 2).expandedDimensions(axis: 0)
                }
                refiner = Refiner(key: try split(p + "refiner_key"), value: try split(p + "refiner_value"),
                                  scale: try store.raw(p + "refiner_scale").asType(.float32))
            }
            all.append(Layer(linear: linear, full: full, inputNorm: try norm(p + "input_layernorm.weight"),
                             postNorm: try norm(p + "post_attention_layernorm.weight"), gate: try store.linear(p + "mlp.gate_proj"),
                             up: try store.linear(p + "mlp.up_proj"), down: try store.linear(p + "mlp.down_proj"), refiner: refiner))
        }
        layers = all
        guard let f = all.first(where: { $0.full != nil })?.full, let l = all.first(where: { $0.linear != nil })?.linear else {
            throw EngineError.badModel("The music model needs both kinds of layer")
        }
        headDim = f.qNorm.dim(0)
        heads = f.q.outFeatures / (2 * headDim)
        kvHeads = f.k.outFeatures / headDim
        rotary = Int(Double(headDim) * partial)
        keyDim = kd
        valueDim = l.norm.dim(0)
        valueHeads = l.inZ.outFeatures / valueDim
        keyHeads = (l.inQKV.outFeatures - l.inZ.outFeatures) / 2 / kd
    }

    var arrays: [MLXArray] {
        layers.flatMap { l -> [MLXArray] in
            var out = [l.inputNorm, l.postNorm] + l.gate.arrays + l.up.arrays + l.down.arrays
            if let a = l.linear { out += [a.conv, a.rate, a.dtBias, a.norm] + a.inQKV.arrays + a.inZ.arrays + a.inA.arrays + a.inB.arrays + a.out.arrays }
            if let f = l.full { out += [f.qNorm, f.kNorm] + f.q.arrays + f.k.arrays + f.v.arrays + f.o.arrays }
            if let r = l.refiner { out += [r.key, r.value, r.scale] }
            return out
        }
    }

    func rope(from start: Int, count: Int) -> RopeTable { RopeTable(positions: Array(start..<(start + count)), dims: rotary, theta: theta) }

    /// Norms are done in float32 and rounded after, as in training.
    func rms(_ x: MLXArray, _ w: MLXArray) -> MLXArray { rmsNorm(x.asType(.float32), w, eps: eps).asType(x.dtype) }

    private func unit(_ x: MLXArray) -> MLXArray { x * rsqrt((x * x).sum(axis: -1, keepDims: true) + Float(1e-6)) }

    private func delta(_ a: Linear, _ x: MLXArray, _ cache: Cache?) -> (MLXArray, MLXArray) {
        let t = x.dim(1), proj = a.inQKV(x), k = a.conv.dim(1)
        let before = cache?.conv ?? MLXArray.zeros([1, k - 1, proj.dim(2)], dtype: proj.dtype)
        let line = concatenated([before, proj], axis: 1)
        cache?.conv = line[0..., t...]
        var mixed = line[0..., 0..<t, 0...] * a.conv[0..., 0]
        for j in 1..<k { mixed = mixed + line[0..., j..<(j + t), 0...] * a.conv[0..., j] }
        let kd = keyHeads * keyDim
        let parts = silu(mixed).split(indices: [kd, 2 * kd], axis: -1)
        let query = parts[0].reshaped([1, t, keyHeads, keyDim])
        let q = unit(query.asType(.float32)) * (1 / Float(keyDim).squareRoot())
        let key = unit(parts[1].asType(.float32).reshaped([1, t, keyHeads, keyDim]))
        let v = parts[2].asType(.float32).reshaped([1, t, valueHeads, valueDim])
        let g = exp(a.rate * softplus(a.inA(x).asType(.float32) + a.dtBias))
        let beta = sigmoid(a.inB(x).asType(.float32))
        let state = cache?.state ?? MLXArray.zeros([1, valueHeads, valueDim, keyDim], dtype: .float32)
        let out = deltaKernel([q, key, v, g, beta, state, MLXArray(Int32(t))],
                              template: [("Dk", keyDim), ("Dv", valueDim), ("Hk", keyHeads), ("Hv", valueHeads)],
                              grid: (32, valueDim, valueHeads), threadGroup: (32, 4, 1),
                              outputShapes: [[1, t, valueHeads, valueDim], [1, valueHeads, valueDim, keyDim]],
                              outputDTypes: [.float32, .float32])
        cache?.state = out[1]
        let z = a.inZ(x).asType(.float32).reshaped([1, t, valueHeads, valueDim])
        let y = rmsNorm(out[0], a.norm, eps: eps) * silu(z)
        return (a.out(y.reshaped([1, t, valueHeads * valueDim]).asType(x.dtype)), query)
    }

    private func attend(_ f: Full, _ x: MLXArray, rope: RopeTable, cache: Cache?, causal: Bool) -> (MLXArray, MLXArray) {
        let t = x.dim(1)
        let both = f.q(x).reshaped([1, t, heads, 2 * headDim])
        let gate = both[.ellipsis, headDim...].reshaped([1, t, heads * headDim])
        let q = applyRopeSplitHalf(rms(both[.ellipsis, 0..<headDim], f.qNorm), rope)
        var k = applyRopeSplitHalf(rms(f.k(x).reshaped([1, t, kvHeads, headDim]), f.kNorm), rope)
        var v = f.v(x).reshaped([1, t, kvHeads, headDim])
        if let cache { (k, v) = cache.add(k, v) }
        let o = attention(q, k, v, mask: causal && t > 1 ? .causal : .none)
        return (f.o(o * sigmoid(gate)), q)
    }

    /// `backwards` (a permutation) for a layer that reads from the end; `soundFrom` is where the
    /// refiner starts.
    func run(_ i: Int, _ x: MLXArray, rope: RopeTable, cache: Cache? = nil, causal: Bool, backwards: MLXArray? = nil, soundFrom: Int = 0) -> MLXArray {
        let l = layers[i], h = rms(x, l.inputNorm)
        var change: MLXArray, query: MLXArray
        if let a = l.linear {
            if let backwards {
                (change, query) = delta(a, h[0..., backwards], cache)
                change = change[0..., backwards]
                if l.refiner != nil { query = query[0..., backwards] }
            } else { (change, query) = delta(a, h, cache) }
        } else {
            (change, query) = attend(l.full!, h, rope: rope, cache: cache, causal: causal)
        }
        if let r = l.refiner {
            let q = query[0..., soundFrom...].transposed(0, 2, 1, 3)
            let read = MLXFast.scaledDotProductAttention(queries: q, keys: r.key, values: r.value, scale: 1 / Float(q.dim(3)).squareRoot(), mask: .none)
            let sound = change[0..., soundFrom...]
            let more = read.transposed(0, 2, 1, 3).reshaped([1, sound.dim(1), sound.dim(2)]).asType(.float32) * r.scale
            change = concatenated([change[0..., 0..<soundFrom], sound + more.asType(sound.dtype)], axis: 1)
        }
        let y = x + change, m = rms(y, l.postNorm)
        return y + l.down(silu(l.gate(m), times: l.up(m)))
    }
}
