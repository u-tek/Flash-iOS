/*
 * SourceColumn.swift — on the unfolded Duo, an answer's sources beside it: a list with the
 * words each one was used for, or one of the pages itself, opened at those words with a
 * highlight on them. It's drawn over the ask box's light (HomeView), so the page looks like
 * a sheet of paper lying on it. On smaller screens a source opens in a sheet instead.
 */

import SwiftUI
import WebKit
import HubKit

/// Puts the column over the right half of the screen when the page on top has sources.
struct SourceColumnHost: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.roomForSources) private var room
    @State private var stage = AskStage.shared

    var body: some View {
        let ask = stage.model(for: router.path.last)
        let shown = room && router.path.last != nil && (!ask.sources.isEmpty || ask.stop != nil)
        GeometryReader { g in
            let width = (g.size.width / 2).rounded()
            ZStack {
                if shown {
                    SourceColumn(sources: ask.sources, stop: Binding(get: { ask.stop }, set: { ask.stop = $0 }))
                        .frame(width: width)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .onChange(of: shown ? width : 0, initial: true) { _, w in ask.column = w }
            .onChange(of: router.path.last) { _, page in stage.model(for: page).column = shown ? width : 0 }
        }
        .animation(Theme.Motion.page, value: shown)
        .ignoresSafeArea(.keyboard)
    }
}

private struct SourceColumn: View {
    let sources: [AnswerSource]
    @Binding var stop: SourceStop?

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
                Text("Sources").font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text)
                    .padding(.bottom, Theme.Space.l)
                ForEach(sources) { s in
                    Button { stop = SourceStop(reply: UUID(), cite: -1, source: s, claim: s.quote ?? s.snippet) } label: { SourceRow(source: s) }
                        .buttonStyle(.press)
                }
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.vertical, Theme.Space.m)
        }
        .softTop()
        .scrollBounceBehavior(.basedOnSize)
    }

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

/// A source with the words it was used for.
struct SourceRow: View {
    let source: AnswerSource
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                HStack(spacing: Theme.Space.m) {
                    Favicon(domain: source.domain, offline: source.isOffline)
                    Text(source.title).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).lineLimit(1)
                }
                if let words = source.quote.map({ "“\($0)”" }) ?? (source.snippet.isEmpty ? nil : source.snippet) {
                    Text(words).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(3).multilineTextAlignment(.leading)
                }
            }
            .padding(.vertical, Theme.Space.l)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
