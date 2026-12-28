/*
 * AnswersView.swift — an answer thread: your question, its sources, a cited answer and
 * related questions. Home opens one for each search; the ask box (AskBar) asks follow-ups.
 *
 * Each finished answer is saved as a chat, so it shows in Chats and can be carried on there
 * (with files, pictures, voice or deep research). Styling comes from Theme / Components.
 */

import SwiftUI
import SafariServices
import HubKit

struct AnswerThreadView: View {
    let session: AnswerSession
    let id: UUID
    @Binding var model: ModelRef?
    /// carry on as a chat
    var onOpenChat: (UUID) -> Void = { _ in }
    @Environment(ProviderStore.self) private var providers
    @Environment(FlashMoEEngine.self) private var engine
    @Environment(ConversationStore.self) private var store
    @Environment(ChatRunner.self) private var runner
    @Environment(AppRouter.self) private var router

    @State private var picking = false
    @State private var opened: URL?
    @State private var trial: TrialSpot?
    @State private var opinion: OpinionSpot?
    @Namespace private var space
    /// the turn being read
    @State private var reading: UUID?
    @Environment(\.roomForSources) private var room
    @State private var stage = AskStage.shared
    @State private var activity = ModelActivity.shared

    private var ask: AskModel { stage.model(for: .answer(id)) }
    private var isRunning: Bool { session.turns.last.map { $0.phase != .done } ?? false }

    /// What can be done with the answer, under the model's name.
    private var answerActions: [ComposerAction] {
        var out: [ComposerAction] = []
        if !isRunning, let id = session.chat { out.append(ComposerAction(title: "Open as chat", symbol: "bubble.left.and.bubble.right", kind: .button({ onOpenChat(id) }))) }
        if let text = shareText, !isRunning { out.append(ComposerAction(title: "Share", symbol: "square.and.arrow.up", kind: .share(text))) }
        return out
    }

    /// What the light behind the ask box shows: hopping from page to page, then writing.
    private var light: LightState {
        guard let t = session.turns.last else { return .rest }
        if t.error != nil { return .error }
        switch t.phase {
        case .searching: return .reading(1, of: 5)
        case .reading: return .reading(min(t.pages, t.pagesRead + 1), of: max(1, t.pages))
        case .writing: return activity.light ?? (t.answer.isEmpty ? .thinking : .writing(0.6))
        case .done: return .rest
        }
    }

    var body: some View {
        TurnsScroll(turns: session.turns, running: isRunning, question: \.question, onCurrent: { reading = $0 },
                    onPastEnd: isRunning || router.path.count != 1 ? nil : { router.newChat() }) { t in
            TurnView(turn: t, space: space, fix: session.fix(t), openStop: ask.stop, isReady: { t.id == session.turns.last?.id && session.isReady($0) },
                     onOpen: { opened = $0 }, onCite: { cite($0) }, onAsk: { follow($0) },
                     onSettled: { session.settle(t.id, $0); session.keep() }, checks: looksInto(t), spot: spot(t))
        }
        .padding(.trailing, ask.column)
        .screenBackground()
        .navigationTitle(session.turns.first?.question ?? "Answer")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                ModelName(selection: $model, color: light == .rest ? Theme.Glows.ready.a : light.glow(rest: Theme.Glows.ready).a,
                          actions: { answerActions }) { picking = true }
                    .padding(.trailing, ask.column)   // over the answer, not over the sources beside it
            }
            .sharedBackgroundVisibility(.hidden)   // the pill has its own glass
            if room, !ask.sources.isEmpty, ask.stop == nil {
                ToolbarItem(placement: .topBarTrailing) { SourceListButton(sources: ask.sources) }
            }
        }
        .sheet(isPresented: $picking) { ModelsSheet(selection: $model) }
        .linkSheet($opened, from: space)
        .modifier(ReplyCheckSheets(trial: $trial, opinion: $opinion))
        .onAppear(perform: fillAskBox)
        .onChange(of: shownSources, initial: true) { _, s in ask.sources = s }
        .environment(\.isSealed, store.conversation(session.chat)?.sealed == true)
    }

    /// The sources of the answer being read (or the last that has some), for the column
    /// beside the page.
    private var shownSources: [AnswerSource] {
        let read = session.turns.first { $0.id == reading }
        if let read, !read.sources.isEmpty { return read.sources }
        return session.turns.last { !$0.sources.isEmpty }?.sources ?? []
    }

    /// Where its trial is found, here and in the chat this is kept as.
    private func spot(_ t: AnswerSession.Turn) -> TrialSpot? {
        t.sources.isEmpty || t.answer.isEmpty ? nil : session.chat.map { TrialSpot(chat: $0, key: t.callId) }
    }

    /// What an answer's menu can look into: what it was written from, and what the books on the phone say.
    private func looksInto(_ t: AnswerSession.Turn) -> ReplyChecks {
        var out = ReplyChecks()
        guard t.phase == .done, !t.answer.isEmpty else { return out }
        if let s = spot(t) { out.trial = { trial = s } }
        out.opinion = {
            guard BookOpinion.mayLook else { router.push(.offline); return }
            opinion = OpinionSpot(id: t.id.uuidString, reply: t.answer, question: t.question)
        }
        return out
    }

    /// A source number: its page beside the answer, or in a sheet.
    private func cite(_ s: SourceStop) {
        if room { ask.stop = ask.stop == s ? nil : s } else { opened = s.link }
    }

    /// What the ask box does on this page.
    private func fillAskBox() {
        ask.configure { a in
            a.modes = [.search, .chat, .research, .image]
            a.placeholder = "Ask a follow-up"
            a.actions = { [] }
            a.light = { light }
            a.isRunning = { isRunning }
            a.queues = true
            a.canTalk = { ask.mode == .search || !runner.isRunning }
            a.waiting = { session.waiting }
            a.onSendNow = { session.sendNow($0) }
            a.onDrop = { session.drop($0) }
            a.onSend = send
            a.context = { session.turns.suffix(2).map { $0.question + "\n" + $0.answer }.joined(separator: "\n") }
            a.onTyping = { t in
                guard a.mode.fitting(t) == .search, let m = model ?? providers.resolvedDefault(), !isRunning else { return }
                AnswerSession.typing(t, after: session.turns, focus: stage.focus, model: m, providers: providers, engine: engine)
            }
            a.onCursor = {
                guard a.mode == .search, let m = model ?? providers.resolvedDefault(), !isRunning else { return }
                AnswerSession.typing("", after: session.turns, focus: stage.focus, model: m, providers: providers, engine: engine, cursor: true)
            }
            a.onStop = { session.stop() }
            a.onVoice = {
                stage.takeCursorOut()
                VoiceStage.shared.start(asChat()) { if let id = session.chat { onOpenChat(id) } }
            }
        }
    }

    private func send() {
        let text = ask.text.trimmingCharacters(in: .whitespacesAndNewlines), atts = ask.attachments
        guard !text.isEmpty || !atts.isEmpty else { return }
        let mode = ask.mode.fitting(text)
        if mode == .search { follow(text); return }
        // files, deep research, pictures and things to make or do carry on as a chat, with this answer in it
        let chat = asChat()
        ask.text = ""; ask.attachments = []; ask.mode = .search
        stage.takeCursorOut()
        stage.sent()
        runner.submit(text, attachments: atts, mode: mode, in: chat)
        onOpenChat(chat)
    }

    /// Search again, with this thread as context.
    private func follow(_ q: String) {
        guard let m = model ?? providers.resolvedDefault() else { picking = true; return }
        session.submit(q, focus: stage.focus, model: m, providers: providers, engine: engine)
        ask.text = ""
        stage.takeCursorOut()
        stage.sent()
        router.lastInteraction = Date()
    }

    /// The chat this thread is kept as (a new one if there's none yet).
    private func asChat() -> UUID {
        if let id = session.chat, store.conversation(id) != nil { return id }
        return store.create(model: model ?? providers.resolvedDefault(), toolsEnabled: true)
    }

    private var shareText: String? {
        let done = session.turns.filter { !$0.answer.isEmpty }
        guard !done.isEmpty else { return nil }
        return done.map { t in
            let links = t.sources.map { "[\($0.id)] \($0.title) — \($0.url)" }.joined(separator: "\n")
            return "\(t.question)\n\n\(t.answer)\n\nSources:\n\(links)"
        }.joined(separator: "\n\n———\n\n")
    }

    /// Written the way web_search writes its results, so the chat shows them as sources.
    static func messages(for turns: [AnswerSession.Turn]) -> [Message] {
        var msgs: [Message] = []
        for (i, t) in turns.enumerated() where !t.answer.isEmpty || i == turns.count - 1 {
            msgs.append(.user(t.question))
            if t.answer.isEmpty {   // still being answered, or it didn't work
                if let e = t.error {
                    var m = Message(role: .assistant, parts: [], modelLabel: t.model.isEmpty ? nil : t.model, error: e)
                    m.trouble = t.trouble
                    msgs.append(m)
                }
                continue
            }
            if t.sources.isEmpty {   // answered without a search
                msgs.append(Message(role: .assistant, parts: [.text(t.answer)], modelLabel: t.model.isEmpty ? nil : t.model))
                continue
            }
            let callId = t.callId
            let args = (try? JSONSerialization.data(withJSONObject: ["query": t.question]))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            msgs.append(Message(role: .assistant, parts: [.toolCall(ToolCall(id: callId, name: "web_search", argumentsJSON: args))]))
            let results = t.sources.map { s in
                let snippet = (s.quote.map { "“\($0)”" } ?? s.snippet).replacingOccurrences(of: "\n", with: " ").prefix(400)
                return "\(s.id). \(s.title)\n   \(s.url)\n   \(snippet)"
            }.joined(separator: "\n\n")
            msgs.append(Message(role: .tool, parts: [.toolResult(ToolResult(callId: callId, name: "web_search", content: results))]))
            var reply = Message(role: .assistant, parts: [.text(t.answer)], modelLabel: t.model.isEmpty ? nil : t.model)
            reply.doubts = t.doubts.isEmpty ? nil : t.doubts
            msgs.append(reply)
        }
        return msgs
    }
}

private struct TurnView: View {
    let turn: AnswerSession.Turn
    /// a page grows out of the source that was tapped
    let space: Namespace.ID
    var fix: Fix?
    var openStop: SourceStop?
    let isReady: (String) -> Bool
    let onOpen: (URL) -> Void
    let onCite: (SourceStop) -> Void
    let onAsk: (String) -> Void
    let onSettled: (Int) -> Void
    var checks = ReplyChecks()
    var spot: TrialSpot?
    @Environment(\.briefReplies) private var brief
    @Environment(\.roomForSources) private var room
    @State private var preview: ArtifactContent?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Text(turn.question)
                .font(Theme.Typography.question)
                .foregroundStyle(Theme.Palette.textSecondary)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
            if turn.phase != .done { LiveStatusLine(fallback: status, fallbackColor: color, usesModel: turn.phase == .writing) }
            // the pages come first while they're read, and go under the answer once it's there
            if !turn.sources.isEmpty, turn.answer.isEmpty, !room { SourcesSection(sources: turn.sources, of: turn.id, space: space, onOpen: onOpen).transition(.opacity) }
            if !turn.answer.isEmpty {
                ReplyText(id: turn.id, text: turn.answer, asked: turn.question, sources: turn.sources, doubts: turn.doubts,
                          streaming: turn.phase == .writing, openStop: openStop,
                          onPreview: { lang, code in preview = ArtifactContent(title: InReply.name(lang, code) ?? "Page", language: lang, code: code) },
                          onCite: onCite, onSettled: onSettled)
                    .environment(\.askedFor, turn.question)
                    .sheet(item: $preview) { ArtifactPreviewView(artifact: $0) }
                    .environment(\.openURL, OpenURLAction { url in onOpen(url); return .handled })
            }
            if let e = turn.trouble?.line ?? turn.error { TroubleLine(text: e, trouble: turn.trouble, fix: fix).transition(TroubleLine.comes) }
            if turn.phase == .done, !ReplyText.isCut(turn.answer, asked: turn.question, brief: brief) {
                if !turn.sources.isEmpty, !turn.answer.isEmpty, !room { SourcesSection(sources: turn.sources, of: turn.id, space: space, onOpen: onOpen).transition(.opacity) }
                if !turn.answer.isEmpty { actions.transition(.opacity) }
                if let spot, let open = checks.trial { TrialLine(spot: spot, open: open) }
                if !turn.related.isEmpty { RelatedSection(questions: turn.related, isReady: isReady, onAsk: onAsk).transition(.opacity) }
            }
        }
        .animation(Theme.Motion.quick, value: turn.phase)
        .animation(Theme.Motion.quick, value: turn.sources.count)
    }

    private var actions: some View {
        HStack(spacing: Theme.Space.xs) {
            ShareLink(item: turn.question + "\n\n" + turn.answer) { ActionIcon.icon("square.and.arrow.up") }
                .buttonStyle(.press)
                .accessibilityLabel("Share")
            CopyIcon { turn.answer }
            ActionIcon(symbol: "arrow.clockwise", label: "Ask again") { onAsk(turn.question) }
            Menu {
                if let f = checks.trial { Button("What made it say that", systemImage: "text.magnifyingglass", action: f) }
                if let f = checks.opinion { Button("Second opinion", systemImage: "books.vertical", action: f) }
            } label: { ActionIcon.icon("ellipsis") }
            .accessibilityLabel("More")
            Spacer(minLength: 0)
        }
        .padding(.leading, -13)   // the icon, not its 44 pt target, lines up with the text
    }

    private var color: Color {
        switch turn.phase {
        case .searching, .reading: return Theme.Glows.reading.a
        case .writing: return turn.answer.isEmpty ? Theme.Glows.thinking.a : Theme.Glows.writing.a
        case .done: return Theme.Glows.ready.a
        }
    }

    private var status: String {
        switch turn.phase {
        case .searching:
            if turn.focus == .offline { return "Searching your library" }
            return "Searching \(turn.focus == .web ? "the web" : turn.focus.rawValue)"
        case .reading:
            return "Reading \(turn.focus == .offline ? "article" : "page") \(min(turn.pages, turn.pagesRead + 1)) of \(turn.pages)"
        case .writing: return turn.answer.isEmpty ? "Thinking" : "Writing"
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
