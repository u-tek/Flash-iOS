/*
 * ContentView.swift — Root: Chats, Browser and Library tabs.
 */

import SwiftUI
import HubKit

struct ContentView: View {
    @Environment(ConversationStore.self) private var store
    @Environment(ProviderStore.self) private var providers
    @Environment(ChatRunner.self) private var runner
    @State private var tab = 0
    @State private var openChat: UUID?

    var body: some View {
        TabView(selection: $tab) {
            Tab("Chats", systemImage: "bubble.left.and.bubble.right", value: 0) {
                HubRootView(selection: $openChat)
            }
            Tab("Browser", systemImage: "safari", value: 1) {
                BrowserView(onAsk: ask)
            }
            Tab("Library", systemImage: "square.grid.2x2", value: 2) {
                LibraryView(onOpenChat: { openChat = $0; tab = 0 })
            }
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
