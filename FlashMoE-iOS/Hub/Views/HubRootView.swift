/*
 * HubRootView.swift — app shell: chat list (sidebar) and the open chat.
 */

import SwiftUI
import HubKit

struct HubRootView: View {
    @Environment(ConversationStore.self) private var store
    @Environment(ProviderStore.self) private var providers
    @Environment(ProjectStore.self) private var projects
    @Binding var selection: UUID?
    @State private var currentProject: UUID?
    @State private var editingProject: UUID?
    @State private var naming = false
    @State private var projectName = ""
    @State private var showSettings = false
    @State private var search = ""
    @State private var renaming: Conversation?
    @State private var renameText = ""

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                if let p = projects.project(currentProject) {
                    Section { ProjectHeader(project: p) { editingProject = p.id } }
                } else if search.isEmpty {
                    Section {
                        ForEach(projects.projects) { p in
                            Button { currentProject = p.id; selection = nil } label: {
                                HStack {
                                    Label(p.name, systemImage: p.symbol)
                                    Spacer()
                                    let n = store.conversations.filter { $0.projectId == p.id && !$0.messages.isEmpty }.count
                                    if n > 0 { Text("\(n)").font(.caption).foregroundStyle(.secondary) }
                                    Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.tertiary)
                                }
                            }
                            .tint(.primary)
                        }
                        Button { projectName = ""; naming = true } label: { Label("New project", systemImage: "folder.badge.plus") }
                    } header: { Text("Projects") }
                }
                Section {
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
                        if !projects.projects.isEmpty {
                            Menu("Move to project", systemImage: "folder") {
                                ForEach(projects.projects) { p in
                                    Button(p.name) { store.update(c.id, touch: false) { $0.projectId = p.id } }.disabled(c.projectId == p.id)
                                }
                                if c.projectId != nil {
                                    Button("No project") { store.update(c.id, touch: false) { $0.projectId = nil } }
                                }
                            }
                        }
                        Button(c.pinned ? "Unpin" : "Pin", systemImage: "pin") { store.update(c.id, touch: false) { $0.pinned.toggle() } }
                        Button("Delete", systemImage: "trash", role: .destructive) { delete(c.id) }
                    }
                }
                } header: {
                    if currentProject == nil && search.isEmpty && !projects.projects.isEmpty { Text("Chats") }
                }
            }
            .overlay {
                if filtered.isEmpty && search.isEmpty && (currentProject != nil || projects.projects.isEmpty) {
                    ContentUnavailableView("No chats yet", systemImage: "bubble.left.and.bubble.right",
                                           description: Text("Tap the pencil to start one."))
                }
            }
            .searchable(text: $search, prompt: "Search chats")
            .navigationTitle(projects.project(currentProject)?.name ?? "Chats")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if currentProject != nil {
                        Button { currentProject = nil; selection = nil } label: { Image(systemName: "chevron.backward") }
                            .accessibilityLabel("All chats")
                    } else {
                        Button { showSettings = true } label: { Image(systemName: "gearshape") }
                    }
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
        .sheet(item: Binding(get: { editingProject.map(IdentifiedUUID.init) }, set: { editingProject = $0?.id })) { item in
            ProjectEditorView(projectId: item.id) { if currentProject == item.id { currentProject = nil; selection = nil } }
        }
        .alert("New project", isPresented: $naming) {
            TextField("Name", text: $projectName)
            Button("Create") {
                let name = projectName.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return }
                let p = projects.create(name: name)
                currentProject = p.id
                selection = nil
                // open the editor once the alert has gone
                Task { try? await Task.sleep(for: .milliseconds(450)); editingProject = p.id }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("A project keeps related chats together, with shared instructions and files.") }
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
        guard !search.isEmpty else { return all.filter { $0.projectId == currentProject } }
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
        let project = projects.project(currentProject)
        if let empty = store.conversations.first(where: { $0.messages.isEmpty }) {
            store.update(empty.id, touch: false) {
                if $0.projectId != project?.id { $0.model = project?.model ?? providers.resolvedDefault() }
                $0.projectId = project?.id
            }
            selection = empty.id
            return
        }
        selection = store.create(model: project?.model ?? providers.resolvedDefault(),
                                 toolsEnabled: UserDefaults.standard.object(forKey: HubSettings.toolsDefaultKey) as? Bool ?? true,
                                 projectId: project?.id)
    }

    private func delete(_ id: UUID) {
        if selection == id { selection = nil }
        store.delete(id)
    }
}

/// Lets a plain UUID drive `.sheet(item:)`.
struct IdentifiedUUID: Identifiable { let id: UUID }
