/*
 * HomeView.swift — the app's root: the model, one box to ask in, and fresh suggestions.
 * Every other page opens over it (Navigation.swift); the hamburger drops the menu.
 *
 * Search opens an answer thread (sources + cited answer); Chat, Research and
 * Image (from the + menu) start a chat. Both are saved to Chats. Layout only: the
 * look of every piece comes from Theme / Components.
 */

import SwiftUI
import HubKit

struct HomeView: View {
    @Environment(ProviderStore.self) private var providers
    @Environment(FlashMoEEngine.self) private var engine
    @Environment(ConversationStore.self) private var store
    @Environment(ChatRunner.self) private var runner
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var verticalClass

    @State private var input = ""
    @State private var pending: [Attachment] = []
    @State private var mode: AskMode = .search
    @State private var focus: AnswerFocus = .web
    @State private var model: ModelRef?
    @State private var picking = false
    @State private var showDiagnostics = false
    @State private var showSpending = false
    @State private var voiceChat: IdentifiedUUID?
    @State private var suggestions = HomeSuggestions.shared
    @State private var activity = ModelActivity.shared
    @FocusState private var typing: Bool
    /// the screen's size: roomy unfolded (iPhone Duo's inner screen), tight folded
    @State private var size: CGSize = .zero

    private var wide: Bool { size.width >= Theme.Size.wide }
    /// the Duo's outer screen folded (narrow), or a phone on its side
    private var tight: Bool { verticalClass == .compact || (size.width > 0 && size.width < 380) }
    private var currentModel: ModelRef? { model ?? providers.resolvedDefault() }

    var body: some View {
        @Bindable var nav = router
        NavigationStack(path: $nav.path) {
            ScrollView {
                VStack(alignment: .leading, spacing: tight ? Theme.Space.xl : Theme.Space.xxxl) {
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        modelLine
                        Text("What’s on your mind?")
                            .font(wide ? Font.system(size: 48, weight: .light) : tight ? Font.system(size: 30, weight: .light) : Theme.Typography.display)
                            .tracking(-1)
                            .foregroundStyle(Theme.Palette.text)
                    }
                    if input.isEmpty && pending.isEmpty { suggestionList }
                }
                .padding(.horizontal, Theme.Space.page + Theme.Space.xs)
                .padding(.top, tight ? Theme.Space.l : wide ? 72 : 44)
                .readableWidth(640)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                Composer(text: $input, attachments: $pending, mode: $mode,
                         modes: [.search, .chat, .research, .image], layout: .home,
                         allowsAttachments: mode != .search, focus: $focus,
                         isRunning: false, focused: $typing,
                         canSend: mode == .search || !runner.isRunning,
                         onSend: send, onStop: {},
                         onVoice: runner.isRunning ? nil : startVoice)
                    .readableWidth(680)
            }
            .screenBackground()
            .toolbar {
                if sizeClass != .regular {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { typing = false; router.menuOpen = true } label: { Image(systemName: "line.3.horizontal") }
                            .accessibilityLabel("Menu")
                    }
                }
            }
            .navigationDestination(for: AppPage.self) { PageView(page: $0, model: $model, focus: $focus) }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }   // the whole Home, not the scroll area
        .modifier(NavMenuHost(modelLabel: providers.label(currentModel), hasModel: currentModel != nil, onNewChat: { router.newChat() }))
        .sheet(isPresented: $picking) { ModelPickerView(selection: $model) }
        .sheet(isPresented: $showDiagnostics) { NavigationStack { DiagnosticsView() } }
        .sheet(isPresented: $showSpending) { NavigationStack { SpendingView() } }
        .fullScreenCover(item: $voiceChat) { VoiceModeView(conversationId: $0.id) }
        .onChange(of: router.newChatTick) {
            input = ""; pending = []; mode = .search
            typing = true
        }
        .task(id: store.conversations.count) {
            await suggestions.refresh(recent: store.conversations.filter { !$0.messages.isEmpty }
                .sorted { $0.updatedAt > $1.updatedAt }.prefix(6).map(\.title))
        }
        .onAppear {
            if model == nil { model = providers.resolvedDefault() }
            if UIDemo.scene == "diagnostics" { DiagnosticsCenter.shared.seedDemoBenchmarks(); showDiagnostics = true }
            if UIDemo.scene == "spending" { SpendLedger.shared.seedDemo(); showSpending = true }
            if UIDemo.scene == "answer", router.path.isEmpty {
                let s = AnswerSession()
                s.turns = [UIDemo.answerTurn()]
                let id = UUID()
                router.answers[id] = s
                model = UIDemo.model
                router.path = [.answer(id)]
            }
        }
    }

    /// The model, where it runs, and its state: tap to pick another.
    private var modelLine: some View {
        Button { picking = true } label: {
            HStack(spacing: Theme.Space.s) {
                if let ref = currentModel {
                    GlowDot(color: activity.color, size: 6)
                    Text("\(providers.label(ref)) · \(whereItRuns(ref))").lineLimit(1).monoLabel()
                } else {
                    Text("Pick a model").monoLabel(Theme.Palette.text)
                }
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
            .padding(.vertical, Theme.Space.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(currentModel.map { "Model: \(providers.label($0))" } ?? "Pick a model")
        .accessibilityHint("Changes the model")
    }

    private var suggestionList: some View {
        VStack(spacing: Theme.Space.s) {
            ForEach(suggestions.items.prefix(tight ? 2 : wide ? 4 : 3), id: \.text) { item in
                SuggestionRow(tag: item.tag, text: item.text) { input = item.text; mode = .search; send() }
                    .transition(.opacity)
            }
        }
        .animation(.smooth, value: suggestions.items)
    }

    /// "On your phone", "Apple", or "Cloud · OpenAI".
    private func whereItRuns(_ ref: ModelRef) -> String {
        if ref.providerId == ProviderStore.onDeviceId { return "On your phone" }
        if let p = providers.provider(ref.providerId), p.kind == .appleIntelligence { return "On your phone · Apple" }
        return providers.provider(ref.providerId)?.name ?? "Cloud"
    }

    private func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let atts = pending
        guard !text.isEmpty || !atts.isEmpty else { return }
        guard let m = model ?? providers.resolvedDefault() else { picking = true; return }
        input = ""
        pending = []
        typing = false
        router.lastInteraction = Date()
        switch mode {
        case .search:
            let s = AnswerSession()
            let id = UUID()
            router.answers[id] = s
            s.ask(text, focus: focus, model: m, providers: providers, engine: engine)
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
        typing = false
        let id = store.create(model: model ?? providers.resolvedDefault(), toolsEnabled: Self.newChatTools)
        voiceChat = IdentifiedUUID(id: id)
    }
}
