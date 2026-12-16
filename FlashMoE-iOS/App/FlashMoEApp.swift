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
    @Environment(\.scenePhase) private var scenePhase

    init() {
        DiagnosticsCenter.shared.start()
        let engine = FlashMoEEngine()
        let store = ConversationStore()
        let providers = ProviderStore()
        let tools = ToolRegistry()
        BuiltinTools.registerAll(in: tools, providers: providers)
        _engine = State(initialValue: engine)
        _store = State(initialValue: store)
        _providers = State(initialValue: providers)
        _tools = State(initialValue: tools)
        _runner = State(initialValue: ChatRunner(store: store, providers: providers, engine: engine, tools: tools))
        _mcp = State(initialValue: MCPStore(registry: tools))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(engine)
                .environment(store)
                .environment(providers)
                .environment(tools)
                .environment(runner)
                .environment(mcp)
                .task { await mcp.connectAll() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { store.flush() }
        }
    }
}
