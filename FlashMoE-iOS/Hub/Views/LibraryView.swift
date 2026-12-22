/*
 * LibraryView.swift — everything the AI made: images (generated, plots,
 * screenshots), previewable pages/drawings from code blocks, the workspace
 * files, and your recordings with their transcripts and notes.
 */

import SwiftUI
import HubKit

struct LibraryView: View {
    var onOpenChat: (UUID) -> Void
    /// shown on its own (its own stack), or opened over Home
    var standalone = true
    @Environment(ConversationStore.self) private var store
    @Environment(AppRouter.self) private var router
    @State private var kind = 0
    @State private var preview: ArtifactContent?
    @State private var picture: Attachment?

    private struct ImageItem: Identifiable { let id: UUID; let attachment: Attachment; let chat: UUID; let date: Date }
    private struct CodeItem: Identifiable { let id = UUID(); let language: String; let code: String; let chat: UUID; let title: String; let date: Date }

    private var images: [ImageItem] {
        store.conversations.flatMap { c in
            c.messages.flatMap { m in
                m.parts.compactMap { p -> ImageItem? in
                    if case .generatedImage(let a) = p { return ImageItem(id: a.id, attachment: a, chat: c.id, date: m.createdAt) }
                    return nil
                }
            }
        }
        .sorted { $0.date > $1.date }
    }

    private var pages: [CodeItem] {
        store.conversations.flatMap { c in
            c.messages.filter { $0.role == .assistant }.flatMap { m in
                Markdown.parse(m.text).compactMap { b -> CodeItem? in
                    if case .code(let lang, let code, true) = b, Markdown.isPreviewable(language: lang) {
                        return CodeItem(language: lang, code: code, chat: c.id, title: c.title, date: m.createdAt)
                    }
                    return nil
                }
            }
        }
        .sorted { $0.date > $1.date }
    }

    var body: some View {
        PageStack(own: standalone) {
            Group {
                if kind == 0 {
                    let items = images
                    if items.isEmpty {
                        NothingYet("Pictures the AI makes, plots and browser screenshots show up here.")
                    } else {
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: Theme.Space.s)], spacing: Theme.Space.s) {
                                ForEach(items) { it in
                                    let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                                    Button { picture = it.attachment } label: {
                                        AttachmentThumb(attachment: it.attachment, side: 130)
                                            .aspectRatio(1, contentMode: .fit)
                                            .clipShape(shape).contentShape(shape)
                                    }
                                    .buttonStyle(.press)
                                    .accessibilityLabel(it.attachment.displayName)
                                    .contextMenu {
                                        ShareLink(item: AttachmentStore.url(it.attachment)) { Label("Share", systemImage: "square.and.arrow.up") }
                                        Button("Save to Photos", systemImage: "square.and.arrow.down") {
                                            if let img = UIImage(contentsOfFile: AttachmentStore.url(it.attachment).path) { UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil) }
                                        }
                                        Button("Open chat", systemImage: "bubble.left") { onOpenChat(it.chat) }
                                    }
                                }
                            }
                            .padding(.horizontal, Theme.Space.page)
                            .padding(.vertical, Theme.Space.m)
                        }
                    }
                } else if kind == 2 {
                    WorkspaceView()
                } else if kind == 3 {
                    RecordingsView(onOpenChat: onOpenChat)
                } else {
                    let items = pages
                    if items.isEmpty {
                        NothingYet("Web pages, drawings and diagrams the AI writes show up here.")
                    } else {
                        List(items) { it in
                            Button { preview = ArtifactContent(title: it.title, language: it.language, code: it.code) } label: {
                                VStack(alignment: .leading, spacing: Theme.Space.xs - 1) {
                                    Text(it.title).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                                    Text("\(it.language.uppercased()), \(it.date.formatted(date: .abbreviated, time: .shortened))")
                                        .font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                                }
                                .padding(.vertical, Theme.Space.s)
                                .contentShape(Rectangle())
                            }
                            .swipeActions { Button("Chat") { onOpenChat(it.chat) } }
                            .pageRow()
                        }
                        .listStyle(.plain)
                        .contentMargins(.horizontal, Theme.Space.page - Theme.Space.xl, for: .scrollContent)
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                Picker("Kind", selection: $kind) { Text("Images").tag(0); Text("Pages").tag(1); Text("Files").tag(2); Text("Recordings").tag(3) }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, Theme.Space.page)
                    .padding(.bottom, Theme.Space.s)
                    .readableWidth(520)
            }
            .screenBackground()
            .navigationTitle("Files")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $preview) { ArtifactPreviewView(artifact: $0) }
            .fullScreenCover(item: $picture) { a in
                if let img = UIImage(contentsOfFile: AttachmentStore.url(a).path) { PictureViewer(image: img) }
            }
            .onChange(of: router.librarySection, initial: true) { _, section in
                if let section { kind = section; router.librarySection = nil }
            }
        }
    }
}

/// An empty page: one quiet line.
struct NothingYet: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, Theme.Space.xxxl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
