// LoRAs on the diffusion model, applied while it runs rather than merged into the weights
// (the phone's weights are 4-bit; merging would mean dequantizing the whole model):
//
//     y = W·x + Σ strength · (alpha / rank) · up · (down · x)      on the rows a key names
//
// which is what ComfyUI's merged weight W + strength·(alpha/rank)·up·down computes.
//
// Keys resolve the way comfy/lora.py's model_lora_keys_unet does for the three models
// (generic `diffusion_model.`/`lora_unet_` names, Z-Image's diffusers names, MOSS-Image's
// separate q/k/v, FLUX's diffusers/OneTrainer/LyCORIS/PEFT names, fused-slice targets), and
// tensors by the names comfy/weight_adapter/lora.py reads. A CI test checks the key map
// against ComfyUI's own and a forward pass against ComfyUI's loader.
//
// Not supported: LoHa/LoKr, DoRA, full-weight `.diff` patches, text-encoder LoRAs.

import ComfyKit
import Foundation
import MLX

public final class LoraSet: @unchecked Sendable {
    struct Patch {
        let downT: MLXArray   // [in, R]
        let upT: MLXArray     // [R, out], strength·alpha/rank folded in, zero outside the target rows
    }

    let patches: [String: Patch]
    /// Layers of the model the LoRA changes.
    public var layerCount: Int { patches.count }
    /// LoRA modules that matched the model.
    public let matched: Int
    /// Tensors of the file that nothing used (text-encoder parts, unsupported kinds).
    public let unused: [String]

    /// The LoRAs in effect for the diffusion model running on this task.
    @TaskLocal public static var active: LoraSet?

    init(patches: [String: Patch], matched: Int, unused: [String]) {
        self.patches = patches; self.matched = matched; self.unused = unused
    }

    func delta(_ name: String, _ x: MLXArray) -> MLXArray? {
        guard let p = patches[name] else { return nil }
        return matmul(matmul(x, p.downT), p.upT)
    }

    /// Several LoRAs as one (chained LoraLoader nodes): ranks side by side.
    public static func merged(_ sets: [LoraSet]) -> LoraSet? {
        if sets.count <= 1 { return sets.first }
        var byLayer: [String: [Patch]] = [:]
        for s in sets { for (k, p) in s.patches { byLayer[k, default: []].append(p) } }
        let patches = byLayer.mapValues { list in
            list.count == 1 ? list[0]
                : Patch(downT: concatenated(list.map(\.downT), axis: 1), upT: concatenated(list.map(\.upT), axis: 0))
        }
        return LoraSet(patches: patches, matched: sets.map(\.matched).reduce(0, +), unused: sets.flatMap(\.unused))
    }

    /// Up/down tensor names, in the order ComfyUI tries them.
    static let forms: [(up: String, down: String)] = [
        (".lora_up.weight", ".lora_down.weight"),
        ("_lora.up.weight", "_lora.down.weight"),
        (".lora_B.weight", ".lora_A.weight"),
        (".lora.up.weight", ".lora.down.weight"),
        (".lora_B", ".lora_A"),
        (".lora_linear_layer.up.weight", ".lora_linear_layer.down.weight"),
        (".lora_B.default.weight", ".lora_A.default.weight"),
    ]

    /// Reads a LoRA file for a model whose linear layers are `linears`.
    public static func load(_ url: URL, strength: Float, arch: ImageModelArch,
                            linears: [String: LinearShape], dtype: DType) throws -> LoraSet {
        try load(tensors: try loadArrays(url: url), strength: strength, arch: arch, linears: linears, dtype: dtype)
    }

    public static func load(tensors t: [String: MLXArray], strength: Float, arch: ImageModelArch,
                            linears: [String: LinearShape], dtype: DType) throws -> LoraSet {
        let map = LoraKeys.map(arch: arch, linears: linears)
        var used = Set<String>()
        var parts: [String: [(down: MLXArray, up: MLXArray)]] = [:]
        var matched = 0
        for (key, target) in map.sorted(by: { $0.key < $1.key }) {
            guard let form = forms.first(where: { t[key + $0.up] != nil && t[key + $0.down] != nil }),
                  let shape = linears[target.name] else { continue }
            var up = t[key + form.up]!.asType(.float32)
            var down = t[key + form.down]!.asType(.float32)
            used.insert(key + form.up); used.insert(key + form.down)
            if t[key + ".lora_mid.weight"] != nil || t[key + ".dora_scale"] != nil { continue }   // LoCon/DoRA
            up = up.reshaped([up.dim(0), -1]); down = down.reshaped([down.dim(0), -1])
            let rows = target.size ?? shape.outFeatures
            guard up.dim(0) == rows, down.dim(1) == shape.inFeatures, up.dim(1) == down.dim(0),
                  target.offset + rows <= shape.outFeatures else { continue }
            var scale = strength
            if let a = t[key + ".alpha"] {
                used.insert(key + ".alpha")
                scale *= a.asType(.float32).item(Float.self) / Float(down.dim(0))
            }
            up = up * scale
            if rows != shape.outFeatures {   // a slice of a fused layer (q of qkv): zero the other rows
                let r = up.dim(1)
                up = concatenated([MLXArray.zeros([target.offset, r]), up,
                                   MLXArray.zeros([shape.outFeatures - target.offset - rows, r])], axis: 0)
            }
            parts[target.name, default: []].append((down, up))
            matched += 1
        }
        guard matched > 0 else {
            throw NodeError("This LoRA doesn't fit \(arch.rawValue): none of its layers match the model.")
        }
        var patches: [String: Patch] = [:]
        for (name, list) in parts {
            let downT = concatenated(list.map(\.down), axis: 0).T.asType(dtype)
            let upT = concatenated(list.map(\.up), axis: 1).T.asType(dtype)
            eval(downT, upT)
            patches[name] = Patch(downT: downT, upT: upT)
        }
        let unused = t.keys.filter { !used.contains($0) }.sorted()
        return LoraSet(patches: patches, matched: matched, unused: unused)
    }
}

/// Where a LoRA key points: a linear layer, or `size` rows of it from `offset` (one of q/k/v in a
/// fused qkv layer).
public struct LoraTarget: Equatable, Sendable {
    public let name: String
    public let offset: Int
    public let size: Int?
    public init(_ name: String, offset: Int = 0, size: Int? = nil) {
        self.name = name; self.offset = offset; self.size = size
    }
}

/// ComfyUI's LoRA key map (comfy/lora.py model_lora_keys_unet, comfy/utils.py *_to_diffusers),
/// for the linear layers of the three models.
public enum LoraKeys {
    static func underscored(_ s: String) -> String { s.replacingOccurrences(of: ".", with: "_") }

    public static func map(arch: ImageModelArch, linears: [String: LinearShape]) -> [String: LoraTarget] {
        var m: [String: LoraTarget] = [:]
        for k in linears.keys {   // the generic names every model gets
            m["lora_unet_" + underscored(k)] = LoraTarget(k)
            m["diffusion_model." + k] = LoraTarget(k)
        }
        switch arch {
        case .zImage: zImage(&m, linears)
        case .mossImage: moss(&m, linears)
        case .flux2: flux(&m, linears)
        }
        return m
    }

    /// Splits "layers.3.attention.qkv" into ("layers.3", "attention.qkv") for the block prefixes given.
    static func block(_ k: String, _ prefixes: [String]) -> (String, String)? {
        let parts = k.split(separator: ".", maxSplits: 2).map(String.init)
        guard parts.count == 3, prefixes.contains(parts[0]), Int(parts[1]) != nil else { return nil }
        return (parts[0] + "." + parts[1], parts[2])
    }

    static func zImage(_ m: inout [String: LoraTarget], _ linears: [String: LinearShape]) {
        let hidden = linears["x_embedder"]?.outFeatures ?? 0
        var d: [String: LoraTarget] = [:]   // diffusers name → target
        for k in linears.keys {
            guard let (p, rest) = block(k, ["layers", "context_refiner", "noise_refiner"]) else { continue }
            switch rest {
            case "attention.qkv":
                for (i, n) in ["to_q", "to_k", "to_v"].enumerated() {
                    d["\(p).attention.\(n)"] = LoraTarget(k, offset: i * hidden, size: hidden)
                }
            case "attention.out": d["\(p).attention.to_out.0"] = LoraTarget(k)
            case "feed_forward.w1", "feed_forward.w2", "feed_forward.w3", "adaLN_modulation.0": d[k] = LoraTarget(k)
            default: break
            }
        }
        let basic = ["final_layer.linear": "all_final_layer.2-1.linear",
                     "final_layer.adaLN_modulation.1": "all_final_layer.2-1.adaLN_modulation.1",
                     "x_embedder": "all_x_embedder.2-1", "cap_embedder.1": "cap_embedder.1",
                     "t_embedder.mlp.0": "t_embedder.mlp.0", "t_embedder.mlp.2": "t_embedder.mlp.2"]
        for (c, diffusers) in basic where linears[c] != nil { d[diffusers] = LoraTarget(c) }
        for (k, t) in d {
            m["diffusion_model." + k] = t
            m["transformer." + k] = t
            m["lycoris_" + underscored(k)] = t
            m[k] = t
        }
    }

    static func moss(_ m: inout [String: LoraTarget], _ linears: [String: LinearShape]) {
        for (k, shape) in linears {
            m[k] = LoraTarget(k)   // bare module paths
            guard k.hasSuffix(".proj.qkv") else { continue }
            let base = String(k.dropLast(".qkv".count)), third = shape.outFeatures / 3
            for (i, n) in ["q", "k", "v"].enumerated() {
                let key = base + "." + n, t = LoraTarget(k, offset: i * third, size: third)
                m["diffusion_model." + key] = t
                m[key] = t
                m["lora_unet_" + underscored(key)] = t
            }
        }
    }

    static func flux(_ m: inout [String: LoraTarget], _ linears: [String: LinearShape]) {
        let h = linears["img_in"]?.outFeatures ?? 0
        var d: [String: LoraTarget] = [:]
        for k in linears.keys {
            if let (p, rest) = block(k, ["double_blocks"]) {
                let to = "transformer_blocks." + p.split(separator: ".")[1]
                switch rest {
                case "img_attn.qkv":
                    for (i, n) in ["to_q", "to_k", "to_v"].enumerated() { d["\(to).attn.\(n)"] = LoraTarget(k, offset: i * h, size: h) }
                case "txt_attn.qkv":
                    for (i, n) in ["add_q_proj", "add_k_proj", "add_v_proj"].enumerated() {
                        d["\(to).attn.\(n)"] = LoraTarget(k, offset: i * h, size: h)
                    }
                case "img_attn.proj": d["\(to).attn.to_out.0"] = LoraTarget(k)
                case "txt_attn.proj": d["\(to).attn.to_add_out"] = LoraTarget(k)
                case "img_mod.lin": d["\(to).norm1.linear"] = LoraTarget(k)
                case "txt_mod.lin": d["\(to).norm1_context.linear"] = LoraTarget(k)
                case "img_mlp.0": d["\(to).ff.net.0.proj"] = LoraTarget(k); d["\(to).ff.linear_in"] = LoraTarget(k)
                case "img_mlp.2": d["\(to).ff.net.2"] = LoraTarget(k); d["\(to).ff.linear_out"] = LoraTarget(k)
                case "txt_mlp.0": d["\(to).ff_context.net.0.proj"] = LoraTarget(k); d["\(to).ff_context.linear_in"] = LoraTarget(k)
                case "txt_mlp.2": d["\(to).ff_context.net.2"] = LoraTarget(k); d["\(to).ff_context.linear_out"] = LoraTarget(k)
                default: break
                }
            } else if let (p, rest) = block(k, ["single_blocks"]) {
                let to = "single_transformer_blocks." + p.split(separator: ".")[1]
                switch rest {
                case "linear1":
                    for (i, n) in ["to_q", "to_k", "to_v"].enumerated() { d["\(to).attn.\(n)"] = LoraTarget(k, offset: i * h, size: h) }
                    d["\(to).proj_mlp"] = LoraTarget(k, offset: 3 * h, size: 4 * h)
                    d["\(to).attn.to_qkv_mlp_proj"] = LoraTarget(k)
                    m["diffusion_model.\(k)_qkv"] = LoraTarget(k, offset: 0, size: 3 * h)
                case "linear2": d["\(to).proj_out"] = LoraTarget(k); d["\(to).attn.to_out"] = LoraTarget(k)
                case "modulation.lin": d["\(to).norm.linear"] = LoraTarget(k)
                default: break
                }
            }
        }
        let basic = ["final_layer.linear": "proj_out", "img_in": "x_embedder",
                     "time_in.in_layer": "time_text_embed.timestep_embedder.linear_1",
                     "time_in.out_layer": "time_text_embed.timestep_embedder.linear_2",
                     "txt_in": "context_embedder",
                     "vector_in.in_layer": "time_text_embed.text_embedder.linear_1",
                     "vector_in.out_layer": "time_text_embed.text_embedder.linear_2",
                     "guidance_in.in_layer": "time_text_embed.guidance_embedder.linear_1",
                     "guidance_in.out_layer": "time_text_embed.guidance_embedder.linear_2"]
        for (c, diffusers) in basic where linears[c] != nil { d[diffusers] = LoraTarget(c) }
        for (k, t) in d {
            m["transformer." + k] = t
            m["lycoris_" + underscored(k)] = t
            m["lora_transformer_" + underscored(k)] = t
            m[k] = t
        }
        for k in linears.keys { m["base_model.model." + k] = LoraTarget(k) }   // PEFT on the BFL modules
    }
}
