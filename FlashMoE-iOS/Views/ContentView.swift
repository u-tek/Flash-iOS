/*
 * ContentView.swift — Root: Home, with every other page opening over it (Navigation.swift)
 * and the panel under it (Panel.swift).
 */

import SwiftUI
import HubKit

struct ContentView: View {
    @Environment(ConversationStore.self) private var store
    @Environment(ProviderStore.self) private var providers
    @Environment(ChatRunner.self) private var runner
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var voice = VoiceStage.shared
    @State private var islandOpen = false
    /// the chat list beside the page (Duo unfolded)
    @AppStorage(SideListButton.key) private var sideOpen = true
    @State private var inbox = InboxState()
    @State private var width = UIScreen.main.bounds.width
    /// the Duo folded: its cover keeps the clock and the buttons in a column on the right
    @State private var cover = false
    /// the Duo unfolded: how far the clock's column reaches in from the right, and the top inset
    @State private var corner = CGSize.zero
    @State private var stage = AskStage.shared
    @State private var updater = AppUpdater.shared
    @State private var start = FirstLaunch.shared

    private var wide: Bool { sizeClass == .regular }
    private var roomForSide: Bool { width >= Theme.Size.sideNeeds }
    /// two people and two languages: all of the screen, over the rail and the list too
    private var interprets: Bool { router.path.last == .interpreter }
    private var interpreter: some View {
        ZStack { if interprets { InterpreterView().transition(.opacity) } }.animation(Theme.Motion.plain, value: interprets)
    }

    var body: some View {
        pages
            // the simulator has no clock column when unfolded, the phone does
            .safeAreaPadding(.trailing, UIDemo.isOn && wide ? Theme.Size.clockWidth : 0)
            .accessibilityHidden(start.phase == .showing || interprets)
            .overlay { interpreter }
            .overlay { if start.isUp { StartView().transition(.opacity) } }
            .background(ArrivalWatcher())
            .fullScreenCover(isPresented: $voice.isFull) { if let id = voice.chat { VoiceModeView(conversationId: id) } }
            .modifier(ProfileAsks())
            .onChange(of: router.pending, initial: true) { handleRoute() }
            .task { await updater.check() }
            .task { openDemoScene() }
            .task { await catchUpWhenQuiet() }
            .task { await TitleMaker.tidy() }
            .confirmationDialog(incomingTitle, isPresented: hasIncoming, titleVisibility: .visible, presenting: router.incoming) { file in
                if file.isMedia {
                    Button("Transcribe and take notes") { importRecording(file) }
                }
                Button("Ask about it in a new chat") { importToChat(file) }
                Button("Cancel", role: .cancel) { router.incoming = nil }
            }
            .alert("Update ready", isPresented: hasUpdate, presenting: updater.promptable) { u in
                Button("Install") { updater.install(u); updater.dismissPrompt() }
                Button("Later", role: .cancel) { updater.dismissPrompt() }
            } message: { u in
                Text(u.tag)
            }
    }

    /// Home and what's beside it. One Home for both screens, so unfolding the Duo keeps the
    /// page you're on (and doesn't rebuild the navigation stack mid-change); the chat list
    /// and the rail join on the wide one.
    private var pages: some View {
        let showsSide = wide && roomForSide && sideOpen && SideChats.shows(on: router.path)
            && stage.model(for: router.path.last).sources.isEmpty   // an answer with sources gets the room, list or not
            && stage.model(for: router.path.last).site == nil       // and so does a site, or a file
            && stage.model(for: router.path.last).beside == nil
        return HStack(spacing: 0) {
            if showsSide {
                SideChats(list: inbox)
                    .overlay { dim }
                    .offset(x: start.phase == .showing ? -Theme.Size.sideList : 0)   // slides in after the opening
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            if wide, roomForSide, sideOpen, let c = router.path.last?.companion {
                CompanionsSide(current: c).transition(.move(edge: .leading).combined(with: .opacity))
            }
            if wide, roomForSide, sideOpen, router.path.last?.isJournal == true {
                JournalSide().transition(.move(edge: .leading).combined(with: .opacity))
            }
            if wide, roomForSide, SettingsSide.shows(on: router.path) {
                SettingsSide().transition(.move(edge: .leading).combined(with: .opacity))
            }
            HomeView(lightBleed: wide ? railReach : 0)
                .frame(minWidth: 0, maxWidth: .infinity)
                .modifier(PanelHost(on: !(wide && roomForSide), list: inbox))
            if wide { rail }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onGeometryChange(for: Bool.self) { $0.isDuoCover } action: { cover = $0 }
        .environment(\.isCover, cover && !wide)
        .environment(\.roomForSources, wide && roomForSide)
        .animation(Theme.Motion.page, value: showsSide)
        .animation(Theme.Motion.page, value: sideOpen && router.path.last?.companion != nil)
        .animation(Theme.Motion.page, value: sideOpen && router.path.last?.isJournal == true)
        .animation(Theme.Motion.page, value: SettingsSide.shows(on: router.path))
        .animation(Theme.Motion.page, value: start.phase == .showing)
        .background { if wide { Theme.Palette.background.ignoresSafeArea() } }
        .modifier(UnfoldedScale(on: wide))   // big screen, bigger type
        .overlay { IslandStatus(onOpen: { islandOpen = $0 }, enabled: !wide) }
        .overlay { CoverStatus(enabled: !wide) }
        .overlay { CoverThermometer(enabled: !wide) }
        .onGeometryChange(for: CGSize.self) { CGSize(width: $0.safeAreaInsets.trailing, height: $0.safeAreaInsets.top) } action: { corner = $0 }
        .statusBarHidden(islandOpen)
        .tint(Theme.Palette.accent)
        .background(WideScreenTraits())
    }

    /// The unfolded phone keeps a column on the right for its clock: the rail goes in there, under it.
    private var clockAbove: Bool { corner.width >= BezelRail<EmptyView>.width }
    /// Kept between the page and that column. A page that touches it would spread under the rail.
    private static let railGap: CGFloat = 4
    /// From the page's edge to the screen's.
    private var railReach: CGFloat { clockAbove ? corner.width + Self.railGap : BezelRail<EmptyView>.width }

    /// iPhone Duo unfolded: the rail on the screen's right edge, part of the bezel.
    private var rail: some View {
        NavRail(onNewChat: { router.newChat() }, hasSide: roomForSide, sideOpen: $sideOpen,
                clock: clockAbove ? max(0, Theme.Size.clockColumn - corner.height) : nil)
            .frame(width: railReach, alignment: .trailing)
            .overlay { dim }
            .offset(x: start.phase == .showing ? BezelRail<EmptyView>.width * 2 : 0)
            .frame(width: clockAbove ? Self.railGap : railReach, alignment: .leading)   // the rest is outside the safe area
            .layoutPriority(1)
            .ignoresSafeArea(edges: clockAbove ? [] : .trailing)
            .transition(.move(edge: .trailing))
    }

    private var incomingTitle: String { router.incoming.map { "“\($0.name)”" } ?? "" }
    private var hasIncoming: Binding<Bool> {
        Binding(get: { router.incoming != nil }, set: { if !$0 { router.incoming = nil } })
    }
    private var hasUpdate: Binding<Bool> {
        Binding(get: { updater.promptable != nil && !start.isUp }, set: { if !$0 { updater.dismissPrompt() } })
    }

    /// Watchers that repeat hourly: run on time while the app is open, when you haven't typed
    /// for a bit (a running routine holds the chat engine).
    private func catchUpWhenQuiet() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(240))
            if Date().timeIntervalSince(router.lastInteraction) > 90 { RoutineScheduler.catchUp() }
        }
    }

    /// A tap beside the page closes the box's tray too.
    @ViewBuilder private var dim: some View {
        if stage.menuOpen {
            Color.clear.ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { stage.menuOpen = false }
                .accessibilityHidden(true)
        }
    }

    /// Screenshot mode (UIDemo): open the screen CI asked for.
    private func openDemoScene() {
        guard let scene = UIDemo.scene else { return }
        UIDemo.open(scene, router, store)
        if scene == "unfold" { UIDemo.watchMain() }
        if scene == "voice" || scene == "voice-text", let id = router.demoChat { voice.start(id) }
        UIDemo.note("open: \(scene)")   // CI waits for this line before it takes the picture
    }

    /// A shared file → a new chat with it in the message box.
    private func importToChat(_ file: IncomingFile) {
        router.incoming = nil
        guard let a = FileImport.attachment(file) else { return }
        let tools = UserDefaults.standard.object(forKey: HubSettings.toolsDefaultKey) as? Bool ?? true
        let id = store.create(model: providers.resolvedDefault(), toolsEnabled: tools)
        router.attachmentsForChat[id] = [a]
        router.open(.chat(id))
    }

    /// A shared audio or video file → Library → Recordings.
    private func importRecording(_ file: IncomingFile) {
        router.incoming = nil
        Task {
            guard let id = try? await FileImport.recording(file) else { router.librarySection = .recordings; router.open(.files); return }
            router.open(.files)
            router.push(.recording(id))
        }
    }

    /// A route from Siri/Shortcuts (new chat, voice mode, a chat to show).
    private func handleRoute() {
        guard let route = router.pending else { return }
        router.pending = nil
        guard !RecordingNow.isOn else { return }
        let tools = UserDefaults.standard.object(forKey: HubSettings.toolsDefaultKey) as? Bool ?? true
        switch route {
        case .chat(let id):
            if let c = store.conversation(id)?.companionId { router.open(.companion(c)) } else { router.open(.chat(id)) }
        case .newChat(let prompt):
            let id = store.create(model: providers.resolvedDefault(), toolsEnabled: tools)
            router.open(.chat(id))
            if let p = prompt, !p.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                runner.submit(p, attachments: [], mode: .chat, in: id)
            }
        case .record:
            voice.end()   // it has the microphone
            router.librarySection = .recordings
            router.records = true
            router.open(.files)
        case .voice:
            if voice.isOn { voice.resume(); return }
            let id = store.create(model: providers.resolvedDefault(), toolsEnabled: tools)
            router.open(.chat(id))
            voice.start(id)
        }
    }
}
