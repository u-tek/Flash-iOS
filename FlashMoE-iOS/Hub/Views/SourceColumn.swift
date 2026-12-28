/*
 * SourceColumn.swift — on the unfolded Duo, what goes with a page beside it. A chat has its half
 * up to the fold, and on the other one there's what it's about: the site being made in it, a
 * file, its sources, or what's asked on the side, with the choice between them on top. It comes
 * up when the phone is opened in the chat and goes when it's shut. An answer has a narrow list of
 * its sources that can be put away, or one of the pages itself, opened at the words it was used
 * for with a highlight on them. It's drawn over the ask box's light (HomeView), so the page looks
 * like a sheet of paper lying on it. On smaller screens a source opens in a sheet instead.
 */

import SwiftUI
import WebKit
import HubKit

/// Whether the list is out: one setting for every answer.
enum SourceList {
    static let key = "hub.sourceList"
    static var hiddenInDemo: Bool { UIDemo.scene == "nosources" }
}

/// Puts the column at the right of the screen when the page on top has sources.
struct SourceColumnHost: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.roomForSources) private var room
    @AppStorage(SourceList.key) private var out = true
    @State private var stage = AskStage.shared
    /// how wide a site is beside its chat, and while the finger is on its edge. 0: half the phone
    @AppStorage("hub.siteWidth") private var siteWidth = 0.0
    @State private var held: CGFloat?
    @State private var from: CGFloat = 0
    @Environment(\.fold) private var folded
    @Environment(\.crease) private var crease
    private static let siteRange: ClosedRange<CGFloat> = 380...620
    private static let usualWidth: CGFloat = 480

    var body: some View {
        let ask = stage.model(for: router.path.last)
        let here = room && router.path.last != nil
        let chat = here ? router.path.last?.chat : nil
        let site = here ? ask.site : nil
        let file = here && site == nil ? ask.beside : nil
        let drawn = chat != nil && site == nil && file == nil ? ask.drawn : nil
        let aside = here && site == nil && file == nil && drawn == nil && ask.stop == nil ? ask.aside : nil
        let list = here && out && !ask.sources.isEmpty && !SourceList.hiddenInDemo
        GeometryReader { g in
            let most = max(Self.siteRange.lowerBound, min(Self.siteRange.upperBound, g.size.width - 300))
            let beside: CGFloat = held ?? min(most, max(Self.siteRange.lowerBound, siteWidth > 0 ? CGFloat(siteWidth) : Self.usualWidth))
            let isWide = site != nil || file != nil || drawn != nil   // its edge can be dragged
            let isPage = here && (ask.stop != nil || aside != nil)
            let flat: CGFloat = isWide ? beside : isPage ? min(Theme.Size.sourcePage, (g.size.width * 0.45).rounded())
                : list ? Theme.Size.sourceList : 0
            // the Duo partly folded: it begins on the fold and stays there, as wide as what it's beside.
            // Beside a chat it does so on the flat phone too, unless its edge was dragged somewhere else
            let own = g.sees(folded), line = g.sees(crease)
            let onFold: CGFloat? = own.way == .book && flat > 0 ? own.half(.second, of: g.room) : nil
            let dragged = held != nil || (siteWidth > 0 && isWide)
            let half: CGFloat? = line.way == .book && flat > 0 && chat != nil ? line.half(.second, of: g.room) : nil
            let width = onFold ?? (dragged ? nil : half) ?? flat
            let strip: CGFloat = onFold == nil ? 0 : own.frame.width / 2
            let picked: BesideKind = site != nil ? .page : file != nil ? .file : aside != nil ? .aside : .sources
            let kinds: [BesideKind] = ask.goesWith.filter { $0 != .sources || !ask.sources.isEmpty }
            // what's asked on the side has no way of its own to be closed
            let hasChoice = line.way == .book && width >= 320 && kinds.count > 1
            let hasTabs = chat != nil && drawn == nil && (hasChoice || aside != nil)   // a drawing has its own bar
            let sheet = SheetBeside(width: width, start: max(strip, Theme.Space.s), top: hasTabs ? 0 : Theme.Space.s, edge: onFold == nil ? edge(width, most, half) : nil)
            VStack(spacing: 0) {
                if hasTabs, let chat {
                    tabs(kinds, picked, ask, chat)
                        .padding(.leading, max(strip, Theme.Space.s)).padding(.trailing, Theme.Space.l)
                        .frame(width: width, height: 56)
                        .transition(.opacity)
                }
                ZStack {
                    if let site {
                        SiteColumn(id: site, ask: ask) { ask.site = nil }
                            .id(site)
                            .modifier(sheet)
                    } else if let file, let page = router.path.last {
                        BesidePage(page: file, over: page) { ask.beside = nil }
                            .id(file)
                            .modifier(sheet)
                    } else if let drawn, let chat {
                        ArtifactPreviewView(artifact: drawn, chat: chat) { ask.drawn = nil }
                            .id(drawn.id)
                            .modifier(sheet)
                    } else if let aside, width > 0 {
                        SideTalkView(spot: aside, isBeside: true)
                            .id(aside.chat)
                            .padding(.leading, strip)
                            .frame(width: width)
                            .transition(.opacity.combined(with: .offset(x: 24)))
                    } else if width > 0 {
                        SourceColumn(sources: ask.sources, stop: Binding(get: { ask.stop }, set: { ask.stop = $0 }), isHalf: chat != nil && width > Theme.Size.sourceList, hasTabs: hasTabs)
                            .padding(.leading, ask.stop == nil ? strip : max(0, strip - Theme.Space.s))
                            .frame(width: width)
                            .transition(.opacity.combined(with: .offset(x: 24)))
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .onChange(of: width + strip, initial: true) { _, w in ask.column = w }
            .onChange(of: hasTabs, initial: true) { _, on in ask.hasTabs = on }
            .onChange(of: router.path.last) { _, page in
                let now = stage.model(for: page)
                now.column = width + strip; now.hasTabs = hasTabs
            }
            .animation(held == nil ? Theme.Motion.page : nil, value: width)
        }
        .ignoresSafeArea(aside == nil ? SafeAreaRegions.keyboard : [])   // what's asked on the side is typed there
        .onChange(of: ask.beside) { _, page in if let page { ask.lastFile = page } }
        .onChange(of: room) { _, wide in fold(wide) }
        .onChange(of: router.path.last) { _, page in
            let now = stage.model(for: page)
            if !room, now.cameByOpening { shut(now) }   // it was shut on another page
        }
    }

    // MARK: what goes with a chat

    /// The choice of what stands beside it, a report to share, and the way to put it away.
    private func tabs(_ kinds: [BesideKind], _ picked: BesideKind, _ ask: AskModel, _ chat: UUID) -> some View {
        HStack(spacing: Theme.Space.s) {
            if kinds.count > 1 {
                Seg(all: kinds.map { (value: $0, name: name($0, ask)) }, picked: picked) { show($0, ask, chat) }
            } else { Spacer(minLength: 0) }
            if let r = ask.report {
                ShareLink(item: r) { Image(systemName: "square.and.arrow.up").modifier(HeadIcon()) }
                    .accessibilityLabel("Share the report")
            }
            Button { putAway(ask) } label: { Image(systemName: "sidebar.right").modifier(HeadIcon()) }
                .accessibilityLabel("Close")
        }
        .buttonStyle(.press)
        .foregroundStyle(Theme.Palette.text)
    }

    private func name(_ k: BesideKind, _ ask: AskModel) -> String {
        switch k {
        case .page: return "Page"
        case .file: if case .recording? = ask.beside ?? ask.lastFile { return "Recording" }; return "File"
        case .sources: return "Sources"
        case .aside: return "Aside"
        }
    }

    private func show(_ k: BesideKind, _ ask: AskModel, _ chat: UUID) {
        guard let c = HubServices.shared.store.conversation(chat) else { return }
        withAnimation(Theme.Motion.page) {
            ask.site = k == .page ? SiteShelf.shared.site(of: chat)?.id : nil
            ask.beside = k == .file ? ask.lastFile ?? BesideChat.file(c) : nil
            ask.aside = k == .aside ? BesideChat.aside(c) : nil
            ask.stop = nil; ask.drawn = nil
            if k == .sources { out = true }
        }
    }

    /// The chat gets the whole page.
    private func putAway(_ ask: AskModel) {
        withAnimation(Theme.Motion.page) {
            ask.site = nil; ask.beside = nil; ask.aside = nil; ask.stop = nil; ask.drawn = nil
            if !ask.sources.isEmpty { out = false }
        }
    }

    /// The phone was opened in a chat: what goes with it comes up beside it.
    private func open(_ chat: UUID) {
        let ask = stage.model(for: .chat(chat))
        guard ask.site == nil, ask.beside == nil, ask.stop == nil, ask.aside == nil, ask.drawn == nil,
              let c = HubServices.shared.store.conversation(chat), let k = BesideKind.first(BesideChat.places(c), after: ask.was) else { return }
        ask.cameByOpening = true
        if k != .sources { show(k, ask, chat) }   // the list is there by itself, unless it was put away
    }

    /// It was shut again: the chat is as it was before.
    private func shut(_ ask: AskModel) {
        ask.was = ask.site != nil ? .page : ask.beside != nil ? .file : ask.aside != nil ? .aside : .sources
        ask.site = nil; ask.beside = nil; ask.aside = nil; ask.cameByOpening = false
    }

    /// The edge between the chat and the site: drag it.
    private func edge(_ width: CGFloat, _ most: CGFloat, _ half: CGFloat?) -> some View {
        Pill().fill(held == nil ? Theme.Palette.textTertiary.opacity(0.5) : Theme.Palette.text)
            .frame(width: 4, height: held == nil ? 34 : 52)
            .frame(width: 24)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .offset(x: -Theme.Space.s)
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { g in
                        if held == nil { from = width; Feel.ready() }
                        let to = from - g.translation.width, least = Self.siteRange.lowerBound
                        held = to < least ? least - (least - to) * 0.12 : to > most ? most + (to - most) * 0.12 : to
                    }
                    .onEnded { _ in
                        let to = min(most, max(Self.siteRange.lowerBound, held ?? width))
                        // let go near the middle of the phone, it stays there
                        withAnimation(Theme.Motion.page) { siteWidth = half.map { abs($0 - to) < 16 } == true ? 0 : Double(to); held = nil }
                    }
            )
            .animation(Theme.Motion.quick, value: held == nil)
            .accessibilityElement()
            .accessibilityLabel("Width of the page")
            .accessibilityAdjustableAction { d in siteWidth = Double(min(most, max(Self.siteRange.lowerBound, width + (d == .increment ? 30 : -30)))) }
    }

    /// Unfolded, a site moves beside its chat; folded, it gets the whole screen. What's typed goes along.
    private func fold(_ wide: Bool) {
        let path = router.path, typing = stage.isTyping
        defer { if typing, router.path != path { Task { try? await Task.sleep(for: .milliseconds(120)); stage.putCursorIn() } } }
        if !wide, let page = path.last, stage.model(for: page).cameByOpening {
            shut(stage.model(for: page))
        } else if wide, case .site(let id)? = path.last, let s = SiteShelf.shared.site(id), path.dropLast().last == .chat(s.chat) {
            let was = stage.model(for: .site(id)), chat = stage.model(for: .chat(s.chat)), part = was.look?.part
            if chat.isEmpty { chat.text = was.text; chat.attachments = was.attachments }
            router.swap(to: Array(path.dropLast()))
            chat.site = id
            keep(part, id)
        } else if !wide, let page = path.last, let id = stage.model(for: page).site {
            let chat = stage.model(for: page), own = stage.model(for: .site(id)), part = chat.look?.part
            if own.isEmpty { own.text = chat.text; own.attachments = chat.attachments; chat.text = ""; chat.attachments = [] }
            chat.site = nil
            router.swap(to: path + [.site(id)])
            keep(part, id)
        } else if wide, let page = path.last, page.fitsBeside, let under = path.dropLast().last, AppPage.hasRoomBeside(under) {
            hand(stage.model(for: page), to: stage.model(for: under), of: under)
            router.swap(to: Array(path.dropLast()))
            stage.model(for: under).beside = page
        } else if !wide, let under = path.last, let page = stage.model(for: under).beside {
            hand(stage.model(for: under), to: stage.model(for: page), of: under)
            router.swap(to: path + [page])
            stage.model(for: under).beside = nil
        } else if wide, let chat = path.last?.chat {
            open(chat)
        }
    }

    /// What's typed about a file goes along with it; what's typed in its chat stays there.
    private func hand(_ from: AskModel, to: AskModel, of under: AppPage) {
        if case .chat = under { return }
        if to.isEmpty { to.text = from.text; from.text = "" }
    }

    /// The view that goes takes the tapped part with it: put it back once the other is there.
    private func keep(_ part: SitePart?, _ id: UUID) {
        guard let part else { return }
        Task { try? await Task.sleep(for: .milliseconds(500)); SiteShelf.shared.look(id).part = part }
    }
}

/// A site, a file or a drawing beside a page: a sheet with round corners, with an edge to drag
/// unless it lies on the fold.
private struct SheetBeside<Handle: View>: ViewModifier {
    let width: CGFloat, start: CGFloat, top: CGFloat
    let edge: Handle?

    func body(content: Content) -> some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous))
            .padding(.leading, start).padding(.trailing, Theme.Space.l)
            .padding(.top, top).padding(.bottom, Theme.Space.s)
            .frame(width: width)
            .overlay(alignment: .leading) { edge }
            .transition(.opacity.combined(with: .offset(x: 24)))
    }
}

/// A button over what's beside a chat.
private struct HeadIcon: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.system(size: 17, weight: .medium)).frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
    }
}

/// What can stand beside a chat, read from the chat.
@MainActor
enum BesideChat {
    /// Where in it each thing was last spoken of. A chat that belongs to something has none, nor one that's After dark.
    static func places(_ c: Conversation) -> [BesideKind: Int] {
        guard c.widgetId == nil, c.profileId == nil, c.companionId == nil, !c.isDark else { return [:] }
        let msgs = c.messages
        var at: [BesideKind: Int] = [:]
        if let s = SiteShelf.shared.site(of: c.id) {
            at[.page] = msgs.lastIndex { m in m.parts.contains { p in if case .artifact(let id, _) = p { return id == s.id }; return false } } ?? 0
        }
        at[.file] = msgs.lastIndex { $0.attachments.contains(where: FileRef.reads) }
        at[.sources] = msgs.indices.last { i in
            msgs[i].role == .assistant && !msgs[i].text.isEmpty && (msgs[i].research != nil || !ChatSources.sources(before: i, in: msgs).isEmpty)
        }
        at[.aside] = msgs.lastIndex { !SideNotes.shared.notes($0.id).isEmpty }
        return at
    }

    /// The newest file in it that can be read on a page.
    static func file(_ c: Conversation) -> AppPage? {
        let all = c.messages.flatMap(\.attachments).filter(FileRef.reads)
        guard let a = all.last else { return nil }
        let ref = FileRef(a)
        FileDesk.on(ref).chat = c.id
        return .file(ref)
    }

    /// The reply the next question on the side is about: the newest.
    static func aside(_ c: Conversation) -> SideSpot? {
        c.messages.last { $0.role == .assistant && !$0.text.isEmpty }.map { SideSpot(chat: c.id, message: $0.id) }
    }
}

extension AppPage {
    /// The chat that's on it.
    var chat: UUID? { if case .chat(let id) = self { return id }; return nil }
}

/// A file or a recording, beside Files or a chat.
private struct BesidePage: View {
    let page: AppPage
    /// the page it's beside: its ask box asks it (a chat's box stays the chat's)
    let over: AppPage
    let close: () -> Void
    @State private var recordings = RecordingStore.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Space.s) {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .medium)).frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityLabel("Close")
                Text(name).font(Theme.Typography.rowTitle).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity)
                Group {
                    switch page {
                    case .file(let f): ShareFile(file: f, chat: chat)
                    case .recording(let id): if let r = recordings.recording(id) { ShareRecording(recording: r) }
                    default: EmptyView()
                    }
                }
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
            }
            .foregroundStyle(Theme.Palette.text)
            .padding(.horizontal, Theme.Space.s)
            .frame(height: 56)
            switch page {
            case .file(let f): FileBody(ref: f, page: isChat ? nil : over)
            case .recording(let id): RecordingBody(id: id, page: isChat ? nil : over)
            default: EmptyView()
            }
        }
        .background(Theme.Palette.card)
    }

    private var isChat: Bool { chat != nil }
    private var chat: UUID? { if case .chat(let id) = over { return id }; return nil }
    private var name: String { if case .file(let f) = page { return f.name }; return "" }
}

/// Puts the list away and brings it back: in the page's top bar, in the same place either way.
struct SourceListButton: View {
    let sources: [AnswerSource]
    @AppStorage(SourceList.key) private var out = true

    var body: some View {
        let shown = out && !SourceList.hiddenInDemo
        Button { withAnimation(Theme.Motion.page) { out.toggle() } } label: {
            if shown {
                Image(systemName: "sidebar.right")
            } else {
                HStack(spacing: Theme.Space.s) {
                    HStack(spacing: -6) {
                        ForEach(sites, id: \.domain) { Favicon(domain: $0.domain, offline: $0.isOffline) }
                    }
                    Text("\(sources.count)").font(Theme.Typography.heading).monospacedDigit()
                }
                .padding(.horizontal, Theme.Space.xs)
            }
        }
        .accessibilityLabel(shown ? "Hide sources" : "Show \(sources.count) sources")
    }

    /// The first three different sites.
    private var sites: [AnswerSource] {
        var seen = Set<String>()
        return Array(sources.filter { seen.insert($0.domain).inserted }.prefix(3))
    }
}

private struct SourceColumn: View {
    let sources: [AnswerSource]
    @Binding var stop: SourceStop?
    /// It has half the phone: what each source says fits under its name.
    var isHalf = false
    /// The choice of what's beside the chat stands over it.
    var hasTabs = false
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        ZStack {
            if let s = stop {
                page(s)
                    .id(s.source.url)
                    .transition(.opacity.combined(with: .offset(x: 24)))
            } else {
                list.transition(.opacity)
            }
        }
        .animation(Theme.Motion.page, value: stop?.source.url)
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(sources) { s in
                    Button { stop = SourceStop(reply: UUID(), cite: -1, source: s, claim: s.quote ?? s.snippet) } label: { SourceRow(source: s, isHalf: isHalf) }
                        .buttonStyle(.press)
                }
            }
            .padding(.leading, isHalf ? Theme.Space.l : 0)
            .padding(.trailing, isHalf ? Theme.Space.page : Theme.Space.l)
            .padding(.bottom, Theme.Space.l)
        }
        .scrollBounceBehavior(.basedOnSize)
        .padding(.top, hasTabs ? 0 : Self.bar)   // under the page's top bar, whose button puts the list away
        .dynamicTypeSize(isHalf ? size : UnfoldedScale.unstepped(size))   // smaller than the answer
    }

    private static let bar: CGFloat = 60

    private func page(_ s: SourceStop) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Space.m) {
                Text(s.source.domain).font(Theme.Typography.aside).foregroundStyle(Color.black.opacity(0.7)).lineLimit(1)
                Spacer(minLength: 0)
                if let url = URL(string: s.source.url), url.scheme?.hasPrefix("http") == true {
                    Link(destination: url) { Image(systemName: "safari").frame(width: 40, height: 40) }
                        .accessibilityLabel("Open in Safari")
                }
                Button { stop = nil } label: { Image(systemName: "xmark").frame(width: 40, height: 40).contentShape(Rectangle()) }
                    .buttonStyle(.press)
                    .accessibilityLabel("Close the page")
            }
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Color.black)
            .padding(.leading, Theme.Space.xl).padding(.trailing, Theme.Space.s)
            .frame(height: 48)
            Rectangle().fill(Color.black.opacity(0.08)).frame(height: 1)
            SourceWeb(url: s.source.url, quote: s.source.quote, claim: s.claim)
        }
        .background(Color(hex: 0xFBFBFD))
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous))
        .padding(.leading, Theme.Space.s).padding(.trailing, Theme.Space.l)
        .padding(.top, hasTabs ? 0 : Theme.Space.s).padding(.bottom, Theme.Space.s)
    }
}

/// A source in the list: its site's icon, its title, the site.
private struct SourceRow: View {
    let source: AnswerSource
    var isHalf = false

    var body: some View {
        if isHalf { said } else { narrow }
    }

    /// Its name and what it says.
    private var said: some View {
        let words = (source.quote ?? source.snippet).trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(source.title).font(Theme.Typography.rowTitle.weight(.semibold)).foregroundStyle(Theme.Palette.text)
                .lineLimit(2)
            Text(words.isEmpty ? source.domain : "“\(words)”").font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary)
                .lineLimit(5)
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, Theme.Space.m)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var narrow: some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            Favicon(domain: source.domain, offline: source.isOffline)
            VStack(alignment: .leading, spacing: 2) {
                Text(source.title).font(Theme.Typography.meta.weight(.medium)).foregroundStyle(Theme.Palette.text)
                    .lineLimit(2).multilineTextAlignment(.leading)
                Text(source.domain).font(Theme.Typography.tiny).foregroundStyle(Theme.Palette.textTertiary).lineLimit(1)
            }
        }
        .padding(.vertical, Theme.Space.s + 2)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// A source's page, scrolled to the words that back a claim, with a highlight on them.
private struct SourceWeb: UIViewRepresentable {
    let url: String
    let quote: String?
    let claim: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.preferredContentMode = .mobile   // the column is as narrow as a phone
        config.setURLSchemeHandler(ZimSchemeHandler(), forURLScheme: "zim")
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = true
        web.isOpaque = false
        web.backgroundColor = .clear
        web.overrideUserInterfaceStyle = .light
        context.coordinator.find = (quote ?? "", claim)
        if let u = URL(string: url) { web.load(URLRequest(url: u)) }
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        let find = (quote ?? "", claim)
        guard context.coordinator.find != find else { return }
        context.coordinator.find = find   // another number of the same page
        context.coordinator.mark(web)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var find = ("", "")

        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
            mark(web)
            // pages that fill themselves in later
            Task { try? await Task.sleep(for: .seconds(1.5)); mark(web) }
        }

        func mark(_ web: WKWebView) {
            web.callAsyncJavaScript(Self.script, arguments: ["quote": find.0, "claim": find.1], in: nil, in: .defaultClient) { _ in }
        }

        /// Finds the quote in the page's text (or its first and last words, or the sentence
        /// closest to the claim) and highlights it without touching the page's own markup.
        static let script = """
        const plain = s => s.replace(/[\\u2018\\u2019]/g, "'").replace(/[\\u201C\\u201D]/g, '"').replace(/[\\u2013\\u2014]/g, '-').toLowerCase();
        let flat = '', map = [], space = true;
        const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, { acceptNode: n => {
          const p = n.parentElement;
          return !p || p.closest('script,style,noscript,template') || !p.getClientRects().length ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT; } });
        let block = null;
        while (walk.nextNode()) {
          const n = walk.currentNode, own = n.parentElement.closest('p,li,h1,h2,h3,h4,td,th,div,section,article,figcaption');
          if (own !== block && !space) { flat += ' '; map.push([n, 0]); space = true; }
          block = own;
          for (let i = 0; i < n.length; i++) {
            const c = n.data[i];
            if (/\\s/.test(c)) { if (space) continue; flat += ' '; space = true; } else { flat += plain(c); space = false; }
            map.push([n, i]);
          }
        }
        const tidy = s => plain(s).replace(/\\s+/g, ' ').trim();
        let from = -1, to = -1;
        const q = tidy(quote), words = q.split(' ');
        if (q.length > 8) {
          from = flat.indexOf(q); to = from + q.length;
          if (from < 0 && words.length > 7) {
            const a = words.slice(0, 4).join(' '), b = words.slice(-4).join(' ');
            from = flat.indexOf(a);
            const e = from < 0 ? -1 : flat.indexOf(b, from);
            if (e >= 0 && e - from < q.length * 2) to = e + b.length; else from = -1;
          }
        }
        if (from < 0) {
          const want = new Set(tidy(claim).split(/[^\\p{L}\\p{N}]+/u).filter(w => w.length > 3 || /\\d/.test(w)));
          let best = 0.45;
          for (const m of flat.matchAll(/[^.!?]{20,500}[.!?]+/g)) {
            const have = new Set(m[0].split(/[^\\p{L}\\p{N}]+/u));
            let hit = 0; want.forEach(w => { if (have.has(w)) hit++; });
            if (want.size > 1 && hit / want.size > best) { best = hit / want.size; from = m.index + m[0].search(/\\S/); to = m.index + m[0].length; }
          }
        }
        if (from < 0 || !map[from] || !map[to - 1]) return false;
        const r = new Range();
        r.setStart(map[from][0], map[from][1]);
        r.setEnd(map[to - 1][0], map[to - 1][1] + 1);
        if (!document.getElementById('cited-style')) {
          const s = document.createElement('style'); s.id = 'cited-style';
          s.textContent = '::highlight(cited){background-color:#BFEFEA;color:#10121A}';
          document.head.append(s);
        }
        CSS.highlights.set('cited', new Highlight(r));
        const at = r.getBoundingClientRect();
        window.scrollTo({ top: window.scrollY + at.top - window.innerHeight * 0.3, behavior: 'instant' });
        return true;
        """
    }
}
