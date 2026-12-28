/*
 * LibraryView.swift — Files: everything that was made or kept, in one grid, newest first.
 * The buttons over it narrow it down: pictures, pages, the workspace's files, recordings,
 * the books that answer without a connection, and quizzes. Tiles are FileTile; a folder opens in
 * WorkspaceView.
 */

import SwiftUI
import QuickLook
import HubKit

struct LibraryView: View {
    enum Kind: Int, CaseIterable, Identifiable {
        case all, pictures, pages, files, recordings, library, quizzes
        var id: Int { rawValue }
        var name: String {
            switch self {
            case .all: "All"
            case .pictures: "Pictures"
            case .pages: "Pages"
            case .files: "Files"
            case .recordings: "Recordings"
            case .library: "Library"
            case .quizzes: "Quizzes"
            }
        }
        var empty: String {
            switch self {
            case .all, .files: "No files yet"
            case .pictures: "No pictures yet"
            case .pages: "No pages yet"
            case .recordings: "No recordings yet"
            case .library: "No books yet"
            case .quizzes: "No quizzes yet"
            }
        }
    }

    var onOpenChat: (UUID) -> Void
    /// shown on its own (its own stack), or opened over Home
    var standalone = true
    @Environment(ConversationStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.roomForSources) private var room
    @Environment(\.pageSpace) private var pages
    @State private var kind = Kind.all
    @State private var made: [FileThing] = []
    @State private var files: [FileThing] = []
    @State private var recordings = RecordingStore.shared
    @State private var stage = AskStage.shared
    @State private var library = OfflineLibrary.shared
    @State private var shelf = SiteShelf.shared
    @State private var videos = VideoMaker.shared
    @State private var quizzes = QuizStore.shared
    @State private var downloader = KiwixDownloader.shared

    @State private var show: PictureShow?
    @State private var film: KeptVideo?
    @State private var deletingVideo: KeptVideo?
    @State private var preview: ArtifactContent?
    @State private var look: URL?
    @State private var reading: ReaderTarget?
    @State private var recording = false
    @State private var importing = false
    @State private var naming = false
    @State private var deletingPicture: Attachment?
    @State private var deleting: FileThing?
    @Namespace private var space

    /// When to look through the chats again: something new in one, or back from the viewer (it can delete).
    private struct Stamp: Equatable { let chats: [[Int]]; let isLooking: Bool }

    private var things: [FileThing] {
        var all = made + files + shelf.sites.map(FileThing.init(site:)) + recordings.items.map(FileThing.init(recording:)) + library.books.map(FileThing.init(book:))
        all += videos.videos.map(FileThing.init(video:))
        all += quizzes.quizzes.map(FileThing.init(quiz:))
        return (kind == .all ? all : all.filter { $0.kind == kind }).sorted { $0.date > $1.date }
    }

    var body: some View {
        let shown = things
        PageStack(own: standalone) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    FilterRow(all: Kind.allCases, picked: $kind) { $0.name }
                    FoldGrid(columns: FileTile.columns, least: 106, gap: Theme.Space.m, spacing: Theme.Space.m) {
                        if kind == .library { more }
                        if kind == .quizzes { quizTiles }
                        if kind == .all, shown.isEmpty {
                            Button { recording = true } label: { FileTile(symbol: "record.circle", title: "New recording") }.buttonStyle(.press)
                            Button { importing = true } label: { FileTile(symbol: "plus", title: "Add files") }.buttonStyle(.press)
                        }
                        ForEach(shown) { t in
                            tile(t).background { if isSealed(t) { SealedMark() } }.transition(.scale(scale: 0.86).combined(with: .opacity))
                        }
                    }
                    .padding(.horizontal, Theme.Space.page)
                    if shown.isEmpty, kind != .all, kind != .quizzes || quizzes.making.isEmpty {
                        NothingYet(kind.empty).padding(.top, Theme.Space.xxxl)
                    }
                }
                .padding(.bottom, Theme.Space.xxl)
                .animation(Theme.Motion.pane, value: kind)
                .animation(Theme.Motion.pane, value: shown.map(\.id))
            }
            .padding(.trailing, stage.model(for: .files).column)
            .softTop()
            .screenBackground()
            .navigationTitle(NavItem.files.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Add files", systemImage: "doc.badge.plus") { importing = true }
                        Button("New folder", systemImage: "folder.badge.plus") { naming = true }
                        Button("New recording", systemImage: "record.circle") { recording = true }
                        Button("Wikipedia and more", systemImage: "books.vertical") { router.push(.offline) }
                    } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add")
                }
            }
            .modifier(AddsFiles(dir: Workspace.root, importing: $importing, naming: $naming, done: list))
            .pictureViewer($show, from: space)
            .fullScreenCover(item: $film) { v in VideoViewer(video: v, space: space) }
            .deletesVideo($deletingVideo) { v in videos.delete(v) }
            .sheet(item: $preview) { ArtifactPreviewView(artifact: $0) }
            .sheet(item: $reading) { ZimReaderView(start: $0.url) }
            .fullScreenCover(isPresented: $recording) {
                RecorderPage { file, length, date in openPage(.recording(recordings.add(file: file, duration: length, date: date))) }
            }
            .quickLookPreview($look, in: files.compactMap(\.file))
            .deletesPicture($deletingPicture) { a in store.deletePicture(a); made.removeAll { $0.picture?.id == a.id } }
            .modifier(DeletesFile(thing: $deleting, delete: delete))
            .onAppear { list(); library.refresh() }
            .refreshable { list(); library.refresh() }
            .task(id: Stamp(chats: store.conversations.map { [$0.id.hashValue, $0.messages.count] }, isLooking: show != nil)) { await gather() }
            .onChange(of: router.librarySection, initial: true) { _, section in
                if let section { kind = section; router.librarySection = nil }
                if router.records {
                    router.records = false
                    // once this page is there: it may only just be coming in
                    Task { try? await Task.sleep(for: .milliseconds(500)); recording = true }
                }
            }
        }
    }

    private func openPage(_ page: AppPage) { router.openBeside(page, room: room) }

    // MARK: a tile, and what a tap and a hold on it do

    /// It was made in a sealed chat.
    private func isSealed(_ t: FileThing) -> Bool {
        switch t.what {
        case .picture(_, let chat), .page(_, _, let chat): store.conversation(chat)?.sealed == true
        case .video(let v): videos.isSealed(v)
        case .site(let s): store.conversation(s.chat)?.sealed == true
        case .quiz(let z): store.conversation(z.chat)?.sealed == true
        default: false
        }
    }

    @ViewBuilder private func tile(_ t: FileThing) -> some View {
        switch t.what {
        case .picture(let a, let chat):
            Button { show = PictureShow(made.compactMap(\.picture), first: a.id) } label: {
                FileTile(thing: t).modifier(GrowsFrom(id: a.id, space: space, radius: FileTile.radius))
            }
            .buttonStyle(.press)
            .contextMenu {
                ShareLink(item: AttachmentStore.url(a)) { Label("Share", systemImage: "square.and.arrow.up") }
                Button("Save to Photos", systemImage: "square.and.arrow.down") { PictureFiles.saveToPhotos(a) }
                if PCLink.shared.pc != nil { Button("Make a video", systemImage: "film") { router.film(a) } }
                Button("Open chat", systemImage: "bubble.left") { onOpenChat(chat) }
                Button("Delete", systemImage: "trash", role: .destructive) { deletingPicture = a }
            }
        case .video(let v):
            Button { film = v } label: {
                FileTile(thing: t)
                    .overlay(alignment: .bottomLeading) {
                        Image(systemName: "play.fill").font(.system(size: 14)).foregroundStyle(.white).shadow(radius: 3).padding(Theme.Space.l).accessibilityHidden(true)
                    }
                    .modifier(GrowsFrom(id: v.id, space: space, radius: FileTile.radius))
            }
            .buttonStyle(.press)
            .contextMenu { VideoChoices(video: v) { deletingVideo = v } }
        case .page(let language, let code, let chat):
            Button { preview = ArtifactContent(title: t.title, language: language, code: code, chat: chat) } label: { FileTile(thing: t) }
                .buttonStyle(.press)
                .contextMenu { Button("Open chat", systemImage: "bubble.left") { onOpenChat(chat) } }
        case .site(let s):
            Button { router.openSite(s.id, room: room, grows: true) } label: { FileTile(thing: t) }
                .buttonStyle(.press)
                .modifier(GrowsFrom(id: AppPage.site(s.id).card, space: pages, radius: Theme.Radius.tile))
                .contextMenu { Button("Open chat", systemImage: "bubble.left") { onOpenChat(s.chat) } }
        case .file(let url):
            Button { if FileRef.reads(url) { openPage(.file(FileRef(url))) } else { look = url } } label: { FileTile(thing: t) }
                .buttonStyle(.press)
                .contextMenu {
                    ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                    if FileRef.reads(url) {
                        Button("Talk it through", systemImage: "person.2.wave.2") { TalkMaker.shared.start(file: FileRef(url), room: room) }
                        Button("Quiz me on this", systemImage: "questionmark.square") { router.push(.quiz(quizzes.about(FileRef(url)))) }
                    }
                    Button("Delete", systemImage: "trash", role: .destructive) { deleting = t }
                }
        case .folder(let url):
            Button { router.push(.folder(url)) } label: { FileTile(thing: t) }
                .buttonStyle(.press)
                .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { deleting = t } }
        case .recording(let r):
            Button { openPage(.recording(r.id)) } label: { FileTile(thing: t, detail: doing(r)) }
                .buttonStyle(.press)
                .contextMenu {
                    if TalkMaker.shared.making != r.id { ShareLink(item: recordings.url(r)) { Label("Share", systemImage: "square.and.arrow.up") } }
                    if !r.lines.isEmpty { ShareLink(item: r.shared) { Label("Share the words", systemImage: "text.alignleft") } }
                    RecordingActions(recording: r)
                    if r.talk == nil {
                        Button("Write it down again", systemImage: "arrow.clockwise") { recordings.transcribe(r.id) }
                            .disabled(recordings.transcribing[r.id] != nil)
                    }
                    Button("Delete", systemImage: "trash", role: .destructive) { deleting = t }
                }
        case .book(let b):
            Button { reading = ReaderTarget(url: URL(string: "zim://\(b.id)/")!) } label: { FileTile(thing: t) }
                .buttonStyle(.press)
                .contextMenu {
                    Toggle("Use for answers", isOn: Binding(get: { library.isEnabled(b) }, set: { library.setEnabled(b, $0) }))
                    Button("Delete", systemImage: "trash", role: .destructive) { deleting = t }
                }
        case .quiz(let z):
            Button { router.push(.quiz(z.id)) } label: { FileTile(thing: t) }
                .buttonStyle(.press)
                .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { deleting = t } }
        }
    }

    /// What's come back, and the ones that are being written.
    @ViewBuilder private var quizTiles: some View {
        let due = quizzes.due
        if due > 0 {
            Button { router.push(.quiz(nil)) } label: { FileTile(symbol: "arrow.counterclockwise", title: "All of them", detail: "\(due) to go over") }.buttonStyle(.press)
        }
        ForEach(quizzes.making.sorted { $0.value.title < $1.value.title }, id: \.key) { id, m in
            Button { router.push(.quiz(id)) } label: { FileTile(symbol: "questionmark.square", title: m.title, detail: m.problem == nil ? "Writing" : "Not written") }.buttonStyle(.press)
                .background { if store.conversation(m.chat)?.sealed == true { SealedMark() } }
        }
    }

    /// Where books come from, with the download that's running.
    private var more: some View {
        Button { router.push(.offline) } label: {
            FileTile(symbol: "arrow.down.circle", title: downloader.book?.title ?? "Get books",
                     detail: downloader.book == nil ? "Wikipedia and more" : downloader.progress.formatted(.percent.precision(.fractionLength(0))))
        }
        .buttonStyle(.press)
    }

    private func doing(_ r: Recording) -> String? {
        if TalkMaker.shared.making == r.id { return TalkMaker.shared.doing }
        if recordings.finding.contains(r.id) { return "Finding the speakers" }
        return recordings.transcribing[r.id] != nil ? "Listening" : recordings.writing[r.id] != nil ? "Writing notes" : recordings.naming.contains(r.id) ? "Finding chapters" : r.error == nil || r.talk != nil ? nil : "Not transcribed"
    }

    private func delete(_ t: FileThing) {
        switch t.what {
        case .file(let u), .folder(let u): try? FileManager.default.removeItem(at: u); list()
        case .recording(let r): recordings.delete(r.id)
        case .book(let b): library.delete(b)
        case .quiz(let z): quizzes.delete(z.id)
        case .picture, .video, .page, .site: break
        }
    }

    // MARK: finding them

    private func list() { files = FileThing.inside(Workspace.root) }

    /// The pictures and pages in your chats. Reading every reply takes a moment, so not on the main thread.
    private func gather() async {
        guard show == nil else { return }
        let chats = store.conversations
        let found = await Task.detached(priority: .userInitiated) {
            chats.flatMap { c in
                c.messages.enumerated().flatMap { i, m -> [FileThing] in
                    var out = m.parts.compactMap { p -> FileThing? in
                        if case .generatedImage(let a) = p { return FileThing(picture: a, chat: c.id, at: m.createdAt) }
                        return nil
                    }
                    // code that draws stays code in a chat that's After dark, here too
                    if m.role == .assistant, !c.isDark, m.text.contains("```") || m.text.contains("<svg") {
                        let asked = c.messages[..<i].last { $0.role == .user }?.text
                        for (n, b) in Markdown.parse(m.text).enumerated() {
                            if case .code(let language, let code, true) = b, Markdown.isPreviewable(language: language) {
                                if let d = SVGDrawing.isDrawing(language, code) ? SVGDrawing(code) : nil, !InReply.mayShow(d, asked: asked) { continue }
                                if InReply.form(language, code) == .page, let p = SmallPage(code), !InReply.mayShow(p, asked: asked) { continue }
                                out.append(FileThing(id: "\(m.id)-\(n)", page: code, language: language, title: InReply.name(language, code) ?? c.title, chat: c.id, at: m.createdAt))
                            }
                        }
                    }
                    return out
                }
            }
        }.value
        guard !Task.isCancelled else { return }
        made = found.sorted { $0.date > $1.date }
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
            .clearOfFold(.looks, at: .center)
    }
}
