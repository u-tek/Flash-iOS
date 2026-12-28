/*
 * HeadlessWeb.swift — off-screen WKWebViews for tools: render a page and read its
 * text, or run JavaScript in a sandboxed web process.
 */

import Foundation
import HubKit
import WebKit

@MainActor
final class HeadlessWeb: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var loadContinuation: CheckedContinuation<Void, Error>?

    /// Read a page with a fresh off-screen web view.
    static func readPage(_ url: URL) async throws -> (title: String, url: String, text: String, links: [(String, String)]) {
        let web = HeadlessWeb()
        return try await web.read(url: url)
    }

    static func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let v = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        v.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        return v
    }

    /// Load a URL, wait for it (and a moment for scripts), return title, URL and readable text.
    func read(url: URL, timeout: Double = 25) async throws -> (title: String, url: String, text: String, links: [(String, String)]) {
        let asked = try URLRequest(url: url, timeoutInterval: timeout).leaving(.page)
        let v = Self.makeWebView()
        v.navigationDelegate = self
        webView = v
        defer { webView?.stopLoading(); webView = nil }
        // On timeout, carry on with whatever has loaded.
        let timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            self?.finish(nil)
        }
        defer { timer.cancel() }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            self.loadContinuation = c
            v.load(asked)
        }
        try? await Task.sleep(for: .milliseconds(800))   // let client-side rendering settle
        let js = """
        (() => {
          const pick = document.querySelector('article') || document.querySelector('main') || document.body;
          const clone = pick ? pick.cloneNode(true) : document.createElement('div');
          clone.querySelectorAll('script,style,noscript,svg,nav,footer,iframe,form,button').forEach(e => e.remove());
          const text = (clone.innerText || '').replace(/\\n{3,}/g, '\\n\\n').trim();
          const links = Array.from(document.querySelectorAll('a[href]')).slice(0, 400)
            .map(a => [(a.innerText || '').trim().slice(0, 80), a.href]).filter(l => l[0] && l[1].startsWith('http'));
          return JSON.stringify({ title: document.title, url: location.href, text, links });
        })()
        """
        let raw = try await v.evaluateJavaScript(js) as? String ?? "{}"
        let j = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any] ?? [:]
        let links = (j["links"] as? [[String]] ?? []).compactMap { $0.count == 2 ? ($0[0], $0[1]) : nil }
        return (j["title"] as? String ?? "", j["url"] as? String ?? url.absoluteString, j["text"] as? String ?? "", links)
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in self.finish(nil) }
    }
    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.finish(error) }
    }
    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.finish(error) }
    }

    private func finish(_ error: Error?) {
        // -999: a navigation replaced by another (redirect); wait for that one
        if let e = error as NSError?, e.domain == NSURLErrorDomain, e.code == NSURLErrorCancelled { return }
        guard let c = loadContinuation else { return }
        loadContinuation = nil
        if let error { c.resume(throwing: error) } else { c.resume() }
    }
}
