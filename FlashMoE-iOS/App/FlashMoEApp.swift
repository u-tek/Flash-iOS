/*
 * FlashMoEApp.swift — Main app entry point
 *
 * An all-in-one AI app: cloud models with your own API keys, Apple Intelligence,
 * and large MoE models (Qwen3.5 / Qwen4) running fully on-device via Flash-MoE.
 */

import SwiftUI
import HubKit

@main
struct FlashMoEApp: App {
#if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
#endif
    @State private var engine: FlashMoEEngine
    @State private var store: ConversationStore
    @State private var providers: ProviderStore
    @State private var tools: ToolRegistry
    @State private var runner: ChatRunner
    @State private var mcp: MCPStore
    @State private var router: AppRouter
    @State private var projects: ProjectStore
    @Environment(\.scenePhase) private var scenePhase

    init() {
        ChatFiles.readAhead()
        DiagnosticsCenter.shared.start()
        BackgroundRun.register()
        RoutineScheduler.register()
        PhotoIndexer.register()
        // shared with Siri/Shortcuts intents, which can run with no window
        let s = HubServices.shared
        TalkIntent.talk = { HubServices.shared.router.pending = .voice }   // the Lock Screen's voice button
        ProfileShelf.shared.wake()
        if UIDemo.isOn { s.router.demoChat = UIDemo.seed(s.store) }   // screenshot mode (CI)
        _engine = State(initialValue: s.engine)
        _store = State(initialValue: s.store)
        _providers = State(initialValue: s.providers)
        _tools = State(initialValue: s.tools)
        _runner = State(initialValue: s.runner)
        _mcp = State(initialValue: s.mcp)
        _router = State(initialValue: s.router)
        _projects = State(initialValue: s.projects)
    }

    var body: some Scene {
        WindowGroup {
            Themed { ContentView().modifier(DemoScreenSize()).modifier(PairingQuestion()) }
                .environment(engine)
                .environment(store)
                .environment(providers)
                .environment(tools)
                .environment(runner)
                .environment(mcp)
                .environment(router)
                .environment(projects)
                .task {
                    DiagnosticsCenter.shared.log(String(format: "first screen %.0f ms after launch, %d chats read in %.0f ms",
                                                        Date().timeIntervalSince(DiagnosticsCenter.shared.launchDate) * 1000, store.conversations.count, ChatFiles.readIn * 1000))
                    await mcp.connectAll()
                }
                .task { LiveStatus.shared.start() }
                .task { await ResearchCenter.shared.restore() }
                .task { WidgetShelf.shared.start() }
                .task { ProfileShelf.shared.greet(); RoutineWatch.shared.start(); HubShortcuts.updateAppShortcutParameters(); await FindKeeper.shared.run() }
                .onOpenURL { url in
                    if url.pathExtension == "flashprofile" { ProfileShelf.shared.arrived(url) }
                    else if url.isFileURL { router.incoming = FileImport.receive(url); if let f = router.incoming { RoutineWatch.shared.file(f) } }
                    else if PCLink.shared.open(url.absoluteString) {}
                    else if !WidgetLinks.handle(url) { ShortcutRunner.handle(url) }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            LeftOff.shared.changed(phase)
            LooseEndDesk.shared.changed(phase)
            if phase != .active { store.flush(); ProfileShelf.shared.leaving() }
            if phase == .active { RoutineScheduler.catchUp(); RoutineWatch.shared.opened(); SourceWatcher.checkDue(); WidgetShelf.shared.reload(); CompanionLife.shared.woke(); PCLink.shared.listen(); LeftOff.shared.pickUp(); NoticeDesk.hide(); LiveStatus.shared.woke(); AppDesk.shared.keepTime(); ProfileRules.shared.happened(.opens); Task { await PassKeeper.shared.sweep() } }
            if phase == .inactive { PCLink.shared.leave() }
            if phase == .background {
                JournalLock.shared.shut(); FindDesk.shared.leave()   // also when no page of the journal is open: the search or a profile's page may show it
                NoticeDesk.show()
                WidgetShelf.shared.leave()
                RoutineScheduler.scheduleRefresh()
                HubShortcuts.updateAppShortcutParameters()   // routines and profiles are said by name
                PhotoIndexer.scheduleOvernight()
            }
        }
    }
}
