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
    @State private var voiceChat: IdentifiedUUID?
    @FocusState private var typing: Bool

    private let suggestions: [(String, String)] = [
        ("newspaper", "What happened in tech this week?"),
        ("cpu", "How do mixture-of-experts models run on a phone?"),
        ("fork.knife", "A quick dinner with chicken, rice and spinach"),
        ("airplane", "Plan 3 days in Tokyo on a budget"),
    ]

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                Spacer(minLength: Theme.Space.xxl)
                Wordmark()
                Spacer(minLength: Theme.Space.xxl)
                if input.isEmpty && pending.isEmpty { suggestionList }
            }
            .frame(maxWidth: .infinity)
            .readableWidth()
            .contentShape(Rectangle())
            .onTapGesture { typing = false }
            .safeAreaInset(edge: .bottom) {
                Composer(text: $input, attachments: $pending, mode: $mode,
                         modes: [.search, .chat, .research, .image],
                         modelLabel: providers.label(model ?? providers.resolvedDefault()), onModel: { picking = true },
                         allowsAttachments: mode != .search, focus: $focus,
                         isRunning: false, focused: $typing,
                         canSend: mode == .search || !runner.isRunning,
                         onSend: send, onStop: {},
                         onVoice: runner.isRunning ? nil : startVoice)
                    .readableWidth()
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
        .fullScreenCover(item: $voiceChat) { VoiceModeView(conversationId: $0.id) }
        .onAppear {
            if model == nil { model = providers.resolvedDefault() }
            if UIDemo.scene == "settings" { showSettings = true }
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
        VStack(alignment: .leading, spacing: 0) {
            ForEach(suggestions, id: \.1) { item in
                let (symbol, text) = item
                Button { input = text; mode = .search; send() } label: {
                    HStack(spacing: Theme.Space.m) {
                        Image(systemName: symbol)
                            .font(Theme.Typography.meta)
                            .foregroundStyle(Theme.Palette.textTertiary)
                            .frame(width: 20)
                        Text(text)
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(Theme.Palette.textSecondary)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, Theme.Space.m)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Theme.Space.page + Theme.Space.s)
        .padding(.bottom, Theme.Space.m)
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
