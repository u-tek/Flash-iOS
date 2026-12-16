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

    func send(_ text: String, attachments: [Attachment], in convId: UUID) {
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
        start(convId)
    }

    /// Make an image straight from a prompt with the image generator from Settings.
    func createImage(_ prompt: String, in convId: UUID) {
        guard !isRunning else { return }
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { return }
        store.update(convId) { c in
            c.messages.append(.user(p))
            if c.messages.count == 1 { c.title = TitleMaker.plainTitle(p) }
        }
        activeConversation = convId
        status = "Creating an image…"
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let (data, mime) = try await ImageGen.generate(prompt: p, size: nil, providers: self.providers)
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
            self.task = nil
        }
    }

    /// Drop the last reply (and its tool steps) and ask again.
    func regenerate(_ convId: UUID) {
        guard !isRunning else { return }
        store.update(convId) { c in
            while let last = c.messages.last, last.role != .user { c.messages.removeLast() }
        }
        start(convId)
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

    private func start(_ convId: UUID) {
        guard let conv = store.conversation(convId) else { return }
        guard let ref = conv.model ?? providers.resolvedDefault() else {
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
        let system = Self.systemPrompt(conv, withTime: !(resolved.provider is LocalEngineProvider), smallContext: small)
        let agentTools = (conv.toolsEnabled && resolved.supportsTools) ? tools.enabledTools() : []
        var request = ChatRequest(model: ref.model, system: system, messages: base, tools: agentTools.map(\.spec),
                                  maxTokens: UserDefaults.standard.object(forKey: HubSettings.maxTokensKey) as? Int,
                                  reasoning: HubSettings.reasoning)
        request.nativeWebSearch = conv.toolsEnabled && agentTools.isEmpty && resolved.supportsTools
            && UserDefaults.standard.bool(forKey: "hub.nativeSearch")
        activeConversation = convId
        status = LocalKVState.status
        let ctx = ToolContext(conversationId: convId)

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
                                   context: ctx, maxSteps: 16,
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
            self.activeConversation = nil
            self.status = nil
            self.task = nil
        }
    }

    private func appendError(_ text: String, _ convId: UUID) {
        store.update(convId) { $0.messages.append(Message(role: .assistant, parts: [], error: text)) }
    }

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
