/*
 * ZimReaderView.swift — read offline libraries like a website: zim://<book>/<page>
 * links are served straight from the .zim file (pictures and styles included), with
 * title search. Links to the real web open in Safari.
 */

import SwiftUI
import WebKit
import ZimKit

struct ZimReaderView: View {
    let start: URL
    @Environment(\.dismiss) private var dismiss
    @State private var requested: URL
    @State private var title = ""
    @State private var query = ""
    @State private var suggestions: [OfflineHit] = []
    @State private var nav = ZimWebView.Navigation()

    init(start: URL) {
        self.start = start
        _requested = State(initialValue: start)
    }

    private var book: ZimBook? {
        let id = start.host() ?? ""
        return OfflineLibrary.shared.books.first { $0.id.caseInsensitiveCompare(id) == .orderedSame }
    }

    var body: some View {
        NavigationStack {
            ZimWebView(url: requested, title: $title, nav: $nav)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(title.isEmpty ? (book?.title ?? "Offline") : title)
                .navigationBarTitleDisplayMode(.inline)
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search \(book?.title ?? "titles")")
                .searchSuggestions {
                    ForEach(suggestions, id: \.self) { h in
                        Button { open(h) } label: { Label(h.title, systemImage: "doc.text") }
                    }
                }
                .onSubmit(of: .search) { if let h = suggestions.first { open(h) } }
                .task(id: query) { await lookup() }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button { nav.command = .back } label: { Image(systemName: "chevron.backward") }.accessibilityLabel("Back").disabled(!nav.canGoBack)
                        Button { if let b = book { requested = URL(string: "zim://\(b.id)/")! } } label: { Image(systemName: "house") }.accessibilityLabel("Start page")
                    }
                }
        }
    }

    private func open(_ h: OfflineHit) {
        if let u = URL(string: h.url) { requested = u }
        query = ""
    }

    private func lookup() async {
        let q = query
        guard q.count >= 2, let b = book else { suggestions = []; return }
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        let found: [OfflineHit] = await Task.detached(priority: .userInitiated) {
            guard let z = ZimShelf.shared.archive(b.id) else { return [] }
            return ((try? z.titles(startingWith: q, limit: 12)) ?? []).map { OfflineHit(book: b, entry: $0) }
        }.value
        if !Task.isCancelled { suggestions = found }
    }
}

struct ZimWebView: UIViewRepresentable {
    struct Navigation: Equatable {
        enum Command: Equatable { case none, back }
        var canGoBack = false
        var command: Command = .none
    }

    let url: URL
    @Binding var title: String
    @Binding var nav: Navigation

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(ZimSchemeHandler(), forURLScheme: "zim")
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = true
        context.coordinator.loaded = url
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.loaded != url {
            context.coordinator.loaded = url
            web.load(URLRequest(url: url))
        }
        if nav.command == .back {
            web.goBack()
            DispatchQueue.main.async { nav.command = .none }
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: ZimWebView
        var loaded: URL?
        init(_ p: ZimWebView) { parent = p }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            if let u = navigationAction.request.url, let s = u.scheme?.lowercased(), s == "http" || s == "https" {
                _ = await UIApplication.shared.open(u)
                return .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.title = webView.title ?? ""
            parent.nav.canGoBack = webView.canGoBack
        }
    }
}

/// Answers zim://<book>/<path> requests from the archive.
@MainActor
final class ZimSchemeHandler: NSObject, WKURLSchemeHandler {
    private var stopped = Set<ObjectIdentifier>()

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let key = ObjectIdentifier(task)
        Task.detached(priority: .userInitiated) {
            let page = Self.load(url)
            await MainActor.run {
                guard !self.stopped.contains(key) else { self.stopped.remove(key); return }
                guard let page else {
                    task.didFailWithError(URLError(.fileDoesNotExist))
                    return
                }
                task.didReceive(URLResponse(url: url, mimeType: page.mime, expectedContentLength: page.data.count,
                                            textEncodingName: page.mime.hasPrefix("text/") ? "utf-8" : nil))
                task.didReceive(page.data)
                task.didFinish()
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        stopped.insert(ObjectIdentifier(task))
    }

    nonisolated static func load(_ url: URL) -> (data: Data, mime: String)? {
        guard let host = url.host(), let z = ZimShelf.shared.archive(host) else { return nil }
        var path = url.path(percentEncoded: false)
        if path.hasPrefix("/") { path.removeFirst() }
        var entry: ZimEntry?
        if path.isEmpty {
            entry = try? z.mainPage()
        } else if z.contentNamespace == "A", let slash = path.firstIndex(of: "/"), path.distance(from: path.startIndex, to: slash) == 1 {
            entry = (try? z.entry(namespace: path.first!, path: String(path[path.index(after: slash)...]))) ?? nil
        } else {
            entry = (try? z.entry(namespace: z.contentNamespace, path: path)) ?? nil
        }
        guard let e = entry, let r = try? z.resolve(e), let data = try? z.content(r) else { return nil }
        var mime = z.mimeType(r)
        if let semi = mime.firstIndex(of: ";") { mime = String(mime[..<semi]) }
        return (data, mime)
    }
}
