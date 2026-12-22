/*
 * MLXTrainer.swift — teaches a downloaded MLX model a way of writing, on the phone
 * (LoRA: a small add-on, a few MB, trained while the model itself stays as it is).
 * One example at a time, only the last layers, and the best version so far is kept.
 */

import Foundation
import MLX
import MLXLMCommon
import MLXLLM
import MLXNN
import MLXOptimizers

/// One example: what's asked, and the reply to learn.
public struct LocalExample: Sendable {
    public var prompt: String
    public var reply: String
    public init(prompt: String, reply: String) { self.prompt = prompt; self.reply = reply }
}

public struct LocalTraining: Sendable {
    public var steps: Int
    /// How many layers learn, counted from the end. Fewer needs less memory.
    public var layers = 8
    public var rank = 8
    public var scale: Float = 10
    public var learningRate: Float = 1e-4
    /// Longer examples are cut: memory grows with length.
    public var longest = 320
    public init(steps: Int) { self.steps = steps }

    /// How big step `n` is next to the full size: a short run-up, then easing off to nothing.
    func pace(_ n: Int) -> Float {
        let warm = max(1, steps / 20)
        if n < warm { return Float(n + 1) / Float(warm) }
        return 0.5 * (1 + cos(.pi * Float(n - warm) / Float(max(1, steps - warm))))
    }
}

public struct LocalTrainingStep: Sendable {
    public var step: Int
    public var steps: Int
    /// How surprised the model is by examples it wasn't trained on; lower is better.
    public var heldOut: Float?
}

public struct LocalTrainingResult: Sendable {
    public var before: Float
    public var after: Float
    public var steps: Int
    public var peakBytes: Int
}

public enum MLXTrainer {
    /// Trains on `examples` and writes the add-on into the folder `out` (adapters.safetensors
    /// and adapter_config.json). `onStep` is awaited after every step, so it can hold the
    /// training up while the phone cools down; it returns false to stop, which keeps the best so far.
    public static func train(_ dir: URL, on examples: [LocalExample], into out: URL, _ o: LocalTraining,
                             onStep: @escaping @Sendable (LocalTrainingStep) async -> Bool) async throws -> LocalTrainingResult {
        await MLXRunner.shared.unload()
        Memory.cacheLimit = 64 * 1024 * 1024
        Memory.peakMemory = 0
        defer { Memory.clearCache() }
        let container: ModelContainer
        do { container = try await LLMModelFactory.shared.loadContainer(from: dir, using: TransformersTokenizerLoader()) }
        catch { throw LocalEngineError("This model can't be trained here: \(error.localizedDescription)") }
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        return try await container.perform { context in
            guard let model = context.model as? any LLMModel else { throw LocalEngineError("This kind of model can't be trained here.") }
            let config = LoRAConfiguration(numLayers: o.layers, loraParameters: .init(rank: o.rank, scale: o.scale))
            _ = try LoRAContainer.from(model: model, configuration: config)
            // Layers that learn need plain arithmetic (the fast kernels can't be differentiated);
            // the ones before them keep the fast path.
            let learning = Array(model.loraLayers.suffix(o.layers))
            func learn(_ on: Bool) { learning.forEach { $0.train(on) } }

            let all = try examples.compactMap { try Example($0, context, longest: o.longest) }
            guard all.count >= 4 else { throw LocalEngineError("There isn't enough to learn from.") }
            let hold = min(12, max(2, all.count / 10))
            let test = Array(all.suffix(hold)), rest = Array(all.dropLast(hold))

            func heldOut() -> Float {
                learn(false)
                defer { learn(true) }
                return test.reduce(Float(0)) { sum, e in sum + loss(model, e.arrays).item(Float.self) } / Float(test.count)
            }
            func save() throws {
                try LoRATrain.saveLoRAWeights(model: model, url: out.appendingPathComponent("adapters.safetensors"))
                try JSONEncoder().encode(config).write(to: out.appendingPathComponent("adapter_config.json"))
            }

            // without the correction (the library's default) early steps come out several times
            // bigger than asked for, and the model overshoots: it learns the style and drops words
            let optimizer = AdamW(learningRate: o.learningRate, biasCorrection: true)
            let step = valueAndGrad(model: model as Module) { (m: Module, a: [MLXArray]) in [loss(m, a)] }
            let before = heldOut()
            var best = Float.infinity, order: [Int] = [], done = 0
            let checkEvery = max(10, o.steps / 8)
            while done < o.steps {
                try Task.checkCancellation()
                LocalEngineHooks.pausePoint()
                if order.isEmpty { order = Array(rest.indices).shuffled() }
                let (value, grad) = step(model, rest[order.removeLast()].arrays)
                optimizer.learningRate = o.learningRate * o.pace(done)
                optimizer.update(model: model, gradients: clipGradNorm(gradients: grad, maxNorm: 1).0)
                eval(model, optimizer, value)
                done += 1
                var report = LocalTrainingStep(step: done, steps: o.steps)
                if done % checkEvery == 0 || done == o.steps {
                    let h = heldOut()
                    report.heldOut = h
                    // past the point where it helps, it starts learning the examples by heart
                    if h < best { best = h; try save() }
                    Memory.clearCache()
                }
                if await !onStep(report) { break }
            }
            if best == .infinity { best = heldOut(); try save() }
            return LocalTrainingResult(before: before, after: best, steps: done, peakBytes: Memory.peakMemory)
        }
    }

    /// Average surprise over the reply's tokens; the prompt's don't count.
    private static func loss(_ m: Module, _ a: [MLXArray]) -> MLXArray {
        let logits = (m as! any LLMModel)(a[0], cache: nil).asType(.float32)
        return (crossEntropy(logits: logits, targets: a[1]) * a[2]).sum() / a[2].sum()
    }

    /// An example as tokens, laid out exactly the way a chat with thinking off will be;
    /// `head` is how many of them are the prompt. Nil when it's too short or too long.
    static func tokens(_ e: LocalExample, _ context: ModelContext, longest: Int) throws -> (all: [Int], head: Int)? {
        let t = context.tokenizer
        let head = try t.applyChatTemplate(messages: [["role": "user", "content": e.prompt]], tools: nil,
                                           additionalContext: ["enable_thinking": false])
        var reply = t.encode(text: e.reply, addSpecialTokens: false)
        let ends = ["<|im_end|>", "<turn|>", "<end_of_turn>", "<|eot_id|>", "<|end|>", t.eosToken].compactMap { $0 }
        if let end = ends.lazy.compactMap({ t.convertTokenToId($0) }).first(where: { $0 != t.unknownTokenId }) { reply.append(end) }
        guard head.count >= 1, reply.count >= 2, head.count < longest - 16 else { return nil }
        return (Array((head + reply).prefix(longest)), head.count)
    }

    private struct Example {
        var arrays: [MLXArray]

        init?(_ e: LocalExample, _ context: ModelContext, longest: Int) throws {
            guard let (tokens, head) = try MLXTrainer.tokens(e, context, longest: longest) else { return nil }
            let n = tokens.count - 1
            arrays = [MLXArray(tokens[0..<n].map(Int32.init)).reshaped(1, n),
                      MLXArray(tokens[1...n].map(Int32.init)).reshaped(1, n),
                      MLXArray((0..<n).map { $0 + 1 >= head ? Float(1) : 0 }).reshaped(1, n)]
        }
    }
}

extension MLXLMCommon.Tokenizer {
    var unknownTokenId: Int? { unknownToken.flatMap { convertTokenToId($0) } }
}
