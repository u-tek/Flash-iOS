/*
 * HomeView.swift — the app's root: the model (and where your question will go), a greeting,
 * where you left off and fresh suggestions, gathered just above the one box to ask in. Every other page opens over it (Navigation.swift); the
 * hamburger opens the menu.
 *
 * Search opens an answer thread (sources + cited answer); Chat, Deep research and Create
 * image (from the + menu) start a chat. Both are saved to Chats. The box itself is AskBar,
 * drawn over the pages so it stays put when they change. Layout only: the look of every
 * piece comes from Theme / Components.
 */

import SwiftUI
import HubKit

struct HomeView: View {
    /// how far the light runs under the unfolded Duo's rail
    var lightBleed: CGFloat = 0
    @Environment(ProviderStore.self) private var providers
    @Environment(FlashMoEEngine.self) private var engine
    @Environment(ConversationStore.self) private var store
    @Environment(ChatRunner.self) private var runner
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var model: ModelRef?
    @State private var picking = ["model", "picks", "pick", "pc"].contains(UIDemo.scene ?? "")
    /// the short list under the line, and the full one it leads to
    @State private var choosing = false
    @State private var showAll = false
    @State private var research: [WhereItGoes.Choice] = []
    @AppStorage("home.research") private var researchPlace = ResearchPlace.tonight.rawValue
    @State private var voiceChat: IdentifiedUUID?
    @State private var suggestions = HomeSuggestions.shared
    @State private var stage = AskStage.shared
    @State private var ask = AskStage.shared.model(for: nil)
    @State private var arrival = ModelArrival.shared
    @Namespace private var zoom

    private var wide: Bool { sizeClass == .regular }
    private var currentModel: ModelRef? { model ?? providers.resolvedDefault() }

    var body: some View {
        @Bindable var nav = router
        NavigationStack(path: $nav.path) {
            // as many suggestions as fit: fewer on the Duo's cover with the keyboard up
            ViewThatFits(in: .vertical) {
                if ask.isEmpty { ForEach([wide ? 4 : 3, 2, 1], id: \.self) { n in content(suggestions: n) } }
                content(suggestions: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .roomForAskBox()
            .contentShape(Rectangle())
            .onTapGesture { stage.takeCursorOut() }
            .animation(Theme.Motion.pane, value: ask.isEmpty)
            .screenBackground()
            .toolbar {
                if !wide {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { stage.takeCursorOut(); router.menuOpen = true } label: { Image(systemName: "line.3.horizontal") }
                            .accessibilityLabel("Menu")
                    }
                }
            }
            .modifier(SideListReturn(has: true))
            .navigationDestination(for: AppPage.self) { page in
                PageView(page: page, model: $model, zoom: zoom).modifier(SideListReturn(has: page.companion != nil || page.isJournal || SideChats.shows(on: [page])))
            }
        }
        .overlay { AskBar(lightBleed: lightBleed) }
        .overlay { SourceColumnHost() }
        .modifier(NavMenuHost(modelLabel: ModelTitle.short(providers.label(currentModel)), hasModel: currentModel != nil,
                              onNewChat: { router.newChat() }))
        .sheet(isPresented: $picking) { ModelPickerView(selection: Binding(get: { currentModel }, set: { model = $0 })) }
        .sheet(isPresented: $choosing, onDismiss: { if showAll { showAll = false; picking = true } }) { choices }
        .fullScreenCover(item: $voiceChat) { VoiceModeView(conversationId: $0.id) }
        .onChange(of: router.newChatTick) {
            ask.text = ""; ask.attachments = []; ask.mode = .search
            stage.putCursorIn()
        }
        .task(id: store.conversations.count) {
            await suggestions.refresh(recent: store.conversations.filter { !$0.messages.isEmpty }
                .sorted { $0.updatedAt > $1.updatedAt }.prefix(6).map(\.title))
        }
        .task(id: ResearchKey(on: ask.mode == .research, models: providers.localModels.count, model: currentModel)) {
            if ask.mode == .research { research = WhereItGoes.research(currentModel, providers) }
        }
        .onAppear {
            if UIDemo.isOn, model == nil { model = UIDemo.model }
            if UIDemo.isOn { Task { try? await Task.sleep(for: .seconds(2)); choosing = UIDemo.openChoices } }
            ask.configure { a in
                a.modes = [.search, .chat, .research, .image]
                a.onSend = send
                a.onVoice = startVoice
                a.light = { [arrival] in arrival.model?.light ?? .rest }
                a.onTyping = { [providers, engine] t in
                    guard let m = model ?? providers.resolvedDefault() else { return }
                    switch a.mode.fitting(t) {
                    case .chat: runner.typing(t, in: nil, model: m, attachments: a.attachments)
                    case .search: AnswerSession.typing(t, after: [], focus: stage.focus, model: m, providers: providers, engine: engine)
                    case .research, .image: break
                    }
                }
                a.onCursor = { [providers, engine] in
                    guard let m = model ?? providers.resolvedDefault() else { return }
                    switch a.mode {
                    case .chat: runner.typing("", in: nil, model: m, attachments: a.attachments, cursor: true)
                    case .search: AnswerSession.typing("", after: [], focus: stage.focus, model: m, providers: providers, engine: engine, cursor: true)
                    case .research, .image: break
                    }
                }
                a.canTalk = { [runner] in a.mode == .search || !runner.isRunning }
            }
        }
    }

    private func content(suggestions n: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            goesLine
            Text("What’s on your mind?")
                .font(Theme.Typography.display(wide ? 52 : 36))
                .tracking(-1)
                .foregroundStyle(Theme.Palette.text)
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.top, Theme.Space.xs)
            if n > 0 {
                let left = Resume.line(store)
                VStack(spacing: 0) {
                    if let left { SuggestionRow(text: left.text, note: left.note, strong: true) { open(left) } }
                    ForEach(suggestions.items.prefix(n - (left == nil ? 0 : 1)), id: \.text) { item in
                        SuggestionRow(text: item.text) {
                            ask.text = item.text
                            if ask.mode == .search { send() }
                        }
                    }
                }
                .padding(.top, wide ? Theme.Space.xxl : Theme.Space.l)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.bottom, n > 0 ? 0 : Theme.Space.l)
        .frame(maxWidth: 680, alignment: .leading)
    }

    /// The model; once there's something to send, where it will go. Tap to change it.
    @ViewBuilder private var goesLine: some View {
        let c = choice
        let ready = !ask.isEmpty || ask.mode == .research
        if let a = arrival.model, !ready, ask.mode != .image {
            WhereItGoesLine(text: a.words, leaves: nil, strong: false,
                            dot: a.step == .stopped ? Theme.Palette.danger : Theme.Glows.loading.b,
                            action: { if a.step == .stopped { DownloadManager.shared.resumeDownload() } else { stage.takeCursorOut(); choosing = true } })
        } else {
            WhereItGoesLine(text: c.map { ready || ask.mode == .image ? $0.line : $0.name } ?? "Pick a model",
                               leaves: c?.leaves, strong: ready || c == nil,
                               action: ask.mode == .image ? nil : { if c == nil { picking = true } else { stage.takeCursorOut(); choosing = true } })
        }
    }

    /// Where what's in the box would go right now.
    private var choice: WhereItGoes.Choice? {
        switch ask.mode {
        case .image: return WhereItGoes.picture(providers)
        case .research: return researchChoice
        case .search, .chat: return currentModel.map { answer($0) }
        }
    }

    private var researchChoice: WhereItGoes.Choice? { research.first { $0.id == researchPlace } ?? research.first }

    private func answer(_ ref: ModelRef) -> WhereItGoes.Choice {
        WhereItGoes.answer(ref, draft: ask.text, images: ask.attachments.filter { $0.kind == .image }.count,
                           mode: ask.mode, focus: stage.focus, tools: Self.newChatTools, providers)
    }

    @ViewBuilder private var choices: some View {
        if ask.mode == .research {
            WhereItGoesSheet(title: "Research", choices: research, selected: researchChoice?.id, onPick: { researchPlace = $0.id })
        } else {
            WhereItGoesSheet(title: "Model", choices: WhereItGoes.models(currentModel, providers).map { answer($0) },
                             selected: currentModel.map { answer($0) }?.id, onPick: { model = $0.model }, onMore: { showAll = true })
        }
    }

    private func open(_ r: Resume.Line) {
        if let j = r.job { Tonight.shared.seen(j) }
        switch r.opens {
        case .chat(let id): router.push(.chat(id))
        case .tonight: router.push(.tonight)
        case .style: router.push(.style)
        case .research:
            guard let chat = ResearchCenter.shared.run?.chat else { return }
            runner.resumeResearch()
            router.push(.chat(ResearchCenter.shared.run?.chat ?? chat))   // a new one if its chat was deleted
        }
    }

    private func send() {
        let text = ask.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let atts = ask.attachments
        guard !text.isEmpty || !atts.isEmpty else { return }
        let mode = ask.mode.fitting(text)
        guard let m = (mode == .research ? researchChoice?.model : nil) ?? model ?? providers.resolvedDefault() else {
            if let a = arrival.model { stage.say(a.words) } else { picking = true }
            return
        }
        ask.text = ""
        ask.attachments = []
        stage.takeCursorOut()
        stage.sent()
        router.lastInteraction = Date()
        if mode == .research, researchChoice?.place == .tonight {
            if !text.isEmpty { Tonight.shared.add(.research(text)) }
            for a in atts where a.kind != .image { Tonight.shared.add(.read(a)) }
            ask.mode = .search
            stage.say("Added to tonight")
            return
        }
        switch mode {
        case .search:
            let s = AnswerSession()
            let id = UUID()
            router.answers[id] = s
            s.ask(text, focus: stage.focus, model: m, providers: providers, engine: engine)
            router.push(.answer(id))
        case .chat, .research, .image:
            let id = store.create(model: m, toolsEnabled: Self.newChatTools)
            runner.submit(text, attachments: atts, mode: mode, in: id)
            router.push(.chat(id))
        }
    }

    private struct ResearchKey: Hashable { var on: Bool; var models: Int; var model: ModelRef? }

    private static var newChatTools: Bool { UserDefaults.standard.object(forKey: HubSettings.toolsDefaultKey) as? Bool ?? true }

    private func startVoice() {
        stage.takeCursorOut()
        let id = store.create(model: model ?? providers.resolvedDefault(), toolsEnabled: Self.newChatTools)
        voiceChat = IdentifiedUUID(id: id)
    }
}
