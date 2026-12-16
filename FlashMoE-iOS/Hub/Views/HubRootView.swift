/*
 * HubRootView.swift — app shell: chat list (sidebar) and the open chat.
 */

import SwiftUI
import HubKit

struct HubRootView: View {
    @Environment(ConversationStore.self) private var store
    @Environment(ProviderStore.self) private var providers
    @State private var selection: UUID?
    @State private var showSettings = false
    @State private var search = ""
    @State private var renaming: Conversation?
    @State private var renameText = ""

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(filtered) { c in
                    NavigationLink(value: c.id) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 4) {
                                if c.pinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.orange) }
                                Text(c.title).lineLimit(1)
                            }
                            Text(preview(c)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        .padding(.vertical, 2)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { delete(c.id) } label: { Label("Delete", systemImage: "trash") }
                    }
                    .swipeActions(edge: .leading) {
                        Button { store.update(c.id, touch: false) { $0.pinned.toggle() } } label: {
                            Label(c.pinned ? "Unpin" : "Pin", systemImage: c.pinned ? "pin.slash" : "pin")
                        }
                        .tint(.orange)
                    }
                    .contextMenu {
                        Button("Rename", systemImage: "pencil") { renaming = c; renameText = c.title }
                        Button(c.pinned ? "Unpin" : "Pin", systemImage: "pin") { store.update(c.id, touch: false) { $0.pinned.toggle() } }
                        Button("Delete", systemImage: "trash", role: .destructive) { delete(c.id) }
                    }
                }
            }
            .overlay {
                if store.conversations.filter({ !$0.messages.isEmpty }).isEmpty {
                    ContentUnavailableView("No chats yet", systemImage: "bubble.left.and.bubble.right",
                                           description: Text("Tap the pencil to start one."))
                }
            }
            .searchable(text: $search, prompt: "Search chats")
            .navigationTitle("Chats")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { newChat() } label: { Image(systemName: "square.and.pencil") }
                }
            }
        } detail: {
            if let id = selection, store.conversation(id) != nil {
                NavigationStack { HubChatView(conversationId: id).id(id) }
            } else {
                ContentUnavailableView {
                    Label("Start a chat", systemImage: "sparkles")
                } actions: {
                    Button("New chat") { newChat() }.buttonStyle(.borderedProminent)
                }
            }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .alert("Rename chat", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: $renameText)
            Button("Save") { if let c = renaming { store.update(c.id, touch: false) { $0.title = renameText } }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .task {
            await providers.refreshLocalModels()
            if store.conversations.isEmpty { newChat() }
        }
    }

    private var filtered: [Conversation] {
        let all = store.sorted.filter { !$0.messages.isEmpty || $0.id == selection }
        guard !search.isEmpty else { return all }
        return all.filter { c in
            c.title.localizedCaseInsensitiveContains(search) || c.messages.contains { $0.text.localizedCaseInsensitiveContains(search) }
        }
    }

    private func preview(_ c: Conversation) -> String {
        guard let m = c.messages.last(where: { !$0.text.isEmpty }) else { return providers.label(c.model) }
        return m.text.replacingOccurrences(of: "\n", with: " ")
    }

    private func newChat() {
        // Reuse an untouched empty chat instead of piling them up.
        if let empty = store.conversations.first(where: { $0.messages.isEmpty }) {
            selection = empty.id
            return
        }
        selection = store.create(model: providers.resolvedDefault(), toolsEnabled: UserDefaults.standard.object(forKey: HubSettings.toolsDefaultKey) as? Bool ?? true)
    }

    private func delete(_ id: UUID) {
        if selection == id { selection = nil }
        store.delete(id)
    }
}
