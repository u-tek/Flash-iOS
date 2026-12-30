/*
 * LibraryView.swift — Files: everything that was made or kept, in one grid, newest first.
 * The search and the buttons over it narrow it down: pictures, pages, the workspace's files,
 * recordings, quizzes, and the books that answer without a connection. Tiles are FileTile, each
 * with its "…"; a folder opens in WorkspaceView.
 */

import SwiftUI
import QuickLook
import HubKit

struct LibraryView: View {
    enum Kind: Int, CaseIterable, Identifiable {
        case all, pictures, pages, files, recordings, quizzes, library
        var id: Int { rawValue }
        var name: String {
            switch self {
            case .all: "All"
            case .pictures: "Pictures"
            case .pages: "Pages"
            case .files: "Documents"
            case .recordings: "Recordings"
            case .quizzes: "Quizzes"
            case .library: "Offline books"
            }
        }
    }

    var onOpenChat: (UUID) -> Void
    @Environment(ConversationStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.roomForSources) private var room
    @Environment(\.pageSpace) private var pages
    @State private var kind = Kind.all
    @State private var query = ""
    @FocusState private var searching: Bool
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
    @Namespace private var mark

    /// When to look through the chats again: something new in one, or back from the viewer (it can delete).
    private struct Stamp: Equatable { let chats: [[Int]]; let isLooking: Bool }

    private var words: String { query.trimmingCharacters(in: .whitespaces) }

    private var things: [FileThing] {
        var all = made + files + shelf.sites.map(FileThing.init(site:)) + recordings.items.map(FileThing.init(recording:)) + library.books.map(FileThing.init(book:))
        all += videos.videos.map(FileThing.init(video:))
        all += quizzes.quizzes.map(FileThing.init(quiz:))
        if kind != .all { all.removeAll { $0.kind != kind } }
        if !words.isEmpty { all.removeAll { !$0.title.localizedStandardContains(words) } }
        return all.sorted { $0.date > $1.date }
    }

    var body: some View {
        let shown = things
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                head
                TileGrid {
                    if kind == .library { download }
                    if kind == .quizzes, words.isEmpty { quizTiles }
                    ForEach(shown) { t in
                        tile(t).background { if isSealed(t) { SealedMark() } }.transition(.scale(scale: 0.86).combined(with: .opacity))
                    }
                }
                if shown.isEmpty { empty }
            }
            .placeEdges().padding(.bottom, Theme.Space.xxl)
            .animation(Theme.Motion.pane, value: kind)
            .animation(Theme.Motion.pane, value: shown.map(\.id))
        }
        .placeBar(.files) { adds { Image(systemName: "plus") }.accessibilityLabel("Add") }
        .scrollDismissesKeyboard(.interactively)
        .padding(.trailing, stage.model(for: .files).column)
        .softTop()
        .screenBackground()
        .modifier(AddsFiles(dir: Workspace.root, importing: $importing, naming: $naming, done: list))
        .pictureViewer($show, from: space)
        .fullScreenCover(item: $film) { v in VideoViewer(video: v, space: space) }
        .asksToDelete($deletingVideo, name: \.title) { v in videos.delete(v) }
        .sheet(item: $preview) { ArtifactPreviewView(artifact: $0) }
        .sheet(item: $reading) { ZimReaderView(start: $0.url) }
        .fullScreenCover(isPresented: $recording) {
            RecorderPage { file, length, date in openPage(.recording(recordings.add(file: file, duration: length, date: date))) }
        }
        .quickLookPreview($look, in: files.compactMap(\.file))
        .deletesPicture($deletingPicture) { a in store.deletePicture(a); made.removeAll { $0.picture?.id == a.id } }
        .asksToDelete($deleting, name: \.title) { delete($0) }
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

    private func openPage(_ page: AppPage) { router.openBeside(page, room: room) }

    // MARK: over the tiles

    private var head: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            TwoSides(AnyLayout(VStackLayout(spacing: Theme.Space.m)), open: true, at: .top) { _ in
                PlaceHead(place: .files) { adds { Label("Add", systemImage: "plus") }.menuStyle(.button).buttonStyle(.pillMain) }
            } second: { _ in
                SearchField(text: $query, prompt: "Search files", focus: $searching)
            }
            TwoSides(AnyLayout(VStackLayout(spacing: Theme.Space.s)), open: true, at: .top) { _ in
                kinds(Kind.allCases.prefix(4))
            } second: { _ in
                kinds(Kind.allCases.dropFirst(4))
            }
        }
    }

    private func kinds(_ part: ArraySlice<Kind>) -> some View {
        Wrap(gap: Theme.Space.s) {
            ForEach(part) { k in FilterPill(name: k.name, isOn: k == kind, mark: mark) { kind = k } }
        }
    }

    private func adds<Name: View>(@ViewBuilder _ name: () -> Name) -> some View {
        let name = name()
        return Menu {
            Button("Files", systemImage: "doc.badge.plus") { importing = true }
            Button("Folder", systemImage: "folder.badge.plus") { naming = true }
            Button("Recording", systemImage: "record.circle") { recording = true }
            Button("Offline books", systemImage: "books.vertical") { router.push(.offline) }
        } label: { name }
    }

    /// The button that fills what's empty.
    @ViewBuilder private var empty: some View {
        if !words.isEmpty { NothingYet("Nothing found") } else {
            Group {
                switch kind {
                case .all, .files: Button("Add files", systemImage: "plus") { importing = true }
                case .pictures: Button("Make a picture", systemImage: "paintbrush.pointed") { WidgetShelf.shared.side = .pictures; router.open(.create) }
                case .pages: Button("New chat", systemImage: "square.and.pencil") { router.newChat() }
                case .recordings: Button("New recording", systemImage: "record.circle") { recording = true }
                case .quizzes: if quizzes.making.isEmpty { Button("Pick a document", systemImage: "doc") { kind = .files } }
                case .library: Button("Get books", systemImage: "arrow.down.circle") { router.push(.offline) }
                }
            }
            .buttonStyle(.pillQuiet)
        }
    }

    // MARK: a tile, and what can be done with it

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

    private func tile(_ t: FileThing) -> some View {
        Button { open(t) } label: { face(t) }
            .buttonStyle(.press)
            .tileMenu(t) { choices(t) }
    }

    @ViewBuilder private func face(_ t: FileThing) -> some View {
        switch t.what {
        case .picture(let a, _):
            FileTile(thing: t).modifier(GrowsFrom(id: a.id, space: space, radius: FileTile.radius))
        case .video(let v):
            FileTile(thing: t)
                .overlay(alignment: .bottomLeading) {
                    Image(systemName: "play.fill").font(.system(size: 14)).foregroundStyle(.white).shadow(radius: 3).padding(Theme.Space.l).accessibilityHidden(true)
                }
                .modifier(GrowsFrom(id: v.id, space: space, radius: FileTile.radius))
        case .site(let s): FileTile(thing: t).modifier(GrowsFrom(id: AppPage.site(s.id).card, space: pages, radius: FileTile.radius))
        case .recording(let r): FileTile(thing: t, detail: doing(r))
        default: FileTile(thing: t)
        }
    }

    private func open(_ t: FileThing) {
        switch t.what {
        case .picture(let a, _): show = PictureShow(made.compactMap(\.picture), first: a.id)
        case .video(let v): film = v
        case .page(let language, let code, let chat): preview = ArtifactContent(title: t.title, language: language, code: code, chat: chat)
        case .site(let s): router.openSite(s.id, room: room, grows: true)
        case .file(let url): if FileRef.reads(url) { openPage(.file(FileRef(url))) } else { look = url }
        case .folder(let url): router.push(.folder(url))
        case .recording(let r): openPage(.recording(r.id))
        case .book(let b): reading = ReaderTarget(url: URL(string: "zim://\(b.id)/")!)
        case .quiz(let z): router.push(.quiz(z.id))
        }
    }

    @ViewBuilder private func choices(_ t: FileThing) -> some View {
        switch t.what {
        case .picture(let a, let chat):
            ShareLink(item: AttachmentStore.url(a)) { Label("Share", systemImage: "square.and.arrow.up") }
            Button("Save to Photos", systemImage: "square.and.arrow.down") { PictureFiles.saveToPhotos(a) }
            if PCLink.shared.pc != nil { Button("Make a video", systemImage: "film") { router.film(a) } }
            openChat(chat)
            deletes { deletingPicture = a }
        case .video(let v): VideoChoices(video: v) { deletingVideo = v }
        case .page(_, _, let chat): openChat(chat)
        case .site(let s): openChat(s.chat)
        case .file(let url): FileActions(file: FileRef(url)) { deleting = t }
        case .folder: deletes { deleting = t }
        case .recording(let r): RecordingActions(recording: r) { deleting = t }
        case .book(let b):
            Toggle("Use for answers", isOn: Binding(get: { library.isEnabled(b) }, set: { library.setEnabled(b, $0) }))
            deletes { deleting = t }
        case .quiz(let z):
            Button("Start", systemImage: "play") { router.push(.quiz(z.id)) }
            deletes { deleting = t }
        }
    }

    private func openChat(_ id: UUID) -> some View { Button("Open chat", systemImage: "bubble.left") { onOpenChat(id) } }

    @ViewBuilder private func deletes(_ run: @escaping () -> Void) -> some View {
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive, action: run)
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

    /// The book that's on its way.
    @ViewBuilder private var download: some View {
        if let b = downloader.book {
            Button { router.push(.offline) } label: {
                FileTile(symbol: "arrow.down.circle", title: b.title, detail: downloader.progress.formatted(.percent.precision(.fractionLength(0))))
            }
            .buttonStyle(.press)
        }
    }

    private func doing(_ r: Recording) -> String? {
        if TalkMaker.shared.making == r.id { return TalkMaker.shared.doing }
        if recordings.finding.contains(r.id) { return "Telling speakers apart" }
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

// MARK: - the head of a place

/// A place's name, large, over its page, with the buttons that stand beside it on the open phone.
struct PlaceHead<Buttons: View>: View {
    let place: NavItem
    @ViewBuilder let buttons: Buttons
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Text(place.title).font(Theme.Typography.pageTitle).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if sizeClass == .regular { buttons }
        }
        .frame(minHeight: Theme.Size.iconButton)
    }
}

extension View {
    /// From the edges to what's on it. On the open phone the name stands where a list's does.
    func placeEdges() -> some View { modifier(PlaceEdges()) }

    /// For the page's scroll view: the bar has the buttons, and the name once the large one has scrolled away. On the
    /// open phone the buttons are in PlaceHead too, and there is no bar.
    func placeBar<Buttons: View>(_ place: NavItem, @ViewBuilder _ buttons: () -> Buttons) -> some View { modifier(NamesPlace(place: place, buttons: buttons())) }
}

private struct PlaceEdges: ViewModifier {
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        content.padding(.leading, sizeClass == .regular ? Theme.Space.wideEdge : Theme.Space.page).padding(.trailing, Theme.Space.page)
    }
}

private struct NamesPlace<Buttons: View>: ViewModifier {
    let place: NavItem
    let buttons: Buttons
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var scrolled = false

    func body(content: Content) -> some View {
        let isOpen = sizeClass == .regular
        content
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 40 } action: { _, now in
                withAnimation(Theme.Motion.quick) { scrolled = now }
            }
            .beginsBelowTop()
            .navigationTitle(scrolled && !isOpen ? place.title : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(isOpen ? .hidden : .automatic, for: .navigationBar)
            .toolbar { if !isOpen { ToolbarItem(placement: .topBarTrailing) { buttons } } }
    }
}
