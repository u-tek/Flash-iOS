// Weights: safetensors files loaded lazily (bytes are read when first used),
// plain or MLX-quantized linear layers, and conv layers in PyTorch layout.
import Foundation
import MLX

public enum EngineError: LocalizedError {
    case missingFile(String)
    case missingTensor(String)
    case badModel(String)
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .missingFile(let f): return "Model file not found: \(f)"
        case .missingTensor(let t): return "This model file is missing \(t). Is it the right model?"
        case .badModel(let m): return m
        case .unsupported(let m): return m
        }
    }
}

/// MLX affine quantization: `bits` per weight, one scale and bias per `groupSize` weights.
public struct QuantSpec: Sendable, Hashable, Codable {
    public var groupSize: Int
    public var bits: Int
    public init(groupSize: Int = 64, bits: Int = 4) {
        self.groupSize = groupSize
        self.bits = bits
    }
}

/// Tensors by name from one or more safetensors files.
public final class WeightStore {
    public private(set) var tensors: [String: MLXArray] = [:]
    public private(set) var metadata: [String: String] = [:]
    /// Floating-point tensors are cast to this on access.
    public let dtype: DType
    /// Quantization of packed linear weights, when the file doesn't say per layer.
    public var quant: QuantSpec?
    /// Per-layer quantization (mlx-lm `config.json` overrides), by layer path.
    public var quantOverrides: [String: QuantSpec] = [:]
    /// Every linear layer handed out so far, by `QLinear.name`: what a LoRA can attach to.
    public private(set) var linears: [String: LinearShape] = [:]

    public init(files: [URL], dtype: DType) throws {
        self.dtype = dtype
        for file in files {
            guard FileManager.default.fileExists(atPath: file.path) else {
                throw EngineError.missingFile(file.lastPathComponent)
            }
            let (arrays, meta) = try loadArraysAndMetadata(url: file)
            tensors.merge(arrays) { _, new in new }
            metadata.merge(meta) { _, new in new }
        }
        if let b = metadata["quantization_bits"].flatMap(Int.init),
           let g = metadata["quantization_group_size"].flatMap(Int.init) {
            quant = QuantSpec(groupSize: g, bits: b)
        }
    }

    /// The safetensors files of a model folder (`model.safetensors` or shards).
    public static func safetensorsFiles(in folder: URL) throws -> [URL] {
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasSuffix(".safetensors") }.sorted()
        guard !names.isEmpty else { throw EngineError.missingFile("\(folder.lastPathComponent)/*.safetensors") }
        return names.map { folder.appendingPathComponent($0) }
    }

    /// Reads quantization from an mlx-lm `config.json`: `{"quantization": {"group_size": 64,
    /// "bits": 4, "<layer path>": {"group_size": .., "bits": ..}}}`. Paths may carry a prefix
    /// the store doesn't (`language_model.`); they are matched by suffix too.
    public func applyMLXConfig(_ config: [String: Any]) {
        guard let q = (config["quantization"] ?? config["quantization_config"]) as? [String: Any] else { return }
        if let g = q["group_size"] as? Int, let b = q["bits"] as? Int {
            quant = QuantSpec(groupSize: g, bits: b)
        }
        for (key, value) in q {
            if let d = value as? [String: Any], let g = d["group_size"] as? Int, let b = d["bits"] as? Int {
                quantOverrides[key] = QuantSpec(groupSize: g, bits: b)
            }
        }
    }

    public func has(_ key: String) -> Bool { tensors[key] != nil }

    /// As stored (no cast).
    public func raw(_ key: String) throws -> MLXArray {
        guard let a = tensors[key] else { throw EngineError.missingTensor(key) }
        return a
    }

    /// Floating-point tensors cast to the compute dtype.
    public func tensor(_ key: String) throws -> MLXArray {
        let a = try raw(key)
        return a.dtype.isFloatingPoint && a.dtype != dtype ? a.asType(dtype) : a
    }

    public func optional(_ key: String) -> MLXArray? { try? tensor(key) }

    /// Number of numbered blocks under `prefix` ("layers." → layers.0, layers.1, …).
    public func count(_ prefix: String) -> Int {
        var n = 0
        while tensors.keys.contains(where: { $0.hasPrefix("\(prefix)\(n).") }) { n += 1 }
        return n
    }

    /// Whether any key starts with `prefix`.
    public func hasPrefix(_ prefix: String) -> Bool { tensors.keys.contains { $0.hasPrefix(prefix) } }

    /// Drops tensors (e.g. layers a text encoder never runs) so they're never read.
    public func remove(prefix: String) {
        for k in tensors.keys where k.hasPrefix(prefix) { tensors[k] = nil }
    }

    func quantSpec(for prefix: String, weight: MLXArray, scales: MLXArray) -> QuantSpec {
        let path = prefix.hasSuffix(".") ? String(prefix.dropLast()) : prefix
        if let q = quantOverrides[path] { return q }
        if let q = quantOverrides.first(where: { path.hasSuffix($0.key) || $0.key.hasSuffix(path) })?.value { return q }
        if let q = quant { return q }
        // infer: in = groups·groupSize and packed columns = in·bits/32
        let packed = weight.dim(-1), groups = scales.dim(-1)
        for gs in [64, 32, 128] {
            let inFeatures = groups * gs
            if (packed * 32) % inFeatures == 0 {
                let bits = packed * 32 / inFeatures
                if [2, 3, 4, 5, 6, 8].contains(bits) { return QuantSpec(groupSize: gs, bits: bits) }
            }
        }
        return QuantSpec()
    }

    /// `prefix.weight` (+ `.bias`), quantized when `prefix.scales` exists.
    public func linear(_ prefix: String) throws -> QLinear {
        let p = prefix.hasSuffix(".") ? prefix : prefix + "."
        let bias = optional(p + "bias")
        var l: QLinear
        if let scales = tensors[p + "scales"] {
            let w = try raw(p + "weight")
            let spec = quantSpec(for: p, weight: w, scales: scales)
            let s = scales.asType(dtype)
            let b = tensors[p + "biases"]?.asType(dtype)
            l = QLinear(weight: w, bias: bias, scales: s, biases: b, groupSize: spec.groupSize, bits: spec.bits)
        } else {
            l = QLinear(weight: try tensor(p + "weight"), bias: bias, scales: nil, biases: nil, groupSize: 0, bits: 0)
        }
        var name = String(p.dropLast())
        for strip in ["model.diffusion_model.", "diffusion_model."] where name.hasPrefix(strip) {
            name = String(name.dropFirst(strip.count)); break
        }
        l.name = name
        linears[name] = LinearShape(outFeatures: l.outFeatures, inFeatures: l.inFeatures)
        return l
    }

    /// Embedding table (rows by token id), dequantized per looked-up row when quantized.
    public func embedding(_ prefix: String) throws -> QEmbedding {
        QEmbedding(table: try linear(prefix), dtype: dtype)
    }

    /// Conv2d from PyTorch layout [out, in, kH, kW] (as ComfyUI's files store it).
    public func conv(_ prefix: String, stride: Int = 1, padding: Int? = nil) throws -> Conv2D {
        let p = prefix.hasSuffix(".") ? prefix : prefix + "."
        let w = try tensor(p + "weight")
        guard w.ndim == 4 else { throw EngineError.badModel("\(p)weight is not a conv weight") }
        let k = w.dim(2)
        return Conv2D(weight: w.transposed(0, 2, 3, 1), bias: optional(p + "bias"),
                      stride: stride, padding: padding ?? k / 2)
    }
}

/// y = x·Wᵀ + b, with W plain or MLX-quantized.
public struct LinearShape: Sendable, Hashable {
    public let outFeatures: Int
    public let inFeatures: Int
}

public struct QLinear {
    public let weight: MLXArray
    public let bias: MLXArray?
    public let scales: MLXArray?
    public let biases: MLXArray?
    public let groupSize: Int
    public let bits: Int
    /// The layer's path in the model file (no `diffusion_model.` prefix): where LoRAs attach.
    public var name = ""

    public var isQuantized: Bool { scales != nil }
    public var outFeatures: Int { weight.dim(0) }
    public var inFeatures: Int { isQuantized ? weight.dim(1) * 32 / bits : weight.dim(1) }
    public var arrays: [MLXArray] { [weight] + [bias, scales, biases].compactMap { $0 } }

    public func callAsFunction(_ x: MLXArray) -> MLXArray {
        let y = base(x)
        if let lora = LoraSet.active, let d = lora.delta(name, x) { return y + d }
        return y
    }

    private func base(_ x: MLXArray) -> MLXArray {
        if let scales {
            let y = quantizedMM(x, weight, scales: scales, biases: biases, transpose: true,
                                groupSize: groupSize, bits: bits)
            return bias.map { y + $0 } ?? y
        }
        if let bias { return addMM(bias, x, weight.T) }
        return matmul(x, weight.T)
    }

    /// The plain weight matrix [out, in].
    public func dense(_ dtype: DType) -> MLXArray {
        guard let scales else { return weight }
        return dequantized(weight, scales: scales, biases: biases, groupSize: groupSize, bits: bits).asType(dtype)
    }
}

public struct QEmbedding {
    let table: QLinear
    let dtype: DType

    public func callAsFunction(_ ids: MLXArray) -> MLXArray {
        if let scales = table.scales {
            let rows = dequantized(table.weight[ids], scales: scales[ids], biases: table.biases?[ids],
                                   groupSize: table.groupSize, bits: table.bits)
            return rows.asType(dtype)
        }
        return table.weight[ids]
    }
}

/// 2-D convolution on NHWC tensors (weight [out, kH, kW, in]).
public struct Conv2D {
    public let weight: MLXArray
    public let bias: MLXArray?
    public let stride: Int
    public let padding: Int

    public func callAsFunction(_ x: MLXArray) -> MLXArray {
        let y = conv2d(x, weight, stride: .init(stride), padding: .init(padding))
        return bias.map { y + $0 } ?? y
    }
}
