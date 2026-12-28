/*
 * SourceReader.swift — web pages for the models that run on this phone: how much one can
 * take in, and a light model that reads long pages for it.
 *
 * The light model only names the sentences that bear on the question (LightReading), and the
 * chosen model writes the answer from those. It is Apple's own model when that's on, which
 * takes none of the app's memory; else a small GGUF model that's downloaded and fits next to
 * the chosen one; else nobody, and the pages are ranked by the words they share with the
 * question (SourceReading). Nothing here ever goes to a cloud model.
 */

import Foundation
import HubKit
import LocalEngines
#if canImport(FoundationModels)
import FoundationModels
#endif

/// What a model on this phone has to work with.
struct PhoneModel: Sendable {
    /// Tokens its context holds, prompt and reply.
    let context: Int
    let pace: ModelPace

    /// Nil for cloud models.
    init?(_ provider: ChatProvider) {
        if let p = provider as? LocalEngineProvider {
            context = p.contextTokens
            pace = Self.pace(p.model)
        } else if let p = provider as? LocalModelProvider {
            context = p.contextTokens
            pace = Self.pace(p.model)
        } else if let p = provider as? ForgeProvider {
            context = p.contextTokens
            pace = Self.pace(p.model)
        } else if provider is AppleIntelligenceProvider {
            context = AppleIntelligence.contextTokens
            pace = AppleIntelligence.pace
        } else if provider is PCProvider {
            context = PCProvider.contextTokens
            pace = ModelPace(writes: 30, streamed: false)
        } else {
            return nil
        }
    }

    static func pace(_ m: LocalModel) -> ModelPace {
        ModelPace(writes: ModelSpeeds.measured(m.speedKey) ?? ModelFit.tokensPerSecond(m.spec, on: DeviceProfile.current) ?? 10,
                  streamed: m.engine == .flashMoE)
    }
}

/// Reads long pages for one question.
actor LightReader {
    private enum Kind { case apple, gguf(String, [String: Int]) }
    private let kind: Kind
    private let pace: ModelPace
    /// What's left of the time it may take.
    private var seconds: Double
    /// The sentences it chose, best first, for each page by its number. Pages it didn't get
    /// to, or made nothing of, aren't here.
    private(set) var picked: [Int: [Int]] = [:]

    private init(_ kind: Kind, _ pace: ModelPace, seconds: Double) { self.kind = kind; self.pace = pace; self.seconds = seconds }

    /// The light model for `provider`'s, if there is one. `tokens`: what the sources get.
    @MainActor
    static func find(for provider: ChatProvider, _ phone: PhoneModel, tokens: Int, models: [LocalModel], engine: FlashMoEEngine) async -> LightReader? {
        let seconds = LightReading.seconds(tokens: tokens, pace: phone.pace)
        if AppleIntelligence.unavailableReason == nil { return LightReader(.apple, AppleIntelligence.pace, seconds: seconds) }
        let main: LocalModel, loaded: Bool
        if let p = provider as? LocalEngineProvider {
            main = p.model
            loaded = engine.loadedPath == main.path
        } else if let p = provider as? LocalModelProvider {
            main = p.model
            let path = main.engine == .mlx ? await MLXRunner.shared.loadedPath : await LlamaRunner.shared.loadedPath
            loaded = path?.hasPrefix(main.path) ?? false
        } else {
            return nil
        }
        let small = models.filter { $0.engine == .gguf && $0.mainFile != nil && $0.path != main.path }
        let specs = small.map(\.plainSpec)
        guard let k = LightReading.pick(specs, for: main.spec, mainLoaded: loaded, on: DeviceProfile.current),
              let file = small[k].mainFile, let need = ModelFit.ramNeeded(specs[k]),
              // what's free at this moment has the last word
              MemoryRoom.free > need + 500_000_000 else { return nil }
        return LightReader(.gguf((small[k].path as NSString).appendingPathComponent(file), LoopChoice.settings(small[k], loops: 1)), PhoneModel.pace(small[k]),
                           seconds: seconds - 1)   // about a second to load
    }

    /// Chooses from a page, if it's longer than its `share` and there's time left.
    func read(_ id: Int, _ text: String, title: String, question: String, share: Int) async {
        guard !Task.isCancelled, let most = LightReading.sheetTokens(seconds: seconds, pace: pace),
              SourceReading.isLong(text, share: share) else { return }
        let start = Date()
        let page = PageText(text)
        let sheet = LightReading.sheet(page, question: question, tokens: most)
        let prompt = LightReading.prompt(page, title: title, question: question, sheet: sheet)
        let kind = kind
        let reply = try? await AnswerSession.withTimeout(seconds) { try await Self.ask(prompt, kind) }
        if let reply, let p = LightReading.picks(reply, sheet: sheet) { picked[id] = p }
        seconds -= Date().timeIntervalSince(start)
    }

    /// Lets go of its memory; the chosen model needs it next.
    func close() async {
        if case .gguf = kind { await LlamaRunner.reader.unload() }
    }

    private static func ask(_ prompt: String, _ kind: Kind) async throws -> String {
        switch kind {
        case .apple:
#if canImport(FoundationModels)
            // news is full of things it won't write about, but may choose from
            let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
            let session = LanguageModelSession(model: model, instructions: LightReading.system)
            let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: LightReading.replyTokens)
            return try await session.respond(to: prompt, options: options).content
#else
            throw ProviderError("Needs iOS 26.")
#endif
        case .gguf(let path, let settings):
            try await LlamaRunner.reader.load(path, contextTokens: 4096, settings: settings)
            let out = Said()
            try await LlamaRunner.reader.generate(
                [LocalMessage(role: "system", content: LightReading.system), LocalMessage(role: "user", content: prompt)],
                options: LocalOptions(maxTokens: LightReading.replyTokens, temperature: 0.1, contextTokens: 4096, thinking: false)
            ) { if case .text(let t) = $0 { out.text += t } }
            return out.text
        }
    }

    /// Filled by one call at a time, and read after it.
    private final class Said: @unchecked Sendable { var text = "" }
}

/// Keeps what tools give back within the context of a model on this phone.
@MainActor
enum ToolRoom {
    /// The chat's messages, with old tool results cut short when they no longer fit.
    static func fitting(_ request: ChatRequest, provider: ChatProvider) -> [Message] {
        guard let phone = PhoneModel(provider) else { return request.messages }
        let room = SourceReading.room(context: phone.context, used: TokenCount.fixed(request))
        return InReply.shorteningOldOnes(SourceReading.shorteningOldResults(request.messages, to: room), to: room)
    }

    /// Shortens a tool's result to what there's room for, or nil for cloud models.
    static func fitter(_ request: ChatRequest, provider: ChatProvider, models: [LocalModel],
                       engine: FlashMoEEngine) -> (@Sendable (ToolCall, String, [Message]) async -> String)? {
        guard let phone = PhoneModel(provider) else { return nil }
        let fixed = TokenCount.fixed(request)
        return { call, text, messages in
            var used = fixed + TokenCount.estimate(messages)
            if messages.contains(where: { !$0.attachments.isEmpty }) { used += phone.context / 4 }   // files go in as text
            let isPage = call.name == "fetch_page"
            let room = SourceReading.resultRoom(context: phone.context, used: used, pace: isPage || call.name == "web_search" ? phone.pace : nil)
            guard TokenCount.estimate(text) > room else { return text }
            let question = Self.question(messages)
            var picked: [Int]?
            if isPage, room > 300, let page = SourceReading.pageParts(text),
               let reader = await LightReader.find(for: provider, phone, tokens: room, models: models, engine: engine) {
                await reader.read(1, page.body, title: String(page.head.prefix(110)), question: question, share: room)
                picked = await reader.picked[1]
                await reader.close()
            }
            DiagnosticsCenter.shared.log("\(call.name): cut to \(room) tokens of \(phone.context)\(picked == nil ? "" : ", read by a lighter model")")
            return SourceReading.result(text, isPage: isPage, question: question, tokens: room, picked: picked)
        }
    }

    /// What the chat is after: the last question, and what was searched for because of it.
    nonisolated private static func question(_ messages: [Message]) -> String {
        let asked = messages.last { $0.role == .user }?.text ?? ""
        let searched = messages.flatMap(\.toolCalls).last { $0.name == "web_search" }?.arguments["query"]?.stringValue ?? ""
        return "\(asked.prefix(400)) \(searched)"
    }
}
