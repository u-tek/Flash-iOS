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
    /// the reply another model writes again
    @State private var rewriting: UUID?
    @State private var regenModel: ModelRef?
    @State private var preview: ArtifactContent?
    /// the reply something is asked about beside the chat
    @State private var side: SideSpot?
    @State private var trial: TrialSpot?
    @State private var opinion: OpinionSpot?
    @State private var shelf = SiteShelf.shared
    /// what the menu behind "…" opens
    @State private var list = InboxState()
    @State private var writing: PromptDraft?
    @State private var work = LiveWork.shared
    @State private var stage = AskStage.shared
    /// the turn being read
    @State private var reading: UUID?
    @State private var opened: URL?
    @Environment(\.roomForSources) private var room
    @AppStorage(SideListButton.key) private var listOpen = true
    @Environment(\.crease) private var crease
    @Environment(\.hasPanel) private var hasPanel

    private var ask: AskModel { stage.model(for: .chat(conversationId)) }
    private var conversation: Conversation? { store.conversation(conversationId) }
    private var isActive: Bool { runner.activeConversation == conversationId }

    /// the widget this chat changes (WidgetChatFrame)
    private var widget: UUID? { WidgetShelf.shared.doc(conversation?.widgetId)?.id }

    /// the profile this chat changes (ProfileChat)
    private var profile: UUID? { ProfileShelf.shared.profile(conversation?.profileId)?.id }

    private var isSealed: Bool { conversation?.sealed == true }
    private var isDark: Bool { conversation?.isDark == true }
    private var chatModel: Binding<ModelRef?> {
        Binding(get: { Seal.model(of: conversation) },
                set: { ref in store.update(conversationId, touch: false) { $0.model = ref; $0.auto = false } })
    }
    /// Nil in chats that belong to something: those keep the model they have.
    private var auto: Binding<Bool>? {
        guard widget == nil, profile == nil, conversation?.companionId == nil else { return nil }
        return Binding(get: { conversation?.auto ?? false }, set: { on in store.update(conversationId, touch: false) { $0.auto = on } })
    }
    private var modelLabel: String { providers.label(Seal.model(of: conversation)) }

    /// Words of the reply have started to arrive.
    private var isWriting: Bool {
        guard let last = conversation?.messages.last else { return false }
        return last.role == .assistant && !last.text.isEmpty
    }

    /// What the light behind the ask box shows.
    private var light: LightState { .chat(conversation, isActive: isActive) }

    /// A site is being made in this chat: its card shows the code.
    private var isBuilding: Bool { shelf.site(of: conversationId).map { shelf.stages[$0.id] != nil } ?? false }

    /// The status line's words when the model reports nothing: a tool at work, a picture
    /// coming in, or a cloud model.
    private var fallbackStatus: String { ChatsNow.doing(runner, writing: isWriting) }

    var body: some View {
        // worked out once for the whole page, not for each question on it
        let msgs = conversation?.messages ?? [], turns = ChatTurn.split(msgs), stop = foundStop(msgs, turns)
        let newest = Self.newestSites(msgs), newestProfile = msgs.last { $0.toolCalls.contains { $0.name == ProfileEditTool.name } }?.id
        Group {
            if msgs.isEmpty {
                Color.clear
            } else {
                TurnsScroll(turns: turns, running: isActive, question: { msgs[$0.range.lowerBound].text },
                            stop: stop, onStop: { ChatStop.shared.arrived(stop?.id) },
                            onCurrent: { reading = $0 }) { turn in
                    turnView(turn, msgs, newest, newestProfile)
                }
                .padding(.trailing, ask.column)
                .onChange(of: shownSources(msgs, turns), initial: true) { _, s in ask.sources = s }
                .modifier(GoesWith(ask: ask, kinds: goesWith(msgs), newest: isActive ? nil : conversation.flatMap { BesideChat.aside($0) }))
            }
        }
        .modifier(WordPlace(chat: conversationId, isOn: widget == nil && profile == nil && conversation?.companionId == nil))
        .modifier(WidgetChatFrame(widget: widget, chat: conversationId))
        .modifier(SealedPage(isSealed: isSealed, isDark: isDark, changed: { if isDark { ask.alone() }; fillAskBox() }))
        .environment(\.isProfileChat, conversation?.profileId != nil)
        .environment(\.askNext, { says in runner.submit(says, attachments: [], mode: .chat, in: conversationId) })
        .screenBackground()
        .navigationTitle(conversation?.title ?? "Chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if room, !ask.sources.isEmpty, ask.stop == nil, ask.site == nil, ask.beside == nil, ask.drawn == nil, !ask.hasTabs {
                ToolbarItem(placement: .topBarTrailing) { SourceListButton(sources: ask.sources) }
            }
            if hasPanel || !listOpen, router.path.count == 1, widget == nil {   // else the list beside it has the button
                ToolbarItem(placement: .topBarTrailing) {
                    Button { router.newChat() } label: { Image(systemName: "square.and.pencil") }.accessibilityLabel("New chat")
                }
            }
            if widget == nil {   // a widget's chat has the widget's name
                ModelBar(column: ask.column) {
                    ModelName(selection: chatModel, auto: auto, chat: conversationId) { showModelPicker = true }
                        .environment(\.isSealed, isSealed).environment(\.isAfterDark, isDark)
                } more: { isBar in
                    ChatMore(chat: conversationId, isBar: isBar, list: list, writing: $writing)
                }
            }
        }
        .modifier(ChatMoreSheets(chat: conversationId, list: list, writing: $writing))
        .sheet(isPresented: $showModelPicker) {
            ModelsSheet(selection: chatModel).environment(\.isSealed, isSealed)
        }
        .sheet(isPresented: $showRegenPicker) { ModelsSheet(selection: $regenModel).environment(\.isSealed, isSealed) }
        .onChange(of: regenModel) { _, ref in
            guard let ref, let reply = rewriting else { return }
            regenModel = nil
            rewrite(reply, with: ref)
        }
        .modifier(OpenedLarge(content: $preview, chat: conversationId, ask: ask, hasRoom: room && widget == nil))
        .onChange(of: shelf.site(of: conversationId)?.at) { _, at in
            // made just now: it opens by itself where it doesn't cover the chat
            if room, isActive, at != nil, let s = shelf.site(of: conversationId) { ask.drawn = nil; ask.cameByOpening = true; ask.site = s.id }
        }
        .linkSheet($opened)
        .sheet(item: $side) { SideSheet(spot: $0) }
        .modifier(ReplyCheckSheets(trial: $trial, opinion: $opinion))
        .task { if providers.localModels.isEmpty { await providers.refreshLocalModels() } }
        .onAppear {
            fillAskBox()
            store.opened(conversationId)
            Tonight.shared.seen(chat: conversationId)
            if WidgetShelf.shared.talks == conversationId { WidgetShelf.shared.talks = nil; VoiceStage.shared.start(conversationId) }
        }
        .onDisappear { store.closed(conversationId) }
    }

    private var modes: [AskMode] {
        guard widget == nil, profile == nil else { return [.chat] }
        guard let c = conversation, c.sealed else { return [.chat, .research, .image] }
        return Seal.mayDraw(c) ? [.chat, .image] : [.chat]
    }

    /// What the ask box does on this page.
    private func fillAskBox() {
        ask.configure { a in
            if a.version == 0 { a.mode = .chat }
            a.modes = modes
            if !a.modes.contains(a.mode) { a.mode = .chat }
            a.placeholder = widget != nil || profile != nil ? "Change anything" : nil
            a.attachments += router.takeAttachments(for: conversationId)
            a.chat = conversationId
            a.actions = { widget == nil ? [] : widgetActions }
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
                guard a.mode == .chat, a.editing == nil else { return }
                runner.typing(t, in: conversationId, attachments: a.attachments)
            }
            a.onCursor = {
                guard a.mode == .chat, a.editing == nil else { return }
                runner.typing("", in: conversationId, attachments: a.attachments, cursor: true)
            }
            a.onStop = { runner.stop() }
            a.onVoice = { stage.takeCursorOut(); VoiceStage.shared.start(conversationId) }
            a.chips = { [weak a] typing in
                if let a, a.editing != nil { return [AskChip(title: "Stop editing", symbol: "xmark") { a.editing = nil; a.text = a.wasTyped }] }
                if let p = conversation?.profileId { return ProfileChat.chips(p, conversationId, typing) }
                return a.flatMap { m in m.site.map { SiteTalk.chips(m, site: $0, typing) } } ?? MoodDesk.shared.chip(conversation)
            }
            a.over = { WordPanel.over(conversationId) }
        }
    }

    // MARK: messages

    /// Where a search led to in this chat (ChatRows).
    private func foundStop(_ msgs: [Message], _ turns: [ChatTurn]) -> TurnStop<UUID>? {
        guard let s = ChatStop.shared.waits(in: conversationId), let m = msgs.first(where: { $0.id == s.message }),
              let turn = turns.first(where: { t in msgs[t.range].contains { $0.id == s.message } }) else { return nil }
        let first = msgs[turn.range.lowerBound]
        let block = ChatStop.block(of: m, asked: first.role == .user ? first.text : nil, words: s.words)
        return TurnStop(id: s.id, turn: turn.id, spot: block.map { ReadingPlace.Spot(reply: m.id, block: $0) })
    }

    /// "Quiz me on this", for a reply that says something.
    private func quiz(about m: Message) -> (() -> Void)? {
        guard m.role == .assistant, !m.text.isEmpty, conversation?.widgetId == nil, conversation?.profileId == nil else { return nil }
        return { router.push(.quiz(QuizStore.shared.about(m, in: conversationId))) }
    }

    /// A question, what the model is doing about it, and the reply.
    private func turnView(_ turn: ChatTurn, _ msgs: [Message], _ newest: [UUID: UUID], _ newestProfile: UUID?) -> some View {
        let isLast = turn.range.upperBound == msgs.count, fix = isLast ? conversation.flatMap { Fixes.fix(for: $0) } : nil
        let first = msgs[turn.range.lowerBound]
        let asked = first.role == .user ? first.text : nil
        let splits = store.splits[conversationId] ?? [:]
        // the reply its buttons stand under, once it's done
        let closes: Int? = isLast && isActive ? nil : turn.range.last { msgs[$0].role == .assistant && (!msgs[$0].text.isEmpty || $0 == msgs.count - 1) }
        return VStack(alignment: .leading, spacing: Theme.Space.l) {
            ForEach(turn.range.map { msgs[$0] }.enumerated().map { (i: turn.range.lowerBound + $0.offset, m: $0.element) }, id: \.m.id) { i, m in
                let last = i == msgs.count - 1, running = runner.isRunning
                let results = results(after: i, in: msgs)
                let sources = m.role == .assistant && !m.text.isEmpty ? ChatSources.sources(before: i, in: msgs) : []
                let stop = ask.stop.flatMap { $0.reply == m.id ? $0 : nil }
                let isNewest = newest.values.contains(m.id)
                let checks = isActive && last ? ReplyChecks() : looksInto(i, msgs, asked)
                let hasButtons = m.role == .user ? isLast : i == closes
                let rewrites = !running && (last || m.role == .assistant && hasButtons && widget == nil && profile == nil)
                // the others stand still while words come in for one
                Settled(key: Row(place: i, message: m, results: results, sources: sources, asked: asked, streaming: isActive && last,
                                 last: last, hasButtons: hasButtons, running: running, room: room, isNewest: isNewest || m.id == newestProfile, fix: last ? fix?.word : nil, stop: stop)) {
                MessageView(message: m,
                            toolResults: results,
                            sources: sources,
                            asked: asked,
                            isStreaming: isActive && last,
                            isLatest: last,
                            hasButtons: hasButtons,
                            fix: last ? fix : nil,
                            onPreview: { lang, code in
                                preview = ArtifactContent(title: InReply.name(lang, code) ?? title(for: lang, code: code), language: lang, code: code)
                            },
                            onRegenerate: rewrites ? { rewrite(m.id) } : nil,
                            onRegenerateWith: rewrites && m.role == .assistant ? { rewriting = m.id; showRegenPicker = true } : nil,
                            onEdit: running ? nil : { edit(m) },
                            onBranch: running || widget != nil || profile != nil ? nil : m.role == .assistant ? { branch(at: i) } : m.role == .user ? { anotherWay(m) } : nil,
                            onSide: m.role == .assistant && !(isActive && last) && !m.text.isEmpty && widget == nil && profile == nil ? { askAside(m.id) } : nil,
                            onQuiz: isActive && last ? nil : quiz(about: m),
                            checks: checks,
                            onOpenArtifact: { id in
                                stage.takeCursorOut()
                                router.openSite(id, room: room, grows: newest[id] == m.id)
                            },
                            onOpenFile: openFile,
                            hasNewestSite: isNewest,
                            hasNewestProfile: m.id == newestProfile,
                            openStop: stop,
                            onCite: { s in if room { ask.drawn = nil; ask.stop = ask.stop == s ? nil : s } else { opened = s.link } },
                            onSettled: { settle($0, in: m.id) })
                }
                .equatable()
                // a question comes up out of the ask box
                .modifier(Arrives(from: CGSize(width: 0, height: 90), scale: 0.94, once: m.id.uuidString, isOn: m.role == .user && isLast && isActive))
                if m.role == .assistant, !(isActive && last), m.text.count > 20, m.research == nil, sources.isEmpty {
                    let files = msgs[..<i].flatMap(\.attachments).filter(FileRef.reads)
                    if !files.isEmpty { FilePlaceChip(reply: m, files: files, open: openFile) }
                }
                if m.role == .assistant, !(isActive && last) {
                    SideLines(spot: SideSpot(chat: conversationId, message: m.id), splits: (splits[m.id] ?? []).compactMap { store.conversation($0) }.filter { !$0.messages.isEmpty },
                              from: conversation?.splitFrom.flatMap { $0.message == m.id ? store.conversation($0.chat) : nil },
                              onSide: { askAside(m.id) }, open: { router.pending = .chat($0) })
                    TrialLine(spot: TrialDesk.spot(conversationId, i, msgs)) { trial = TrialDesk.spot(conversationId, i, msgs) }
                }
                if m.role == .user, isLast, isActive {
                    LiveStatusLine(fallback: fallbackStatus, fallbackColor: light.glow(rest: Theme.Glows.thinking).a,
                                   usesModel: ResearchCenter.shared.status == nil,
                                   opens: widget == nil && work.doing != nil && (work.doing != .words || isBuilding))
                    if let r = ResearchCenter.shared.run, r.chat == conversationId, let pages = PageMarks(r.job) { PagesLine(pages: pages).padding(.top, Theme.Space.m) }
                }
            }
            if isLast, isActive, widget == nil, !isBuilding { LiveCallRow() }
        }
        .animation(Theme.Motion.quick, value: isActive)
    }

    /// What a reply's menu can look into: what it was written from, and what the books on the phone say.
    private func looksInto(_ i: Int, _ msgs: [Message], _ asked: String?) -> ReplyChecks {
        let m = msgs[i]
        var out = ReplyChecks()
        guard m.role == .assistant, !m.text.isEmpty, widget == nil, profile == nil, conversation?.companionId == nil else { return out }
        if TrialDesk.canTry(i, in: msgs) { out.trial = { trial = TrialDesk.spot(conversationId, i, msgs) } }
        if BookOpinion.mayLook { out.opinion = { opinion = OpinionSpot(id: m.id.uuidString, reply: m.text, question: asked ?? "") } }
        return out
    }

    /// A question on the side: beside the chat when there's room for both, else over it.
    private func askAside(_ message: UUID) {
        let spot = SideSpot(chat: conversationId, message: message)
        guard room, crease.way == .book else { side = spot; return }
        withAnimation(Theme.Motion.page) { ask.alone(); ask.aside = spot }
    }

    /// What there is to choose from beside the chat.
    private func goesWith(_ msgs: [Message]) -> [BesideKind] {
        guard widget == nil, profile == nil, conversation?.companionId == nil, !isDark else { return [] }
        var out: [BesideKind] = []
        if shelf.site(of: conversationId) != nil { out.append(.page) }
        if ask.beside != nil || msgs.contains(where: { $0.attachments.contains(where: FileRef.reads) }) { out.append(.file) }
        out.append(.sources)   // when there are some
        if msgs.contains(where: { $0.role == .assistant && !$0.text.isEmpty }) { out.append(.aside) }
        return out
    }

    private func openFile(_ file: FileRef, _ place: FileReading.Place?) {
        stage.takeCursorOut()
        FileDesk.on(file).chat = conversationId
        if let place { FileDesk.on(file).show(place) }
        router.openBeside(.file(file), room: room, closes: place == nil)
    }

    /// The message with a site's newest card: the ones before it are only a line.
    private static func newestSites(_ msgs: [Message]) -> [UUID: UUID] {
        var out: [UUID: UUID] = [:]
        for m in msgs { for case .artifact(let id, _) in m.parts { out[id] = m.id } }
        return out
    }

    /// What a message's looks depend on.
    private struct Row: Equatable, Sendable {
        var place: Int
        var message: Message
        var results: [String: ToolResult]
        var sources: [AnswerSource]
        var asked: String?
        var streaming: Bool, last: Bool, hasButtons: Bool, running: Bool, room: Bool, isNewest: Bool
        var fix: String?
        var stop: SourceStop?
    }

    /// The sources of the reply being read (or the last that has some), for the column beside
    /// the page.
    private func shownSources(_ msgs: [Message], _ turns: [ChatTurn]) -> [AnswerSource] {
        guard room, !isActive else { return ask.sources }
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

    /// The question comes into the box to be sent again; what was typed there waits.
    private func edit(_ m: Message) {
        if ask.editing == nil { ask.wasTyped = ask.text }
        ask.editing = m.id
        ask.text = m.text
        stage.putCursorIn()
    }

    /// The chat up to this question, with the question in the box to put another way.
    private func anotherWay(_ m: Message) {
        guard let id = store.split(conversationId, before: m.id) else { return }
        let box = stage.model(for: .chat(id))
        box.text = m.text; box.attachments = m.attachments
        router.pending = .chat(id)
    }

    /// Writes a reply again. With more after it that happens in a new chat, so nothing here is lost.
    private func rewrite(_ reply: UUID, with model: ModelRef? = nil) {
        guard let msgs = conversation?.messages, let i = msgs.firstIndex(where: { $0.id == reply }) else { return }
        if !msgs[i...].contains(where: { $0.role == .user && $0.id != reply }) { runner.regenerate(conversationId, with: model); return }
        guard let id = store.branch(conversationId, at: i) else { return }
        runner.regenerate(id, with: model)
        router.pending = .chat(id)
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
        let text = ask.text, atts = ask.attachments, mode = ask.mode, editing = ask.editing
        if editing != nil, runner.isRunning { return }   // it changes the chat the reply is for
        if editing == nil, atts.isEmpty, mode == .search || mode == .chat, AppDesk.shared.obey(text, chat: conversationId) != nil {
            ask.text = ""; stage.takeCursorOut(); stage.sent()
            return
        }
        ask.text = ""
        ask.attachments = []
        if editing == nil, mode == .chat, let site = ask.site {   // it's about the site that's open beside it
            SiteTalk.tell(text, atts, ask, site: site)
            return
        }
        stage.takeCursorOut()
        stage.sent()
        router.lastInteraction = Date()
        if let id = editing {
            ask.editing = nil; ask.text = ask.wasTyped
            runner.edit(id, newText: text, adding: atts, in: conversationId)
            return
        }
        runner.submit(text, attachments: atts, mode: mode, in: conversationId)
    }

    /// What can be done with the widget, in the + menu.
    private var widgetActions: [ComposerAction] {
        [ComposerAction(title: ModelTitle.short(modelLabel), symbol: "cpu", run: { showModelPicker = true }),
         ComposerAction(title: "Delete widget", symbol: "trash", run: {
             guard let widget else { return }
             if !router.path.isEmpty { router.path.removeLast() }
             WidgetShelf.shared.delete(widget)
         })]
    }
}

/// What's in a sealed chat's page knows that it is, and the ask box offers only what may be done there.
private struct SealedPage: ViewModifier {
    let isSealed: Bool
    let isDark: Bool
    let changed: () -> Void
    func body(content: Content) -> some View {
        content.environment(\.isSealed, isSealed).environment(\.isAfterDark, isDark)
            .onChange(of: isSealed) { changed() }
            .onChange(of: isDark) { changed() }
    }
}

extension EnvironmentValues {
    /// The page belongs to a chat nothing may leave: no cloud models to pick, no icons fetched for its sources.
    @Entry var isSealed = false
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

/// What the other half of the opened Duo can show beside this chat, for the one that shows it (SourceColumnHost).
private struct GoesWith: ViewModifier {
    let ask: AskModel
    let kinds: [BesideKind]
    /// the newest reply that's done
    let newest: SideSpot?

    func body(content: Content) -> some View {
        content
            .onChange(of: kinds, initial: true) { _, k in ask.goesWith = k }
            // the chat went on: so does what's asked on the side
            .onChange(of: newest) { _, n in if ask.aside != nil, let n { ask.aside = n } }
    }
}
