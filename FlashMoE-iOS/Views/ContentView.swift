/*
 * ContentView.swift — Root: Home, Library (your chats), Browser, Create and Files tabs.
 */

import SwiftUI
import HubKit

struct ContentView: View {
    @Environment(ConversationStore.self) private var store
    @Environment(ProviderStore.self) private var providers
    @Environment(ChatRunner.self) private var runner
    @Environment(AppRouter.self) private var router
    /// tab values: 6 Home, 0 Library (chats), 1 Browser, 4 Create, 2 Files
    @State private var tab = 6
    @State private var openChat: UUID?
    @State private var voiceChat: VoiceChatID?
    @State private var updater = AppUpdater.shared

    struct VoiceChatID: Identifiable { let id: UUID }

    var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "sparkle", value: 6) {
                HomeView()
            }
            Tab("Library", systemImage: "clock.arrow.circlepath", value: 0) {
                HubRootView(selection: $openChat)
            }
            Tab("Browser", systemImage: "safari", value: 1) {
                BrowserView(onAsk: ask)
            }
            Tab("Create", systemImage: "paintbrush.pointed", value: 4) {
                ImageStudioView()
            }
            Tab("Files", systemImage: "folder", value: 2) {
                LibraryView(onOpenChat: { openChat = $0; tab = 0 })
            }
        }
        .tint(Theme.Palette.accent)
        .tabViewStyle(.sidebarAdaptable)   // a sidebar on wide screens (iPhone Duo unfolded)
        .tabBarMinimizeBehavior(.onScrollDown)   // the glass tab bar tucks away while reading
        .background(WideScreenTraits())
        .fullScreenCover(item: $voiceChat) { VoiceModeView(conversationId: $0.id) }
        .onChange(of: router.pending, initial: true) { handleRoute() }
        .task { await updater.check() }
        .task { openDemoScene() }
        .confirmationDialog(router.incoming.map { "“\($0.name)”" } ?? "", isPresented: Binding(get: { router.incoming != nil }, set: { if !$0 { router.incoming = nil } }),
                            titleVisibility: .visible, presenting: router.incoming) { file in
            if file.isMedia {
                Button("Transcribe and take notes") { importRecording(file) }
            }
            Button("Ask about it in a new chat") { importToChat(file) }
            Button("Cancel", role: .cancel) { router.incoming = nil }
        }
        .task {
            // watchers that repeat hourly: run on time while the app is open,
            // when you haven't typed for a bit (a running routine holds the chat engine)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(240))
                if Date().timeIntervalSince(router.lastInteraction) > 90 { RoutineScheduler.catchUp() }
            }
        }
        .alert("Update ready", isPresented: Binding(get: { updater.promptable != nil }, set: { if !$0 { updater.dismissPrompt() } }),
               presenting: updater.promptable) { u in
            Button("Install") { updater.install(u); updater.dismissPrompt() }
            Button("Later", role: .cancel) { updater.dismissPrompt() }
        } message: { u in
            Text("\(u.tag) can be installed now. Your chats and models stay.")
        }
    }

    /// Screenshot mode (UIDemo): open the screen CI asked for.
    private func openDemoScene() {
        switch UIDemo.scene {
        case "thread": openChat = router.demoChat; tab = 0
        case "answer", "home": tab = 6
        case "library": tab = 0
        case "files": tab = 2
        case "create": tab = 4
        case "browser": tab = 1
        default: break
        }
    }

    /// A shared file → a new chat with it in the message box.
    private func importToChat(_ file: IncomingFile) {
        router.incoming = nil
        guard let a = FileImport.attachment(file) else { return }
        let tools = UserDefaults.standard.object(forKey: HubSettings.toolsDefaultKey) as? Bool ?? true
        let id = store.create(model: providers.resolvedDefault(), toolsEnabled: tools)
        router.attachmentsForChat[id] = [a]
        openChat = id; tab = 0
    }

    /// A shared audio or video file → Library → Recordings.
    private func importRecording(_ file: IncomingFile) {
        router.incoming = nil
        Task {
            _ = try? await FileImport.recording(file)
            router.librarySection = 3
            tab = 2
        }
    }

    /// A route from Siri/Shortcuts (new chat, voice mode, a chat to show).
    private func handleRoute() {
        guard let route = router.pending else { return }
        router.pending = nil
        let tools = UserDefaults.standard.object(forKey: HubSettings.toolsDefaultKey) as? Bool ?? true
        switch route {
        case .chat(let id):
            openChat = id; tab = 0
        case .newChat(let prompt):
            let id = store.create(model: providers.resolvedDefault(), toolsEnabled: tools)
            openChat = id; tab = 0
            if let p = prompt, !p.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !runner.isRunning {
                runner.send(p, attachments: [], in: id)
            }
        case .voice:
            let id = store.create(model: providers.resolvedDefault(), toolsEnabled: tools)
            openChat = id; tab = 0
            voiceChat = VoiceChatID(id: id)
        }
    }

    /// "Ask AI" from the browser: new chat with the page attached.
    private func ask(_ text: String, _ attachment: Attachment?) {
        let id = store.create(model: providers.resolvedDefault(), toolsEnabled: true)
        openChat = id
        tab = 0
        runner.send(text, attachments: attachment.map { [$0] } ?? [], in: id)
    }
}
