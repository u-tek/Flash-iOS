/*
 * ModelFit.swift — will a model run on this phone, and about how fast?
 *
 * The method follows llmfit (github.com/AlexsJones/llmfit, MIT): decoding is
 * memory-bandwidth bound, so tokens/s ≈ bandwidth × efficiency ÷ bytes read per
 * token, and a model fits when its weights, KV cache and runtime overhead fit in
 * the memory this app may use. Everything here works from what one Hugging Face
 * search already returns (name, tags, parameter count) or a repo's file sizes,
 * so nothing is downloaded to judge a model. Speeds measured on the phone
 * replace the estimate for that model and calibrate the others.
 */

import Foundation

public enum ModelRuntime: String, Codable, Sendable, CaseIterable {
    case flashMoE, mlx, gguf
    /// Qwen4 35B on the GPU and the Neural Engine together (ForgeEngine).
    case forge

    public var label: String {
        switch self {
        case .flashMoE: return "Flash-MoE"
        case .mlx: return "MLX"
        case .gguf: return "GGUF"
        case .forge: return "Core AI"
        }
    }
}

/// What the phone offers. The app fills it in (DeviceProfile).
public struct DeviceSpec: Codable, Sendable, Equatable {
    public var name: String
    public var chip: String?
    public var ramBytes: UInt64
    /// What this app may use before iOS stops it (the memory limit with the app's entitlements).
    public var appMemoryLimitBytes: UInt64
    /// What a GGUF may take with its chat, when that's more: its file is read in place, which
    /// takes the phone's memory and hardly any of the app's.
    public var inPlaceLimitBytes: UInt64?
    /// Memory bandwidth used for the speed estimate, GB/s.
    public var bandwidthGBps: Double
    public var freeDiskBytes: UInt64
    /// Storage read speed for Flash-MoE's expert streaming, GB/s.
    public var ssdGBps: Double

    public init(name: String, chip: String? = nil, ramBytes: UInt64, appMemoryLimitBytes: UInt64,
                bandwidthGBps: Double, freeDiskBytes: UInt64, ssdGBps: Double = 2.0, inPlaceLimitBytes: UInt64? = nil) {
        self.name = name; self.chip = chip; self.ramBytes = ramBytes
        self.appMemoryLimitBytes = appMemoryLimitBytes; self.bandwidthGBps = bandwidthGBps
        self.freeDiskBytes = freeDiskBytes; self.ssdGBps = ssdGBps; self.inPlaceLimitBytes = inPlaceLimitBytes
    }

    /// The most a model may need: this share of the app's limit, or what a GGUF may take.
    func most(_ runtime: ModelRuntime, share: Double) -> Double {
        max(Double(appMemoryLimitBytes) * share, runtime == .gguf ? Double(inPlaceLimitBytes ?? 0) : 0)
    }
}

/// Quality of a quantized download against the full model.
public enum QuantQuality: Int, Sendable, Comparable, CaseIterable {
    case heavyLoss, bigLoss, someLoss, good, nearFull, full

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .full: return "Full quality"
        case .nearFull: return "Near full quality"
        case .good: return "Good quality"
        case .someLoss: return "Some quality loss"
        case .bigLoss: return "Big quality loss"
        case .heavyLoss: return "Heavy quality loss"
        }
    }
}

/// What is known about a model, from its name, tags and files.
public struct ModelSpec: Sendable, Equatable {
    public var runtime: ModelRuntime
    public var totalParams: Double?
    /// Parameters used per token (mixture-of-experts models); nil for dense models.
    public var activeParams: Double?
    /// How often each token runs through the weights: looped models (Nanbeige) do it twice.
    public var passes: Double
    /// Size of the weights on disk.
    public var weightBytes: UInt64?
    /// Flash-MoE: the part kept in memory (everything but the experts).
    public var residentBytes: UInt64?
    /// GGUF: the part only looked up in the file, which iOS doesn't count as the app's memory
    /// (a word embedding of its own, kept apart from the output layer).
    public var lookedUpBytes: UInt64?
    public var bitsPerWeight: Double?
    public var contextTokens: Int
    /// The real attention layout, when the model's config.json was read.
    public var attention: AttentionLayout?

    public init(runtime: ModelRuntime, totalParams: Double? = nil, activeParams: Double? = nil,
                weightBytes: UInt64? = nil, residentBytes: UInt64? = nil, lookedUpBytes: UInt64? = nil, bitsPerWeight: Double? = nil,
                contextTokens: Int = 4096, attention: AttentionLayout? = nil, passes: Double = 1) {
        self.runtime = runtime; self.totalParams = totalParams; self.activeParams = activeParams
        self.weightBytes = weightBytes; self.residentBytes = residentBytes; self.lookedUpBytes = lookedUpBytes
        self.bitsPerWeight = bitsPerWeight; self.contextTokens = contextTokens; self.attention = attention
        self.passes = passes
    }
}

/// How much a model keeps per token of context, from its config.json. Models
/// with few KV heads, sliding-window layers or linear-attention layers keep far
/// less than their size suggests (Muse Glimmer 1.5 30B: ~0.13 GB at 4K, not ~1.8).
public struct AttentionLayout: Sendable, Equatable {
    /// Layers that keep every token.
    public var fullLayers: Int
    /// Sliding-window layers: keep only the last `window` tokens.
    public var windowLayers: Int
    public var window: Int
    public var kvHeads: Int
    public var headDim: Int
    /// Fixed state of linear-attention layers (Gated DeltaNet and similar).
    public var stateBytes: Double

    public init(fullLayers: Int, windowLayers: Int = 0, window: Int = 0, kvHeads: Int, headDim: Int, stateBytes: Double = 0) {
        self.fullLayers = fullLayers; self.windowLayers = windowLayers; self.window = window
        self.kvHeads = kvHeads; self.headDim = headDim; self.stateBytes = stateBytes
    }

    /// K and V at 16-bit for `context` tokens.
    public func kvBytes(context: Int) -> Double {
        let perToken = Double(2 * kvHeads * headDim * 2)
        return perToken * Double(fullLayers * context + windowLayers * min(context, window)) + stateBytes
    }

    /// Reads a Hugging Face config.json (the text part of a vision model's too).
    /// Nil when it doesn't say enough, or uses latent attention (DeepSeek MLA).
    public init?(config: JSONValue) {
        let c = config["text_config"]?["num_hidden_layers"] != nil ? config["text_config"]! : config
        guard let layers = c["num_hidden_layers"]?.intValue, layers > 0,
              let heads = c["num_attention_heads"]?.intValue, heads > 0,
              c["kv_lora_rank"] == nil else { return nil }
        let kv = c["num_key_value_heads"]?.intValue ?? heads
        guard let dim = c["head_dim"]?.intValue ?? c["hidden_size"]?.intValue.map({ $0 / heads }), dim > 0 else { return nil }
        let window = c["sliding_window"]?.intValue ?? 0
        var full = layers, windowed = 0, linear = 0
        if let types = c["layer_types"]?.arrayValue?.compactMap(\.stringValue), types.count == layers {
            windowed = window > 0 ? types.filter { $0.contains("sliding") || $0.contains("local") }.count : 0
            linear = types.filter { $0.contains("linear") || $0.contains("conv") }.count   // no KV cache of their own
            full = layers - windowed - linear
        }
        let linearHeads = c["linear_num_value_heads"]?.intValue ?? 32
        let linearState = Double(linearHeads * (c["linear_key_head_dim"]?.intValue ?? 128)
                                 * (c["linear_value_head_dim"]?.intValue ?? 128) * 4)
        self.init(fullLayers: full, windowLayers: windowed, window: window, kvHeads: kv, headDim: dim,
                  stateBytes: Double(linear) * linearState)
    }
}

public struct FitEstimate: Sendable, Equatable {
    public enum Verdict: String, Sendable, Equatable {
        case great, good, slow, tight, tooBig, noDisk, unknown
    }
    public var verdict: Verdict
    /// Memory the model needs while running.
    public var ramBytes: UInt64?
    public var tokensPerSecond: Double?
    /// The speed was measured on this phone, not estimated.
    public var measured: Bool

    public var runs: Bool { verdict == .great || verdict == .good || verdict == .slow || verdict == .tight }

    public var title: String {
        switch verdict {
        case .great: return "Runs well"
        case .good: return "Runs"
        case .slow: return "Slow"
        case .tight: return "Tight fit"
        case .tooBig: return "Too big"
        case .noDisk: return "Needs more storage"
        case .unknown: return "Size unknown"
        }
    }

    /// "Runs well · ~24 tok/s" (or "· 18 tok/s measured").
    public var label: String {
        guard runs, let t = tokensPerSecond else { return title }
        return "\(title) · \(measured ? "" : "~")\(ModelFit.formatSpeed(t)) tok/s"
    }
}

public enum ModelFit {
    /// Fraction of peak bandwidth the kernels sustain (llmfit's default).
    public static let efficiency = 0.55
    /// Runtime, scratch buffers and the app itself.
    public static let overheadBytes = 450_000_000.0
    /// Flash-MoE: share of a token's expert reads that miss the page cache.
    public static let flashMissRate = 0.2

    // MARK: Estimate

    public static func estimate(_ m: ModelSpec, on d: DeviceSpec, calibration: Double = 1,
                                measuredTPS: Double? = nil, checkDisk: Bool = true) -> FitEstimate {
        guard let need = ramNeeded(m) else {
            return FitEstimate(verdict: .unknown, ramBytes: nil, tokensPerSecond: nil, measured: false)
        }
        let ram = UInt64(need)
        if checkDisk, let w = weightBytes(m), w > Double(d.freeDiskBytes) {
            return FitEstimate(verdict: .noDisk, ramBytes: ram, tokensPerSecond: nil, measured: false)
        }
        let limit = Double(d.appMemoryLimitBytes)
        if need > d.most(m.runtime, share: 0.92) {
            return FitEstimate(verdict: .tooBig, ramBytes: ram, tokensPerSecond: nil, measured: false)
        }
        let speed = measuredTPS ?? tokensPerSecond(m, on: d).map { $0 * min(3, max(0.3, calibration)) }
        let verdict: FitEstimate.Verdict
        if need > limit * 0.75 { verdict = .tight }
        else if let s = speed { verdict = s >= 12 ? .great : s >= 4 ? .good : .slow }
        else { verdict = .good }
        return FitEstimate(verdict: verdict, ramBytes: ram, tokensPerSecond: speed, measured: measuredTPS != nil)
    }

    /// Bytes of weights: the real size when known, else parameters × bits.
    public static func weightBytes(_ m: ModelSpec) -> Double? {
        if let w = m.weightBytes, w > 0 { return Double(w) }
        guard let p = m.totalParams, let b = m.bitsPerWeight else { return nil }
        return p * b / 8 * 1.03
    }

    /// KV cache for the context, at 16-bit, from the model's size (layers and
    /// heads grow with it). Calibrated on Llama 3 8B (~0.5 GB at 4K) and 1B (~0.14 GB).
    public static func kvBytes(_ m: ModelSpec) -> Double {
        if m.runtime == .forge { return Double(m.contextTokens) * 22_528 }
        if let a = m.attention {
            let b = a.kvBytes(context: m.contextTokens)
            // Flash-MoE keeps it at 32-bit, once for the GPU and once for the CPU
            return m.runtime == .flashMoE ? a.stateBytes + (b - a.stateBytes) * 4 : b
        }
        let p = (m.activeParams ?? m.totalParams ?? 1e9) / 1e9
        return Double(m.contextTokens) * (20_000 + 14_000 * p)
    }

    public static func ramNeeded(_ m: ModelSpec) -> Double? {
        guard let w = weightBytes(m) else { return nil }
        switch m.runtime {
        case .flashMoE:
            // experts stream from storage; only the rest stays in memory
            let resident = m.residentBytes.map { Double($0) } ?? w * 0.1
            return resident + 300_000_000 + kvBytes(m) + overheadBytes
        case .forge:
            // as few experts as it runs with, and the rest of the model; it takes more when there's room
            return 740_000_000 + 1_600_000_000 + kvBytes(m) + overheadBytes
        case .mlx, .gguf:
            return max(0, w - Double(m.lookedUpBytes ?? 0)) + kvBytes(m) + overheadBytes
        }
    }

    /// Share of the weights read for each token.
    static func activeRatio(_ m: ModelSpec) -> Double {
        guard let a = m.activeParams, let t = m.totalParams, t > 0, a < t else { return 1 }
        // attention, router and shared experts are read on every token too
        return min(1, a / t * 1.25)
    }

    public static func tokensPerSecond(_ m: ModelSpec, on d: DeviceSpec) -> Double? {
        guard let w = weightBytes(m), w > 0, d.bandwidthGBps > 0 else { return nil }
        let bw = d.bandwidthGBps * 1e9 * efficiency
        switch m.runtime {
        case .flashMoE:
            let resident = m.residentBytes.map { Double($0) } ?? w * 0.1
            let experts = max(0, w - resident) * activeRatio(m) * 0.4
            let seconds = resident * 0.7 / bw + experts * flashMissRate / (max(0.2, d.ssdGBps) * 1e9)
            return seconds > 0 ? 1 / seconds : nil
        case .mlx, .gguf, .forge:
            // a table that is only looked up isn't read through for each token
            return bw / (max(1, w - Double(m.lookedUpBytes ?? 0)) * activeRatio(m) * m.passes)
        }
    }

    // MARK: a computer

    /// A computer's bandwidth, from how fast it writes with a GGUF whose file name says its size.
    public static func bandwidth(of file: String, writing t: Double) -> Double? {
        let named = params(fromName: file)
        let m = ModelSpec(runtime: .gguf, totalParams: named.total, activeParams: named.active, bitsPerWeight: bits(name: file) ?? 4.85)
        guard t > 0, let w = weightBytes(m), w > 0 else { return nil }
        return t * w * activeRatio(m) / efficiency / 1e9
    }

    /// About how fast a model would write there, as a GGUF.
    public static func speed(_ m: ModelSpec, at bandwidthGBps: Double) -> Double? {
        var there = m
        if m.runtime == .flashMoE || m.runtime == .forge {   // their files hold more than a GGUF would
            guard m.totalParams != nil else { return nil }
            there.weightBytes = nil; there.residentBytes = nil; there.lookedUpBytes = nil; there.bitsPerWeight = 4.85
        }
        there.runtime = .gguf
        return tokensPerSecond(there, on: DeviceSpec(name: "", ramBytes: .max, appMemoryLimitBytes: .max, bandwidthGBps: bandwidthGBps, freeDiskBytes: .max))
    }

    public static func formatSpeed(_ t: Double) -> String {
        t >= 10 ? String(Int(t.rounded())) : String(format: "%.1f", t)
    }

    // MARK: Reading Hugging Face metadata

    /// Parameter counts from a model name: "Qwen3-30B-A3B" → (30e9, 3e9),
    /// "Llama-3.2-1B-Instruct" → (1e9, nil), "gemma-3-270m-it" → (2.7e8, nil),
    /// "Mixtral-8x7B" → (~45e9, ~13e9).
    public static func params(fromName raw: String) -> (total: Double?, active: Double?) {
        let name = raw.split(separator: "/").last.map(String.init) ?? raw
        func groups(_ pattern: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) else { return nil }
            return (1..<m.numberOfRanges).map { i in
                Range(m.range(at: i), in: name).map { String(name[$0]) } ?? ""
            }
        }
        let num = "(\\d+(?:\\.\\d+)?)"
        if let g = groups("(?<![a-z0-9.])\(num)b[-_]a\(num)b(?![a-z])"),
           let t = Double(g[0]), let a = Double(g[1]) {
            return (t * 1e9, a * 1e9)
        }
        if let g = groups("(?<![a-z0-9.])(\\d+)x\(num)b(?![a-z])"),
           let n = Double(g[0]), let s = Double(g[1]) {
            return (n * s * 0.8 * 1e9, s * 1.85 * 1e9)
        }
        if let g = groups("(?<![a-z0-9.])\(num)([bm])(?![a-z])"), let v = Double(g[0]) {
            return (v * (g[1].lowercased() == "m" ? 1e6 : 1e9), nil)
        }
        return (nil, nil)
    }

    /// Bits per weight, scales included, from tags ("4-bit") or the name.
    public static func bits(name: String, tags: [String] = []) -> Double? {
        let t = Set(tags.map { $0.lowercased() })
        for (tag, b) in [("2-bit", 2.5), ("3-bit", 3.5), ("4-bit", 4.5), ("5-bit", 5.5), ("6-bit", 6.5), ("8-bit", 8.5)]
            where t.contains(tag) { return b }
        if let q = ggufQuant(name), let b = ggufBits[q.replacingOccurrences(of: "UD-", with: "")] { return b }
        let n = name.lowercased()
        if n.contains("mxfp4") { return 4.25 }
        for (k, b) in [("2bit", 2.5), ("3bit", 3.5), ("4bit", 4.5), ("5bit", 5.5), ("6bit", 6.5), ("8bit", 8.5),
                       ("bf16", 16), ("fp16", 16), ("f16", 16), ("fp32", 32)] where n.contains(k) {
            return b
        }
        return nil
    }

    /// How much a download loses against the full model, from its bits per weight.
    /// Cut-offs follow measured agreement with the full model's top token
    /// (Muse Glimmer 1.5 30B: Q8_0 99%, Q4_K_M 95%, IQ3_XXS 90%, IQ2_M and Q2_K 87%,
    /// IQ2_XXS 76%). Models under 3B lose more at the same bits, so they rank one step lower.
    public static func quality(_ m: ModelSpec) -> QuantQuality? {
        guard let b = m.bitsPerWeight else { return nil }
        var q: QuantQuality = b >= 7.5 ? .full : b >= 5.4 ? .nearFull : b >= 4.2 ? .good
            : b >= 3.05 ? .someLoss : b >= 2.6 ? .bigLoss : .heavyLoss
        if let p = m.totalParams, p < 3e9, q < .nearFull, q > .heavyLoss, let lower = QuantQuality(rawValue: q.rawValue - 1) {
            q = lower
        }
        return q
    }

    /// Approximate bits per weight of llama.cpp's quant types.
    public static let ggufBits: [String: Double] = [
        "F32": 32, "F16": 16, "BF16": 16, "Q8_0": 8.5, "Q6_K": 6.6, "Q5_K_M": 5.7, "Q5_K_S": 5.5, "Q5_0": 5.5,
        "Q5_1": 6, "Q4_K_M": 4.85, "Q4_K_S": 4.6, "Q4_K_L": 5, "Q4_K_XL": 5, "Q4_0": 4.5, "Q4_1": 5,
        "IQ4_XS": 4.3, "IQ4_NL": 4.5, "Q3_K_L": 4.3, "Q3_K_M": 3.9, "Q3_K_S": 3.5, "Q3_K_XL": 4.1,
        "IQ3_M": 3.7, "IQ3_S": 3.5, "IQ3_XS": 3.3, "IQ3_XXS": 3.1, "Q2_K": 3.0, "Q2_K_L": 3.2, "Q2_K_XL": 3.2,
        "IQ2_M": 2.7, "IQ2_S": 2.5, "IQ2_XS": 2.3, "IQ2_XXS": 2.1, "IQ1_M": 1.8, "IQ1_S": 1.6,
        "TQ1_0": 1.7, "Q1_0": 1.13, "TQ2_0": 2.1, "MXFP4": 4.25,
    ]

    /// Whether llama.cpp can run this GGUF as a model of its own: not a draft model that only
    /// speeds up another one, nor PrismML's packed types, which need their own build.
    public static func runsAlone(gguf fileName: String) -> Bool {
        let n = ((fileName as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
        if n.hasPrefix("mtp-") || n.hasPrefix("draft") { return false }
        return n.range(of: "(^|[-_.])(dflash|dspark|eagle)\\d*([-_.]|$)|(^|[-_.])ptq\\d_\\d|(^|[-_.])pq\\d_\\d", options: .regularExpression) == nil
    }

    /// The quant type in a GGUF file name: "Qwen3-8B-Q4_K_M.gguf" → "Q4_K_M".
    public static func ggufQuant(_ fileName: String) -> String? {
        let pattern = "(?<![A-Za-z0-9])((?:UD-)?(?:IQ\\d_[A-Z]+|Q\\d_K_[A-Z]+|Q\\d_K|Q\\d_\\d|TQ\\d_\\d|MXFP4|BF16|F16|F32))(?![A-Za-z0-9])"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let matches = re.matches(in: fileName, range: NSRange(fileName.startIndex..., in: fileName))
        guard let last = matches.last, let r = Range(last.range(at: 1), in: fileName) else { return nil }
        return fileName[r].uppercased()
    }

    /// The runtime that would run a Hugging Face repo, from its tags and name.
    public static func runtime(repo: String, tags: [String], library: String?) -> ModelRuntime? {
        let t = Set(tags.map { $0.lowercased() })
        if repo.lowercased().contains("flashmoe") || repo.lowercased().contains("flash-moe") { return .flashMoE }
        if repo.lowercased().contains("coreai") { return nil }   // made for one app's engine; ours comes with the app
        if t.contains("gguf") || library == "gguf" { return .gguf }
        if t.contains("mlx") || library == "mlx" { return .mlx }
        // plain safetensors of a supported architecture also load in MLX (at full size)
        if t.contains("safetensors") && (library == "transformers" || library == nil) { return .mlx }
        return nil
    }

    /// config.json model_type values the MLX engine (mlx-swift-lm 3.33) can load.
    public static let mlxTextTypes: Set<String> = [
        "mistral", "mixtral", "llama", "phi", "phi3", "phimoe", "gemma", "gemma2", "gemma3", "gemma3_text", "gemma3n",
        "gemma4", "gemma4_unified", "gemma4_text", "qwen2", "qwen3", "qwen3_moe", "qwen3_next", "qwen3_5",
        "qwen3_5_moe", "qwen3_5_text", "qwen3_8", "qwen3_8_moe", "qwen3_8_text", "prism_hadamard_qwen35",
        "nanbeige", "minicpm", "starcoder2", "cohere", "openelm", "internlm2", "deepseek_v2", "deepseek_v3",
        "granite", "helium", "granitemoehybrid", "mimo", "mimo_v2_flash", "minimax", "glm4", "glm4_moe",
        "glm4_moe_lite", "acereason", "falcon_h1", "bitnet", "smollm3", "ernie4_5", "lfm2", "lfm3", "baichuan_m1",
        "exaone4", "gpt_oss", "lille-130m", "olmoe", "olmo2", "olmo3", "mellum", "bailing_moe", "lfm2_moe",
        "nanochat", "nemotron_h", "nemotron_h_puzzle", "afmoe", "jamba", "mamba2", "mistral3", "apertus",
        "hunyuan_v1_dense",
    ]
    public static let mlxVisionTypes: Set<String> = [
        "paligemma", "qwen2_vl", "qwen2_5_vl", "qwen3_vl", "qwen3_vl_moe", "qwen3_5", "qwen3_5_moe", "qwen3_8",
        "qwen3_8_moe", "idefics3", "gemma3", "gemma4", "gemma4_unified", "smolvlm", "fastvlm", "llava_qwen2",
        "pixtral", "mistral3", "lfm2_vl", "lfm2-vl", "glm_ocr",
    ]
}
