/*
 * HomeView.swift — the app's root: the model, a greeting and fresh suggestions, gathered
 * just above the one box to ask in. Every other page opens over it (Navigation.swift); the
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
    @State private var picking = UIDemo.scene == "model"
    @State private var voiceChat: IdentifiedUUID?
    @State private var suggestions = HomeSuggestions.shared
    @State private var activity = ModelActivity.shared
    @State private var stage = AskStage.shared
    @State private var ask = AskStage.shared.model(for: nil)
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
            .navigationDestination(for: AppPage.self) { PageView(page: $0, model: $model, zoom: zoom) }
        }
        .overlay { AskBar(lightBleed: lightBleed) }
        .overlay { SourceColumnHost() }
        .modifier(NavMenuHost(modelLabel: ModelTitle.short(providers.label(currentModel)), hasModel: currentModel != nil,
                              onNewChat: { router.newChat() }))
        .sheet(isPresented: $picking) { ModelPickerView(selection: $model) }
        .fullScreenCover(item: $voiceChat) { VoiceModeView(conversationId: $0.id) }
        .onChange(of: router.newChatTick) {
            ask.text = ""; ask.attachments = []; ask.mode = .search
            stage.putCursorIn()
        }
        .task(id: store.conversations.count) {
            await suggestions.refresh(recent: store.conversations.filter { !$0.messages.isEmpty }
                .sorted { $0.updatedAt > $1.updatedAt }.prefix(6).map(\.title))
        }
        .onAppear {
            if model == nil { model = UIDemo.isOn ? UIDemo.model : providers.resolvedDefault() }
            ask.configure { a in
                a.modes = [.search, .chat, .research, .image]
                a.onSend = send
                a.onVoice = startVoice
                a.onTyping = { [providers, engine] t in
                    guard let m = model ?? providers.resolvedDefault() else { return }
                    switch a.mode {
                    case .chat: runner.typing(t, in: nil, model: m, attachments: a.attachments)
                    case .search: AnswerSession.typing(t, after: [], focus: stage.focus, model: m, providers: providers, engine: engine)
                    case .research, .image: break
                    }
                }
                a.canSend = { [runner] in a.mode == .search || !runner.isRunning }
            }
        }
    }

    private func content(suggestions n: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            modelLine
            Text("What’s on your mind?")
                .font(Theme.Typography.display(wide ? 52 : 36))
                .tracking(-1)
                .foregroundStyle(Theme.Palette.text)
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.top, Theme.Space.xs)
            if n > 0 {
                VStack(spacing: 0) {
                    ForEach(suggestions.items.prefix(n), id: \.text) { item in
                        SuggestionRow(text: item.text) { ask.text = item.text; ask.mode = .search; send() }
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

    /// The model, where it runs, and its state: tap to pick another.
    private var modelLine: some View {
        Button { picking = true } label: {
            HStack(spacing: Theme.Space.s + 2) {
                if let ref = currentModel {
                    GlowDot(color: activity.color, size: 7)
                    Text("\(ModelTitle.short(providers.label(ref))), \(whereItRuns(ref))").lineLimit(1).truncationMode(.middle)
                } else {
                    Text("Pick a model").foregroundStyle(Theme.Palette.text)
                }
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
            }
            .font(Theme.Typography.line)
            .foregroundStyle(Theme.Palette.textSecondary)
            .padding(.vertical, Theme.Space.s)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityLabel(currentModel.map { "Model: \(providers.label($0))" } ?? "Pick a model")
        .accessibilityHint("Changes the model")
    }

    /// "on your phone", or the cloud account's name.
    private func whereItRuns(_ ref: ModelRef) -> String {
        if UIDemo.isOn || ref.providerId == ProviderStore.onDeviceId { return "on your phone" }
        guard let p = providers.provider(ref.providerId) else { return "cloud" }
        return p.kind == .appleIntelligence || p.kind == .onDevice ? "on your phone" : p.name
    }

    private func send() {
        let text = ask.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let atts = ask.attachments
        guard !text.isEmpty || !atts.isEmpty else { return }
        guard let m = model ?? providers.resolvedDefault() else { picking = true; return }
        let mode = ask.mode
        ask.text = ""
        ask.attachments = []
        stage.takeCursorOut()
        stage.sent()
        router.lastInteraction = Date()
        switch mode {
        case .search:
            let s = AnswerSession()
            let id = UUID()
            router.answers[id] = s
            s.ask(text, focus: stage.focus, model: m, providers: providers, engine: engine)
            router.push(.answer(id))
        case .chat, .research, .image:
            let id = store.create(model: m, toolsEnabled: Self.newChatTools)
            switch mode {
            case .image: runner.createImage(text, attachments: atts, in: id)
            case .research: runner.send(text, attachments: atts, in: id, research: true)
            default: runner.send(text, attachments: atts, in: id)
            }
            router.push(.chat(id))
        }
    }

    private static var newChatTools: Bool { UserDefaults.standard.object(forKey: HubSettings.toolsDefaultKey) as? Bool ?? true }

    private func startVoice() {
        stage.takeCursorOut()
        let id = store.create(model: model ?? providers.resolvedDefault(), toolsEnabled: Self.newChatTools)
        voiceChat = IdentifiedUUID(id: id)
    }
}
