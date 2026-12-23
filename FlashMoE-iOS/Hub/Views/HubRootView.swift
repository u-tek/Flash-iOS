/*
 * HubRootView.swift — Chats: what's going on now on top, then your chats by day, with search
 * and a new chat within reach of your thumb. Its title opens what's snoozed and what's done.
 * It opens over Home; a chat opens out of its row. The rows are in ChatRows.swift.
 */

import SwiftUI
import HubKit

struct ChatListView: View {
    @Environment(ProviderStore.self) private var providers
    @Environment(ProjectStore.self) private var projects
    @Environment(\.isCover) private var cover
    /// the rows a chat opens out of
    let zoom: Namespace.ID
    let onOpen: (UUID) -> Void
    @State private var list = InboxState()

    var body: some View {
        ChatRows(list: list, zoom: zoom, open: onOpen)
            .screenBackground()
            .safeAreaInset(edge: .bottom, spacing: 0) { InboxFoot(list: list, onNewChat: { onOpen(list.newChat()) }) }
            .navigationTitle(projects.project(list.project)?.name ?? list.box.name)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(list.project != nil)
            .toolbar {
                if list.project != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { list.project = nil } label: { Image(systemName: "chevron.backward") }
                            .accessibilityLabel("All chats")
                    }
                } else {
                    ToolbarItem(placement: .title) {
                        InboxTitle(list: list, font: cover ? Theme.Typography.pageTitle : Theme.Typography.body.weight(.semibold))
                    }
                    .sharedBackgroundVisibility(.hidden)
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { list.namingProject = true } label: { Image(systemName: "folder.badge.plus") }
                            .accessibilityLabel("New project")
                    }
                }
            }
            .modifier(InboxDialogs(list: list))
            .task { await providers.refreshLocalModels() }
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
}

/// Lets a plain UUID drive `.sheet(item:)`.
struct IdentifiedUUID: Identifiable { let id: UUID }
