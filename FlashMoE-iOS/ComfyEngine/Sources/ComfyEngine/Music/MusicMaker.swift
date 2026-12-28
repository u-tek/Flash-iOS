// A song from a description: plan, music tokens, sound, 30 seconds at a time. One model is in
// memory at a time where it can be, and the parts of the song are handed over as they're ready.
import Foundation
import MLX
import NaturalLanguage

public enum MusicMaker {
    public struct Order: Sendable {
        public var style: String
        /// with [verse] and [chorus]; empty: nobody sings
        public var lyrics: String
        public var seconds: Double
        public var seed: UInt64
        public var steps = 15

        public init(style: String, lyrics: String = "", seconds: Double, seed: UInt64) {
            self.style = style; self.lyrics = lyrics; self.seconds = seconds; self.seed = seed
        }
    }

    public enum Stage: Sendable { case planning, composing, sound }

    public struct Song: Sendable {
        /// left, right, left, … at 48 kHz
        public var sound: [Float]
        public var bpm: String?
        public var key: String?
        public var caption: String?
        public var seconds: Double { Double(sound.count / 2) / Double(MusicText.sampleRate) }
    }

    /// `progress` gives how far a stage is, 0 to 1; `part` each stretch of sound as it's final.
    /// Both can throw to stop. Call it off the main thread.
    public static func make(_ order: Order, from folder: URL, dtype: DType = .bfloat16, progress: (Stage, Double) throws -> Void, part: ([Float]) throws -> Void = { _ in }) async throws -> Song {
        EngineHooks.inUse = true
        EngineModels.shared.unloadAll()
        Memory.cacheLimit = 256 << 20
        defer { Memory.clearCache() }

        let seconds = min(MusicText.longest, max(4, order.seconds.rounded()))
        let limit = Int(seconds) * MusicText.tokensPerSecond
        try progress(.planning, 0)
        let (codes, plan) = try await compose(order, seconds: seconds, limit: limit, folder: folder.appendingPathComponent("lm"), dtype: dtype, progress: progress)
        Memory.clearCache()
        guard codes.count > 1 else { throw EngineError.unsupported("No music came out of that. Try describing it differently.") }

        let sung = MusicText.isInstrumental(order.lyrics) ? "[Instrumental]" : order.lyrics
        let condition = MusicText.Condition(caption: plan.value("caption") ?? order.style, lyrics: sung, seconds: seconds, bpm: plan.value("bpm"),
                                            meter: plan.value("timesignature"), key: plan.value("keyscale"),
                                            language: MusicText.language(planned: plan.value("language"), lyrics: sung) { NLLanguageRecognizer.dominantLanguage(for: $0).map { String($0.rawValue.prefix(2)) } })
        try progress(.sound, 0)
        let dit = folder.appendingPathComponent("dit")
        let (caption, words) = try await readings(condition, dit: dit, dtype: dtype)
        Memory.clearCache()

        let config = try musicConfig(dit.appendingPathComponent("config.json"))
        let sound = try MusicSound(file: MusicFiles.part("sound", in: dit), config: (config["tower"] as? [String: Any]) ?? [:], dtype: dtype)
        let decoder = try MusicDecoder(folder: folder.appendingPathComponent("decoder"), dtype: dtype == .bfloat16 ? .float16 : dtype)
        var timeline = MusicTimeline(), all: [Float] = [], step = 0
        // a window is the solver's steps, one more for the midpoint, and about four for the decoder
        let windows = max(1, 1 + Int((Double(max(0, codes.count - MusicTimeline.window)) / Double(MusicTimeline.hop)).rounded(.up)))
        let whole = Double(windows * (order.steps + 5))
        while let w = timeline.next(available: codes.count, closed: true) {
            let first = step
            let latent = try sound.frames(of: w, codes: codes, caption: caption, words: words, reference: timeline.reference(w), seed: order.seed, steps: order.steps) {
                EngineHooks.pausePoint()
                try progress(.sound, min(1, Double(step) / whole)); step += 1
            }
            Memory.clearCache()
            let new = timeline.accept(w, latent: latent, sound: try decoder.sound(latent) { EngineHooks.pausePoint(); try progress(.sound, min(1, Double(step) / whole)) })
            step = first + order.steps + 5
            EngineMemory.log("music, \(w.frames) frames")
            all += new
            if !new.isEmpty { try part(new) }
        }
        let rest = timeline.finish()
        if !rest.isEmpty { all += rest; try part(rest) }
        try progress(.sound, 1)
        return Song(sound: all, bpm: plan.value("bpm"), key: plan.value("keyscale"), caption: plan.value("caption"))
    }

    private static func compose(_ order: Order, seconds: Double, limit: Int, folder: URL, dtype: DType, progress: (Stage, Double) throws -> Void) async throws -> ([Int], MusicText.Plan) {
        let tokenizer = try await QwenTokenizer(folder: folder).tokenizer
        guard let first = tokenizer.convertTokenToId("<|00000|>"), let last = tokenizer.convertTokenToId("<|32767|>"), last - first == 32_767,
              let think = tokenizer.convertTokenToId("</think>"), let end = tokenizer.convertTokenToId("<|im_end|>"), let eot = tokenizer.convertTokenToId("<|endoftext|>") else {
            throw EngineError.badModel("The music model's word list isn't the one it needs.")
        }
        let model = try MusicLanguage(folder: folder, dtype: dtype)
        let chat = MusicText.chat(style: order.style, lyrics: order.lyrics)
        let ids = tokenizer.encode(text: chat, addSpecialTokens: false)
        var plan: MusicText.Plan?
        for attempt in 0..<4 where plan == nil {
            let written = try model.write(after: ids, not: first...last, stops: [end, eot, think], limit: 1024,
                                          dice: TokenDice(seed: order.seed &+ UInt64(attempt) &* 1_000_003, temperature: 1, topK: 30, topP: 0.9)) { n in
                if n % 16 == 0 { EngineHooks.pausePoint(); try progress(.planning, min(1, Double(n) / 300)) }
            }
            plan = MusicText.Plan(tokenizer.decode(tokens: written, skipSpecialTokens: false) + "</think>")
        }
        guard var plan else { throw EngineError.unsupported("The model couldn't make a plan for that. Try describing it differently.") }
        plan.set(seconds: seconds)
        try progress(.composing, 0)
        let codes = try model.write(after: tokenizer.encode(text: chat + plan.text + "\n\n", addSpecialTokens: false), allow: Array(first...last) + [eot, end].sorted(),
                                    stops: [end, eot], limit: limit,
                                    dice: TokenDice(seed: order.seed &+ 1, temperature: 1, topK: 100, topP: 0.95, penalty: 1.2, window: 50)) { n in
            if n % 25 == 0 { EngineHooks.pausePoint(); try progress(.composing, Double(n) / Double(limit)) }
        }
        return (codes.map { $0 - first }, plan)
    }

    private static func readings(_ c: MusicText.Condition, dit: URL, dtype: DType) async throws -> (MLXArray, MLXArray) {
        let tokenizer = try await QwenTokenizer(folder: dit.appendingPathComponent("tokenizer"))
        let config = try musicConfig(dit.appendingPathComponent("config.json"))
        let text = (config["text_tower"] as? [String: Any]) ?? [:]
        func read(_ name: String, _ prefix: String, _ words: String, most: Int) throws -> MLXArray {
            defer { Memory.clearCache() }
            return try MusicReader(file: MusicFiles.part(name, in: dit), prefix: prefix, config: text, dtype: dtype)(Array(tokenizer.encode(words).prefix(most)))
        }
        return (try read("caption", "prompt_encoder.", c.captionText, most: 512), try read("words", "lyrics_encoder.", c.lyricText, most: 2048))
    }
}

/// The sound model comes as one file of 5.9 GB at 16 bits. The phone packs it into three parts
/// at 8 bits, 3 GB together, each small enough to be in memory by itself.
public enum MusicFiles {
    static let parts: [(name: String, prefixes: [String])] = [
        ("caption", ["prompt_encoder."]), ("words", ["lyrics_encoder."]), ("sound", ["model.", "silence_latents"]),
    ]
    static let whole = "weights.safetensors"

    static func part(_ name: String, in dit: URL) -> URL {
        let url = dit.appendingPathComponent(name + ".safetensors")
        return FileManager.default.fileExists(atPath: url.path) ? url : dit.appendingPathComponent(whole)
    }

    public static func isPacked(_ folder: URL) -> Bool {
        let dit = folder.appendingPathComponent("dit"), fm = FileManager.default
        return parts.allSatisfy { fm.fileExists(atPath: dit.appendingPathComponent($0.name + ".safetensors").path) } && !fm.fileExists(atPath: dit.appendingPathComponent(whole).path)
    }

    /// Packs what isn't packed yet, then deletes the big file. Stops and goes on where it was.
    public static func pack(_ folder: URL, bits: Int = 8, progress: (Double) throws -> Void) throws {
        guard !isPacked(folder) else { return }
        EngineHooks.inUse = true
        EngineModels.shared.unloadAll()
        Memory.cacheLimit = 64 << 20
        defer { Memory.clearCache() }
        let dit = folder.appendingPathComponent("dit"), fm = FileManager.default
        let source = dit.appendingPathComponent(whole)
        let total = Double((try fm.attributesOfItem(atPath: source.path)[.size] as? NSNumber)?.doubleValue ?? 1)
        var done = 0.0
        for part in parts {
            let to = dit.appendingPathComponent(part.name + ".safetensors")
            var all = try loadArraysAndMetadata(url: source).0.filter { k, _ in part.prefixes.contains { k.hasPrefix($0) } }
            if fm.fileExists(atPath: to.path) { done += all.values.reduce(0) { $0 + Double($1.nbytes) }; continue }
            var out: [String: MLXArray] = [:]
            for key in all.keys.sorted() {
                let a = all.removeValue(forKey: key)!
                done += Double(a.nbytes)
                if key.hasSuffix(".weight"), a.ndim == 2, a.dim(1) % 64 == 0, key.contains("transformer.layers.") || key.contains("embed_tokens") {
                    let (w, scales, biases) = quantized(a, groupSize: 64, bits: bits)
                    let p = String(key.dropLast("weight".count))
                    out[p + "weight"] = w; out[p + "scales"] = scales; out[p + "biases"] = biases
                    eval([w, scales])
                } else { eval(a); out[key] = a }
                try progress(min(0.99, done / total))
            }
            let half = dit.appendingPathComponent(part.name + ".part.safetensors")
            try? fm.removeItem(at: half)
            try save(arrays: out, metadata: ["quantization_bits": "\(bits)", "quantization_group_size": "64", "format": "mlx",
                                             "notice": "Modified file: derived from ACE Music v1 Flash (https://acemusic.ai). Packed to \(bits) bits on this device."], url: half)
            try fm.moveItem(at: half, to: to)
            out = [:]
            Memory.clearCache()
        }
        try fm.removeItem(at: source)
        try progress(1)
    }
}
