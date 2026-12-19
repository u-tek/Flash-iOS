/*
 * AnswersView.swift — an answer thread: your question, its sources, a cited answer,
 * related questions, and a follow-up box. Home opens one for each search.
 *
 * Each finished answer is saved as a chat, so it shows in the Library and can be
 * carried on there. Styling comes from Theme / Components.
 */

import SwiftUI
import SafariServices
import HubKit

struct AnswerThreadView: View {
    let session: AnswerSession
    @Binding var model: ModelRef?
    @Binding var focus: AnswerFocus
    var onOpenChat: (UUID) -> Void = { _ in }
    @Environment(ProviderStore.self) private var providers
    @Environment(FlashMoEEngine.self) private var engine
    @Environment(ConversationStore.self) private var store

    @State private var input = ""
    @State private var noAttachments: [Attachment] = []
    @State private var mode: AskMode = .search
    @State private var picking = false
    @State private var opened: URL?
    @State private var savedId: UUID?
    @FocusState private var typing: Bool

    /// "This answer" in the + menu.
    private var answerActions: [ComposerAction] {
        var out: [ComposerAction] = []
        if let id = savedId { out.append(ComposerAction(title: "Open as a chat", symbol: "bubble.left.and.bubble.right", kind: .button({ onOpenChat(id) }))) }
        if let text = shareText, !session.isRunning { out.append(ComposerAction(title: "Share", symbol: "square.and.arrow.up", kind: .share(text))) }
        return out
    }

    /// The ask box's glow: searching, reading pages, writing; red after an error.
    private var glow: Theme.Glow {
        guard let t = session.turns.last else { return Theme.Glows.search }
        if t.error != nil { return Theme.Glows.error }
        switch t.phase {
        case .searching: return Theme.Glows.search
        case .reading: return Theme.Glows.reading
        case .writing: return Theme.Glows.writing
        case .done: return Theme.Glows.search
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Space.xxl) {
                    ForEach(Array(session.turns.enumerated()), id: \.element.id) { i, t in
                        if i > 0 { Hairline() }
                        TurnView(turn: t, onOpen: { opened = $0 }, onAsk: { ask($0) })
                            .id(t.id)
                    }
                }
                .padding(.horizontal, Theme.Space.page)
                .padding(.top, Theme.Space.l)
                .padding(.bottom, Theme.Space.xxl)
                .readableWidth()
            }
            .onChange(of: session.turns.count) { _, _ in
                if let last = session.turns.last { withAnimation { proxy.scrollTo(last.id, anchor: .top) } }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Composer(text: $input, attachments: $noAttachments, mode: $mode, modes: [.search], layout: .home,
                     placeholder: "Ask a follow-up…",
                     allowsAttachments: false, focus: $focus, glow: glow,
                     actions: answerActions, actionsTitle: "This answer",
                     isRunning: session.isRunning, focused: $typing, canSend: true,
                     onSend: { ask(input) }, onStop: { session.stop() })
                .readableWidth(680)
        }
        .screenBackground()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                ModelTitle(label: providers.label(model ?? providers.resolvedDefault()),
                           color: session.isRunning ? glow.a : Theme.Glows.ready.a) { picking = true }
            }
        }
        .sheet(isPresented: $picking) { ModelPickerView(selection: $model) }
        .linkSheet($opened)
        .onChange(of: session.turns.last?.phase) { _, phase in if phase == .done { save() } }
    }

    private func ask(_ q: String) {
        guard let m = model ?? providers.resolvedDefault() else { picking = true; return }
        session.ask(q, focus: focus, model: m, providers: providers, engine: engine)
        input = ""
        typing = false
    }

    private var shareText: String? {
        let done = session.turns.filter { !$0.answer.isEmpty }
        guard !done.isEmpty else { return nil }
        return done.map { t in
            let links = t.sources.map { "[\($0.id)] \($0.title) — \($0.url)" }.joined(separator: "\n")
            return "\(t.question)\n\n\(t.answer)\n\nSources:\n\(links)"
        }.joined(separator: "\n\n———\n\n")
    }

    /// The thread as a chat in the Library: question, the search and what it found, the answer.
    private func save() {
        guard let first = session.turns.first else { return }
        let msgs = AnswerThreadView.messages(for: session.turns)
        guard !msgs.isEmpty else { return }
        if let id = savedId, store.conversation(id) != nil {
            store.update(id) { $0.messages = msgs }
        } else {
            var c = Conversation(title: TitleMaker.plainTitle(first.question), model: model ?? providers.resolvedDefault(),
                                 toolsEnabled: true, projectId: nil)
            c.messages = msgs
            savedId = store.add(c)
        }
    }

    /// Written the way web_search writes its results, so the chat shows them as sources.
    static func messages(for turns: [AnswerSession.Turn]) -> [Message] {
        var msgs: [Message] = []
        for (i, t) in turns.enumerated() where !t.answer.isEmpty {
            msgs.append(.user(t.question))
            let callId = "answer-\(i)-\(t.id.uuidString.prefix(8))"
            let args = (try? JSONSerialization.data(withJSONObject: ["query": t.question]))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            msgs.append(Message(role: .assistant, parts: [.toolCall(ToolCall(id: callId, name: "web_search", argumentsJSON: args))]))
            let results = t.sources.map { s in
                let snippet = s.snippet.replacingOccurrences(of: "\n", with: " ").prefix(240)
                return "\(s.id). \(s.title)\n   \(s.url)\n   \(snippet)"
            }.joined(separator: "\n\n")
            msgs.append(Message(role: .tool, parts: [.toolResult(ToolResult(callId: callId, name: "web_search", content: results))]))
            msgs.append(Message(role: .assistant, parts: [.text(t.answer)], modelLabel: t.model.isEmpty ? nil : t.model))
        }
        return msgs
    }
}

private struct TurnView: View {
    let turn: AnswerSession.Turn
    let onOpen: (URL) -> Void
    let onAsk: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            Text(turn.question)
                .font(Theme.Typography.question)
                .foregroundStyle(Theme.Palette.text)
                .textSelection(.enabled)
            if !turn.sources.isEmpty { SourcesSection(sources: turn.sources, onOpen: onOpen) }
            if turn.phase != .done && turn.answer.isEmpty {
                StatusPill(label: status, glow: turn.phase == .reading ? Theme.Glows.reading : Theme.Glows.search)
            }
            if !turn.answer.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    SectionLabel(title: "Answer", dot: turn.phase == .done ? Theme.Glows.ready.a : Theme.Glows.writing.a)
                    MarkdownView(text: ChatSources.linkCitations(turn.answer, turn.sources))
                        .environment(\.openURL, OpenURLAction { url in onOpen(url); return .handled })
                    if turn.phase == .done { actions }
                }
            }
            if let e = turn.error { ErrorNotice(text: e) }
            if turn.phase == .done, !turn.related.isEmpty {
                RelatedSection(questions: turn.related, onAsk: onAsk)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: Theme.Space.xs) {
            ShareLink(item: turn.question + "\n\n" + turn.answer) {
                Image(systemName: "square.and.arrow.up")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .frame(minWidth: 32, minHeight: 32)
            }
            .accessibilityLabel("Share")
            ActionIcon(symbol: "doc.on.doc", label: "Copy") { UIPasteboard.general.string = turn.answer }
            ActionIcon(symbol: "arrow.clockwise", label: "Ask again") { onAsk(turn.question) }
            Spacer(minLength: Theme.Space.s)
            if !turn.model.isEmpty {
                // the model is at the top of the screen; just what it read
                Text("\(turn.sources.filter(\.read).count) \(turn.focus == .offline ? "articles" : "pages") read")
                    .monoLabel(Theme.Palette.textTertiary).lineLimit(1)
            }
        }
        .padding(.leading, -Theme.Space.s)
    }

    private var status: String {
        switch turn.phase {
        case .searching:
            if turn.focus == .offline { return "Searching your library" }
            return "Searching \(turn.focus == .web ? "the web" : turn.focus.rawValue)"
        case .reading: return "Reading \(min(turn.sources.count, 5)) \(turn.focus == .offline ? "articles" : "pages")"
        case .writing: return "Writing"
        case .done: return ""
        }
    }
}

/// A page opened from an answer, in Safari's in-app view.
struct SafariSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}
