/*
 * SiteWindow.swift — a site that was made in a chat: the page itself, its files and its
 * versions. On its own page (SitePage) on a phone, and beside its chat on the unfolded Duo
 * (SiteColumn); both show SiteBody.
 *
 * A tap on the page chooses a part of it, and the ask box is then about that part. With "Try
 * it" its links and buttons work as they do for a visitor.
 */

import SwiftUI
import WebKit
import HubKit

// MARK: - on its own page

struct SitePage: View {
    let id: UUID
    @Environment(AppRouter.self) private var router
    @Environment(ChatRunner.self) private var runner
    @Environment(ConversationStore.self) private var store
    @State private var shelf = SiteShelf.shared
    @State private var stage = AskStage.shared

    private var ask: AskModel { stage.model(for: .site(id)) }
    private var chat: UUID? { shelf.site(id)?.chat }

    var body: some View {
        SiteBody(id: id, onOpenChat: { if let chat { router.open(.chat(chat)) } })
            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: Theme.Radius.canvas, bottomTrailingRadius: Theme.Radius.canvas, style: .continuous))
            .padding(.bottom, stage.height)
            .ignoresSafeArea(.keyboard)
            .screenBackground()
            .navigationTitle(shelf.site(id)?.title ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { SiteTabs(look: shelf.look(id)) }
                    .sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .topBarTrailing) { TryButton(look: shelf.look(id)) }
                ToolbarItem(placement: .topBarTrailing) { ShareSiteButton(id: id) }
            }
            .onAppear(perform: fillAskBox)
            .onDisappear { shelf.look(id).part = nil }
    }

    private func fillAskBox() {
        ask.configure { [id, runner, store] a in
            @MainActor func now() -> UUID? { SiteShelf.shared.site(id)?.chat }
            @MainActor func active() -> Bool { now() != nil && runner.activeConversation == now() }
            a.mode = .chat
            a.modes = [.chat]
            a.chat = now()
            a.look = SiteShelf.shared.look(id)
            a.queues = true
            a.isRunning = { active() }
            a.light = { LightState.chat(store.conversation(now()), isActive: active()) }
            a.canTalk = { false }
            a.waiting = { store.conversation(now())?.waiting ?? [] }
            a.canSendNow = { now().map { runner.canSendNow(in: $0) } ?? false }
            a.onSendNow = { m in if let c = now() { runner.sendNow(m, in: c) } }
            a.onDrop = { m in if let c = now() { runner.drop(m, in: c) } }
            a.onStop = { runner.stop() }
            a.chips = { [weak a] typing in a.map { SiteTalk.chips($0, site: id, typing) } ?? [] }
            a.onSend = { [weak a] in
                guard let a else { return }
                let words = a.text, atts = a.attachments
                a.text = ""; a.attachments = []
                SiteTalk.tell(words, atts, a, site: id)
            }
        }
    }
}

// MARK: - beside the chat

struct SiteColumn: View {
    let id: UUID
    let ask: AskModel
    let close: () -> Void
    @State private var shelf = SiteShelf.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .medium)).frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
                }
                .accessibilityLabel("Close")
                Spacer(minLength: Theme.Space.s)
                SiteTabs(look: shelf.look(id))
                Spacer(minLength: Theme.Space.s)
                TryButton(look: shelf.look(id)).frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                ShareSiteButton(id: id).frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
            }
            .buttonStyle(.press)
            .foregroundStyle(Theme.Palette.text)
            .padding(.horizontal, Theme.Space.s)
            .frame(height: 56)
            SiteBody(id: id, onOpenChat: nil)
        }
        .background(Theme.Palette.card)
        .onAppear { ask.look = shelf.look(id) }
        .onDisappear { shelf.look(id).part = nil; if ask.look === shelf.look(id) { ask.look = nil } }
    }
}

/// Page, Files, Versions.
private struct SiteTabs: View {
    @Bindable var look: SiteLook
    var body: some View {
        Seg(all: [(value: SiteLook.Tab.page, name: "Page"), (value: .files, name: "Files"), (value: .versions, name: "Versions")], picked: look.tab) { t in
            withAnimation(Theme.Motion.page) { look.tab = t }
        }
        .frame(width: 236)
    }
}

/// Its links and buttons work while this is on.
private struct TryButton: View {
    @Bindable var look: SiteLook
    var body: some View {
        Button {
            Feel.tick()
            withAnimation(Theme.Motion.quick) { look.tries.toggle(); look.part = nil }
        } label: {
            Image(systemName: look.tries ? "hand.tap" : "play").font(.system(size: 16, weight: .medium))
                .contentTransition(.symbolEffect(.replace)).contentShape(Rectangle())
        }
        .disabled(look.tab != .page)
        .opacity(look.tab == .page ? 1 : 0.3)
        .accessibilityLabel(look.tries ? "Choose parts to change" : "Try it")
    }
}

/// The whole folder in one file.
private struct ShareSiteButton: View {
    let id: UUID
    @State private var shared: SharedFile?

    var body: some View {
        Button { shared = SiteShelf.shared.site(id).flatMap(Self.zip).map(SharedFile.init) } label: {
            Image(systemName: "square.and.arrow.up").font(.system(size: 16, weight: .medium)).contentShape(Rectangle())
        }
        .accessibilityLabel("Share")
        .sheet(item: $shared) { ShareSheet(url: $0.url).presentationDetents([.medium, .large]) }
    }

    private static func zip(_ s: Site) -> URL? {
        var out: URL?
        let name = s.folder.split(separator: "/").last.map(String.init) ?? "site"
        NSFileCoordinator().coordinate(readingItemAt: s.url, options: .forUploading, error: nil) { u in
            let to = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).zip")
            try? FileManager.default.removeItem(at: to)
            if (try? FileManager.default.copyItem(at: u, to: to)) != nil { out = to }
        }
        return out
    }
}

private struct SharedFile: Identifiable { let url: URL; var id: URL { url } }

private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

// MARK: - what's said to it

/// Changes asked for from the site's page, or in the chat beside it.
@MainActor
enum SiteTalk {
    /// With a part chosen, what can be done with it. With the cursor in the empty box, what can be done with all of it.
    static func chips(_ a: AskModel, site id: UUID, _ typing: Bool) -> [AskChip] {
        guard let look = a.look, a.isEmpty, !a.isRunning() else { return [] }
        let all = look.part?.changes ?? (typing && look.tab != .files ? SitePart.changes(look.kind) : [])
        return all.map { words in AskChip(title: words) { [weak a] in if let a { tell(words, [], a, site: id) } } }
    }

    static func tell(_ words: String, _ attachments: [Attachment], _ a: AskModel, site id: UUID) {
        let shelf = SiteShelf.shared, app = HubServices.shared
        guard var site = shelf.site(id) else { return }
        if app.store.conversation(site.chat) == nil {
            let c = app.store.create(model: app.providers.resolvedDefault(), toolsEnabled: true)
            shelf.move(id, to: c)
            site.chat = c
            a.chat = c
        }
        let look = shelf.look(id)
        // the version that's on top is the one that's changed
        if let v = look.version, let old = site.versions.first(where: { $0.id == v }) { shelf.restore(old, of: id) }
        look.version = nil
        let line = look.part?.said(words) ?? words.trimmingCharacters(in: .whitespacesAndNewlines)
        shelf.remember(line, in: site.chat, .init(site: id, part: look.part))
        look.changing = look.part?.selector
        look.part = nil
        if look.tab != .page { withAnimation(Theme.Motion.page) { look.tab = .page } }
        AskStage.shared.takeCursorOut()
        AskStage.shared.sent()
        app.router.lastInteraction = Date()
        app.runner.submit(line, attachments: attachments, mode: .chat, in: site.chat)
    }
}

extension AppRouter {
    /// Opens a site: beside its chat when there's room for both, else on its own page. `grows`: out of its card.
    @MainActor func openSite(_ id: UUID, room: Bool, grows: Bool) {
        guard let s = SiteShelf.shared.site(id) else { return }
        if room, HubServices.shared.store.conversation(s.chat) != nil {
            if path.last != .chat(s.chat) { push(.chat(s.chat)) }
            let ask = AskStage.shared.model(for: .chat(s.chat))
            withAnimation(Theme.Motion.page) { ask.beside = nil; ask.drawn = nil; ask.aside = nil; ask.cameByOpening = false; ask.site = ask.site == id ? nil : id }
        } else if grows, SiteShelf.shared.look(id).kind != .game {   // a swipe down in a game isn't one to put the page away
            grow(.site(id))
        } else { push(.site(id)) }
    }
}

// MARK: - the page, its files, its versions

struct SiteBody: View {
    let id: UUID
    /// where its chat can't be seen, the way to it
    let onOpenChat: (() -> Void)?
    @Environment(ChatRunner.self) private var runner
    @Environment(ConversationStore.self) private var store
    @State private var shelf = SiteShelf.shared
    @State private var activity: ArtifactActivity
    @State private var bridge: ArtifactBridge
    /// how many versions there were when it was asked for a change
    @State private var before: Int?
    @State private var word: Word?
    @State private var hasPage = false

    private struct Word: Equatable { let id = UUID(); let text: String; let undoes: Bool }

    init(id: UUID, onOpenChat: (() -> Void)?) {
        self.id = id; self.onOpenChat = onOpenChat
        let a = ArtifactActivity()
        _activity = State(initialValue: a)
        _bridge = State(initialValue: ArtifactBridge(storageKey: "site-\(id.uuidString)", activity: a, chat: { SiteShelf.shared.site(id)?.chat }))
    }

    var body: some View {
        let site = shelf.site(id), look = shelf.look(id)
        let busy = site.map { runner.activeConversation == $0.chat } ?? false
        ZStack {
            Theme.Palette.card
            if let site {
                if hasPage {
                    SiteWeb(site: site, draft: shelf.drafts[id], bridge: bridge, look: look, picks: !look.tries && look.tab == .page, part: look.part)
                        .scaleEffect(look.tab == .page ? 1 : 0.94)
                        .opacity(look.tab == .page ? 1 : 0)
                        .allowsHitTesting(look.tab == .page)
                        .accessibilityHidden(look.tab != .page)
                        .transition(.opacity)
                }
                if look.tab == .files {
                    SiteFilesList(site: site, look: look).transition(.opacity.combined(with: .offset(y: Theme.Space.xxl)))
                }
                if look.tab == .versions {
                    SiteVersions(site: site, look: look, locked: busy).transition(.opacity)
                }
            }
        }
        .overlay(alignment: .top) { status.clearOfFold(.looks, at: .top) }
        .overlay(alignment: .bottom) {
            VStack(spacing: Theme.Space.m) {
                asking
                if let w = word {
                    Toast(word: w.text, button: w.undoes ? "Undo" : "Open") {
                        word = nil
                        if w.undoes { undo() } else { onOpenChat?() }
                    }
                    .id(w.id)
                }
            }
            .padding(.bottom, Theme.Space.l)
            .animation(Theme.Motion.pop, value: word)
            .clearOfFold()
        }
        .onChange(of: SeenPage(at: site?.at, turn: shelf.drafts[id]?.turn), initial: true) { _, _ in
            hasPage = hasPage || shelf.drafts[id].map { !$0.files.isEmpty } ?? false || shelf.site(id).map { SiteDesk.page(SiteDesk.names($0.url)) != nil } ?? false
        }
        .onChange(of: busy, initial: true) { was, now in
            if now { if before == nil { before = shelf.site(id)?.versions.count ?? 0 } } else if was { ended() }
        }
        .task(id: word) {
            guard word != nil else { return }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { word = nil }
        }
    }

    private struct SeenPage: Equatable { var at: Date?; var turn: Int? }

    /// The answer is there: it changed the site, or said something about it.
    private func ended() {
        guard let n = before, let site = shelf.site(id) else { return }
        before = nil
        if site.versions.count > max(n, 1) { word = Word(text: "Changed", undoes: true); return }
        guard n > 0, onOpenChat != nil, let m = store.conversation(site.chat)?.messages.last(where: { $0.role == .assistant }) else { return }
        let said = (m.problem ?? m.text).split(separator: "\n").first.map(String.init) ?? ""
        if !said.isEmpty { word = Word(text: said.count > 34 ? String(said.prefix(32)) + "…" : said, undoes: false) }
    }

    private func undo() {
        guard let v = shelf.site(id)?.versions, v.count > 1 else { return }
        Feel.tick()
        shelf.restore(v[v.count - 2], of: id)
    }

    @ViewBuilder private var status: some View {
        ZStack {
            if let s = shelf.stages[id] {
                HStack(spacing: Theme.Space.s) {
                    ProgressView().controlSize(.mini)
                    Text(s.words).font(Theme.Typography.meta.weight(.medium)).foregroundStyle(Theme.Palette.text).monospacedDigit().contentTransition(.numericText())
                }
                .padding(.horizontal, Theme.Space.l).frame(height: 34)
                .glassEffect(.regular, in: Pill())
                .padding(.top, Theme.Space.m)
                .transition(.opacity.combined(with: .offset(y: -Theme.Space.l)))
            }
        }
        .animation(Theme.Motion.pane, value: shelf.stages[id] != nil)
        .allowsHitTesting(false)
    }

    /// Shows when the page is asking the AI, so it never spends quietly.
    @ViewBuilder private var asking: some View {
        if activity.asking > 0 {
            Label("Asking \(HubServices.shared.providers.label(bridge.model))…", systemImage: "sparkles")
                .font(Theme.Typography.meta)
                .padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.s)
                .background(.regularMaterial, in: Pill())
        }
    }
}

/// The page, loaded again whenever there's more of it or a new version.
struct SiteWeb: UIViewRepresentable {
    let site: Site
    let draft: SiteShelf.Draft?
    /// what its scripts can use of the app; the small one in the chat gets nothing
    var bridge: ArtifactBridge? = nil
    var look: SiteLook? = nil
    /// a tap chooses a part of it
    var picks = false
    var part: SitePart? = nil
    /// how it was, just before it's loaded again
    var onBefore: ((UIImage?) -> Void)? = nil
    var onThere: (() -> Void)? = nil

    private static let world = WKContentWorld.world(name: "parts")

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var shown: Key?
        var files: SiteFiles?
        weak var web: WKWebView?
        var look: SiteLook?
        var onThere: (() -> Void)?
        var picks = false, hadPart = false

        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            guard let look else { return }
            guard let b = m.body as? [String: Any], let s = b["selector"] as? String,
                  let p = SitePart(selector: s, tag: b["tag"] as? String ?? "", role: b["role"] as? String ?? "", text: b["text"] as? String ?? "") else {
                look.part = nil
                return
            }
            Feel.tick()
            look.part = p
        }

        func webView(_ v: WKWebView, didFinish navigation: WKNavigation!) {
            onThere?()
            guard let look else { return }
            say("hubPick.on(\(picks))")
            if let s = look.changing, look.swept == false {
                look.swept = true; look.changing = nil
                let quoted = JSONValue.string(s).jsonString
                say("hubPick.sweep(\(quoted))")
            } else if look.swept == false {
                look.swept = true
                say("hubPick.sweep(null)")
            }
        }

        func say(_ js: String) { web?.evaluateJavaScript(js, in: nil, in: SiteWeb.world) { _ in } }
    }

    struct Key: Equatable { var at: Date; var turn: Int? }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let c = context.coordinator, config = WKWebViewConfiguration(), files = SiteFiles(site.url)
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.preferredContentMode = .mobile
        config.setURLSchemeHandler(files, forURLScheme: SiteFiles.scheme)
        if let bridge { bridge.install(in: config) }
        if look != nil {
            config.userContentController.add(c, contentWorld: Self.world, name: "part")
            config.userContentController.addUserScript(WKUserScript(source: SitePart.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.world))
        }
        let v = WKWebView(frame: .zero, configuration: config)
        v.isInspectable = true
        v.navigationDelegate = c
        v.isUserInteractionEnabled = look != nil
        v.accessibilityElementsHidden = look == nil
        c.files = files
        c.web = v
        return v
    }

    func updateUIView(_ v: WKWebView, context: Context) {
        let c = context.coordinator, key = Key(at: site.at, turn: draft?.turn)
        c.look = look
        c.onThere = onThere
        if picks != c.picks { c.picks = picks; c.say("hubPick.on(\(picks))") }
        let hasPart = part != nil
        if c.hadPart, !hasPart { c.say("hubPick.clear()") }   // sent, or put away in the ask box
        c.hadPart = hasPart
        guard c.shown != key else { return }
        // a new version is there (not one that's still being written): the light runs over what changed
        if let old = c.shown, old.at != key.at { look?.swept = false }
        let first = c.shown == nil
        c.shown = key
        c.files?.over = draft?.files ?? [:]
        let address = URLRequest(url: SiteFiles.address(site.id))
        guard !first, let onBefore else {
            if first || v.url == nil { v.load(address) } else { v.reloadFromOrigin() }
            return
        }
        v.takeSnapshot(with: nil) { [weak v] image, _ in
            onBefore(image)
            guard let v else { return }
            if v.url == nil { v.load(address) } else { v.reloadFromOrigin() }
        }
    }

    static func dismantleUIView(_ v: WKWebView, coordinator: Coordinator) {
        v.stopLoading()
        v.navigationDelegate = nil
        v.configuration.userContentController.removeAllScriptMessageHandlers()
    }
}

/// The site's files: a tap unfolds what's in one.
struct SiteFilesList: View {
    let site: Site
    @Bindable var look: SiteLook

    static func rank(_ n: String) -> String { n == "index.html" ? "0" : n.contains("/") ? "2" + n : "1" + n }
    static func symbol(_ n: String) -> String {
        switch (n as NSString).pathExtension.lowercased() {
        case "html", "htm", "jsx", "tsx": return "chevron.left.forwardslash.chevron.right"
        case "css": return "paintpalette"
        case "js", "mjs": return "curlybraces"
        case "jpg", "jpeg", "png", "webp", "gif", "svg", "heic": return "photo"
        default: return "doc.text"
        }
    }

    var body: some View {
        let names = SiteDesk.names(site.url).sorted { Self.rank($0) < Self.rank($1) }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(names, id: \.self) { n in
                    let isOpen = look.open.contains(n)
                    FoldRow(title: n, symbol: Self.symbol(n), isOpen: isOpen) {
                        if isOpen { look.open.remove(n) } else { look.open.insert(n) }
                    }
                    if isOpen { content(site.url.appendingPathComponent(n)).transition(.opacity.combined(with: .offset(y: -Theme.Space.m))) }
                }
            }
            .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.s)
            .id(site.at)
        }
        .background(Theme.Palette.card)
    }

    @ViewBuilder private func content(_ u: URL) -> some View {
        if SiteFilesList.symbol(u.lastPathComponent) == "photo", let img = UIImage(contentsOfFile: u.path) {
            Image(uiImage: img).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                .padding(.bottom, Theme.Space.l)
        } else if let t = try? String(contentsOf: u, encoding: .utf8) {
            CodeBlockView(language: u.pathExtension, code: t.count > 60_000 ? String(t.prefix(60_000)) + "\n…" : t, closed: true, onPreview: nil)
                .padding(.bottom, Theme.Space.l)
        }
    }
}

// MARK: - versions

/// Every version on a stack, the newest on top: slide it off to the right for the one under it.
private struct SiteVersions: View {
    let site: Site
    @Bindable var look: SiteLook
    /// it's being changed now
    let locked: Bool
    /// which is on top, 0 being the oldest; between two while the finger moves
    @State private var top: Double
    @State private var from: Double?
    /// 0: the page as it was, 1: the stack
    @State private var spread: Double = 0
    @State private var ruler: CGFloat = 1

    init(site: Site, look: SiteLook, locked: Bool) {
        self.site = site; self.locked = locked
        _look = Bindable(look)
        let i = site.versions.firstIndex { $0.id == look.version } ?? site.versions.count - 1
        _top = State(initialValue: Double(max(0, i)))
    }

    private var last: Int { max(0, site.versions.count - 1) }
    private var at: Int { min(last, max(0, Int(top.rounded()))) }

    var body: some View {
        VStack(spacing: Theme.Space.l) {
            GeometryReader { g in
                ZStack {
                    ForEach(Array(site.versions.enumerated()), id: \.element.id) { i, v in
                        if abs(Double(at - i)) < 5 {
                            FilePicture(file: SiteShelf.shared.picture(v, of: site.id), side: min(700, g.size.width), alignment: .top, version: "\(v.at.timeIntervalSince1970)")
                                .background(Theme.Palette.surfaceStrong)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous))
                                .modifier(OnStack(place: Double(i), top: top, spread: spread, width: g.size.width))
                                .zIndex(Double(i))
                                .accessibilityHidden(i != at)
                                .accessibilityLabel(v.asked ?? v.when)
                        }
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { d in
                            if from == nil { from = top }
                            let to = (from ?? top) - d.translation.width / max(1, g.size.width * 0.8), end = Double(last)
                            top = to < 0 ? to * 0.22 : to > end ? end + (to - end) * 0.14 : to
                        }
                        .onEnded { d in
                            let to = (from ?? top) - d.predictedEndTranslation.width / max(1, g.size.width * 0.8), start = (from ?? top).rounded()
                            from = nil
                            go(Int(min(start + 1, max(start - 1, to.rounded()))))
                        }
                )
            }
            foot.opacity(spread)
        }
        .padding(.vertical, Theme.Space.l)
        .background(Theme.Palette.background)
        .onAppear { withAnimation(Theme.Motion.page) { spread = 1 } }
        .onChange(of: at) { _, i in
            Feel.notch()
            look.version = i == last ? nil : site.versions[i].id
        }
        .onChange(of: site.versions.count) { _, _ in go(last) }
        .onDisappear { look.version = nil }
    }

    private func go(_ i: Int) { withAnimation(Theme.Motion.page) { top = Double(min(last, max(0, i))) } }

    @ViewBuilder private var foot: some View {
        if site.versions.indices.contains(at) {
            let v = site.versions[at]
            VStack(spacing: Theme.Space.l) {
                HStack(spacing: Theme.Space.l) {
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        Text(v.asked ?? "Version \(v.id)").font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).lineLimit(1)
                        Text(v.when).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary).monospacedDigit()
                    }
                    .id(v.id)
                    .transition(.opacity.combined(with: .offset(y: Theme.Space.s)))
                    Spacer(minLength: 0)
                    if at != last {
                        Button("Bring back") {
                            Feel.done()
                            look.version = nil
                            SiteShelf.shared.restore(v, of: site.id)
                            withAnimation(Theme.Motion.page) { look.tab = .page }
                        }
                        .buttonStyle(.pillMain)
                        .disabled(locked)
                        .transition(.scale(scale: 0.8, anchor: .trailing).combined(with: .opacity))
                    }
                }
                .frame(minHeight: Theme.Size.iconButton)
                .animation(Theme.Motion.quick, value: at)
                if last > 0 { ticks }
            }
            .padding(.horizontal, Theme.Space.page)
        }
    }

    /// One line for each: slide along them.
    private var ticks: some View {
        HStack(spacing: 0) {
            ForEach(0...last, id: \.self) { i in
                Pill().fill(i == at ? Theme.Palette.text : Theme.Palette.tick)
                    .frame(width: 3, height: i == at ? 24 : 12)
                    .frame(maxWidth: 26)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: CGFloat(last + 1) * 26)
        .frame(height: 32)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { ruler = max(1, $0) }
        .animation(Theme.Motion.quick, value: at)
        .gesture(DragGesture(minimumDistance: 0).onChanged { d in
            let i = min(last, max(0, Int(d.location.x / ruler * CGFloat(last + 1))))
            if i != at { go(i) }
        })
        .accessibilityElement()
        .accessibilityLabel("Version")
        .accessibilityValue("\(at + 1) of \(last + 1)")
        .accessibilityAdjustableAction { d in go(at + (d == .increment ? 1 : -1)) }
    }
}

/// A version's place on the stack: gone to the right when it's newer than the one on top, else
/// under it, smaller and darker the older it is.
private struct OnStack: ViewModifier, Animatable {
    let place: Double
    var top: Double
    var spread: Double
    let width: CGFloat
    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(top, spread) }
        set { top = newValue.first; spread = newValue.second }
    }

    func body(content: Content) -> some View {
        let d = top - place, size = 1 - 0.2 * spread
        content
            .overlay { Color.black.opacity(d > 0 ? min(0.6, d * 0.2) * spread : 0).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous)) }
            .scaleEffect(d > 0 ? size * (1 - d * 0.055) : size)
            .offset(x: d < 0 ? -d * width * 1.06 : 0, y: d > 0 ? -d * 24 * spread : 0)
            .opacity(d < 3.6 && d > -1.2 ? 1 : 0)
    }
}
