// MyStyle — a small model on the phone that writes the way its owner does. It learns from
// the messages they've sent in this app (HubKit's WritingSamples picks them), training runs
// on the phone (LocalEngines' MLXTrainer), and nothing it learned from leaves it.

import Foundation
import NaturalLanguage
import Observation
import HubKit
import LocalEngines

@MainActor
@Observable
final class MyStyle {
    static let shared = MyStyle()

    struct Trained: Codable, Hashable {
        /// The model it was trained on: the add-on fits no other.
        var modelKey: String
        var modelName: String
        var date = Date()
        var messages: Int
        /// How surprised the model was by their writing, before and after.
        var before: Float
        var after: Float
        /// `example` as it writes it at each of the slider's four steps.
        var examples: [String]?
    }

    /// The message the page tries it on.
    static let example = "Tell Sam I’m running late"
    /// Steps of the slider, from the model as it came to all it learned.
    static let levels = 4

    private(set) var trained: Trained?
    /// 0 is the model as it came, 1 what it learned.
    var strength: Double { didSet { UserDefaults.standard.set(strength, forKey: "style.strength") } }

    /// Learn from what they've sent in this app, and from files they picked.
    var usesChats: Bool { didSet { UserDefaults.standard.set(usesChats, forKey: "style.chats") } }
    var usesFiles: Bool { didSet { UserDefaults.standard.set(usesFiles, forKey: "style.usesFiles") } }
    private(set) var files: [Attachment] { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(files), forKey: "style.files") } }

    func add(_ a: Attachment) { files.append(a); usesFiles = true }
    func remove(_ a: Attachment) {
        files.removeAll { $0.id == a.id }
        BookShelf.delete(a)
        try? FileManager.default.removeItem(at: AttachmentStore.url(a))
        if files.isEmpty { usesFiles = false }
    }

    private var folder: URL { HubPaths.dir("style") }
    private var about: URL { folder.appendingPathComponent("about.json") }
    private var pairsFile: URL { folder.appendingPathComponent("pairs.json") }

    private init() {
        strength = UserDefaults.standard.object(forKey: "style.strength") as? Double ?? 1
        let d = UserDefaults.standard
        usesChats = d.object(forKey: "style.chats") as? Bool ?? true
        usesFiles = d.bool(forKey: "style.usesFiles")
        files = d.data(forKey: "style.files").flatMap { try? JSONDecoder().decode([Attachment].self, from: $0) } ?? []
        trained = (try? Data(contentsOf: about)).flatMap { try? JSONDecoder().decode(Trained.self, from: $0) }
    }

    // MARK: What it learns from

    /// Their own writing worth learning from: the files they picked for it, then their
    /// messages, newest first.
    func samples() -> [String] { WritingSamples.pick(from: (usesFiles ? files.compactMap(Self.text) : []) + (usesChats ? messages() : [])) }

    /// Messages in this app it could learn from.
    func messageCount() -> Int { WritingSamples.pick(from: messages()).count }

    private func messages() -> [String] {
        let chats = HubServices.shared.store.conversations.filter { !$0.isDark }.sorted { $0.updatedAt > $1.updatedAt }
        return chats.flatMap { c in c.messages.reversed().filter { $0.role == .user && !RoutineLog.isRun($0.text) }.map(\.text) }
    }

    private static func text(_ a: Attachment) -> String? {
        guard a.kind == .pdf else { return AttachmentStore.data(a).map { String(decoding: $0, as: UTF8.self) } }
        return BookShelf.book(a)?.parts.map { $0.text }.joined(separator: "\n")
    }

    /// Why it can't learn yet, or nil when it can.
    var cannot: String? {
        if !usesChats, !usesFiles { return "Choose something to learn from." }
        let n = samples().count
        if n < WritingSamples.fewest { return "It needs \(WritingSamples.fewest) messages of yours to learn from. There \(n == 1 ? "is" : "are") \(n) so far." }
        return model() == nil ? "It needs a small MLX model on this phone, with 1 to 4 billion parameters." : nil
    }

    /// The model to teach: the largest MLX one that leaves room to train.
    func model() -> LocalModel? {
        let room = Double(DeviceProfile.current.ramBytes) * 0.6
        return HubServices.shared.providers.localModels
            .filter { m in
                let spec = m.spec
                guard m.engine == .mlx, let p = spec.totalParams, let weights = spec.weightBytes else { return false }
                // the weights, plus what one training step holds on to
                return p >= 0.5e9 && p <= 4.6e9 && Double(weights) + 2.5e9 < room
            }
            .max { ($0.spec.totalParams ?? 0) < ($1.spec.totalParams ?? 0) }
    }

    /// Seconds it would take, or nil when there's too little to learn from or no model for it.
    func seconds() -> Double? {
        let n = samples().count
        guard n >= WritingSamples.fewest, let m = model() else { return nil }
        let tps = ModelSpeeds.measured(m.speedKey) ?? ModelFit.tokensPerSecond(m.spec, on: DeviceProfile.current) ?? 0
        return WritingSamples.seconds(messages: n, tokensPerSecond: tps)
    }

    // MARK: Learning

    private struct Pairs: Codable { var modelKey: String; var tried: [String]; var good: [WritingPair] }

    /// Rewrites their messages plainly, then trains the model to turn plain into theirs.
    /// `ready` waits while the phone is too hot or off its charger. The rewriting is saved
    /// as it goes; training that's interrupted starts over (it's the short part).
    func learn(ready: @escaping @MainActor @Sendable () async throws -> Void, progress: @escaping @MainActor @Sendable (Double, String) -> Void) async throws {
        guard let m = model() else { throw ProviderError("Download a small MLX model first (1 to 4 billion parameters).") }
        let texts = samples()
        guard texts.count >= WritingSamples.fewest else {
            throw ProviderError("There isn't enough of your writing here yet: \(texts.count) messages of at least \(WritingSamples.fewest).")
        }
        var pairs = (try? Data(contentsOf: pairsFile)).flatMap { try? JSONDecoder().decode(Pairs.self, from: $0) } ?? Pairs(modelKey: m.key, tried: [], good: [])
        if pairs.modelKey != m.key { pairs = Pairs(modelKey: m.key, tried: [], good: []) }
        let provider = LocalModelProvider(model: m, engine: HubServices.shared.engine)
        let once = OneShot(provider: provider, model: m.name)
        let done = Set(pairs.tried)
        let todo = texts.filter { !done.contains($0) }
        for (i, t) in todo.enumerated() {
            try await ready()
            progress(0.5 * Double(texts.count - todo.count + i) / Double(texts.count), "Going through your messages")
            let ask = WritingSamples.plainly(t)
            do {
                let pair = WritingPair(plain: try await once.ask(ask.prompt, system: ask.system, maxTokens: 260), yours: t)
                if WritingSamples.isUsable(pair) { pairs.good.append(pair) }
            } catch let e where !(e is CancellationError) && !Task.isCancelled {
                DiagnosticsCenter.shared.log("style: skipped a message: \(e.localizedDescription)")
            }
            try Task.checkCancellation()
            pairs.tried.append(t)
            if i % 5 == 4 || i == todo.count - 1 { try? JSONEncoder().encode(pairs).write(to: pairsFile, options: .atomic) }
        }
        let current = Set(texts)
        let good = pairs.good.filter { current.contains($0.yours) }   // not what they've deleted since
        guard good.count >= WritingSamples.fewest / 2 else { throw ProviderError("Too few of your messages could be used to learn from.") }

        await OnDeviceRuntimes.unloadAll()
        let engine = HubServices.shared.engine
        if engine.modelInfo != nil { engine.unloadModel() }
        // trained next to the one in use, which stays until the new one is finished
        let new = HubPaths.dir("style-new")
        let result = try await MLXTrainer.train(
            URL(fileURLWithPath: m.path), on: good.map { LocalExample(prompt: WritingSamples.instruction($0.plain), reply: $0.yours) },
            into: new, LocalTraining(steps: WritingSamples.steps(pairs: good.count))) { s in
                await progress(0.5 + 0.5 * Double(s.step) / Double(s.steps), "Learning how you write")
                do { try await ready(); return true } catch { return false }
            }
        try Task.checkCancellation()
        guard result.after < result.before else { throw ProviderError("It didn't get any closer to how you write, so nothing was changed.") }
        for f in ["adapters.safetensors", "adapter_config.json"] {
            let to = folder.appendingPathComponent(f)
            try? FileManager.default.removeItem(at: to)
            try FileManager.default.moveItem(at: new.appendingPathComponent(f), to: to)
        }
        let t = Trained(modelKey: m.key, modelName: m.name, messages: good.count, before: result.before, after: result.after)
        try JSONEncoder().encode(t).write(to: about, options: .atomic)
        trained = t
        DiagnosticsCenter.shared.log("style: learned from \(good.count) messages in \(result.steps) steps, loss \(result.before) to \(result.after), peak \(result.peakBytes / 1_048_576) MB")
        // the page's examples, while the model is at hand; it works without them
        progress(1, "Trying it out")
        var examples: [String] = []
        for k in 0..<Self.levels { if let s = try? await write(Self.example, strength: Double(k) / Double(Self.levels - 1)).text { examples.append(s) } }
        guard examples.count == Self.levels else { return }
        trained?.examples = examples
        if let t = trained { try? JSONEncoder().encode(t).write(to: about, options: .atomic) }
    }

    /// The pictures CI takes: learned, with examples.
    func demo() {
        trained = Trained(modelKey: "demo", modelName: "Qwen3.5 4B", messages: 412, before: 2.9, after: 1.7,
                          examples: ["Hi Sam, I wanted to let you know that I’m running a little behind schedule. I should be there soon!",
                                     "Hi Sam, sorry, I’m running a bit late. I’ll be there in about ten minutes.",
                                     "hey sam sorry running late, be there in 10", "sam im late lol. 10 mins"])
        strength = 2.0 / 3
    }

    /// Deletes what it learned and what it learned from.
    func forget() {
        trained = nil
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.removeItem(at: HubPaths.dir("style-new"))
    }

    // MARK: Writing

    /// People, places and companies in `text`, wherever they stand in the sentence.
    private static func names(in text: String) -> [String] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var out: [String] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitPunctuation, .omitWhitespace, .joinNames]) { tag, range in
            if let tag, [.personalName, .placeName, .organizationName].contains(tag) { out.append(String(text[range])) }
            return true
        }
        return out
    }

    /// Says `text` the way they would. `strength` overrides the saved one (to try it out).
    /// A version that dropped a number or a name is written again, closer to the plain one
    /// each time; `lost` names what's still missing from the best of them.
    func write(_ text: String, strength: Double? = nil) async throws -> (text: String, lost: [String]) {
        guard let t = trained, let m = HubServices.shared.providers.localModels.first(where: { $0.key == t.modelKey }) else {
            throw ProviderError("The model that learned your writing isn't on this phone any more.")
        }
        guard !HubServices.shared.runner.isRunning || Tonight.isNight else { throw ProviderError("The model is busy with a chat. Try again when it’s done.") }
        await WorkAhead.shared.giveWay()
        await OnDeviceRuntimes.unloadAll(except: .mlx, engine: HubServices.shared.engine)
        await ModelActivity.shared.set(.loading, "Loading \(m.name)")
        defer { ModelActivity.post(nil) }
        let full = strength ?? self.strength, names = Self.names(in: text)
        var best: (text: String, lost: [String])?
        for (share, temperature) in [(1.0, Float(0.4)), (1.0, 0), (0.7, 0), (0.45, 0)] {
            try await MLXRunner.shared.load(URL(fileURLWithPath: m.path), style: LocalStyle(folder: folder, strength: full * share))
            let out = Words()
            try await MLXRunner.shared.generate(
                [LocalMessage(role: "user", content: WritingSamples.instruction(text))], tools: nil,
                options: LocalOptions(maxTokens: 600, temperature: temperature, topP: 0.9, contextTokens: 2048, thinking: false)) { ev in
                    if case .text(let s) = ev { out.add(s) }
                }
            try Task.checkCancellation()
            let said = out.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !said.isEmpty else { continue }
            let lost = WritingSamples.lost(text, in: said, names: names)
            if best == nil || lost.count < best!.lost.count { best = (said, lost) }
            if lost.isEmpty { break }
        }
        guard let best else { throw ProviderError("\(m.name) sent an empty reply.") }
        return best
    }

    private final class Words: @unchecked Sendable {
        private let lock = NSLock()
        private var s = ""
        func add(_ t: String) { lock.lock(); s += t; lock.unlock() }
        var text: String { lock.lock(); defer { lock.unlock() }; return s }
    }
}
