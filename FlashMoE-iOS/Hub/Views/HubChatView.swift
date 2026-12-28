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
    /// the reply something is asked about beside the chat
    @State private var side: SideSpot?
    @State private var trial: TrialSpot?
    @State private var opinion: OpinionSpot?
    @State private var shelf = SiteShelf.shared
    @State private var showSystemPrompt = false
    @State private var editing: UUID?
    @State private var activity = ModelActivity.shared
    @State private var work = LiveWork.shared
    @State private var stage = AskStage.shared
    /// the turn being read
    @State private var reading: UUID?
    @State private var opened: URL?
    @Environment(\.roomForSources) private var room
    @Environment(\.crease) private var crease
    @Environment(\.hasPanel) private var hasPanel

    private var ask: AskModel { stage.model(for: .chat(conversationId)) }
    private var conversation: Conversation? { store.conversation(conversationId) }
    private var isActive: Bool { runner.activeConversation == conversationId || UIDemo.isStreaming(conversationId) }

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
        let msgs = conversation?.messages ?? [], stop = foundStop(msgs)
        Group {
            if msgs.isEmpty, widget != nil || conversation?.waiting.isEmpty == false {
                Color.clear
            } else if msgs.isEmpty {
                EmptyChatView()
            } else {
                TurnsScroll(turns: ChatTurn.split(msgs), running: isActive, question: { msgs[$0.range.lowerBound].text },
                            stop: stop, onStop: { ChatStop.shared.arrived(stop?.id) },
                            onCurrent: { reading = $0 },
                            onPastEnd: widget == nil && !isActive && router.path.count == 1 ? { router.newChat() } : nil) { turn in
                    turnView(turn, msgs)
                }
                .padding(.trailing, ask.column)
                .onChange(of: shownSources(msgs), initial: true) { _, s in ask.sources = s }
                .modifier(GoesWith(ask: ask, kinds: goesWith(msgs), report: isActive || isDark ? nil : msgs.last { $0.research != nil },
                                    newest: isActive ? nil : conversation.flatMap { BesideChat.aside($0) }))
            }
        }
        .modifier(RoomForMood(chat: conversation))
        .modifier(WordPlace(chat: conversationId, isOn: widget == nil && profile == nil && conversation?.companionId == nil))
        .modifier(WidgetChatFrame(widget: widget, chat: conversationId))
        .modifier(SealedPage(isSealed: isSealed, isDark: isDark, changed: { if isDark { ask.alone() }; fillAskBox() }))
        .environment(\.isProfileChat, conversation?.profileId != nil)
        .environment(\.askNext, { says in runner.submit(says, attachments: [], mode: .chat, in: conversationId) })
        .screenBackground()
        .navigationTitle(conversation?.title ?? "Chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if widget == nil {   // a widget's chat has the widget's name
                ToolbarItem(placement: .principal) {
                    ModelName(selection: chatModel, color: light == .rest ? Theme.Glows.ready.a : light.glow(rest: Theme.Glows.ready).a,
                              actions: { chatActions }, auto: auto,
                              why: AutoPick.shared.why[conversationId] ?? conversation?.messages.last(where: { $0.role == .assistant })?.why) { showModelPicker = true }
                    .environment(\.isSealed, isSealed).environment(\.isAfterDark, isDark)
                    .padding(.trailing, ask.column)   // over the text, not over the sources beside it
                }
                .sharedBackgroundVisibility(.hidden)   // the pill has its own glass
            }
            if room, !ask.sources.isEmpty, ask.stop == nil, ask.site == nil, ask.beside == nil, ask.drawn == nil, !ask.hasTabs {
                ToolbarItem(placement: .topBarTrailing) { SourceListButton(sources: ask.sources) }
            }
            if hasPanel, router.path.count == 1, widget == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { router.newChat() } label: { Image(systemName: "square.and.pencil") }.accessibilityLabel("New chat")
                }
            }
            if !isActive, !isDark, !(room && ask.hasTabs), let r = msgs.last(where: { $0.research != nil }) {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: r.text, subject: Text(conversation?.title ?? "Report")) { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Share the report")
                }
            }
        }
        .sheet(isPresented: $showModelPicker) {
            ModelsSheet(selection: chatModel).environment(\.isSealed, isSealed)
        }
        .sheet(isPresented: $showRegenPicker) { ModelsSheet(selection: $regenModel).environment(\.isSealed, isSealed) }
        .onChange(of: regenModel) { _, ref in
            guard let ref else { return }
            regenModel = nil
            runner.regenerate(conversationId, with: ref)
        }
        .modifier(OpenedLarge(content: $preview, chat: conversationId, ask: ask, hasRoom: room && widget == nil))
        .onChange(of: shelf.site(of: conversationId)?.at) { _, at in
            // made just now: it opens by itself where it doesn't cover the chat
            if room, isActive, at != nil, UIDemo.scene != "site-chat", let s = shelf.site(of: conversationId) { ask.drawn = nil; ask.cameByOpening = true; ask.site = s.id }
        }
        .sheet(isPresented: $showSystemPrompt) { SystemPromptSheet(conversationId: conversationId) }
        .linkSheet($opened)
        .sheet(item: $side) { SideSheet(spot: $0) }
        .modifier(ReplyCheckSheets(trial: $trial, opinion: $opinion))
        .task { await providers.refreshLocalModels() }
        .onAppear {
            fillAskBox()
            store.opened(conversationId)
            Tonight.shared.seen(chat: conversationId)
            if WidgetShelf.shared.talks == conversationId { WidgetShelf.shared.talks = nil; VoiceStage.shared.start(conversationId) }
            if UIDemo.isOn, let s = UIDemo.sideSpot, s.chat == conversationId { side = s }
            if UIDemo.isOn { UIDemo.siteToOpen = { s in router.openSite(s.id, room: room, grows: false) } }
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
            a.placeholder = widget != nil || profile != nil ? "Change anything" : (conversation?.messages.isEmpty ?? true) ? nil : "Ask a follow-up"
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
                guard a.mode == .chat, editing == nil else { return }
                runner.typing(t, in: conversationId, attachments: a.attachments)
            }
            a.onCursor = {
                guard a.mode == .chat, editing == nil else { return }
                runner.typing("", in: conversationId, attachments: a.attachments, cursor: true)
            }
            a.onStop = { runner.stop() }
            a.onVoice = { stage.takeCursorOut(); VoiceStage.shared.start(conversationId) }
            a.chips = { [weak a] typing in
                if let p = conversation?.profileId { return ProfileChat.chips(p, conversationId, typing) }
                return a.flatMap { m in m.site.map { SiteTalk.chips(m, site: $0, typing) } } ?? MoodDesk.shared.chip(conversation)
            }
            a.over = { WordPanel.over(conversationId) ?? MoodDesk.shared.panel(conversation) }
        }
    }

    // MARK: messages

    /// Where a search led to in this chat (ChatRows).
    private func foundStop(_ msgs: [Message]) -> TurnStop<UUID>? {
        guard let s = ChatStop.shared.waits(in: conversationId), let m = msgs.first(where: { $0.id == s.message }),
              let turn = ChatTurn.split(msgs).first(where: { t in msgs[t.range].contains { $0.id == s.message } }) else { return nil }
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
    private func turnView(_ turn: ChatTurn, _ msgs: [Message]) -> some View {
        let isLast = turn.range.upperBound == msgs.count, fix = isLast ? conversation.flatMap { Fixes.fix(for: $0) } : nil
        let first = msgs[turn.range.lowerBound]
        let asked = first.role == .user ? first.text : nil
        let newest = Self.newestSites(msgs), splits = store.splits[conversationId] ?? [:]
        let newestProfile = msgs.last { $0.toolCalls.contains { $0.name == ProfileEditTool.name } }?.id
        return VStack(alignment: .leading, spacing: Theme.Space.l) {
            ForEach(turn.range.map { msgs[$0] }.enumerated().map { (i: turn.range.lowerBound + $0.offset, m: $0.element) }, id: \.m.id) { i, m in
                let last = i == msgs.count - 1, running = runner.isRunning
                let results = results(after: i, in: msgs)
                let sources = m.role == .assistant && !m.text.isEmpty ? ChatSources.sources(before: i, in: msgs) : []
                let stop = ask.stop.flatMap { $0.reply == m.id ? $0 : nil }
                let isNewest = newest.values.contains(m.id)
                let checks = isActive && last ? ReplyChecks() : looksInto(i, msgs, asked)
                // the others stand still while words come in for one
                Settled(key: Row(place: i, message: m, results: results, sources: sources, asked: asked, streaming: isActive && last,
                                 last: last, running: running, room: room, isNewest: isNewest || m.id == newestProfile, fix: last ? fix?.word : nil, stop: stop)) {
                MessageView(message: m,
                            toolResults: results,
                            sources: sources,
                            asked: asked,
                            isStreaming: isActive && last,
                            isLatest: last,
                            fix: last ? fix : nil,
                            onPreview: { lang, code in
                                preview = ArtifactContent(title: InReply.name(lang, code) ?? title(for: lang, code: code), language: lang, code: code)
                            },
                            onRegenerate: last && !running ? { runner.regenerate(conversationId) } : nil,
                            onRegenerateWith: last && !running && m.role == .assistant ? { showRegenPicker = true } : nil,
                            onEdit: running ? nil : { editing = m.id; ask.text = m.text; stage.putCursorIn() },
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
        out.opinion = {
            guard BookOpinion.mayLook else { router.push(.offline); return }
            opinion = OpinionSpot(id: m.id.uuidString, reply: m.text, question: asked ?? "")
        }
        return out
    }

    /// A question on the side: beside the chat when there's room for both, else over it.
    private func askAside(_ message: UUID) {
        let spot = SideSpot(chat: conversationId, message: message)
        guard room, crease.way == .book else { side = spot; return }
        withAnimation(Theme.Motion.page) { ask.site = nil; ask.beside = nil; ask.drawn = nil; ask.stop = nil; ask.cameByOpening = false; ask.aside = spot }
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
        var streaming: Bool, last: Bool, running: Bool, room: Bool, isNewest: Bool
        var fix: String?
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

    /// The chat up to this question, with the question in the box to put another way.
    private func anotherWay(_ m: Message) {
        guard let id = store.split(conversationId, before: m.id) else { return }
        let box = stage.model(for: .chat(id))
        box.text = m.text; box.attachments = m.attachments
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
        let text = ask.text, atts = ask.attachments, mode = ask.mode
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
        ask.placeholder = widget == nil && profile == nil ? "Ask a follow-up" : "Change anything"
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

    /// What can be done with the widget, in the tray.
    private var widgetActions: [ComposerAction] {
        [ComposerAction(title: ModelTitle.short(modelLabel), symbol: "cpu", kind: .button({ showModelPicker = true })),
         ComposerAction(title: "Delete widget", symbol: "trash", kind: .button({
             guard let widget else { return }
             if !router.path.isEmpty { router.path.removeLast() }
             WidgetShelf.shared.delete(widget)
         }))]
    }

    /// Nothing leaves a sealed chat but to the user's own PC. This switch is the only thing that opens it again.
    private var sealing: [ComposerAction] {
        guard let c = conversation, Seal.fits(c) else { return [] }
        let on = Binding(get: { conversation?.sealed ?? false }, set: { v in if v { Seal.close(conversationId) } else { Seal.open(byHand: conversationId) } })
        return [ComposerAction(title: "Sealed", symbol: "lock", kind: .toggle(on))]
    }

    /// What can be done with the chat, under the model's name.
    private var chatActions: [ComposerAction] {
        var out: [ComposerAction] = [
            ComposerAction(title: "Tools", symbol: "wrench.and.screwdriver",
                           kind: .toggle(Binding(get: { conversation?.toolsEnabled ?? true },
                                                 set: { v in store.update(conversationId, touch: false) { $0.toolsEnabled = v } }))),
            ComposerAction(title: "Instructions", symbol: "text.quote", kind: .button({ showSystemPrompt = true })),
        ]
        if !isDark {
            out.append(ComposerAction(title: "Compare", symbol: "rectangle.split.2x1", kind: .button({ stage.takeCursorOut(); router.push(.compare(conversationId)) }),
                                      disabled: runner.isRunning || conversation?.messages.isEmpty != false && ask.isEmpty))
        }
        out.insert(contentsOf: sealing, at: 1)
        if MoodDesk.shared.has(conversation) {
            out.append(ComposerAction(title: "Mood", symbol: "slider.horizontal.3", kind: .button({ stage.takeCursorOut(); MoodDesk.shared.show(conversationId) })))
        }
        if ExpertShelf.shared.chats[conversationId] != nil {
            out.append(ComposerAction(title: "Chat picture", symbol: "circle.circle", kind: .button({ stage.takeCursorOut(); router.push(.chatPicture(conversationId)) })))
        }
        // not while it streams: the export is the whole chat
        if let conv = conversation, !conv.messages.isEmpty, !isActive {
            if !isDark { out.append(ComposerAction(title: "Share", symbol: "square.and.arrow.up", kind: .share(ChatExport.markdown(conv)))) }
            out.append(ComposerAction(title: "Copy", symbol: "doc.on.doc", kind: .button({ UIPasteboard.general.string = ChatExport.markdown(conv); stage.say("Copied") })))
        }
        return out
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

/// A chat with nothing in it yet: the greeting, just above the ask box like on Home.
private struct EmptyChatView: View {
    var body: some View {
        Text(HomeWords.greeting(Skin.shared.profile)).font(Theme.Typography.statement(33)).tracking(-0.9)
            .foregroundStyle(Theme.Palette.text)
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, Theme.Space.page).padding(.bottom, Theme.Space.l)
            .frame(maxWidth: 680, alignment: .leading)
            .clearOfFold(.looks, margin: Theme.Space.page)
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
                SettingsGroup {
                    TextField("e.g. Answer like a patient tutor.", text: $text, axis: .vertical).lineLimit(4...12)
                }
            }
            .settingsPage()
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

/// What the other half of the opened Duo can show beside this chat, for the one that shows it (SourceColumnHost).
private struct GoesWith: ViewModifier {
    let ask: AskModel
    let kinds: [BesideKind]
    let report: Message?
    /// the newest reply that's done
    let newest: SideSpot?

    func body(content: Content) -> some View {
        content
            .onChange(of: kinds, initial: true) { _, k in ask.goesWith = k }
            // the chat went on: so does what's asked on the side
            .onChange(of: newest) { _, n in if ask.aside != nil, let n { ask.aside = n } }
            .onChange(of: report?.id, initial: true) { ask.report = report?.text }
    }
}
