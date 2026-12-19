/*
 * HubRootView.swift — the Library: your chats and answers (and projects), and the open one.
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
                            .tint(Theme.Palette.text)
                            .pageRow()
                        }
                        Button { projectName = ""; naming = true } label: { Label("New project", systemImage: "folder.badge.plus") }
                            .tint(Theme.Palette.accent)
                            .pageRow()
                    } header: { SectionLabel(title: "Projects", symbol: "folder") }
                }
                Section {
                    ForEach(groups, id: \.title) { g in
                        if search.isEmpty { MonthHeader(title: g.title, count: g.items.count) }
                        ForEach(g.items) { c in threadRow(c) }
                    }
                } header: {
                    if currentProject == nil && search.isEmpty && !projects.projects.isEmpty {
                        SectionLabel(title: "Threads", symbol: "clock.arrow.circlepath")
                    }
                }
            }
            .listStyle(.plain)
            .screenBackground()
            .overlay {
                if filtered.isEmpty && search.isEmpty && (currentProject != nil || projects.projects.isEmpty) {
                    ContentUnavailableView("Nothing here yet", systemImage: "clock.arrow.circlepath",
                                           description: Text("Your searches and chats show up here. Ask something on Home, or tap the pencil."))
                }
            }
            .searchable(text: $search, prompt: "Search your threads")
            .navigationTitle(projects.project(currentProject)?.name ?? "Library")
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
                    Label("Pick a thread", systemImage: "sparkle")
                } actions: {
                    Button("New chat") { newChat() }.buttonStyle(.borderedProminent)
                }
                .screenBackground()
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
        }
    }

    @ViewBuilder
    private func threadRow(_ c: Conversation) -> some View {
                    NavigationLink(value: c.id) {
                        LibraryRow(conversation: c, preview: preview(c), model: providers.label(c.model))
                    }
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

    /// Pinned first, then by month ("December", "November 2025"), newest first.
    private var groups: [(title: String, items: [Conversation])] {
        var out: [(title: String, items: [Conversation])] = []
        let cal = Calendar.current
        let thisYear = cal.component(.year, from: .now)
        for c in filtered {
            let title: String
            if c.pinned { title = "Pinned" }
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

    private func preview(_ c: Conversation) -> String {
        guard let m = c.messages.last(where: { !$0.text.isEmpty }) else { return providers.label(c.model) }
        return Self.plain(m.text)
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

/// "December" — a big thin month name over its threads, with how many.
private struct MonthHeader: View {
    let title: String
    let count: Int
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(title == "Pinned" ? Theme.Typography.numeral : Theme.Typography.month).tracking(-1.2)
                .foregroundStyle(Theme.Palette.text)
            Spacer(minLength: 0)
            Text("\(count) \(count == 1 ? "thread" : "threads")").monoLabel(Theme.Palette.textTertiary)
        }
        .padding(.top, Theme.Space.l)
        .listRowBackground(Theme.Palette.background)
        .listRowSeparator(.hidden)
        .accessibilityAddTraits(.isHeader)
    }
}

/// One thread in the Library: an outlined icon (search, chat, picture), its title, a line
/// of it, and when.
private struct LibraryRow: View {
    let conversation: Conversation
    let preview: String
    let model: String
    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.m + 2) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(conversation.pinned ? Theme.Palette.pinned : Theme.Palette.textSecondary)
                .frame(width: 30, height: 30)
                .overlay(Circle().strokeBorder(Theme.Palette.hairlineStrong))
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(conversation.title).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).lineLimit(1)
                Text(preview).font(Theme.Typography.rowDetail).foregroundStyle(Theme.Palette.textSecondary).lineLimit(2)
            }
            Spacer(minLength: Theme.Space.s)
            Text(when).monoLabel(Theme.Palette.textTertiary).padding(.top, 3)
        }
        .padding(.vertical, Theme.Space.xs)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(conversation.updatedAt.formatted(.relative(presentation: .named))), \(model)")
    }

    private var symbol: String {
        if conversation.pinned { return "pin" }
        if isAnswer { return "magnifyingglass" }
        if hasImage { return "paintbrush" }
        return "bubble.left"
    }

    /// "14:02" today, "Mon" this week, "12 Dec" before
    private var when: String {
        let d = conversation.updatedAt
        let cal = Calendar.current
        if cal.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
        if let days = cal.dateComponents([.day], from: d, to: .now).day, days < 7 { return d.formatted(.dateTime.weekday(.abbreviated)) }
        return d.formatted(.dateTime.day().month(.abbreviated))
    }

    /// started as a search (the first reply is a web search)
    private var isAnswer: Bool {
        conversation.messages.dropFirst().first?.parts.contains { if case .toolCall(let c) = $0 { return c.name == "web_search" }; return false } ?? false
    }

    private var hasImage: Bool {
        conversation.messages.contains { $0.parts.contains { if case .generatedImage = $0 { return true }; return false } }
    }
}

/// Lets a plain UUID drive `.sheet(item:)`.
struct IdentifiedUUID: Identifiable { let id: UUID }
