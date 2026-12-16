/*
 * ArtifactPreviewView.swift — live preview of a web page, SVG drawing or Mermaid
 * diagram the model wrote, with share/save.
 */

import SwiftUI
import WebKit

struct ArtifactContent: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var language: String
    var code: String

    /// A full HTML document for the preview.
    var html: String {
        switch language.lowercased() {
        case "svg", "xml-svg":
            return Self.page(body: code, style: "body{margin:0;display:flex;align-items:center;justify-content:center;min-height:100vh}svg{max-width:100%;height:auto}")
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

    var fileExtension: String {
        switch language.lowercased() {
        case "svg", "xml-svg": return "svg"
        case "mermaid": return "mmd"
        default: return "html"
        }
    }
}

struct HTMLWebView: UIViewRepresentable {
    let html: String

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let v = WKWebView(frame: .zero, configuration: config)
        v.isInspectable = true
        v.isOpaque = false
        v.backgroundColor = .clear
        return v
    }

    func updateUIView(_ v: WKWebView, context: Context) {
        if context.coordinator.loaded != html {
            context.coordinator.loaded = html
            v.loadHTMLString(html, baseURL: URL(string: "about:blank"))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var loaded: String? }
}

struct ArtifactPreviewView: View {
    let artifact: ArtifactContent
    @Environment(\.dismiss) private var dismiss
    @State private var showCode = false

    var body: some View {
        NavigationStack {
            Group {
                if showCode {
                    ScrollView([.vertical, .horizontal]) {
                        Text(artifact.code).font(.system(.footnote, design: .monospaced)).textSelection(.enabled).padding()
                    }
                } else {
                    HTMLWebView(html: artifact.html).ignoresSafeArea(edges: .bottom)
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
    }

    private func exportURL() -> URL {
        let safe = artifact.title.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe.isEmpty ? "artifact" : safe).\(artifact.fileExtension)")
        try? (artifact.language.lowercased() == "mermaid" ? artifact.code : artifact.html).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
