/*
 * HomeView.swift — the first tab: the app's name and one box to ask in.
 *
 * Search opens an answer thread (sources + cited answer); Chat, Research and
 * Image start a chat. Both are saved to the Library. Layout only: the look of
 * every piece comes from Theme / Components.
 */

import SwiftUI
import HubKit

struct HomeView: View {
    @Environment(ProviderStore.self) private var providers
    @Environment(FlashMoEEngine.self) private var engine
    @Environment(ConversationStore.self) private var store
    @Environment(ChatRunner.self) private var runner
    @Environment(AppRouter.self) private var router

    enum Route: Hashable { case answer(UUID), chat(UUID) }

    @State private var path: [Route] = []
    @State private var sessions: [UUID: AnswerSession] = [:]
    @State private var input = ""
    @State private var pending: [Attachment] = []
    @State private var mode: AskMode = .search
    @State private var focus: AnswerFocus = .web
    @State private var model: ModelRef?
    @State private var picking = false
    @State private var showSettings = false
    @State private var showDiagnostics = false
    @State private var showSpending = false
    @State private var voiceChat: IdentifiedUUID?
    @FocusState private var typing: Bool
    /// the screen's size: roomy unfolded (iPhone Duo's inner screen), tight folded
    @State private var size: CGSize = .zero

    private let suggestions: [(String, String)] = [
        ("News", "What happened in tech this week?"),
        ("Learn", "How do mixture-of-experts models run on a phone?"),
        ("Cook", "A quick dinner with chicken, rice and spinach"),
        ("Travel", "Plan 3 days in Tokyo on a budget"),
    ]

    private var wide: Bool { size.width >= Theme.Size.wide }
    /// the Duo's outer screen folded (narrow), or a very short space (landscape). The height
    /// is what's left above the ask box and tab bar, about 550 pt on a 6.3" phone.
    private var tight: Bool { size.height > 0 && (size.height < 460 || size.width < 380) }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: tight ? Theme.Space.xl : Theme.Space.xxxl) {
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        Text(whereItRuns).monoLabel()
                        Text("What’s on your mind?")
                            .font(wide ? Font.system(size: 48, weight: .light) : tight ? Font.system(size: 30, weight: .light) : Theme.Typography.display)
                            .tracking(-1)
                            .foregroundStyle(Theme.Palette.text)
                    }
                    ModeSwitch(selection: $mode, modes: [.search, .chat, .research, .image], compact: tight)
                    if input.isEmpty && pending.isEmpty { suggestionList }
                }
                .padding(.horizontal, Theme.Space.page + Theme.Space.xs)
                .padding(.top, tight ? Theme.Space.l : wide ? 72 : 44)
                .readableWidth(640)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .safeAreaInset(edge: .bottom) {
                Composer(text: $input, attachments: $pending, mode: $mode,
                         modes: [.search, .chat, .research, .image], layout: .home,
                         modelLabel: providers.label(model ?? providers.resolvedDefault()), onModel: { picking = true },
                         allowsAttachments: mode != .search, focus: $focus,
                         isRunning: false, focused: $typing,
                         canSend: mode == .search || !runner.isRunning,
                         onSend: send, onStop: {},
                         onVoice: runner.isRunning ? nil : startVoice)
                    .readableWidth(680)
            }
            .screenBackground()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .answer(let id):
                    if let s = sessions[id] {
                        AnswerThreadView(session: s, model: $model, focus: $focus,
                                         onOpenChat: { path.append(.chat($0)) })
                    }
                case .chat(let id):
                    HubChatView(conversationId: id)
                }
            }
        }
        .sheet(isPresented: $picking) { ModelPickerView(selection: $model) }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showDiagnostics) { NavigationStack { DiagnosticsView() } }
        .sheet(isPresented: $showSpending) { NavigationStack { SpendingView() } }
        .fullScreenCover(item: $voiceChat) { VoiceModeView(conversationId: $0.id) }
        .onAppear {
            if model == nil { model = providers.resolvedDefault() }
            if UIDemo.scene == "settings" { showSettings = true }
            if UIDemo.scene == "diagnostics" { DiagnosticsCenter.shared.seedDemoBenchmarks(); showDiagnostics = true }
            if UIDemo.scene == "spending" { SpendLedger.shared.seedDemo(); showSpending = true }
            if UIDemo.scene == "answer", path.isEmpty {
                let s = AnswerSession()
                s.turns = [UIDemo.answerTurn()]
                let id = UUID()
                sessions[id] = s
                model = UIDemo.model
                path = [.answer(id)]
            }
        }
    }

    private var suggestionList: some View {
        VStack(spacing: Theme.Space.s) {
            ForEach(suggestions.prefix(tight ? 2 : wide ? 4 : 3), id: \.1) { item in
                SuggestionRow(tag: item.0, text: item.1) { input = item.1; mode = .search; send() }
            }
        }
    }

    /// "ON YOUR PHONE · PRIVATE" or "CLOUD · OPENAI": over the greeting.
    private var whereItRuns: String {
        guard let ref = model ?? providers.resolvedDefault() else { return "Pick a model to start" }
        if ref.providerId == ProviderStore.onDeviceId { return "On your phone · private" }
        if let p = providers.provider(ref.providerId), p.kind == .appleIntelligence { return "On your phone · Apple" }
        return "Cloud · \(providers.provider(ref.providerId)?.name ?? "model")"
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
            sessions[id] = s
            s.ask(text, focus: focus, model: m, providers: providers, engine: engine)
            path.append(.answer(id))
        case .chat, .research, .image:
            let id = store.create(model: m, toolsEnabled: Self.newChatTools)
            switch mode {
            case .image: runner.createImage(text, attachments: atts, in: id)
            case .research: runner.send(text, attachments: atts, in: id, research: true)
            default: runner.send(text, attachments: atts, in: id)
            }
            path.append(.chat(id))
        }
    }

    private static var newChatTools: Bool { UserDefaults.standard.object(forKey: HubSettings.toolsDefaultKey) as? Bool ?? true }

    private func startVoice() {
        typing = false
        let id = store.create(model: model ?? providers.resolvedDefault(), toolsEnabled: Self.newChatTools)
        voiceChat = IdentifiedUUID(id: id)
    }
}
