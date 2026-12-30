/*
 * WorkspaceView.swift — the pieces of Files: what a thing in it is, its tile, the row of
 * buttons that narrows a page down, and a folder of the workspace. The same folder is in
 * the Files app and is /workspace in Python.
 */

import SwiftUI
import QuickLook
import UniformTypeIdentifiers
import HubKit

// MARK: - a thing

struct FileThing: Identifiable {
    enum What {
        case picture(Attachment, chat: UUID)
        case video(KeptVideo)
        case page(language: String, code: String, chat: UUID)
        case site(Site)
        case file(URL), folder(URL)
        case recording(Recording)
        case book(ZimBook)
        case quiz(Quiz)
    }

    let id: String
    let what: What
    let title: String
    var detail = ""
    let date: Date

    init(picture a: Attachment, chat: UUID, at date: Date) {
        id = a.id.uuidString; what = .picture(a, chat: chat); title = a.displayName; self.date = date
    }

    init(video v: KeptVideo) {
        id = v.id.uuidString; what = .video(v); title = v.title; date = v.at
    }

    init(id: String, page code: String, language: String, title: String, chat: UUID, at date: Date) {
        self.id = id; what = .page(language: language, code: code, chat: chat); self.title = title; detail = language.uppercased(); self.date = date
    }

    init(site s: Site) {
        id = s.id.uuidString; what = .site(s); title = s.title.isEmpty ? (s.folder as NSString).lastPathComponent : s.title
        detail = Self.day(s.at); date = s.at
    }

    init(recording r: Recording) {
        id = r.id.uuidString; what = .recording(r); title = r.title; detail = Transcriber.clock(r.duration); date = r.date
    }

    init(book b: ZimBook) {
        id = b.id; what = .book(b); title = b.title; detail = KiwixDownloader.bytes(Int64(b.size))
        date = (try? b.url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
    }

    init(quiz z: Quiz) {
        id = z.id.uuidString; what = .quiz(z); title = z.title; detail = z.line(); date = z.made
    }

    init(file url: URL) {
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
        let isFolder = v?.isDirectory == true
        id = url.path; what = isFolder ? .folder(url) : .file(url); title = url.lastPathComponent
        date = v?.contentModificationDate ?? .distantPast
        detail = isFolder ? Self.day(date) : Workspace.byteString(v?.fileSize ?? 0)
    }

    /// What's in a folder, newest first.
    static func inside(_ dir: URL) -> [FileThing] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
                                                                 options: [.skipsHiddenFiles])) ?? []
        return urls.map(FileThing.init(file:)).sorted { $0.date > $1.date }
    }

    private static func day(_ d: Date) -> String { d.formatted(date: .abbreviated, time: .omitted) }

    var kind: LibraryView.Kind {
        switch what {
        case .picture, .video: .pictures
        case .page, .site: .pages
        case .file, .folder: .files
        case .recording: .recordings
        case .book: .library
        case .quiz: .quizzes
        }
    }

    var file: URL? { if case .file(let u) = what { u } else { nil } }
    var picture: Attachment? { if case .picture(let a, _) = what { a } else { nil } }

    var video: KeptVideo? { if case .video(let v) = what { v } else { nil } }

    /// Shown instead of a symbol.
    var image: URL? {
        if let a = picture { return AttachmentStore.url(a) }
        if let v = video { return HubPaths.dir("videos").appendingPathComponent(v.still) }
        return file.flatMap { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true ? $0 : nil }
    }

    var symbol: String {
        switch what {
        case .picture: "photo"
        case .video: "film"
        case .page: "doc.richtext"
        case .site: "globe"
        case .folder: "folder"
        case .recording(let r): r.talk == nil ? "waveform" : "person.2.wave.2"
        case .book: "book.closed"
        case .quiz: "questionmark.square"
        case .file(let u): Self.symbol(u)
        }
    }

    static func symbol(_ url: URL) -> String {
        guard let t = UTType(filenameExtension: url.pathExtension) else { return "doc" }
        if t.conforms(to: .image) { return "photo" }
        if t.conforms(to: .pdf) { return "doc.richtext" }
        if t.conforms(to: .sourceCode) || t.conforms(to: .script) { return "chevron.left.forwardslash.chevron.right" }
        if t.conforms(to: .commaSeparatedText) || t.conforms(to: .spreadsheet) { return "tablecells" }
        if t.conforms(to: .text) { return "doc.text" }
        if t.conforms(to: .audiovisualContent) { return "play.rectangle" }
        return "doc"
    }
}

// MARK: - its tile

/// The picture itself, or a symbol, a name and one short line.
struct FileTile: View {
    static var radius: CGFloat { Theme.Radius.group }
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 150

    var symbol: String
    var title: String
    var detail = ""
    var image: URL?

    init(symbol: String, title: String, detail: String = "") {
        self.symbol = symbol; self.title = title; self.detail = detail
    }

    /// `detail`: what's happening to it now, in place of its own line.
    init(thing t: FileThing, detail: String? = nil) {
        symbol = t.symbol; title = t.title; self.detail = detail ?? t.detail; image = t.image
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        Color.clear
            .frame(height: height)
            .overlay {
                if let image {
                    FilePicture(file: image, side: 170)
                } else {
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        Image(systemName: symbol).font(.system(size: 24, weight: .light)).foregroundStyle(Theme.Palette.textSecondary)
                        Spacer(minLength: 0)
                        Text(title).font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.text).lineLimit(2).multilineTextAlignment(.leading)
                        if !detail.isEmpty {
                            Text(detail).font(Theme.Typography.meta).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
                                .contentTransition(.numericText())
                        }
                    }
                    .padding(Theme.Space.l)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            }
            .background(Theme.Palette.surface, in: shape)
            .clipShape(shape)
            .contentShape(shape)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(detail.isEmpty ? title : "\(title), \(detail)")
    }
}

/// The tiles in a grid. On the open phone each side of the fold has two columns of its own.
struct FileGrid<Content: View>: View {
    @ViewBuilder let content: Content
    /// How wide the two sides are, with the strip between them in the middle.
    @State private var sides: [CGFloat] = []

    var body: some View {
        LazyVGrid(columns: columns, spacing: Theme.Space.m) { content }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .fromFold([CGFloat].self, flat: true, { own, size in
                guard own.way == .book, let s = own.sides(of: CGRect(origin: .zero, size: size)) else { return [] }
                return [s.first.width, own.frame.width, s.second.width]
            }, to: { sides = $0 })
            .movesWithFold(sides)
    }

    private var columns: [GridItem] {
        let gap = Theme.Space.m
        guard sides.count == 3 else { return [GridItem(.adaptive(minimum: 140), spacing: gap)] }
        let left = GridItem.Size.fixed((sides[0] - gap) / 2), right = GridItem.Size.fixed((sides[2] - gap) / 2)
        return [GridItem(left, spacing: gap), GridItem(left, spacing: sides[1]), GridItem(right, spacing: gap), GridItem(right)]
    }
}

extension View {
    /// What can be done with a tile: behind the "…" in its corner, and by holding it.
    func tileMenu<Items: View>(_ t: FileThing, @ViewBuilder _ items: @escaping () -> Items) -> some View {
        contextMenu(menuItems: items)
            .overlay(alignment: .topTrailing) { MoreMenu(of: t.title, ground: t.image == nil ? .none : .picture, items: items).padding(Theme.Space.xs) }
    }
}

// MARK: - narrowing down

/// A row of buttons, one of them on; the mark slides to the one you pick.
struct FilterRow<T: Hashable & Identifiable>: View {
    let all: [T]
    @Binding var picked: T
    let name: (T) -> String
    @Namespace private var mark

    var body: some View {
        ScrollViewReader { to in
            ScrollView(.horizontal) {
                HStack(spacing: Theme.Space.s) {
                    ForEach(all) { k in
                        FilterPill(name: name(k), isOn: k == picked, mark: mark) { picked = k; to.scrollTo(k.id) }
                            .id(k.id)
                    }
                }
                .padding(.horizontal, Theme.Space.page)
            }
            .scrollIndicators(.hidden)
        }
    }
}

/// One of them.
struct FilterPill: View {
    let name: String
    let isOn: Bool
    let mark: Namespace.ID
    let pick: () -> Void

    var body: some View {
        Button {
            Feel.tick()
            withAnimation(Theme.Motion.quick) { pick() }
        } label: {
            Text(name).font(Theme.Typography.label)
                .foregroundStyle(isOn ? Theme.Palette.onProminent : Theme.Palette.text)
                .padding(.horizontal, Theme.Space.l).frame(minHeight: 36)
                .background {
                    if isOn { Pill().fill(Theme.Palette.prominent).matchedGeometryEffect(id: "on", in: mark) }
                    else { Pill().fill(Theme.Palette.surface) }
                }
                .padding(.vertical, Theme.Space.xs)
                .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - adding and deleting

/// Files from the Files app, and new folders.
struct AddsFiles: ViewModifier {
    let dir: URL
    @Binding var importing: Bool
    @Binding var naming: Bool
    let done: () -> Void
    @State private var name = ""
    @State private var error: String?

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                for from in urls {
                    let scoped = from.startAccessingSecurityScopedResource()
                    defer { if scoped { from.stopAccessingSecurityScopedResource() } }
                    do { try FileManager.default.copyItem(at: from, to: Workspace.uniqueURL(dir.appendingPathComponent(from.lastPathComponent))) }
                    catch { self.error = error.localizedDescription }
                }
                done()
            }
            .alert("New folder", isPresented: $naming) {
                TextField("Name", text: $name)
                Button("Create") {
                    let n = name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-")
                    name = ""
                    guard !n.isEmpty, n != ".", n != ".." else { return }
                    do { try FileManager.default.createDirectory(at: dir.appendingPathComponent(n), withIntermediateDirectories: true) }
                    catch { self.error = error.localizedDescription }
                    done()
                }
                Button("Cancel", role: .cancel) { name = "" }
            }
            .alert("That didn't work", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
    }
}

struct DeletesFile: ViewModifier {
    @Binding var thing: FileThing?
    let delete: (FileThing) -> Void

    func body(content: Content) -> some View {
        content.alert("Delete “\(thing?.title ?? "")”?", isPresented: Binding(get: { thing != nil }, set: { if !$0 { thing = nil } }), presenting: thing) { t in
            Button("Delete", role: .destructive) { delete(t) }
            Button("Cancel", role: .cancel) {}
        }
    }
}

// MARK: - a folder

struct WorkspaceView: View {
    var dir: URL = Workspace.root
    /// it's one of the app's pages, not inside a sheet
    var inPages = false
    @Environment(AppRouter.self) private var router
    @Environment(\.roomForSources) private var room
    @State private var stage = AskStage.shared
    @State private var things: [FileThing] = []
    @State private var look: URL?
    @State private var importing = false
    @State private var naming = false
    @State private var deleting: FileThing?

    var body: some View {
        ScrollView {
            FileGrid {
                ForEach(things) { t in
                    Group {
                        if let url = t.file {
                            Button { if inPages, FileRef.reads(url) { router.openBeside(.file(FileRef(url)), room: room) } else { look = url } } label: { FileTile(thing: t) }
                        } else if inPages {
                            Button { router.push(.folder(URL(fileURLWithPath: t.id))) } label: { FileTile(thing: t) }
                        } else {
                            NavigationLink { WorkspaceView(dir: URL(fileURLWithPath: t.id)) } label: { FileTile(thing: t) }
                        }
                    }
                    .buttonStyle(.press)
                    .tileMenu(t) {
                        if let url = t.file { FileActions(file: FileRef(url), asks: inPages) { deleting = t } } else {
                            Button("Delete", systemImage: "trash", role: .destructive) { deleting = t }
                        }
                    }
                    .transition(.scale(scale: 0.86).combined(with: .opacity))
                }
            }
            .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.m)
            .animation(Theme.Motion.pane, value: things.map(\.id))
        }
        .overlay {
            if things.isEmpty { Button("Add files", systemImage: "plus") { importing = true }.buttonStyle(.pillQuiet).clearOfFold(at: .center) }
        }
        .padding(.trailing, inPages ? stage.model(for: .folder(dir)).column : 0)
        .softTop()
        .screenBackground()
        .navigationTitle(dir == Workspace.root ? "Files" : dir.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Files", systemImage: "doc.badge.plus") { importing = true }
                    Button("Folder", systemImage: "folder.badge.plus") { naming = true }
                } label: { Image(systemName: "plus") }
                .accessibilityLabel("Add")
            }
        }
        .modifier(AddsFiles(dir: dir, importing: $importing, naming: $naming, done: list))
        .modifier(DeletesFile(thing: $deleting) { t in try? FileManager.default.removeItem(at: URL(fileURLWithPath: t.id)); list() })
        .quickLookPreview($look, in: things.compactMap(\.file))
        .onAppear(perform: list)
        .refreshable { list() }
    }

    private func list() { things = FileThing.inside(dir) }
}
