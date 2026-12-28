/*
 * ArtifactPreviewView.swift — live preview of a web page, React component, SVG
 * drawing or Mermaid diagram the model wrote, with share/save.
 */

import SwiftUI
import WebKit
import HubKit

private typealias HubKitJSON = PyJSON

struct ArtifactContent: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var language: String
    var code: String
    /// the one it was written in
    var chat: UUID? = nil

    /// A full HTML document for the preview.
    var html: String {
        switch language.lowercased() {
        case "svg", "xml-svg":
            return Self.page(body: code, style: "body{margin:0;display:flex;align-items:center;justify-content:center;min-height:100vh}svg{max-width:100%;height:auto}")
        case "jsx", "tsx", "react":
            return Self.reactPage(code)
        case "mermaid":
            let escaped = code.replacingOccurrences(of: "<", with: "&lt;")
            return Self.page(body: "<pre class=\"mermaid\">\(escaped)</pre>",
                             head: "<script type=\"module\">import mermaid from 'https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.esm.min.mjs';mermaid.initialize({startOnLoad:true,theme:matchMedia('(prefers-color-scheme: dark)').matches?'dark':'default'});</script>",
                             style: "body{margin:12px}")
        default:
            if code.range(of: "<html", options: .caseInsensitive) != nil || code.range(of: "<!doctype", options: .caseInsensitive) != nil {
                return code
            }
            return Self.page(body: code)
        }
    }

    static func page(body: String, head: String = "", style: String = "") -> String {
        """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>:root{color-scheme:light dark}body{font-family:-apple-system,system-ui;margin:12px}\(style)</style>\(head)
        </head><body>\(body)</body></html>
        """
    }

    /// Where this artifact's hub.storage data is kept (same title and kind: same data).
    var storageKey: String {
        let t = title.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        return "\(t.isEmpty ? "untitled" : t).\(language.lowercased())"
    }

    var fileExtension: String {
        switch language.lowercased() {
        case "svg", "xml-svg": return "svg"
        case "mermaid": return "mmd"
        case "jsx", "react": return "jsx"
        case "tsx": return "tsx"
        default: return "html"
        }
    }

    /// A React component (JSX or TSX, like Claude artifacts: `export default function App()`,
    /// imports from npm packages, Tailwind classes) compiled in the page with Babel. Bare
    /// imports load from esm.sh; React itself is shared through an import map.
    static func reactPage(_ code: String) -> String {
        let source = HubKitJSON.string(code).replacingOccurrences(of: "</", with: #"<\/"#)
        return #"""
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>:root{color-scheme:light dark}body{font-family:-apple-system,system-ui;margin:0}#err{color:#d33;white-space:pre-wrap;font:12px ui-monospace,monospace;padding:12px}</style>
        <script src="https://cdn.tailwindcss.com"></script>
        <script src="https://cdn.jsdelivr.net/npm/@babel/standalone@7/babel.min.js"></script>
        <script type="importmap">{"imports":{"react":"https://esm.sh/react@18.3.1","react/jsx-runtime":"https://esm.sh/react@18.3.1/jsx-runtime","react-dom":"https://esm.sh/react-dom@18.3.1?external=react","react-dom/client":"https://esm.sh/react-dom@18.3.1/client?external=react"}}</script>
        </head><body><div id="root"></div>
        <script>
        const showError = m => { let e = document.getElementById('err'); if (!e) { e = document.createElement('pre'); e.id = 'err'; document.body.prepend(e); } e.textContent += m + '\n'; };
        addEventListener('error', e => showError(e.message || String(e.error)));
        addEventListener('unhandledrejection', e => showError(String(e.reason && e.reason.stack || e.reason)));
        try {
          const src = \#(source);
          let out = Babel.transform(src, { filename: 'App.tsx',
            presets: [['react', { runtime: 'automatic' }], ['typescript', { isTSX: true, allExtensions: true }]] }).code;
          // bare imports ("recharts", "lucide-react") load from esm.sh, sharing the page's React
          out = out.replace(/(\bfrom\s*|\bimport\s*\(\s*|\bimport\s+)(['"])([^'"./][^'"]*)\2/g, (m, a, q, spec) =>
            /^(react|react-dom)(\/|$)/.test(spec) || /^[a-z]+:/.test(spec) ? m : a + q + 'https://esm.sh/' + spec + '?external=react,react-dom' + q);
          // keep the component the code exports so it can be mounted
          out = out.replace(/\bexport\s+default\s+/g, 'window.__App = ')
                   .replace(/\bexport\s+(?=(async\s+)?function\b|const\b|let\b|var\b|class\b)/g, '');
          out += "\n;{ const __C = window.__App || (typeof App !== 'undefined' ? App : null);" +
                 " if (__C) { const { createRoot } = await import('react-dom/client'); const { createElement } = await import('react');" +
                 " createRoot(document.getElementById('root')).render(createElement(__C)); } }";
          const s = document.createElement('script');
          s.type = 'module';
          s.textContent = out;
          document.body.appendChild(s);
        } catch (e) { showError(String(e && e.stack || e)); }
        </script></body></html>
        """#
    }
}

struct HTMLWebView: UIViewRepresentable {
    let html: String
    /// Gives the page window.hub (AI, storage, fetch); nil for a plain page.
    var bridge: ArtifactBridge? = nil
    /// Written in a sealed chat: it can neither load anything nor go anywhere.
    var isSealed = false

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        bridge?.install(in: config)
        let v = WKWebView(frame: .zero, configuration: config)
        v.isInspectable = true
        v.isOpaque = false
        v.backgroundColor = .clear
        if isSealed { v.navigationDelegate = context.coordinator }
        return v
    }

    func updateUIView(_ v: WKWebView, context: Context) {
        let html = isSealed ? Sealing.closed(html) : html
        if context.coordinator.loaded != html {
            context.coordinator.loaded = html
            v.loadHTMLString(html, baseURL: URL(string: "about:blank"))
        }
    }

    static func dismantleUIView(_ v: WKWebView, coordinator: Coordinator) {
        v.configuration.userContentController.removeAllScriptMessageHandlers()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        var loaded: String?
        func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
            ["http", "https"].contains(a.request.url?.scheme?.lowercased() ?? "") ? .cancel : .allow
        }
    }
}

struct ArtifactPreviewView: View {
    let artifact: ArtifactContent
    private let isSealed: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var showCode = false
    @State private var activity: ArtifactActivity
    @State private var bridge: ArtifactBridge

    /// `chat`: the one it was written in.
    init(artifact: ArtifactContent, chat: UUID? = nil) {
        let chat = chat ?? artifact.chat
        self.artifact = artifact
        isSealed = HubServices.shared.store.conversation(chat)?.sealed == true
        // these are drawn by code from the web
        if isSealed, ["jsx", "tsx", "react", "mermaid"].contains(artifact.language.lowercased()) { _showCode = State(initialValue: true) }
        let a = ArtifactActivity()
        _activity = State(initialValue: a)
        _bridge = State(initialValue: ArtifactBridge(storageKey: artifact.storageKey, activity: a, chat: { chat }))
    }

    var body: some View {
        NavigationStack {
            Group {
                if showCode {
                    ScrollView([.vertical, .horizontal]) {
                        Text(artifact.code).font(.system(.footnote, design: .monospaced)).textSelection(.enabled).padding()
                    }
                } else {
                    HTMLWebView(html: artifact.html, bridge: bridge, isSealed: isSealed)
                        .ignoresSafeArea(edges: .bottom)
                        .overlay(alignment: .bottom) { activityBadge }
                }
            }
            .navigationTitle(artifact.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Picker("View", selection: $showCode) {
                        Image(systemName: "eye").tag(false)
                        Image(systemName: "chevron.left.forwardslash.chevron.right").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: exportURL()) { Image(systemName: "square.and.arrow.up") }
                }
            }
        }
        .background { if isSealed { SealedMark().ignoresSafeArea() } }
    }

    /// Shows when the page is asking the AI, so it never spends quietly.
    @ViewBuilder
    private var activityBadge: some View {
        if activity.asking > 0 {
            Label("Asking \(HubServices.shared.providers.label(bridge.model))…", systemImage: "sparkles")
                .font(Theme.Typography.meta)
                .padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.s)
                .background(.regularMaterial, in: Pill())
                .padding(.bottom, Theme.Space.xl)
        }
    }

    private func exportURL() -> URL {
        let safe = artifact.title.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe.isEmpty ? "artifact" : safe).\(artifact.fileExtension)")
        try? (artifact.language.lowercased() == "mermaid" ? artifact.code : artifact.html).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
