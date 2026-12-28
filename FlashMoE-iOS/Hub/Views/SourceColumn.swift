/*
 * SourceColumn.swift — on the unfolded Duo, an answer's sources beside it: a narrow list
 * that can be put away (the answer then gets the whole page), or one of the pages itself,
 * opened at the words it was used for with a highlight on them. It's drawn over the ask
 * box's light (HomeView), so the page looks like a sheet of paper lying on it. On smaller
 * screens a source opens in a sheet instead.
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
    /// how wide a site is beside its chat, and while the finger is on its edge
    @AppStorage("hub.siteWidth") private var siteWidth = 480.0
    @State private var held: CGFloat?
    @State private var from: CGFloat = 0
    @Environment(\.fold) private var crease
    private static let siteRange: ClosedRange<CGFloat> = 400...620

    var body: some View {
        let ask = stage.model(for: router.path.last)
        let here = room && router.path.last != nil
        let site = here ? ask.site : nil
        let file = here && site == nil ? ask.beside : nil
        let drawn = here && site == nil && file == nil ? ask.drawn : nil
        let list = here && out && !ask.sources.isEmpty && !SourceList.hiddenInDemo
        GeometryReader { g in
            let most = max(Self.siteRange.lowerBound, min(Self.siteRange.upperBound, g.size.width - 300))
            let beside: CGFloat = held ?? min(most, max(Self.siteRange.lowerBound, CGFloat(siteWidth)))
            let flat: CGFloat = site != nil || file != nil || drawn != nil ? beside : here && ask.stop != nil ? min(Theme.Size.sourcePage, (g.size.width * 0.45).rounded())
                : list ? Theme.Size.sourceList : 0
            // the Duo partly folded: it begins on the fold and stays there, as wide as what it's beside
            let own = g.sees(crease)
            let half: CGFloat? = own.way == .book && flat > 0 ? own.half(.second, of: g.room) : nil
            let width = half ?? flat
            let strip: CGFloat = half == nil ? 0 : own.frame.width / 2
            ZStack {
                if let site {
                    SiteColumn(id: site, ask: ask) { ask.site = nil }
                        .id(site)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous))
                        .padding(.leading, max(strip, Theme.Space.s)).padding(.trailing, Theme.Space.l)
                        .padding(.vertical, Theme.Space.s)
                        .frame(width: width)
                        .overlay(alignment: .leading) { if half == nil { edge(width, most) } }
                        .transition(.opacity.combined(with: .offset(x: 24)))
                } else if let file, let page = router.path.last {
                    BesidePage(page: file, over: page) { ask.beside = nil }
                        .id(file)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous))
                        .padding(.leading, max(strip, Theme.Space.s)).padding(.trailing, Theme.Space.l)
                        .padding(.vertical, Theme.Space.s)
                        .frame(width: width)
                        .overlay(alignment: .leading) { if half == nil { edge(width, most) } }
                        .transition(.opacity.combined(with: .offset(x: 24)))
                } else if let drawn, case .chat(let chat)? = router.path.last {
                    ArtifactPreviewView(artifact: drawn, chat: chat) { ask.drawn = nil }
                        .id(drawn.id)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous))
                        .padding(.leading, max(strip, Theme.Space.s)).padding(.trailing, Theme.Space.l)
                        .padding(.vertical, Theme.Space.s)
                        .frame(width: width)
                        .overlay(alignment: .leading) { if half == nil { edge(width, most) } }
                        .transition(.opacity.combined(with: .offset(x: 24)))
                } else if width > 0 {
                    SourceColumn(sources: ask.sources, stop: Binding(get: { ask.stop }, set: { ask.stop = $0 }))
                        .padding(.leading, ask.stop == nil ? strip : max(0, strip - Theme.Space.s))
                        .frame(width: width)
                        .transition(.opacity.combined(with: .offset(x: 24)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .onChange(of: width + strip, initial: true) { _, w in ask.column = w }
            .onChange(of: router.path.last) { _, page in stage.model(for: page).column = width + strip }
            .animation(held == nil ? Theme.Motion.page : nil, value: width)
        }
        .ignoresSafeArea(.keyboard)
        .onChange(of: room) { _, wide in fold(wide) }
    }

    /// The edge between the chat and the site: drag it.
    private func edge(_ width: CGFloat, _ most: CGFloat) -> some View {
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
                        withAnimation(Theme.Motion.page) { siteWidth = Double(to); held = nil }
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
        if wide, case .site(let id)? = path.last, let s = SiteShelf.shared.site(id), path.dropLast().last == .chat(s.chat) {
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
                    Button { stop = SourceStop(reply: UUID(), cite: -1, source: s, claim: s.quote ?? s.snippet) } label: { SourceRow(source: s) }
                        .buttonStyle(.press)
                }
            }
            .padding(.trailing, Theme.Space.l)
            .padding(.bottom, Theme.Space.l)
        }
        .scrollBounceBehavior(.basedOnSize)
        .padding(.top, Self.bar)   // under the page's top bar, whose button puts the list away
        .dynamicTypeSize(UnfoldedScale.unstepped(size))   // smaller than the answer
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
        .padding(.vertical, Theme.Space.s)
    }
}

/// A source in the list: its site's icon, its title, the site.
private struct SourceRow: View {
    let source: AnswerSource
    var body: some View {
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
