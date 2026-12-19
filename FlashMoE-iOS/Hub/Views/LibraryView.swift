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
                        ContentUnavailableView("No images yet", systemImage: "photo",
                                               description: Text("Images the AI creates, Python plots and browser screenshots show up here."))
                    } else {
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 4)], spacing: 4) {
                                ForEach(items) { it in
                                    if let img = UIImage(contentsOfFile: AttachmentStore.url(it.attachment).path) {
                                        Image(uiImage: img).resizable().scaledToFill()
                                            .frame(minWidth: 0, maxWidth: .infinity).frame(height: 120).clipped()
                                            .contextMenu {
                                                ShareLink(item: Image(uiImage: img), preview: SharePreview("Image", image: Image(uiImage: img)))
                                                Button("Save to Photos", systemImage: "square.and.arrow.down") { UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil) }
                                                Button("Open chat", systemImage: "bubble.left") { onOpenChat(it.chat) }
                                            }
                                    }
                                }
                            }
                        }
                    }
                } else if kind == 2 {
                    WorkspaceView()
                } else if kind == 3 {
                    RecordingsView(onOpenChat: onOpenChat)
                } else {
                    let items = pages
                    if items.isEmpty {
                        ContentUnavailableView("No pages yet", systemImage: "macwindow",
                                               description: Text("Web pages, SVG drawings and diagrams the AI writes show up here."))
                    } else {
                        List(items) { it in
                            Button { preview = ArtifactContent(title: it.title, language: it.language, code: it.code) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(it.title).foregroundStyle(.primary)
                                    Text("\(it.language.uppercased()) · \(it.date.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .swipeActions { Button("Chat") { onOpenChat(it.chat) }.tint(.blue) }
                        }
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
            .onChange(of: router.librarySection, initial: true) { _, section in
                if let section { kind = section; router.librarySection = nil }
            }
        }
    }
}
