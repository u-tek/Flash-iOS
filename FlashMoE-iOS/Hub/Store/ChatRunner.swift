/*
 * ChatRunner.swift — sends a chat turn to the chosen model, runs tools, and
 * streams the reply into the conversation store.
 */

import Foundation
import Observation
import HubKit

@MainActor
@Observable
final class ChatRunner {
    /// Chat currently generating (one at a time).
    private(set) var activeConversation: UUID?
    /// Short status line ("Searching the web…").
    private(set) var status: String?
    private var task: Task<Void, Never>?

    /// Pending approval request for a tool with side effects.
    var approvalRequest: ToolCall?
    private var approvalContinuation: CheckedContinuation<Bool, Never>?

    let store: ConversationStore
    let providers: ProviderStore
    let engine: FlashMoEEngine
    let tools: ToolRegistry

    init(store: ConversationStore, providers: ProviderStore, engine: FlashMoEEngine, tools: ToolRegistry) {
        self.store = store; self.providers = providers; self.engine = engine; self.tools = tools
    }

    var isRunning: Bool { activeConversation != nil }

    func send(_ text: String, attachments: [Attachment], in convId: UUID, research: Bool = false) {
        guard !isRunning else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty else { return }
        store.update(convId) { c in
            c.messages.append(.user(trimmed, attachments: attachments))
            if c.messages.count == 1 {
                let t = trimmed.isEmpty ? (attachments.first?.displayName ?? "Attachment") : trimmed
                c.title = TitleMaker.plainTitle(t)
            }
        }
        start(convId, research: research)
    }

    /// Make an image straight from a prompt with the image generator from Settings.
    /// Attached photos are edited; with none, a follow-up edits the chat's newest image.
    func createImage(_ prompt: String, attachments: [Attachment] = [], in convId: UUID) {
        guard !isRunning else { return }
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { return }
        let source = attachments.contains { $0.kind == .image } ? attachments : ImageGen.recentImages(in: store.conversation(convId))
        let inputs = ImageGen.inputs(from: source)
        store.update(convId) { c in
            c.messages.append(.user(p, attachments: attachments))
            if c.messages.count == 1 { c.title = TitleMaker.plainTitle(p) }
        }
        activeConversation = convId
        status = inputs.isEmpty ? "Creating an image…" : "Editing the image…"
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let (data, mime) = try await ImageGen.generate(prompt: p, size: nil, providers: self.providers, inputs: inputs)
                try Task.checkCancellation()
                let a = AttachmentStore.save(data, mimeType: mime, displayName: "Generated image")
                self.store.update(convId) { $0.messages.append(Message(role: .assistant, parts: a.map { [.generatedImage($0)] } ?? [], modelLabel: "Image")) }
            } catch is CancellationError {
            } catch {
                self.appendError(error.localizedDescription, convId)
            }
            self.store.flush()
            self.activeConversation = nil
            self.status = nil
            ModelActivity.post(nil)
            self.task = nil
        }
    }

    /// Drop the last reply (and its tool steps) and ask again, optionally with another
    /// model for this one reply (the chat keeps its own model).
    func regenerate(_ convId: UUID, with model: ModelRef? = nil) {
        guard !isRunning else { return }
        let thrownAway = store.conversation(convId)?.messages.last(where: { $0.role == .assistant && $0.error == nil })?.modelLabel
        ModelRatings.shared.noteRedo(model: thrownAway)
        store.update(convId) { c in
            while let last = c.messages.last, last.role != .user { c.messages.removeLast() }
        }
        start(convId, model: model)
    }

    /// Replace a user message's text and continue from there.
    func edit(_ messageId: UUID, newText: String, in convId: UUID) {
        guard !isRunning else { return }
        store.update(convId) { c in
            guard let i = c.messages.firstIndex(where: { $0.id == messageId }) else { return }
            let atts = c.messages[i].attachments
            c.messages.removeSubrange(i...)
            c.messages.append(.user(newText, attachments: atts))
        }
        start(convId)
    }

    func stop() {
        task?.cancel()
        engine.cancel()
        if let c = approvalContinuation { approvalContinuation = nil; approvalRequest = nil; c.resume(returning: false) }
    }

    func answerApproval(_ ok: Bool) {
        approvalRequest = nil
        approvalContinuation?.resume(returning: ok)
        approvalContinuation = nil
    }

    private func requestApproval(_ call: ToolCall) async -> Bool {
        await withCheckedContinuation { cont in
            approvalContinuation = cont
            approvalRequest = call
        }
    }

    private func start(_ convId: UUID, research: Bool = false, model: ModelRef? = nil) {
        guard let conv = store.conversation(convId) else { return }
        guard let ref = model ?? conv.model ?? providers.resolvedDefault() else {
            appendError("Pick a model first: add an API key in Settings, or download an on-device model.", convId)
            return
        }
        let resolved: ProviderFactory.Resolved
        do { resolved = try ProviderFactory.make(ref, providers: providers, engine: engine) }
        catch { appendError(error.localizedDescription, convId); return }

        if conv.model == nil { store.update(convId, touch: false) { $0.model = ref } }
        let base = conv.messages
        // On-device models keep the chat in their KV cache: a system prompt that changes
        // every minute would force a full re-read, so they get the date without the time.
        let small = resolved.provider is LocalEngineProvider || resolved.provider is AppleIntelligenceProvider
        var system = Self.systemPrompt(conv, withTime: !(resolved.provider is LocalEngineProvider), smallContext: small)
        if research {
            guard resolved.supportsTools, !small else {
                appendError("Deep research needs a cloud model that can use tools (for example GPT, Claude or Gemini). Switch models from the ⋯ menu.", convId)
                return
            }
            if !conv.toolsEnabled { system += "\n\n" + ToolRegistry.guidance }
            system += "\n\n" + Self.researchInstructions
        }
        var agentTools = ((conv.toolsEnabled || research) && resolved.supportsTools) ? tools.enabledTools() : []
        if small {
            // small context: core tools, plus groups the chat has asked for (stable per chat, so the KV cache holds)
            agentTools = ToolRegistry.compactSet(agentTools, userTexts: base.filter { $0.role == .user }.map(\.text))
        }
        var request = ChatRequest(model: ref.model, system: system, messages: base, tools: agentTools.map(\.spec),
                                  maxTokens: UserDefaults.standard.object(forKey: HubSettings.maxTokensKey) as? Int,
                                  reasoning: HubSettings.reasoning)
        request.nativeWebSearch = conv.toolsEnabled && agentTools.isEmpty && resolved.supportsTools
            && UserDefaults.standard.bool(forKey: "hub.nativeSearch")
        activeConversation = convId
        status = LocalKVState.status
        let ctx = ToolContext(conversationId: convId)

        if research { BackgroundRun.requestNotifications() }
        BackgroundRun.begin(title: research ? "Researching" : "Working on a reply", long: research || !agentTools.isEmpty) { [weak self] in
            self?.stop()
        }
        task = Task { [weak self] in
            guard let self else { return }
            // models that read only text get PDFs, photos and recordings as text
            let toExtract = base.filter { $0.role == .user }.flatMap(\.attachments)
                .filter { AttachmentText.needsExtraction($0, modelReadsFiles: resolved.supportsAttachments) }
            if !toExtract.isEmpty {
                self.status = "Reading attachments…"
                for a in toExtract { await AttachmentText.prepare(a) }
                self.status = LocalKVState.status
            }
            let stream = Agent.run(provider: resolved.provider, request: request, tools: agentTools, modelLabel: resolved.label,
                                   context: ctx, maxSteps: research ? 40 : 16,
                                   saveImage: { data, mime in AttachmentStore.save(data, mimeType: mime, displayName: "Generated image") },
                                   approve: { [weak self] call in await self?.requestApproval(call) ?? false })
            do {
                for try await ev in stream {
                    switch ev {
                    case .messages(let produced):
                        self.store.update(convId) { $0.messages = base + produced }
                        if self.status?.hasPrefix("Loading") == true || LocalKVState.status != nil { self.status = LocalKVState.status }
                    case .toolStarted(let call):
                        self.status = self.tools.statusText(for: call)
                        BackgroundRun.step(self.status)
                    case .toolFinished:
                        self.status = nil
                    }
                }
            } catch {
                self.store.update(convId) { c in
                    if let i = c.messages.indices.last, c.messages[i].role == .assistant {
                        if c.messages[i].error == nil { c.messages[i].error = error.localizedDescription }
                    } else {
                        c.messages.append(Message(role: .assistant, parts: [], modelLabel: resolved.label, error: error.localizedDescription))
                    }
                }
            }
            self.store.update(convId) { c in
                // drop an empty trailing assistant message left by a cancel
                if let last = c.messages.last, last.role == .assistant, last.parts.isEmpty, last.error == nil { c.messages.removeLast() }
            }
            if !Task.isCancelled {
                TitleMaker.titleIfNeeded(convId, store: self.store, provider: resolved.provider, model: ref.model)
            }
            self.store.flush()
            let finished = self.store.conversation(convId)?.messages.last
            BackgroundRun.end(success: !Task.isCancelled,
                              notify: Task.isCancelled ? nil : (finished?.error ?? finished?.text).flatMap { $0.isEmpty ? nil : $0 })
            self.activeConversation = nil
            self.status = nil
            self.task = nil
        }
    }

    private func appendError(_ text: String, _ convId: UUID) {
        store.update(convId) { $0.messages.append(Message(role: .assistant, parts: [], error: text)) }
    }

    static let researchInstructions = """
    Deep research mode: the user wants a thorough, well-sourced answer to this message. Work in steps.
    1. Break the question into 3-6 sub-questions.
    2. For each, search the web several times with different wording, and open and read the most useful pages \
    in full rather than relying on snippets. Prefer primary sources: official documentation, papers, filings, data.
    3. Keep going until each important point is backed by at least two independent sources, or note that it's \
    disputed. Expect 10-25 tool calls; don't stop after one search.
    4. Then write the report: a title; a 3-5 sentence answer up front; sections with headings; a table where \
    comparing things helps; what's uncertain or conflicting; and a numbered Sources list with URLs. Cite sources \
    inline as [1], [2] matching that list. Be concrete and don't pad.
    """

    static func systemPrompt(_ conv: Conversation, withTime: Bool = true, smallContext: Bool = false) -> String {
        var parts: [String] = []
        let custom = (conv.systemPrompt ?? "").isEmpty ? HubSettings.systemPrompt : conv.systemPrompt!
        if !custom.isEmpty { parts.append(custom) }
        let df = DateFormatter()
        df.dateStyle = .full
        df.timeStyle = withTime ? .short : .none
        parts.append("Current date\(withTime ? " and time" : ""): \(df.string(from: Date())). The user is on an iPhone; keep formatting readable on a narrow screen.")
        if let mem = MemoryStore.promptSection { parts.append(mem) }
        if let p = ProjectStore.shared.project(conv.projectId) {
            // on-device models have small contexts: list the files, don't paste them
            parts.append(ProjectStore.shared.promptSection(p, inlineBudget: smallContext ? 0 : 60_000))
        }
        if conv.toolsEnabled {
            parts.append(ToolRegistry.guidance)
        }
        return parts.joined(separator: "\n\n")
    }
}
