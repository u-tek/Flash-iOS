/*
 * BrowserModel.swift — the in-app browser's state. One shared WKWebView, used both
 * by the Browser tab and by the agent's browser tools.
 */

import Foundation
import HubKit
import Observation
import WebKit

@MainActor
@Observable
final class BrowserModel: NSObject, WKNavigationDelegate, WKUIDelegate {
    static let shared = BrowserModel()

    let webView: WKWebView
    private(set) var url: URL?
    private(set) var title: String = ""
    private(set) var isLoading = false
    private(set) var progress: Double = 0
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    /// Set while the agent is driving the browser (shown as a banner).
    var agentActivity: String?

    private var observations: [NSKeyValueObservation] = []
    private var loadWaiters: [CheckedContinuation<Void, Never>] = []

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        webView.isInspectable = true
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        observations = [
            webView.observe(\.estimatedProgress) { [weak self] v, _ in Task { @MainActor in self?.progress = v.estimatedProgress } },
            webView.observe(\.title) { [weak self] v, _ in Task { @MainActor in self?.title = v.title ?? "" } },
            webView.observe(\.url) { [weak self] v, _ in Task { @MainActor in self?.url = v.url } },
            webView.observe(\.isLoading) { [weak self] v, _ in Task { @MainActor in self?.isLoading = v.isLoading } },
            webView.observe(\.canGoBack) { [weak self] v, _ in Task { @MainActor in self?.canGoBack = v.canGoBack } },
            webView.observe(\.canGoForward) { [weak self] v, _ in Task { @MainActor in self?.canGoForward = v.canGoForward } },
        ]
    }

    /// Text from the address bar: a URL, a bare domain, or a search.
    nonisolated static func destination(for input: String) -> URL? {
        let t = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if let u = URL(string: t), let s = u.scheme, ["http", "https"].contains(s.lowercased()) { return u }
        if !t.contains(" "), t.contains("."), let u = URL(string: "https://" + t) { return u }
        var c = URLComponents(string: "https://duckduckgo.com/")!
        c.queryItems = [URLQueryItem(name: "q", value: t)]
        return c.url
    }

    func open(_ input: String) {
        guard let u = Self.destination(for: input), let r = try? URLRequest(url: u).leaving(.page) else { return }
        webView.load(r)
    }

    /// Navigate and wait until the page has loaded (or `timeout`).
    func openAndWait(_ url: URL, timeout: Double = 20) async {
        guard let r = try? URLRequest(url: url).leaving(.page) else { return }
        webView.load(r)
        await waitForLoad(timeout: timeout)
    }

    /// Wait for the current navigation to finish; returns quickly if nothing is loading.
    func waitForLoad(timeout: Double = 15) async {
        try? await Task.sleep(for: .milliseconds(300))
        if !webView.isLoading { return }
        let timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            self?.releaseWaiters()
        }
        await withCheckedContinuation { c in loadWaiters.append(c) }
        timer.cancel()
        try? await Task.sleep(for: .milliseconds(500))   // client-side rendering
    }

    private func releaseWaiters() {
        let w = loadWaiters
        loadWaiters = []
        w.forEach { $0.resume() }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        releaseWaiters()
        if agentActivity == nil, let u = webView.url { Visits.shared.add(u, title: webView.title ?? "", ink: webView.themeColor) }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { releaseWaiters() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { releaseWaiters() }

    /// Links that open a new window load in this one.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }

    // MARK: page access for the agent

    struct Snapshot {
        var title: String
        var url: String
        var elements: [String]
        var text: String
    }

    /// Number the page's visible interactive elements and read its text.
    func snapshot(maxText: Int = 12_000) async throws -> Snapshot {
        let js = """
        (() => {
          const sel = 'a[href], button, input:not([type=hidden]), textarea, select, [role=button], [role=link], [role=tab], [role=menuitem], [role=checkbox], [contenteditable=true], summary, [onclick]';
          document.querySelectorAll('[data-hub-id]').forEach(e => e.removeAttribute('data-hub-id'));
          const out = [];
          let n = 0;
          for (const el of document.querySelectorAll(sel)) {
            const r = el.getBoundingClientRect();
            const st = getComputedStyle(el);
            if (r.width < 2 || r.height < 2 || st.visibility === 'hidden' || st.display === 'none') continue;
            if (r.bottom < -window.innerHeight || r.top > window.innerHeight * 3) continue;
            n += 1;
            el.setAttribute('data-hub-id', String(n));
            const tag = el.tagName.toLowerCase();
            const type = el.getAttribute('type') || '';
            let label = (el.innerText || el.value || el.getAttribute('aria-label') || el.getAttribute('placeholder') || el.getAttribute('title') || el.getAttribute('alt') || '').replace(/\\s+/g, ' ').trim().slice(0, 80);
            if (!label && tag === 'a') label = (el.getAttribute('href') || '').slice(0, 60);
            let desc = `[${n}] ${tag}${type ? '[' + type + ']' : ''} "${label}"`;
            if (tag === 'a') desc += ' -> ' + (el.href || '').slice(0, 100);
            if ((tag === 'input' || tag === 'textarea') && el.value && type !== 'password') desc += ` value="${String(el.value).slice(0, 40)}"`;
            if (r.top > window.innerHeight) desc += ' (below)';
            out.push(desc);
            if (n >= 150) break;
          }
          const body = document.body ? document.body.innerText : '';
          return JSON.stringify({ title: document.title, url: location.href, elements: out, text: body.replace(/\\n{3,}/g, '\\n\\n') });
        })()
        """
        let raw = try await webView.evaluateJavaScript(js) as? String ?? "{}"
        let j = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any] ?? [:]
        var text = j["text"] as? String ?? ""
        if text.count > maxText { text = String(text.prefix(maxText)) + "\n…[truncated]" }
        return Snapshot(title: j["title"] as? String ?? "", url: j["url"] as? String ?? "",
                        elements: j["elements"] as? [String] ?? [], text: text)
    }

    /// Run a small action script on element `id`; returns its message.
    func act(_ id: Int, _ body: String) async throws -> String {
        let js = """
        (() => {
          const el = document.querySelector('[data-hub-id="\(id)"]');
          if (!el) return 'No element [\(id)] on the page. Read the page again to get fresh numbers.';
          el.scrollIntoView({ block: 'center' });
          \(body)
        })()
        """
        return try await webView.evaluateJavaScript(js) as? String ?? "done"
    }

    func screenshot() async throws -> UIImage {
        try await webView.takeSnapshot(configuration: nil)
    }
}
