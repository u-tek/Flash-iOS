/*
 * HubChatView.swift — a conversation: your questions, the replies under them, and what the
 * model is doing. The ask box is AskBar (one for the whole app); this page fills it in.
 */

import SwiftUI
import HubKit

struct HubChatView: View {
    let conversationId: UUID
    @Environment(ConversationStore.self) private var store
    @Environment(ProviderStore.self) private var providers
    @Environment(ChatRunner.self) private var runner
    @Environment(AppRouter.self) private var router

    @State private var showModelPicker = false
    @State private var showRegenPicker = false
    @State private var regenModel: ModelRef?
    @State private var preview: ArtifactContent?
    @State private var shelf = SiteShelf.shared
    /// the site that's open over the chat (beside it when there's room: `ask.site`)
    @State private var openSite: Site?
    @State private var showSystemPrompt = false
    @State private var editing: UUID?
    @State private var showCompare = false
    @State private var voiceMode = false
    @State private var activity = ModelActivity.shared
    @State private var stage = AskStage.shared
    /// the turn being read
    @State private var reading: UUID?
    @State private var opened: URL?
    @Environment(\.roomForSources) private var room
    @Environment(\.hasPanel) private var hasPanel

    private var ask: AskModel { stage.model(for: .chat(conversationId)) }
    private var conversation: Conversation? { store.conversation(conversationId) }
    private var isActive: Bool { runner.activeConversation == conversationId || UIDemo.isStreaming(conversationId) }

    /// the widget this chat changes (WidgetChatFrame)
    private var widget: UUID? { WidgetShelf.shared.doc(conversation?.widgetId)?.id }

    private var modelLabel: String { providers.label(conversation?.model ?? providers.resolvedDefault()) }

    /// Words of the reply have started to arrive.
    private var isWriting: Bool {
        guard let last = conversation?.messages.last else { return false }
        return last.role == .assistant && !last.text.isEmpty
    }

    /// What the light behind the ask box shows.
    private var light: LightState {
        if isActive {
            if let l = activity.light { return l }
            let art = LocalDiffusion.shared
            if art.isBusy { return .image(Double(art.step) / Double(max(1, art.stepCount))) }
            // cloud models report no phase: thinking until words arrive
            return isWriting ? .writing(0.6) : .thinking
        }
        if let last = conversation?.messages.last, last.role == .assistant, last.error != nil { return .error }
        return .rest
    }

    /// The status line's words when the model reports nothing: a tool at work, a picture
    /// coming in, or a cloud model.
    private var fallbackStatus: String { ChatsNow.doing(runner, writing: isWriting) }

    var body: some View {
        let msgs = conversation?.messages ?? []
        Group {
            if msgs.isEmpty, widget != nil || conversation?.waiting.isEmpty == false {
                Color.clear
            } else if msgs.isEmpty {
                EmptyChatView(onSuggestion: { ask.text = $0; stage.putCursorIn() })
            } else {
                TurnsScroll(turns: ChatTurn.split(msgs), running: isActive, question: { msgs[$0.range.lowerBound].text },
                            onCurrent: { reading = $0 }) { turn in
                    turnView(turn, msgs)
                }
                .padding(.trailing, ask.column)
                .onChange(of: shownSources(msgs), initial: true) { _, s in ask.sources = s }
            }
        }
        .modifier(WidgetChatFrame(widget: widget, chat: conversationId))
        .screenBackground()
        .navigationTitle(conversation?.title ?? "Chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if widget == nil {   // a widget's chat has the widget's name
                ToolbarItem(placement: .principal) {
                    // the model, with a dot in the colour of what it's doing; tap to change it
                    ModelTitle(label: modelLabel, color: light == .rest ? Theme.Glows.ready.a : light.glow(rest: Theme.Glows.ready).a) {
                        showModelPicker = true
                    }
                    .padding(.trailing, ask.column)   // over the text, not over the sources beside it
                }
                .sharedBackgroundVisibility(.hidden)   // the pill has its own glass
            }
            if room, !ask.sources.isEmpty, ask.stop == nil, ask.site == nil {
                ToolbarItem(placement: .topBarTrailing) { SourceListButton(sources: ask.sources) }
            }
            if hasPanel, router.path.count == 1, widget == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { router.newChat() } label: { Image(systemName: "square.and.pencil") }.accessibilityLabel("New chat")
                }
            }
            if !isActive, let r = msgs.last(where: { $0.research != nil }) {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: r.text, subject: Text(conversation?.title ?? "Report")) { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Share the report")
                }
            }
        }
        .sheet(isPresented: $showModelPicker) {
            ModelPickerView(selection: Binding(
                get: { conversation?.model ?? providers.resolvedDefault() },
                set: { ref in store.update(conversationId, touch: false) { $0.model = ref } }))
        }
        .sheet(isPresented: $showRegenPicker) { ModelPickerView(selection: $regenModel) }
        .onChange(of: regenModel) { _, ref in
            guard let ref else { return }
            regenModel = nil
            runner.regenerate(conversationId, with: ref)
        }
        .sheet(item: $preview) { ArtifactPreviewView(artifact: $0) }
        .fullScreenCover(item: $openSite) { s in SiteWindow(id: s.id) { openSite = nil } }
        .onChange(of: shelf.site(of: conversationId)?.at) { _, at in
            // made just now: it opens by itself where it doesn't cover the chat
            if room, isActive, at != nil, UIDemo.scene != "site-chat", let s = shelf.site(of: conversationId) { ask.site = s.id }
        }
        .sheet(isPresented: $showCompare) { CompareView(conversationId: conversationId, initialPrompt: ask.text) }
        .sheet(isPresented: $showSystemPrompt) { SystemPromptSheet(conversationId: conversationId) }
        .fullScreenCover(isPresented: $voiceMode) { VoiceModeView(conversationId: conversationId) }
        .linkSheet($opened)
        .alert("Allow this action?", isPresented: Binding(get: { runner.approvalRequest != nil && isActive },
                                                          set: { if !$0 { runner.answerApproval(false) } })) {
            Button("Allow") { runner.answerApproval(true) }
            Button("Deny", role: .cancel) { runner.answerApproval(false) }
        } message: {
            if let c = runner.approvalRequest { Text("\(c.name)\n\(c.argumentsJSON)") }
        }
        .task { await providers.refreshLocalModels() }
        .onAppear {
            fillAskBox()
            store.opened(conversationId)
            Tonight.shared.seen(chat: conversationId)
            if WidgetShelf.shared.talks == conversationId { WidgetShelf.shared.talks = nil; voiceMode = true }
            if UIDemo.isOn { UIDemo.siteToOpen = { s in if room { ask.site = s.id } else { openSite = s } } }
        }
        .onDisappear { store.closed(conversationId) }
    }

    /// What the ask box does on this page.
    private func fillAskBox() {
        ask.configure { a in
            if a.version == 0 { a.mode = .chat }
            a.modes = widget == nil ? [.chat, .research, .image] : [.chat]
            a.placeholder = widget != nil ? "Change anything" : (conversation?.messages.isEmpty ?? true) ? nil : "Ask a follow-up"
            a.attachments += router.takeAttachments(for: conversationId)
            a.actionsTitle = widget == nil ? "This chat" : "This widget"
            a.actions = { widget == nil ? chatActions : widgetActions }
            a.light = { light }
            a.isRunning = { isActive }
            a.queues = true
            a.canTalk = { !runner.isRunning }
            a.waiting = { conversation?.waiting ?? [] }
            a.canSendNow = { runner.canSendNow(in: conversationId) }
            a.onSendNow = { runner.sendNow($0, in: conversationId) }
            a.onDrop = { runner.drop($0, in: conversationId) }
            a.onSend = send
            a.context = { (conversation?.messages.suffix(6) ?? []).map(\.text).joined(separator: "\n") }
            a.onTyping = { t in
                guard a.mode == .chat, editing == nil else { return }
                runner.typing(t, in: conversationId, attachments: a.attachments)
            }
            a.onCursor = {
                guard a.mode == .chat, editing == nil else { return }
                runner.typing("", in: conversationId, attachments: a.attachments, cursor: true)
            }
            a.onStop = { runner.stop() }
            a.onVoice = { stage.takeCursorOut(); voiceMode = true }
        }
    }

    // MARK: messages

    /// A question, what the model is doing about it, and the reply.
    private func turnView(_ turn: ChatTurn, _ msgs: [Message]) -> some View {
        let isLast = turn.range.upperBound == msgs.count
        let first = msgs[turn.range.lowerBound]
        let asked = first.role == .user ? first.text : nil
        return VStack(alignment: .leading, spacing: Theme.Space.l) {
            ForEach(turn.range.map { msgs[$0] }.enumerated().map { (i: turn.range.lowerBound + $0.offset, m: $0.element) }, id: \.m.id) { i, m in
                let last = i == msgs.count - 1, running = runner.isRunning
                let results = results(after: i, in: msgs)
                let sources = m.role == .assistant && !m.text.isEmpty ? ChatSources.sources(before: i, in: msgs) : []
                let stop = ask.stop.flatMap { $0.reply == m.id ? $0 : nil }
                // the others stand still while words come in for one
                Settled(key: Row(place: i, message: m, results: results, sources: sources, asked: asked, streaming: isActive && last,
                                 last: last, running: running, room: room, stop: stop)) {
                MessageView(message: m,
                            toolResults: results,
                            sources: sources,
                            asked: asked,
                            isStreaming: isActive && last,
                            isLatest: last,
                            onPreview: { lang, code in
                                preview = ArtifactContent(title: title(for: lang, code: code), language: lang, code: code)
                            },
                            onRegenerate: last && !running ? { runner.regenerate(conversationId) } : nil,
                            onRegenerateWith: last && !running && m.role == .assistant ? { showRegenPicker = true } : nil,
                            onEdit: running ? nil : { editing = m.id; ask.text = m.text; stage.putCursorIn() },
                            onBranch: running || m.role != .assistant ? nil : { branch(at: i) },
                            onOpenArtifact: { id in
                                if room { ask.site = ask.site == id ? nil : id } else { openSite = shelf.site(id) }
                            },
                            openStop: stop,
                            onCite: { s in if room { ask.stop = ask.stop == s ? nil : s } else { opened = s.link } },
                            onSettled: { settle($0, in: m.id) })
                }
                .equatable()
                if m.role == .user, isLast, isActive {
                    LiveStatusLine(fallback: fallbackStatus, fallbackColor: light.glow(rest: Theme.Glows.thinking).a,
                                   usesModel: ResearchCenter.shared.status == nil)
                }
            }
        }
        .animation(Theme.Motion.quick, value: isActive)
    }

    /// What a message's looks depend on.
    private struct Row: Equatable, Sendable {
        var place: Int
        var message: Message
        var results: [String: ToolResult]
        var sources: [AnswerSource]
        var asked: String?
        var streaming: Bool, last: Bool, running: Bool, room: Bool
        var stop: SourceStop?
    }

    /// The sources of the reply being read (or the last that has some), for the column beside
    /// the page.
    private func shownSources(_ msgs: [Message]) -> [AnswerSource] {
        guard room, !isActive else { return ask.sources }
        let turns = ChatTurn.split(msgs)
        func of(_ t: ChatTurn) -> [AnswerSource] {
            guard let i = t.range.last(where: { msgs[$0].role == .assistant && !msgs[$0].text.isEmpty }) else { return [] }
            if let r = msgs[i].research.flatMap({ ResearchFiles.report($0) }) { return ReportText.sources(r) }
            return ChatSources.sources(before: i, in: msgs)
        }
        if let t = turns.first(where: { $0.id == reading }) {
            let s = of(t)
            if !s.isEmpty { return s }
        }
        for t in turns.reversed() {
            let s = of(t)
            if !s.isEmpty { return s }
        }
        return []
    }

    /// A doubted word was checked online and holds: its mark goes for good.
    private func settle(_ k: Int, in message: UUID) {
        store.update(conversationId, touch: false) { c in
            guard let i = c.messages.firstIndex(where: { $0.id == message }), c.messages[i].doubts?.indices.contains(k) == true else { return }
            c.messages[i].doubts?[k].settled = true
        }
    }

    private func branch(at i: Int) {
        if let id = store.branch(conversationId, at: i) { router.pending = .chat(id) }
    }

    private func results(after i: Int, in msgs: [Message]) -> [String: ToolResult] {
        guard msgs[i].role == .assistant, i + 1 < msgs.count, msgs[i + 1].role == .tool else { return [:] }
        return Dictionary(msgs[i + 1].toolResults.map { ($0.callId, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func title(for lang: String, code: String) -> String {
        if let r = code.range(of: "<title>(.*?)</title>", options: [.regularExpression, .caseInsensitive]) {
            return String(code[r]).replacingOccurrences(of: "</?title>", with: "", options: [.regularExpression, .caseInsensitive])
        }
        switch lang.lowercased() {
        case "svg", "xml-svg": return "Drawing"
        case "mermaid": return "Diagram"
        default: return "Page"
        }
    }

    private func send() {
        let text = ask.text, atts = ask.attachments, mode = ask.mode
        if editing != nil, runner.isRunning { return }   // it changes the chat the reply is for
        ask.text = ""
        ask.attachments = []
        ask.placeholder = widget == nil ? "Ask a follow-up" : "Change anything"
        stage.takeCursorOut()
        stage.sent()
        router.lastInteraction = Date()
        if let id = editing {
            editing = nil
            runner.edit(id, newText: text, in: conversationId)
            return
        }
        runner.submit(text, attachments: atts, mode: mode, in: conversationId)
        if mode == .research { ask.mode = .chat }
    }

    /// "This widget" in the + menu.
    private var widgetActions: [ComposerAction] {
        [ComposerAction(title: ModelTitle.short(modelLabel), symbol: "cpu", kind: .button({ showModelPicker = true })),
         ComposerAction(title: "Delete widget", symbol: "trash", kind: .button({
             guard let widget else { return }
             if !router.path.isEmpty { router.path.removeLast() }
             WidgetShelf.shared.delete(widget)
         }))]
    }

    /// "This chat" in the + menu.
    private var chatActions: [ComposerAction] {
        var out: [ComposerAction] = [
            ComposerAction(title: "Tools", symbol: "wrench.and.screwdriver",
                           kind: .toggle(Binding(get: { conversation?.toolsEnabled ?? true },
                                                 set: { v in store.update(conversationId, touch: false) { $0.toolsEnabled = v } }))),
            ComposerAction(title: "Instructions for this chat", symbol: "text.quote", kind: .button({ showSystemPrompt = true })),
            ComposerAction(title: "Compare models", symbol: "rectangle.split.2x1", kind: .button({ showCompare = true }),
                           disabled: runner.isRunning),
        ]
        // not while it streams: the export is the whole chat
        if let conv = conversation, !conv.messages.isEmpty, !isActive {
            out.append(ComposerAction(title: "Share chat", symbol: "square.and.arrow.up", kind: .share(ChatExport.markdown(conv))))
            out.append(ComposerAction(title: "Copy chat", symbol: "doc.on.doc", kind: .button({ UIPasteboard.general.string = ChatExport.markdown(conv) })))
        }
        return out
    }
}

enum ChatExport {
    static func markdown(_ c: Conversation) -> String {
        var out = "# \(c.title)\n\n"
        for m in c.messages {
            switch m.role {
            case .user: out += "**You:** \(m.text)\n\n"
            case .assistant:
                if !m.text.isEmpty { out += "**\(m.modelLabel ?? "Assistant"):** \(m.text)\n\n" }
                for call in m.toolCalls { out += "> used \(call.name) \(call.argumentsJSON)\n\n" }
                if let e = m.error { out += "> error: \(e)\n\n" }
            default: break
            }
        }
        return out
    }
}

/// A question and everything that came back for it.
private struct ChatTurn: Identifiable {
    /// its first message
    let id: UUID
    let range: Range<Int>

    static func split(_ msgs: [Message]) -> [ChatTurn] {
        var starts = msgs.indices.filter { msgs[$0].role == .user }
        if !msgs.isEmpty, starts.first != 0 { starts.insert(0, at: 0) }
        return starts.enumerated().map { k, s in
            ChatTurn(id: msgs[s].id, range: s..<(k + 1 < starts.count ? starts[k + 1] : msgs.count))
        }
    }
}

/// A chat with nothing in it yet: the greeting and a few fresh suggestions, gathered above
/// the ask box like on Home.
private struct EmptyChatView: View {
    let onSuggestion: (String) -> Void
    @State private var suggestions = HomeSuggestions.shared

    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach([3, 1, 0], id: \.self) { n in
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    Spacer(minLength: 0)
                    Text("What’s on your mind?").font(Theme.Typography.display()).tracking(-1)
                        .foregroundStyle(Theme.Palette.text)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    VStack(spacing: 0) {
                        ForEach(suggestions.items.prefix(n), id: \.text) { item in
                            SuggestionRow(text: item.text) { onSuggestion(item.text) }
                        }
                    }
                }
                .padding(.horizontal, Theme.Space.page)
                .frame(maxWidth: 680, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .roomForAskBox()
    }
}

private struct SystemPromptSheet: View {
    let conversationId: UUID
    @Environment(ConversationStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("e.g. Answer like a patient tutor.", text: $text, axis: .vertical).lineLimit(4...12)
                }
            }
            .navigationTitle("Instructions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.update(conversationId, touch: false) { $0.systemPrompt = text.isEmpty ? nil : text }
                        dismiss()
                    }
                }
            }
            .onAppear { text = store.conversation(conversationId)?.systemPrompt ?? "" }
        }
        .presentationDetents([.medium, .large])
    }
}
