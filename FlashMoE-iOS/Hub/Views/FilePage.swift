/*
 * FilePage.swift — a file on a page of its own that you can ask: the answer lies over the
 * ask box, the file turns to the page and the sentence gets a marker. A strip at the edge
 * has a mark for every page: slide along it. Unfolded, it stands beside your files or the
 * chat it's in (SourceColumn).
 */

import PDFKit
import SwiftUI
import HubKit

struct FilePage: View {
    let ref: FileRef
    @Environment(AppRouter.self) private var router
    @State private var deleting = false

    var body: some View {
        FileBody(ref: ref, page: .file(ref))
            .screenBackground()
            .navigationTitle(ref.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { ShareFile(file: ref, chat: FileDesk.on(ref).chat, delete: isMine ? { deleting = true } : nil) }
            }
            .confirmationDialog("Delete “\(ref.name)”?", isPresented: $deleting, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    try? FileManager.default.removeItem(at: ref.url)
                    if router.path.last == .file(ref) { router.path.removeLast() }
                }
            }
    }

    /// Among the app's files, not one of a chat's own.
    private var isMine: Bool { ref.url.path.hasPrefix(Workspace.root.path) }
}

/// The "…" of a file that's open.
struct ShareFile: View {
    let file: FileRef
    /// the chat it stands beside
    var chat: UUID? = nil
    var delete: (() -> Void)? = nil

    var body: some View {
        MoreMenu(of: file.name, ground: .bar) { FileActions(file: file, chat: chat, delete: delete) }
    }
}

/// What can be done with a file: on its page, and on its tile.
struct FileActions: View {
    let file: FileRef
    var chat: UUID? = nil
    /// It's among the app's pages, where a quiz or a podcast has a page to open.
    var asks = true
    var delete: (() -> Void)? = nil
    @Environment(AppRouter.self) private var router
    @Environment(\.roomForSources) private var room

    var body: some View {
        ShareLink(item: file.url) { Label("Share", systemImage: "square.and.arrow.up") }
        if asks, FileRef.reads(file.url) {
            Button("Quiz me on this", systemImage: "questionmark.square") { router.push(.quiz(QuizStore.shared.about(file, chat: chat))) }
            Button("Make a podcast", systemImage: "person.2.wave.2") { TalkMaker.shared.start(file: file, room: room) }
        }
        if let delete {
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
        }
    }
}

/// The file itself, with its strip. `page`: whose ask box is about it (nil: the chat's own box beside it).
struct FileBody: View {
    let ref: FileRef
    let page: AppPage?
    @Environment(AppRouter.self) private var router
    @State private var desk: FileDesk
    @State private var stage = AskStage.shared

    init(ref: FileRef, page: AppPage?) {
        self.ref = ref; self.page = page
        _desk = State(initialValue: FileDesk.on(ref))
    }

    var body: some View {
        let foot = page == .file(ref) ? stage.height + Theme.Space.l : Theme.Space.xl   // beside a page the box isn't over it
        ZStack(alignment: .trailing) {
            if desk.isPDF {
                PDFPages(desk: desk, foot: foot).ignoresSafeArea(.container, edges: .bottom)
                if desk.count > 1 { PageStrip(desk: desk).padding(.bottom, foot) }
            } else if let t = desk.pages.first {
                TextPages(desk: desk, text: t, foot: foot).ignoresSafeArea(.container, edges: .bottom)
            } else if desk.isRead {
                NothingYet("This file can't be read")
            }
        }
        .onAppear(perform: fillAskBox)
        .onDisappear { if !router.path.contains(.file(ref)), stage.model(for: router.path.last).beside != .file(ref) { FileDesk.close(ref) } }
    }

    private func fillAskBox() {
        guard let page else { return }
        let desk = desk, router = router
        stage.model(for: page).asks("Ask about this file", questions: FileDesk.questions, asked: { desk.asked }, run: desk.ask) { a in
            PageAnswer(asked: a, places: a.place.map { p in [PageAnswer.Place(name: desk.isPDF ? "Page \(p.page)" : "Show it") { desk.show(p) }] } ?? [],
                       onChat: { desk.toChat(router) }, onClose: desk.forget)
        }
    }
}

extension AskModel {
    /// The box asks what's on the page, and the answer lies over it.
    func asks<Card: View>(_ placeholder: String, questions: [String], asked: @escaping () -> PageAsk?, run: @escaping (String) -> Void,
                          @ViewBuilder card: @escaping (PageAsk) -> Card) {
        configure { a in
            a.mode = .chat
            a.modes = [.chat]
            a.placeholder = placeholder
            a.allowsAttachments = false
            a.isRunning = { asked().map { !$0.isDone } ?? false }
            a.light = { asked()?.light ?? .rest }
            a.onStop = { asked()?.stop() }
            a.onSend = { [weak a] in
                guard let a else { return }
                let q = a.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !q.isEmpty else { return }
                a.text = ""
                AskStage.shared.takeCursorOut(); AskStage.shared.sent()
                run(q)
            }
            a.chips = { [weak a] typing in
                guard typing, a?.text.isEmpty == true, asked() == nil else { return [] }
                return questions.map { q in AskChip(title: q) { AskStage.shared.takeCursorOut(); AskStage.shared.sent(); run(q) } }
            }
            a.over = { asked().map { AnyView(card($0)) } }
        }
    }
}

// MARK: - a PDF

private struct PDFPages: UIViewRepresentable {
    let desk: FileDesk
    let foot: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(desk) }

    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.displayMode = .singlePageContinuous
        v.displayDirection = .vertical
        v.pageShadowsEnabled = false
        v.pageBreakMargins = UIEdgeInsets(top: 0, left: 0, bottom: Theme.Space.l, right: 0)
        v.backgroundColor = .clear
        v.document = desk.pdf
        v.autoScales = true
        context.coordinator.watch(v)
        return v
    }

    func updateUIView(_ v: PDFView, context: Context) {
        let c = context.coordinator
        if let s = v.subviews.lazy.compactMap({ $0 as? UIScrollView }).first, s.contentInset.bottom != foot {
            s.contentInset.bottom = foot
            s.verticalScrollIndicatorInsets.bottom = foot
            s.showsVerticalScrollIndicator = desk.count == 1   // the strip does that
        }
        if let stop = desk.stop, c.done != stop.id {
            c.done = stop.id
            // a page that was just put up has no size yet
            DispatchQueue.main.async { c.go(stop, in: v) }
        }
    }

    static func dismantleUIView(_ v: PDFView, coordinator: Coordinator) { coordinator.unwatch() }

    @MainActor
    final class Coordinator {
        let desk: FileDesk
        var done: UUID?
        private var watching: NSObjectProtocol?
        private var filling: Task<Void, Never>?

        init(_ desk: FileDesk) { self.desk = desk }

        func watch(_ v: PDFView) {
            watching = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: v, queue: .main) { [weak self, weak v] _ in
                MainActor.assumeIsolated {
                    guard let self, let v, let p = v.currentPage, let i = v.document?.index(for: p), self.desk.page != i + 1 else { return }
                    self.desk.page = i + 1
                }
            }
        }

        func unwatch() { if let w = watching { NotificationCenter.default.removeObserver(w) }; watching = nil; filling?.cancel() }

        func go(_ stop: FileDesk.Stop, in v: PDFView) {
            guard let page = v.document?.page(at: stop.place.page - 1) else { return }
            let marked = stop.place.sentence.flatMap { s -> PDFSelection? in
                guard let all = page.string else { return nil }
                let r = (all as NSString).range(of: s)
                return r.location == NSNotFound ? nil : page.selection(for: r)
            }
            var top = page.bounds(for: .cropBox).maxY
            if let marked {   // a third of the way down the screen
                top = marked.bounds(for: page).maxY + v.bounds.height * 0.3 / max(0.1, v.scaleFactor)
            }
            let to = PDFDestination(page: page, at: CGPoint(x: 0, y: top))
            let still = !stop.smooth || UIAccessibility.isReduceMotionEnabled
            UIView.animate(withDuration: still ? 0 : 0.5, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) { v.go(to: to) }
            filling?.cancel()
            guard let marked else { return }
            // the marker goes over it line by line
            v.highlightedSelections = nil
            filling = Task {
                try? await Task.sleep(for: .milliseconds(still ? 50 : 420))
                var lines: [PDFSelection] = []
                for l in marked.selectionsByLine() {
                    guard !Task.isCancelled else { return }
                    l.color = Theme.marker
                    lines.append(l)
                    v.highlightedSelections = lines
                    try? await Task.sleep(for: .milliseconds(110))
                }
            }
        }
    }
}

/// A mark for each page at the edge; slide along them. The number stands beside the one that's open.
private struct PageStrip: View {
    let desk: FileDesk
    @State private var held = false

    var body: some View {
        let marks = FileReading.marks(pages: desk.count)
        let on = marks.lastIndex { $0 <= desk.page } ?? 0
        GeometryReader { g in
            let part = desk.count > 1 ? CGFloat(desk.page - 1) / CGFloat(desk.count - 1) : 0
            VStack(spacing: 0) {
                ForEach(Array(marks.enumerated()), id: \.element) { i, _ in
                    Pill().fill(Theme.Palette.text.opacity(i == on ? 1 : 0.26))
                        .frame(width: i == on ? 20 : 12, height: 3)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: Theme.Size.iconButton)
            .overlay(alignment: .topTrailing) {
                Text("\(desk.page)").font(held ? Theme.Typography.title : Theme.Typography.meta).rolling(desk.page)
                    .foregroundStyle(Theme.Palette.text)
                    .padding(.horizontal, Theme.Space.m).frame(minWidth: 34, minHeight: held ? 44 : 28)
                    .glassEffect(.regular, in: Pill())
                    .fixedSize()
                    .offset(x: -Theme.Size.iconButton + 2, y: part * max(0, g.size.height - 28) - (held ? 8 : 0))
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { d in
                        held = true
                        let n = min(desk.count, max(1, Int(d.location.y / max(1, g.size.height) * CGFloat(desk.count)) + 1))
                        if n != desk.page { desk.page = n; Feel.notch(); desk.go(to: n, smooth: false) }
                    }
                    .onEnded { _ in held = false }
            )
            .animation(Theme.Motion.quick, value: on)
            .animation(Theme.Motion.quick, value: held)
        }
        .frame(width: Theme.Size.iconButton)
        .frame(maxHeight: 460)
        .padding(.vertical, Theme.Space.xxl)
        .slidesItself()
        .accessibilityElement()
        .accessibilityLabel("Page")
        .accessibilityValue("\(desk.page) of \(desk.count)")
        .accessibilityAdjustableAction { d in desk.go(to: min(desk.count, max(1, desk.page + (d == .increment ? 1 : -1)))) }
    }
}

// MARK: - a text file

private struct TextPages: UIViewRepresentable {
    let desk: FileDesk
    let text: String
    let foot: CGFloat

    final class Coordinator { var done: UUID? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.isEditable = false
        v.backgroundColor = .clear
        v.adjustsFontForContentSizeCategory = true
        v.textContainerInset = UIEdgeInsets(top: Theme.Space.m, left: Theme.Space.page - 5, bottom: Theme.Space.xl, right: Theme.Space.page - 5)
        v.font = desk.ref.url.pathExtension.lowercased() == "txt" ? .preferredFont(forTextStyle: .body)
            : UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .monospacedSystemFont(ofSize: 14, weight: .regular))
        v.textColor = UIColor(Theme.Palette.text)
        v.text = text
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) {
        if v.contentInset.bottom != foot { v.contentInset.bottom = foot; v.verticalScrollIndicatorInsets.bottom = foot }
        guard let stop = desk.stop, context.coordinator.done != stop.id else { return }
        context.coordinator.done = stop.id
        guard let s = stop.place.sentence else { return }
        let all = NSRange(location: 0, length: v.textStorage.length), r = (text as NSString).range(of: s)
        guard r.location != NSNotFound else { return }
        v.textStorage.removeAttribute(.backgroundColor, range: all)
        v.textStorage.addAttribute(.foregroundColor, value: UIColor(Theme.Palette.text), range: all)
        v.textStorage.addAttributes([.backgroundColor: Theme.marker, .foregroundColor: UIColor.black], range: r)
        DispatchQueue.main.async { v.scrollRangeToVisible(r) }
    }
}

// MARK: - in a chat

/// Under a reply about a file in the chat: the page it comes from. Tap to open it there.
struct FilePlaceChip: View {
    let reply: Message
    let files: [Attachment]
    let open: (FileRef, FileReading.Place) -> Void
    @State private var found: (file: Attachment, place: FileReading.Place)?

    private static var known: [UUID: (Attachment, FileReading.Place)?] = [:]

    var body: some View {
        ZStack(alignment: .leading) {   // a Group with nothing in it would never start the task
            if let f = found {
                Button { open(FileRef(f.file), f.place) } label: {
                    HStack(spacing: Theme.Space.s) {
                        Image(systemName: "doc.text").font(.system(size: 14, weight: .medium))
                        Text(f.file.kind == .pdf ? "\(f.file.displayName), page \(f.place.page)" : f.file.displayName).lineLimit(1)
                    }
                    .font(Theme.Typography.label).foregroundStyle(Theme.Palette.text)
                    .padding(.horizontal, Theme.Space.l).frame(height: 36)
                    .background(Theme.Palette.surface, in: Pill())
                    .padding(.vertical, 4).contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .transition(.opacity.combined(with: .offset(y: Theme.Space.m)))
            }
        }
        .task(id: reply.id) {
            if let k = Self.known[reply.id] { found = k.map { (file: $0.0, place: $0.1) }; return }
            let text = reply.text, files = files
            let hit = await Task.detached(priority: .utility) { () -> (Attachment, FileReading.Place)? in
                for a in files.reversed() {
                    if let p = FileReading.place(of: text, in: FileDesk.words(AttachmentStore.url(a), isPDF: a.kind == .pdf)) { return (a, p) }
                }
                return nil
            }.value
            guard !Task.isCancelled else { return }
            if Self.known.count > 300 { Self.known = [:] }
            Self.known[reply.id] = .some(hit)
            withAnimation(Theme.Motion.quick) { found = hit.map { (file: $0.0, place: $0.1) } }
        }
    }
}
