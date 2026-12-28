/*
 * SiteTester.swift — opens a site the AI made in a web view nobody sees, the size of a
 * phone, notes what goes wrong while its buttons are pressed (PageProbe) and takes a
 * picture of it. Also how a site's folder is served to a web view: site://<id>/style.css.
 */

import UIKit
import WebKit
import HubKit

/// Serves a site's folder.
final class SiteFiles: NSObject, WKURLSchemeHandler {
    static let scheme = "site"
    let folder: URL
    /// files as they're being written, in place of the folder's
    var over: [String: String] = [:]
    private var stopped = Set<ObjectIdentifier>()

    init(_ folder: URL) { self.folder = folder }

    static func address(_ id: UUID) -> URL { URL(string: "\(scheme)://\(id.uuidString.lowercased())/")! }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let key = ObjectIdentifier(task), folder = folder, over = over
        Task.detached(priority: .userInitiated) {
            let file = Self.load(url, folder, over)
            await MainActor.run {
                guard self.stopped.remove(key) == nil else { return }
                guard let file, let head = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
                    "Content-Type": file.mime, "Content-Length": "\(file.data.count)", "Cache-Control": "no-store", "Access-Control-Allow-Origin": "*",
                ]) else {
                    task.didFailWithError(URLError(.fileDoesNotExist))
                    return
                }
                task.didReceive(head)
                task.didReceive(file.data)
                task.didFinish()
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) { stopped.insert(ObjectIdentifier(task)) }

    nonisolated private static func load(_ url: URL, _ folder: URL, _ over: [String: String]) -> (data: Data, mime: String)? {
        var name = PageWriting.plain(url.path(percentEncoded: false))
        let base = folder.resolvingSymlinksInPath().path
        func at(_ n: String) -> URL? {
            let u = folder.appendingPathComponent(n).resolvingSymlinksInPath()
            var dir: ObjCBool = false
            return u.path.hasPrefix(base + "/") && FileManager.default.fileExists(atPath: u.path, isDirectory: &dir) && !dir.boolValue ? u : nil
        }
        if let t = over[name.isEmpty ? "index.html" : name] {
            let mime = AttachmentStore.mimeType(forExtension: ((name.isEmpty ? "index.html" : name) as NSString).pathExtension)
            return (Data(t.utf8), mime + "; charset=utf-8")
        }
        if name.isEmpty { name = "index.html" } else if at(name) == nil, at(name + "/index.html") != nil { name += "/index.html" }
        if let u = at(name), let d = try? Data(contentsOf: u) {
            let mime = AttachmentStore.mimeType(forExtension: u.pathExtension)
            return (d, mime.hasPrefix("text/") || mime.contains("javascript") || mime.contains("json") || mime.contains("svg") ? mime + "; charset=utf-8" : mime)
        }
        // a React component on its own
        if name == "index.html", let code = over["App.jsx"] ?? over["App.tsx"] { return (Data(ArtifactContent.reactPage(code).utf8), "text/html; charset=utf-8") }
        if name == "index.html", let page = ["App.jsx", "App.tsx"].compactMap(at).first, let code = try? String(contentsOf: page, encoding: .utf8) {
            return (Data(ArtifactContent.reactPage(code).utf8), "text/html; charset=utf-8")
        }
        return nil
    }
}

@MainActor
final class SiteTester: NSObject, WKNavigationDelegate {
    private let web: WKWebView
    private var loaded: CheckedContinuation<Void, Never>?

    /// What the page's scripts find when they use the app: answers that cost nothing.
    private static let standIn = """
    (() => { const kept = new Map();
      window.hub = { ask: async () => 'This is a test reply.', storage: { get: async k => kept.has(k) ? kept.get(k) : null, set: async (k, v) => { kept.set(k, v); }, remove: async k => { kept.delete(k); } },
        fetch: async (u, o) => fetch(u, o), tool: async () => ({}), say: async () => '', chat: async () => {}, toast: async () => {}, isCard: false };
      window.claude = { complete: p => window.hub.ask(p) }; })();
    """

    private init(_ folder: URL) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(SiteFiles(folder), forURLScheme: SiteFiles.scheme)
        config.defaultWebpagePreferences.preferredContentMode = .mobile
        for js in [Self.standIn, PageProbe.watch] {
            config.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        }
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        super.init()
        web.navigationDelegate = self
        web.isUserInteractionEnabled = false
        web.accessibilityElementsHidden = true
    }

    /// Tries the page in a folder. Nil when it can't be done now (the app is in the background).
    /// The picture of it also goes into the folder, for the card in the chat.
    static func look(_ folder: URL, id: UUID) async -> (found: JSONValue, picture: Attachment?)? {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow }
        guard UIApplication.shared.applicationState == .active, let window else { return nil }
        let t = SiteTester(folder)
        window.insertSubview(t.web, at: 0)   // behind everything: a page that isn't in a window doesn't run its animations
        defer { t.web.stopLoading(); t.web.navigationDelegate = nil; t.web.removeFromSuperview() }

        _ = await within(12) {
            await withCheckedContinuation { c in t.loaded = c; t.web.load(URLRequest(url: SiteFiles.address(id))) }
            return true
        }
        try? await Task.sleep(for: .milliseconds(700))
        let shot = await within(5) { try? await t.web.takeSnapshot(configuration: nil) }
        let said = await within(20) { try? await t.web.callAsyncJavaScript(PageProbe.look, contentWorld: .page) as? String }
        guard UIApplication.shared.applicationState == .active else { return nil }
        let picture = shot?.jpegData(compressionQuality: 0.7)
        if let picture { try? picture.write(to: folder.appendingPathComponent(Site.picture), options: .atomic) }
        guard let said, let found = JSONValue.parse(said) else {
            return (["errors": .array([["kind": "error", "text": "The page froze: one of its scripts never stops"]])], nil)
        }
        return (found, picture.flatMap { AttachmentStore.save($0, mimeType: "image/jpeg", displayName: "The page") })
    }

    /// The result, or nil when it takes longer than that.
    private static func within<T>(_ seconds: Double, _ work: @escaping @MainActor () async -> T?) async -> T? {
        return await withCheckedContinuation { c in
            let once = Once(c)
            Task { @MainActor in once.give(await work()) }
            Task { @MainActor in try? await Task.sleep(for: .seconds(seconds)); once.give(nil) }
        }
    }

    private func arrived() { loaded?.resume(); loaded = nil }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { arrived() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { arrived() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { arrived() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { arrived() }
}

/// Answers once: with the work's result or with nothing, whichever is first.
@MainActor
private final class Once<T> {
    private var c: CheckedContinuation<T?, Never>?
    init(_ c: CheckedContinuation<T?, Never>) { self.c = c }
    func give(_ v: T?) { c?.resume(returning: v); c = nil }
}
