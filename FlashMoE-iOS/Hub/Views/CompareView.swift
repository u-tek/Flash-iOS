/*
 * CompareView.swift — send one message to several models at once and read
 * their answers side by side; continue the chat with the one you like.
 *
 * Each model sees the chat so far plus the new message, without tools. The
 * chosen answer becomes a new branch of the chat, on that model.
 */

import SwiftUI
import HubKit

@MainActor
@Observable
final class CompareSession {
    struct Column: Identifiable {
        let id = UUID()
        let ref: ModelRef
        var label: String
        var reply: Message?
        var error: String?
        var running = false
    }

    var columns: [Column] = []
    private var tasks: [Task<Void, Never>] = []
    var isRunning: Bool { columns.contains(where: \.running) }

    func run(prompt: String, history: [Message], system: String, providers: ProviderStore, engine: FlashMoEEngine) {
        stop()
        let messages = history + [.user(prompt)]
        for i in columns.indices {
            columns[i].reply = nil
            columns[i].error = nil
            let ref = columns[i].ref
            let resolved: ProviderFactory.Resolved
            do { resolved = try ProviderFactory.make(ref, providers: providers, engine: engine) }
            catch { columns[i].error = error.localizedDescription; continue }
            columns[i].label = resolved.label
            columns[i].running = true
            let id = columns[i].id
            let request = ChatRequest(model: ref.model, system: system, messages: messages, tools: [],
                                      maxTokens: UserDefaults.standard.object(forKey: HubSettings.maxTokensKey) as? Int,
                                      reasoning: HubSettings.reasoning)
            tasks.append(Task { [weak self] in
                let stream = Agent.run(provider: resolved.provider, request: request, tools: [], modelLabel: resolved.label,
                                       context: ToolContext(conversationId: UUID()), maxSteps: 1,
                                       saveImage: { data, mime in AttachmentStore.save(data, mimeType: mime, displayName: "Generated image") },
                                       approve: { _ in false })
                do {
                    for try await ev in stream {
                        if case .messages(let produced) = ev, let last = produced.last {
                            self?.update(id) { $0.reply = last }
                        }
                    }
                } catch is CancellationError {
                } catch {
                    self?.update(id) { $0.error = error.localizedDescription }
                }
                self?.update(id) { $0.running = false }
            })
        }
    }

    func stop() {
        tasks.forEach { $0.cancel() }
        tasks = []
        for i in columns.indices { columns[i].running = false }
    }

    private func update(_ id: UUID, _ change: (inout Column) -> Void) {
        guard let i = columns.firstIndex(where: { $0.id == id }) else { return }
        change(&columns[i])
    }
}

struct CompareView: View {
    let conversationId: UUID
    var initialPrompt: String = ""
    @Environment(ConversationStore.self) private var store
    @Environment(ProviderStore.self) private var providers
    @Environment(FlashMoEEngine.self) private var engine
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var session = CompareSession()
    @State private var prompt = ""
    @State private var sentPrompt = ""
    @State private var adding = false
    @State private var newModel: ModelRef?
    @State private var page: UUID?
    @State private var preview: ArtifactContent?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if sentPrompt.isEmpty {
                    setup
                } else {
                    results
                }
            }
            .navigationTitle("Compare models")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { session.stop(); dismiss() } }
                if !sentPrompt.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        if session.isRunning {
                            Button("Stop") { session.stop() }
                        } else {
                            Button("New question") { prompt = sentPrompt; sentPrompt = "" }
                        }
                    }
                }
            }
            .sheet(isPresented: $adding) { ModelPickerView(selection: $newModel) }
            .sheet(item: $preview) { ArtifactPreviewView(artifact: $0) }
            .onChange(of: newModel) {
                if let m = newModel, !session.columns.contains(where: { $0.ref == m }), session.columns.count < 4 {
                    session.columns.append(.init(ref: m, label: providers.label(m)))
                }
                newModel = nil
            }
            .onAppear {
                if prompt.isEmpty { prompt = initialPrompt }
                if session.columns.isEmpty, let current = store.conversation(conversationId)?.model ?? providers.resolvedDefault() {
                    session.columns.append(.init(ref: current, label: providers.label(current)))
                }
            }
        }
    }

    private var setup: some View {
        Form {
            Section {
                TextField("Message", text: $prompt, axis: .vertical).lineLimit(3...10)
            } footer: {
                Text("Each model sees this chat so far and this message. Tools are off while comparing.")
            }
            Section("Models (up to 4)") {
                ForEach(session.columns) { c in Text(c.label) }
                    .onDelete { session.columns.remove(atOffsets: $0) }
                if session.columns.count < 4 {
                    Button { adding = true } label: { Label("Add a model", systemImage: "plus") }
                }
            }
            Section {
                Button {
                    run()
                } label: {
                    Label("Ask \(session.columns.count) model\(session.columns.count == 1 ? "" : "s")", systemImage: "paperplane.fill")
                }
                .disabled(prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.columns.count < 2)
            } footer: {
                if session.columns.count < 2 { Text("Add at least one more model.") }
            }
        }
    }

    private var results: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(session.columns) { c in
                        Button { withAnimation { page = c.id } } label: {
                            HStack(spacing: 4) {
                                if c.running { ProgressView().controlSize(.mini) }
                                else if c.error != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red) }
                                Text(c.label).lineLimit(1)
                            }
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(page == c.id ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.1), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal).padding(.vertical, 8)
            }
            Text(sentPrompt).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(session.columns) { c in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                if let m = c.reply {
                                    MessageView(message: m, isStreaming: c.running,
                                                onPreview: { lang, code in preview = ArtifactContent(title: "Preview", language: lang, code: code) })
                                } else if c.running {
                                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                                }
                                if let e = c.error {
                                    Label(e, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.red)
                                }
                                if !c.running, c.reply != nil, c.error == nil {
                                    Button { continueWith(c) } label: {
                                        Label("Continue with \(c.label)", systemImage: "arrow.triangle.branch")
                                            .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.borderedProminent)
                                }
                            }
                            .padding()
                        }
                        .containerRelativeFrame(.horizontal)
                        .id(c.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $page)
        }
    }

    private func run() {
        guard let conv = store.conversation(conversationId) else { return }
        var plain = conv
        plain.toolsEnabled = false
        sentPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        page = session.columns.first?.id
        session.run(prompt: sentPrompt, history: conv.messages, system: ChatRunner.systemPrompt(plain),
                    providers: providers, engine: engine)
    }

    /// The chat so far + this question + that answer, as a new chat on that model.
    private func continueWith(_ c: CompareSession.Column) {
        guard let conv = store.conversation(conversationId), let reply = c.reply else { return }
        var copy = Conversation(title: conv.messages.isEmpty ? TitleMaker.plainTitle(sentPrompt) : conv.title + " (\(c.label))",
                                model: c.ref, toolsEnabled: conv.toolsEnabled, projectId: conv.projectId)
        copy.systemPrompt = conv.systemPrompt
        copy.messages = conv.messages + [.user(sentPrompt), reply]
        let id = store.add(copy)
        session.stop()
        dismiss()
        router.pending = .chat(id)
    }
}
