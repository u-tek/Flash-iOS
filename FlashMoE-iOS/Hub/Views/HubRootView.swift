/*
 * HubRootView.swift — Chats: your chats and answers (and projects), with search and a new
 * chat within reach of your thumb. It opens over Home; a chat opens out of its row.
 */

import SwiftUI
import HubKit

struct ChatListView: View {
    @Environment(ConversationStore.self) private var store
    @Environment(ProviderStore.self) private var providers
    @Environment(ProjectStore.self) private var projects
    /// the rows a chat opens out of
    let zoom: Namespace.ID
    let onOpen: (UUID) -> Void
    /// a new empty chat stays listed until you leave it
    @State private var selection: UUID?
    @State private var currentProject: UUID?
    @State private var editingProject: UUID?
    @State private var naming = false
    @State private var projectName = ""
    @State private var search = ""
    @State private var renaming: Conversation?
    @State private var renameText = ""

    var body: some View {
        List {
            if let p = projects.project(currentProject) {
                ProjectHeader(project: p) { editingProject = p.id }.listRowSeparator(.hidden).pageRow()
            } else if search.isEmpty, !projects.projects.isEmpty {
                GroupHeader(title: "Projects")
                ForEach(projects.projects) { p in
                    Button { currentProject = p.id; selection = nil } label: {
                        HStack(spacing: Theme.Space.m) {
                            Image(systemName: p.symbol).frame(width: 24)
                            Text(p.name).font(Theme.Typography.rowTitle)
                            Spacer(minLength: 0)
                            let n = store.conversations.filter { $0.projectId == p.id && !$0.messages.isEmpty }.count
                            if n > 0 { Text("\(n)").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
                            Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Palette.textTertiary)
                        }
                        .foregroundStyle(Theme.Palette.text)
                        .padding(.vertical, Theme.Space.s)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pageRow()
                }
            }
            ForEach(groups, id: \.title) { g in
                if search.isEmpty { GroupHeader(title: g.title) }
                ForEach(g.items) { c in threadRow(c) }
            }
            if !search.isEmpty, filtered.isEmpty {
                Text("No chats with “\(search)”").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                    .listRowSeparator(.hidden).pageRow()
            }
        }
        .listStyle(.plain)
        .contentMargins(.horizontal, Theme.Space.page - Theme.Space.xl, for: .scrollContent)
        .softTop()
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .overlay {
            if filtered.isEmpty && search.isEmpty && (currentProject != nil || projects.projects.isEmpty) {
                Text("Your searches and chats show up here.").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .navigationTitle(projects.project(currentProject)?.name ?? "Chats")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(currentProject != nil)
        .toolbar {
            if currentProject != nil {
                ToolbarItem(placement: .topBarLeading) {
                    Button { currentProject = nil; selection = nil } label: { Image(systemName: "chevron.backward") }
                        .accessibilityLabel("All chats")
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { projectName = ""; naming = true } label: { Image(systemName: "folder.badge.plus") }
                        .accessibilityLabel("New project")
                }
            }
        }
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
        }
    }

    /// Search and New chat, at the bottom.
    private var bottomBar: some View {
        HStack(spacing: Theme.Space.s + 2) {
            HStack(spacing: Theme.Space.m) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.Palette.textSecondary)
                TextField("Search", text: $search, prompt: Text("Search").foregroundStyle(Theme.Palette.textSecondary))
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.Palette.textSecondary) }
                        .buttonStyle(.press)
                        .accessibilityLabel("Clear")
                }
            }
            .font(Theme.Typography.body)
            .padding(.horizontal, Theme.Space.xl + 2)
            .frame(height: 54)
            .glassEffect(.regular.interactive(), in: Capsule())
            Button { newChat() } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Theme.Palette.onProminent)
                    .frame(width: 54, height: 54)
                    .background(Theme.Palette.prominent, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.press)
            .accessibilityLabel("New chat")
        }
        .padding(.horizontal, Theme.Space.askBox)
        .frame(maxWidth: 680 + Theme.Space.askBox * 2)
        .frame(maxWidth: .infinity)
        .padding(.top, Theme.Space.xxl)
        .padding(.bottom, Theme.Space.s)
        .background {
            LinearGradient(stops: [.init(color: Theme.Palette.background.opacity(0), location: 0),
                                   .init(color: Theme.Palette.background.opacity(0.9), location: 0.5),
                                   .init(color: Theme.Palette.background, location: 1)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func threadRow(_ c: Conversation) -> some View {
                    Button { selection = c.id; onOpen(c.id) } label: {
                        ThreadRow(conversation: c, preview: Self.preview(c), model: providers.label(c.model))
                            .contentShape(Rectangle())
                            .matchedTransitionSource(id: c.id, in: zoom)
                    }
                    .buttonStyle(.plain)
                    .pageRow()
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { delete(c.id) } label: { Label("Delete", systemImage: "trash") }
                    }
                    .swipeActions(edge: .leading) {
                        Button { store.update(c.id, touch: false) { $0.pinned.toggle() } } label: {
                            Label(c.pinned ? "Unpin" : "Pin", systemImage: c.pinned ? "pin.slash" : "pin")
                        }
                        .tint(Theme.Palette.pinned)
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

    /// Pinned, this week, then by month ("December", "November 2025"), newest first.
    private var groups: [(title: String, items: [Conversation])] {
        var out: [(title: String, items: [Conversation])] = []
        let cal = Calendar.current
        let thisYear = cal.component(.year, from: .now)
        for c in filtered {
            let title: String
            if c.pinned { title = "Pinned" }
            else if let days = cal.dateComponents([.day], from: c.updatedAt, to: .now).day, days < 7 { title = "This week" }
            else {
                let y = cal.component(.year, from: c.updatedAt)
                let style: Date.FormatStyle = y == thisYear ? Date.FormatStyle.dateTime.month(.wide) : Date.FormatStyle.dateTime.month(.wide).year()
                title = c.updatedAt.formatted(style)
            }
            if out.last?.title == title { out[out.count - 1].items.append(c) } else { out.append((title, [c])) }
        }
        return out
    }

    private var filtered: [Conversation] {
        let all = store.sorted.filter { !$0.messages.isEmpty || $0.id == selection }
        guard !search.isEmpty else { return all.filter { $0.projectId == currentProject } }
        return all.filter { c in
            c.title.localizedCaseInsensitiveContains(search) || c.messages.contains { $0.text.localizedCaseInsensitiveContains(search) }
        }
    }

    /// A line of markdown as plain text: no **, #, `, [n] or link syntax.
    static func plain(_ md: String) -> String {
        var t = String(md.prefix(400))
        t = t.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s*\[\d+\]"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(\*\*|__|`|^#+\s*|(?<=\n)#+\s*|^\s*[-*]\s+|(?<=\n)\s*[-*]\s+)"#, with: "",
                                   options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// The last thing said in a chat, in one line.
    static func preview(_ c: Conversation) -> String {
        guard let m = c.messages.last(where: { !$0.text.isEmpty }) else { return "" }
        return plain(m.text)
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
            onOpen(empty.id)
            return
        }
        let id = store.create(model: project?.model ?? providers.resolvedDefault(),
                              toolsEnabled: UserDefaults.standard.object(forKey: HubSettings.toolsDefaultKey) as? Bool ?? true,
                              projectId: project?.id)
        selection = id
        onOpen(id)
    }

    private func delete(_ id: UUID) {
        if selection == id { selection = nil }
        store.delete(id)
    }
}

/// "Pinned", "This week", "December": solid, over its chats.
private struct GroupHeader: View {
    let title: String
    var body: some View {
        Text(title).font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text)
            .padding(.top, Theme.Space.l)
            .listRowBackground(Theme.Palette.background)
            .listRowSeparator(.hidden, edges: .top)
            .listRowSeparatorTint(Theme.Palette.hairline)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One chat: its title, when, and a line of it.
private struct ThreadRow: View {
    let conversation: Conversation
    let preview: String
    let model: String
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs - 1) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                Text(conversation.title).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                Spacer(minLength: 0)
                Text(NavMenuPanel.when(conversation.updatedAt)).font(Theme.Typography.meta).monospacedDigit()
                    .foregroundStyle(Theme.Palette.textSecondary).fixedSize()
            }
            if !preview.isEmpty {
                Text(preview).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
            }
        }
        .lineLimit(1)
        .padding(.vertical, Theme.Space.s)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(conversation.updatedAt.formatted(.relative(presentation: .named))), \(model)")
    }
}

/// Lets a plain UUID drive `.sheet(item:)`.
struct IdentifiedUUID: Identifiable { let id: UUID }
