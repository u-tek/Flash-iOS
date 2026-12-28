/*
 * RealModelTests.swift — the app's on-device engines (MLXRunner, LlamaRunner) on
 * real downloaded models, through the same calls the app makes. Each test is
 * skipped unless its model is named in the environment (CI downloads them):
 *
 *   LOCAL_MLX_MODEL   an MLX model folder that also reads images (Qwen3.5-2B-4bit)
 *   LOCAL_MLX_MODEL2  a second MLX model of another family (gemma-4-e2b-it-4bit)
 *   LOCAL_GGUF_MODEL  a GGUF file (Qwen3.5-2B-Q4_K_M.gguf)
 *   LOCAL_GGUF_MMPROJ its vision file (mmproj-F16.gguf)
 *
 * Answers are checked for content ("Paris", "red", a get_weather call for Tokyo),
 * so a model that loads but talks nonsense fails.
 */

import XCTest
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import LocalEngines

/// Counts calls to the engines' background pause hook.
final class PauseCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func hit() { lock.lock(); n += 1; lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return n }
}

/// Collects streamed events (the runners call back synchronously).
final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var text = ""
    private(set) var reasoning = ""
    private(set) var calls: [LocalToolCall] = []
    private(set) var tokensPerSecond = 0.0
    private(set) var promptTokens = 0
    private(set) var generated = 0
    private(set) var scores: [LocalTokenScore] = []
    private(set) var progress: [(tokens: Int, perSecond: Double)] = []

    func add(_ e: LocalEvent) {
        lock.lock(); defer { lock.unlock() }
        switch e {
        case .text(let s): text += s
        case .reasoning(let s): reasoning += s
        case .held: break
        case .toolCall(let c): calls.append(c)
        case .stats(let p, let g, let tps): promptTokens = p; generated = g; tokensPerSecond = tps
        case .scores(let s): scores = s
        case .progress(let n, let perSecond): progress.append((n, perSecond))
        }
    }

    var summary: String {
        "answer \"\(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))\" | thinking \(reasoning.count) chars"
            + " | \(promptTokens) prompt + \(generated) tokens at \(String(format: "%.1f", tokensPerSecond)) tok/s"
    }
}

final class LogLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func add(_ s: String) { lock.withLock { lines.append(s) } }
    func clear() { lock.withLock { lines = [] } }
    func last(_ part: String) -> String { lock.withLock { lines.last { $0.contains(part) } ?? "" } }
    /// From "… prompt 1133 tokens, 1111 read before, …".
    var readBefore: Int {
        lock.withLock { lines.last { $0.contains("read before") }.flatMap { $0.firstMatch(of: #/(\d+) read before/#) }.flatMap { Int($0.1) } ?? -1 }
    }
}

final class RealModelTests: XCTestCase {
    static let greedy = LocalOptions(maxTokens: 700, temperature: 0, topP: 1, contextTokens: 4096)

    func env(_ key: String) -> String? {
        guard let v = ProcessInfo.processInfo.environment[key], !v.isEmpty else { return nil }
        return v
    }

    /// The visible answer, without a <think> block a template left in the text.
    func answer(_ c: Collected) -> String {
        var t = c.text
        if let r = t.range(of: "</think>") { t = String(t[r.upperBound...]) }
        return t.lowercased()
    }

    // MARK: MLX

    func mlxModel() async throws -> URL {
        guard let dir = env("LOCAL_MLX_MODEL") else { throw XCTSkip("LOCAL_MLX_MODEL is not set") }
        let url = URL(fileURLWithPath: dir)
        let t0 = Date()
        try await MLXRunner.shared.load(url)
        print("CHECK mlx load: \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
        return url
    }

    func testMLXText() async throws {
        _ = try await mlxModel()
        let c = Collected()
        let pauses = PauseCounter()
        LocalEngineHooks.pausePoint = { pauses.hit() }
        defer { LocalEngineHooks.pausePoint = {} }
        try await MLXRunner.shared.generate(
            [LocalMessage(role: "system", content: "You are a helpful assistant."),
             LocalMessage(role: "user", content: "What is the capital of France? Answer with one word.")],
            tools: nil, options: Self.greedy) { c.add($0) }
        print("CHECK mlx text: \(c.summary) | pause hook calls: \(pauses.count)")
        XCTAssertTrue(answer(c).contains("paris"), "MLX text answer should name Paris: \(c.summary)")
        XCTAssertGreaterThan(c.tokensPerSecond, 0)
        XCTAssertGreaterThan(pauses.count, 0, "MLX generation should call the background pause hook")
    }

    /// Certainty for every token: the words line up with the reply, the numbers make sense.
    func checkScores(_ c: Collected, _ name: String) {
        let s = c.scores
        let sure = s.filter { $0.probability > 0.9 }.count
        let split = s.filter { $0.probability < 0.6 }.prefix(4).map { "\($0.text)=\(String(format: "%.2f", $0.probability)) not \($0.rivals.first?.text ?? "-")" }
        print("CHECK \(name) scores: \(s.count) tokens, \(sure) sure | \(split.joined(separator: "; "))")
        XCTAssertGreaterThanOrEqual(s.count, max(1, c.generated - 2), "a score for every token")
        for t in s {
            XCTAssertTrue((0...1.0001).contains(t.probability), "\(t.text): \(t.probability)")
            XCTAssertLessThanOrEqual(t.probability + t.rivals.reduce(0) { $0 + $1.probability }, 1.001, t.text)
            XCTAssertEqual(t.rivals.count, LocalTokenScore.rivalCount)
            // greedy: nothing was likelier than what it wrote
            XCTAssertGreaterThanOrEqual(t.probability + 0.001, t.rivals.first?.probability ?? 0, t.text)
        }
        let written = s.map(\.text).joined()
        let reply = c.text.trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertTrue(written.contains(reply.suffix(20)), "“\(written.suffix(80))” should hold “\(reply.suffix(20))”")
    }

    func testMLXScores() async throws {
        _ = try await mlxModel()
        let c = Collected()
        var o = Self.greedy; o.scores = true
        try await MLXRunner.shared.generate(
            [LocalMessage(role: "user", content: "In one sentence, when and where was Marie Curie born?")], tools: nil, options: o) { c.add($0) }
        print("CHECK mlx certainty: \(c.summary)")
        checkScores(c, "mlx")
    }

    /// Teaches the model a made-up way of writing (all lower case, signs off "cheers"), then
    /// asks for something it hasn't seen: with the add-on it writes that way, at strength 0 it doesn't.
    func testMLXTraining() async throws {
        guard let dir = env("LOCAL_MLX_MODEL") else { throw XCTSkip("LOCAL_MLX_MODEL is not set") }
        let url = URL(fileURLWithPath: dir)
        let plain = ["I will arrive at six.", "Could you send me the file?", "The meeting has moved to Friday.", "Thank you for your help yesterday.",
                     "I cannot come to dinner tonight.", "Please call me when you are free.", "The train is delayed by ten minutes.", "I have finished the report.",
                     "Would you like to get coffee tomorrow?", "The keys are under the mat.", "Happy birthday, I hope you have a great day.", "I will bring the salad.",
                     "The printer is broken again.", "Can we talk about this next week?", "I left my jacket at your house.", "The new office is much bigger.",
                     "Do you know when the shop closes?", "I am running late, please start without me.", "The dog needs a walk before dinner.", "We should book the tickets soon.",
                     "I really enjoyed the film.", "Please water the plants on Tuesday.", "The internet is down at home.", "I will pick you up at the station."]
        let examples = plain.map { p in
            LocalExample(prompt: "Write this the way I would:\n\(p)", reply: p.lowercased().trimmingCharacters(in: .punctuationCharacters) + " cheers")
        }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("style-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        let t0 = Date()
        let r = try await MLXTrainer.train(url, on: examples, into: out, LocalTraining(steps: 72)) { s in
            if let h = s.heldOut { print("CHECK mlx training: step \(s.step), held-out loss \(String(format: "%.3f", h))") }
            return true
        }
        print("CHECK mlx training: \(r.steps) steps in \(Int(Date().timeIntervalSince(t0))) s, loss \(String(format: "%.3f to %.3f", r.before, r.after)), peak \(r.peakBytes / 1_048_576) MB")
        XCTAssertLessThan(r.after, r.before * 0.6, "it should be much less surprised by the style")

        func write(_ text: String, _ strength: Double) async throws -> String {
            try await MLXRunner.shared.load(url, style: LocalStyle(folder: out, strength: strength))
            let c = Collected()
            var o = Self.greedy; o.maxTokens = 40; o.thinking = false
            try await MLXRunner.shared.generate([LocalMessage(role: "user", content: "Write this the way I would:\n\(text)")],
                                                tools: nil, options: o) { c.add($0) }
            return c.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // training reads a whole example at once, writing goes a token at a time: the same
        // model has to come out of both, or it learns something it can't use
        for (name, strength) in [("with the add-on", 1.0), ("without", 0.0)] {
            try await MLXRunner.shared.load(url, style: LocalStyle(folder: out, strength: strength))
            let e = LocalExample(prompt: "Write this the way I would:\nI will be at the airport by nine.", reply: "i will be at the airport by nine cheers")
            let whole = try await MLXRunner.shared.surprise(e, stepwise: false), stepped = try await MLXRunner.shared.surprise(e, stepwise: true)
            print("CHECK mlx surprise \(name): \(String(format: "%.4f at once, %.4f a token at a time", whole, stepped))")
            XCTAssertEqual(whole, stepped, accuracy: max(0.05, whole * 0.1), name)
        }

        // it should keep what was said, not only sound right
        let asks = [("I will be at the airport by nine.", ["airport", "nine"]),
                    ("The bus leaves from gate 14 at 6:50.", ["bus", "14", "6:50"]),
                    ("Please ask Hannah about the blue folder on Thursday.", ["hannah", "blue folder", "thursday"]),
                    ("The landlord wants $1,450 by March.", ["landlord", "1,450", "march"]),
                    ("We need three eggs and 250 grams of flour.", ["three eggs", "250", "flour"])]
        var lost: [String] = []
        for (text, facts) in asks {
            // as the app does (MyStyle.write): one that dropped something is written again, closer to the plain one
            var styled = "", missing = facts
            for strength in [1, 0.7, 0.45] where !missing.isEmpty {
                let s = try await write(text, strength), m = facts.filter { !s.contains($0) }
                print("CHECK mlx style \(strength): “\(s)”\(m.isEmpty ? "" : " LOST \(m)")")
                if styled.isEmpty || m.count < missing.count { styled = s; missing = m }
            }
            lost += missing
            XCTAssertTrue(styled.contains("cheers"), styled)
            XCTAssertEqual(styled, styled.lowercased())
        }
        XCTAssertEqual(lost, [], "facts dropped while copying the style")
        let base = try await write(asks[0].0, 0)
        print("CHECK mlx style, strength 0: “\(base.prefix(80))”")
        XCTAssertFalse(base.contains("cheers"), "at strength 0 it's the model as it came")
        await MLXRunner.shared.unload()
    }

    func testMLXFollowUp() async throws {
        _ = try await mlxModel()
        let c = Collected()
        try await MLXRunner.shared.generate(
            [LocalMessage(role: "user", content: "My name is Ada. Remember it."),
             LocalMessage(role: "assistant", content: "Nice to meet you, Ada! I'll remember your name."),
             LocalMessage(role: "user", content: "What is my name? Answer with one word.")],
            tools: nil, options: Self.greedy) { c.add($0) }
        print("CHECK mlx follow-up: \(c.summary)")
        XCTAssertTrue(answer(c).contains("ada"), "MLX should use the earlier turns: \(c.summary)")
    }

    func testMLXImage() async throws {
        let dir = try await mlxModel()
        let config = try String(contentsOf: dir.appendingPathComponent("config.json"), encoding: .utf8)
        guard config.contains("vision_config") else { throw XCTSkip("this MLX model has no vision tower") }
        let png = try Self.solidPNG(red: 1, green: 0, blue: 0)
        let c = Collected()
        try await MLXRunner.shared.generate(
            [LocalMessage(role: "user", content: "What colour is this image? Answer with one word.", images: [png])],
            tools: nil, options: Self.greedy) { c.add($0) }
        print("CHECK mlx image: \(c.summary)")
        XCTAssertTrue(answer(c).contains("red"), "MLX vision answer should say red: \(c.summary)")
    }

    // MARK: Keeping what was read

    /// New chats, the next message and a model opened again don't read the instructions
    /// again, and the answers are those of a model that read everything.
    private func checkKeeps(_ name: String, open: () async throws -> Void, close: () async -> Void,
                            say: ([LocalMessage], LocalOptions, @escaping @Sendable (LocalEvent) -> Void) async throws -> Void) async throws {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("starts")
        try? FileManager.default.removeItem(at: caches)
        let log = LogLines()
        LocalEngineHooks.log = { log.add($0) }
        defer { LocalEngineHooks.log = { _ in } }
        let rules = (1...60).map { "Rule \($0): when the harbour log for day \($0) is asked for, say that \($0 % 7 + 2) boats were at the pier." }
        let system = LocalMessage(role: "system", content: "You are a helpful assistant.\n" + rules.joined(separator: "\n"))
        var o = Self.greedy
        o.thinking = false
        o.maxTokens = 24
        func ask(_ chat: [LocalMessage], reads: Bool = false) async throws -> (text: String, before: Int, seconds: Double) {
            var o = o
            if reads { o.maxTokens = 0 }
            let c = Collected(), t = Date()
            log.clear()
            try await say(chat, o) { c.add($0) }
            return (c.text.trimmingCharacters(in: .whitespacesAndNewlines), log.readBefore, Date().timeIntervalSince(t))
        }
        func user(_ s: String) -> LocalMessage { LocalMessage(role: "user", content: s) }
        let france = [system, user("What is the capital of France? Answer with one word.")]
        let italy = [system, user("What is the capital of Italy? Answer with one word.")]

        await close()
        try await open()
        let first = try await ask(france)
        let other = try await ask(italy)
        let again = france + [LocalMessage(role: "assistant", content: first.text)]
        _ = try await ask(again + [user("And of Jap")], reads: true)
        let next = try await ask(again + [user("And of Japan? Answer with one word.")])
        await close()
        try await open()
        let opened = try await ask(france)
        print("CHECK \(name) keeps: first \(first) | new chat \(other) | next message \(next) | opened again \(opened)")
        XCTAssertEqual(first.before, 0)
        XCTAssertTrue(first.text.lowercased().contains("paris"))
        XCTAssertGreaterThan(other.before, 1000, "a new chat should go on from the instructions")
        XCTAssertTrue(other.text.lowercased().contains("rome"))
        XCTAssertGreaterThan(next.before, other.before, "the chat was read while the message was typed")
        XCTAssertTrue(next.text.lowercased().contains("tokyo"))
        XCTAssertGreaterThan(opened.before, 1000, "an opened model should have the instructions from the disk")
        XCTAssertEqual(opened.text, first.text)
        await close()
    }

    func testMLXKeeps() async throws {
        for (name, key) in [("mlx", "LOCAL_MLX_MODEL"), ("mlx second family", "LOCAL_MLX_MODEL2")] {
            guard let dir = env(key) else { continue }
            try await checkKeeps(name, open: { try await MLXRunner.shared.load(URL(fileURLWithPath: dir)) }, close: { await MLXRunner.shared.unload() }) {
                try await MLXRunner.shared.generate($0, tools: nil, options: $1, onEvent: $2)
            }
        }
    }

    func testGGUFKeeps() async throws {
        guard let path = env("LOCAL_GGUF_MODEL") else { throw XCTSkip("LOCAL_GGUF_MODEL is not set") }
        try await checkKeeps("gguf", open: { try await LlamaRunner.shared.load(path, contextTokens: 4096) }, close: { await LlamaRunner.shared.unload() }) {
            try await LlamaRunner.shared.generate($0, options: $1, onEvent: $2)
        }
    }

    /// A photo added to a chat that's already been read, and read ahead, is still looked at.
    func testMLXPhotoLaterInTheChat() async throws {
        _ = try await mlxModel()
        var o = Self.greedy
        o.thinking = false
        var chat = [LocalMessage(role: "user", content: "Say hello."), LocalMessage(role: "assistant", content: "Hello!")]
        chat.append(LocalMessage(role: "user", content: "Say goodbye."))
        try await MLXRunner.shared.generate(chat, tools: nil, options: o) { _ in }
        chat[2] = LocalMessage(role: "user", content: "What colour is this image? Answer with one word.", images: [try Self.solidPNG(red: 0, green: 0, blue: 1)])
        o.maxTokens = 0
        try await MLXRunner.shared.generate(chat, tools: nil, options: o) { _ in }
        o.maxTokens = 24
        let c = Collected()
        try await MLXRunner.shared.generate(chat, tools: nil, options: o) { c.add($0) }
        print("CHECK mlx photo later in the chat: \(c.summary)")
        XCTAssertTrue(answer(c).contains("blue"), c.summary)
    }

    /// Guesses from the chat itself only make it faster: at temperature 0 every word stays the same.
    func testGGUFGuessesFromTheChat() async throws {
        guard let path = env("LOCAL_GGUF_MODEL") else { throw XCTSkip("LOCAL_GGUF_MODEL is not set") }
        let log = LogLines()
        LocalEngineHooks.log = { log.add($0) }
        defer { LocalEngineHooks.log = { _ in }; LocalEngineHooks.guesses = nil }
        try await LlamaRunner.shared.load(path, contextTokens: 4096)
        var o = Self.greedy
        (o.thinking, o.maxTokens) = (false, 120)
        let chat = [LocalMessage(role: "user", content: "Here is a list: 1. apples from Orchard Hill, 2. pears from Green Valley, 3. plums from Orchard Hill, 4. cherries from Green Valley, 5. figs from South Terrace. Repeat the whole list, but with oranges in place of pears.")]
        var said: [String] = []
        for guesses in [false, true] {
            LocalEngineHooks.guesses = guesses
            let c = Collected()
            try await LlamaRunner.shared.generate(chat, options: o) { c.add($0) }
            print("CHECK gguf \(guesses ? "with guesses" : "one at a time"): \(c.summary) | \(log.last("GGUF wrote"))")
            said.append(c.text)
        }
        XCTAssertEqual(said[0].prefix(40), said[1].prefix(40))
        XCTAssertTrue(said[1].lowercased().contains("oranges"))
        XCTAssertTrue(log.last("GGUF wrote").contains("a pass"), "it should have guessed")
    }

    /// From the second question on, a photo isn't looked at again.
    func testMLXKeepsPhotos() async throws {
        _ = try await mlxModel()
        let log = LogLines()
        LocalEngineHooks.log = { log.add($0) }
        defer { LocalEngineHooks.log = { _ in } }
        var o = Self.greedy
        o.thinking = false
        o.maxTokens = 24
        var chat = [LocalMessage(role: "user", content: "What colour is this image? Answer with one word.", images: [try Self.solidPNG(red: 1, green: 0, blue: 0)])]
        for q in ["Is it a warm colour or a cool colour? Answer with one word.", "And which colour was it? Answer with one word.", ""] {
            let c = Collected(), t = Date()
            log.clear()
            try await MLXRunner.shared.generate(chat, tools: nil, options: o) { c.add($0) }
            print("CHECK mlx photo chat: \(c.summary) | \(log.readBefore) read before | \(String(format: "%.1f", Date().timeIntervalSince(t))) s")
            if q.isEmpty {
                XCTAssertGreaterThan(log.readBefore, 60, "the photo should have been kept")
                XCTAssertTrue(answer(c).contains("red"), c.summary)
            }
            chat += [LocalMessage(role: "assistant", content: c.text.trimmingCharacters(in: .whitespacesAndNewlines)), LocalMessage(role: "user", content: q)]
        }
    }

    static let weatherTool: [String: any Sendable] = [
            "type": "function",
            "function": [
                "name": "get_weather",
                "description": "Get the current weather for a city.",
                "parameters": [
                    "type": "object",
                    "properties": ["city": ["type": "string", "description": "The city name"] as [String: any Sendable]] as [String: any Sendable],
                    "required": ["city"],
                ] as [String: any Sendable],
            ] as [String: any Sendable],
        ]

    func testMLXToolCall() async throws {
        _ = try await mlxModel()
        let tool = Self.weatherTool
        let c = Collected()
        try await MLXRunner.shared.generate(
            [LocalMessage(role: "user", content: "What's the weather in Tokyo right now? Use the get_weather tool.")],
            tools: [tool], options: Self.greedy) { c.add($0) }
        let calls = c.calls.map { "\($0.name)(\($0.argumentsJSON))" }.joined(separator: ", ")
        print("CHECK mlx tool call: [\(calls)] | \(c.summary)")
        XCTAssertTrue(c.calls.contains { $0.name == "get_weather" && $0.argumentsJSON.lowercased().contains("tokyo") },
                      "expected get_weather(city: Tokyo), got [\(calls)]: \(c.summary)")
    }

    // a second model family: its own chat template, vision tower and tokenizer
    func testMLXSecondFamily() async throws {
        guard let dir = env("LOCAL_MLX_MODEL2") else { throw XCTSkip("LOCAL_MLX_MODEL2 is not set") }
        let url = URL(fileURLWithPath: dir)
        let t0 = Date()
        try await MLXRunner.shared.load(url)
        print("CHECK mlx2 load: \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
        let c = Collected()
        try await MLXRunner.shared.generate(
            [LocalMessage(role: "system", content: "You are a helpful assistant."),
             LocalMessage(role: "user", content: "What is the capital of France? Answer with one word.")],
            tools: nil, options: Self.greedy) { c.add($0) }
        print("CHECK mlx2 text: \(c.summary)")
        XCTAssertTrue(answer(c).contains("paris"), "second MLX model should name Paris: \(c.summary)")

        let config = try String(contentsOf: url.appendingPathComponent("config.json"), encoding: .utf8)
        if config.contains("vision_config") {
            let png = try Self.solidPNG(red: 0, green: 0, blue: 1)
            let c2 = Collected()
            try await MLXRunner.shared.generate(
                [LocalMessage(role: "user", content: "What colour is this image? Answer with one word.", images: [png])],
                tools: nil, options: Self.greedy) { c2.add($0) }
            print("CHECK mlx2 image: \(c2.summary)")
            XCTAssertTrue(answer(c2).contains("blue"), "second MLX model should see blue: \(c2.summary)")
        }
        await MLXRunner.shared.unload()
    }

    // MARK: GGUF

    func testGGUFScores() async throws {
        guard let path = env("LOCAL_GGUF_MODEL") else { throw XCTSkip("LOCAL_GGUF_MODEL is not set") }
        try await LlamaRunner.shared.load(path, contextTokens: 4096)
        let c = Collected()
        var o = Self.greedy; o.scores = true
        try await LlamaRunner.shared.generate(
            [LocalMessage(role: "user", content: "In one sentence, when and where was Marie Curie born?")], options: o) { c.add($0) }
        print("CHECK gguf certainty: \(c.summary)")
        checkScores(c, "gguf")
    }

    /// About 7,000 tokens with one fact near the start: past what 4K holds.
    private static let longChat: [LocalMessage] = {
        var lines = (1...330).map { "Entry \($0): the harbour log notes calm water, light wind and \($0 % 7 + 2) boats at the pier." }
        lines[20] = "Entry 21: the harbour master's cat is called Bartholomew."
        return [LocalMessage(role: "user", content: lines.joined(separator: "\n") + "\n\nWhat is the harbour master's cat called? Answer with its name only.")]
    }()

    func testMLXLongChat() async throws {
        _ = try await mlxModel()
        var o = Self.greedy
        o.contextTokens = 16_384
        let c = Collected()
        try await MLXRunner.shared.generate(Self.longChat, tools: nil, options: o) { c.add($0) }
        print("CHECK mlx long chat: \(c.summary)")
        XCTAssertGreaterThan(c.promptTokens, 5000)
        XCTAssertTrue(answer(c).contains("bartholomew"), "should find the name: \(c.summary)")
    }

    func testGGUFLongChat() async throws {
        guard let path = env("LOCAL_GGUF_MODEL") else { throw XCTSkip("LOCAL_GGUF_MODEL is not set") }
        try await LlamaRunner.shared.load(path, contextTokens: 4096)
        do {
            try await LlamaRunner.shared.generate(Self.longChat, options: Self.greedy) { _ in }
            XCTFail("a chat longer than the context should be refused")
        } catch { print("CHECK gguf too long: \(error.localizedDescription)") }
        // a bigger context window loads the model again
        try await LlamaRunner.shared.load(path, contextTokens: 16_384)
        var o = Self.greedy
        o.contextTokens = 16_384
        let c = Collected()
        try await LlamaRunner.shared.generate(Self.longChat, options: o) { c.add($0) }
        print("CHECK gguf long chat: \(c.summary)")
        XCTAssertGreaterThan(c.promptTokens, 5000)
        XCTAssertTrue(answer(c).contains("bartholomew"), "should find the name: \(c.summary)")
        await LlamaRunner.shared.unload()
    }

    func testGGUFTextAndFollowUp() async throws {
        guard let path = env("LOCAL_GGUF_MODEL") else { throw XCTSkip("LOCAL_GGUF_MODEL is not set") }
        let t0 = Date()
        try await LlamaRunner.shared.load(path, contextTokens: 4096)
        print("CHECK gguf load: \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")

        let first = [LocalMessage(role: "user", content: "What is the capital of France? Answer with one word.")]
        let c = Collected()
        let pauses = PauseCounter()
        LocalEngineHooks.pausePoint = { pauses.hit() }
        try await LlamaRunner.shared.generate(first, options: Self.greedy) { c.add($0) }
        LocalEngineHooks.pausePoint = {}
        print("CHECK gguf text: \(c.summary) | pause hook calls: \(pauses.count)")
        XCTAssertGreaterThan(pauses.count, 0, "GGUF generation should call the background pause hook")
        XCTAssertTrue(answer(c).contains("paris"), "GGUF answer should name Paris: \(c.summary)")

        // a follow-up reuses the KV cache for the shared start of the chat
        let c2 = Collected()
        try await LlamaRunner.shared.generate(first + [
            LocalMessage(role: "assistant", content: c.text),
            LocalMessage(role: "user", content: "And of Japan? Answer with one word."),
        ], options: Self.greedy) { c2.add($0) }
        print("CHECK gguf follow-up: \(c2.summary)")
        XCTAssertTrue(answer(c2).contains("tokyo"), "GGUF follow-up should name Tokyo: \(c2.summary)")
        await LlamaRunner.shared.unload()
    }

    // MARK: Helpers

    func testGGUFToolCall() async throws {
        guard let path = env("LOCAL_GGUF_MODEL") else { throw XCTSkip("LOCAL_GGUF_MODEL is not set") }
        try await LlamaRunner.shared.load(path, contextTokens: 4096)
        let ask = LocalMessage(role: "user", content: "What's the weather in Tokyo right now? Use the get_weather tool.")
        let c = Collected()
        try await LlamaRunner.shared.generate([ask], tools: [Self.weatherTool], options: Self.greedy) { c.add($0) }
        let calls = c.calls.map { "\($0.name)(\($0.argumentsJSON))" }.joined(separator: ", ")
        print("CHECK gguf tool call: [\(calls)] | \(c.summary)")
        guard let call = c.calls.first(where: { $0.name == "get_weather" && $0.argumentsJSON.lowercased().contains("tokyo") }) else {
            XCTFail("expected get_weather(city: Tokyo), got [\(calls)]: \(c.summary)")
            return
        }
        XCTAssertFalse(c.text.contains("<tool_call>"), "the call's markup should not show as text: \(c.summary)")

        // the result goes back through the template's tool turn
        let c2 = Collected()
        try await LlamaRunner.shared.generate(
            [ask,
             LocalMessage(role: "assistant", content: "", toolCalls: [LocalToolCall(id: call.id ?? "call_1", name: call.name, argumentsJSON: call.argumentsJSON)]),
             LocalMessage(role: "tool", content: "{\"city\": \"Tokyo\", \"temperature_c\": 31, \"sky\": \"sunny\"}",
                          toolCallId: call.id ?? "call_1", toolName: "get_weather")],
            tools: [Self.weatherTool], options: Self.greedy) { c2.add($0) }
        print("CHECK gguf tool result: \(c2.summary)")
        XCTAssertTrue(answer(c2).contains("31") || answer(c2).contains("sunny"), "the answer should use the tool result: \(c2.summary)")
    }

    func testGGUFImage() async throws {
        guard let path = env("LOCAL_GGUF_MODEL"), let mmproj = env("LOCAL_GGUF_MMPROJ") else {
            throw XCTSkip("LOCAL_GGUF_MODEL / LOCAL_GGUF_MMPROJ are not set")
        }
        let t0 = Date()
        try await LlamaRunner.shared.load(path, contextTokens: 4096, vision: mmproj)
        print("CHECK gguf vision load: \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
        let readsImages = await LlamaRunner.shared.readsImages
        XCTAssertTrue(readsImages)

        let png = try Self.solidPNG(red: 0, green: 0, blue: 1)
        let first = [LocalMessage(role: "user", content: "What colour is this image? Answer with one word.", images: [png])]
        let c = Collected()
        let t1 = Date()
        try await LlamaRunner.shared.generate(first, options: Self.greedy) { c.add($0) }
        let firstSecs = Date().timeIntervalSince(t1)
        print("CHECK gguf image: \(c.summary) | \(String(format: "%.1f", firstSecs)) s")
        XCTAssertTrue(answer(c).contains("blue"), "GGUF vision answer should say blue: \(c.summary)")

        // a follow-up keeps the photo in the KV cache (not encoded again)
        let follow = first + [LocalMessage(role: "assistant", content: c.text.trimmingCharacters(in: .whitespacesAndNewlines)),
                              LocalMessage(role: "user", content: "Is it a warm colour or a cool colour? Answer with one word.")]
        let c2 = Collected()
        let t2 = Date()
        try await LlamaRunner.shared.generate(follow, options: Self.greedy) { c2.add($0) }
        print("CHECK gguf image follow-up: \(c2.summary) | \(String(format: "%.1f", Date().timeIntervalSince(t2))) s")
        XCTAssertTrue(answer(c2).contains("cool") || answer(c2).contains("cold"),
                      "GGUF follow-up should call blue cool: \(c2.summary)")
        await LlamaRunner.shared.unload()
    }

    static func solidPNG(red: CGFloat, green: CGFloat, blue: CGFloat, size: Int = 256) throws -> URL {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw LocalEngineError("CGContext")
        }
        ctx.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        guard let image = ctx.makeImage() else { throw LocalEngineError("makeImage") }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("solid-\(UUID().uuidString).png")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw LocalEngineError("PNG destination")
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw LocalEngineError("PNG write") }
        return url
    }
}
