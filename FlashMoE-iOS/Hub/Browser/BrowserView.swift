/*
 * BrowserView.swift — the Browser tab: address bar, page, and "Ask AI about this page".
 */

import SwiftUI
import WebKit
import HubKit

struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct BrowserView: View {
    var onAsk: (String, Attachment?) -> Void
    @State private var browser = BrowserModel.shared
    @State private var address = ""
    @FocusState private var editing: Bool

    var body: some View {
        VStack(spacing: 0) {
            if let activity = browser.agentActivity {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                    Text(activity).lineLimit(1)
                    Spacer()
                }
                .font(.footnote.weight(.medium))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Color.accentColor.opacity(0.15))
            }
            ZStack(alignment: .top) {
                if browser.url == nil && !browser.isLoading {
                    startPage
                } else {
                    WebViewHost(webView: browser.webView)
                }
                if browser.isLoading {
                    ProgressView(value: browser.progress).progressViewStyle(.linear).tint(.accentColor)
                }
            }
            bottomBar
        }
        .onChange(of: browser.url) { if !editing { address = browser.url?.absoluteString ?? "" } }
    }

    private var startPage: some View {
        VStack(spacing: 14) {
            Image(systemName: "safari").font(.system(size: 44)).foregroundStyle(.tint)
            Text("Browse here, or ask the AI to browse for you").font(.headline).multilineTextAlignment(.center)
            Text("In a chat with Tools on, try: “Go to wikipedia.org and find today's featured article.”")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: browser.url?.scheme == "https" ? "lock.fill" : "globe").font(.caption).foregroundStyle(.secondary)
                TextField("Search or enter website", text: $address)
                    .keyboardType(.webSearch)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($editing)
                    .submitLabel(.go)
                    .onSubmit { browser.open(address) }
                if browser.isLoading {
                    Button { browser.webView.stopLoading() } label: { Image(systemName: "xmark") }
                } else if browser.url != nil {
                    Button { browser.webView.reload() } label: { Image(systemName: "arrow.clockwise") }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Color.secondary.opacity(0.12), in: Capsule())
            HStack {
                Button { browser.webView.goBack() } label: { Image(systemName: "chevron.left") }.disabled(!browser.canGoBack)
                Spacer()
                Button { browser.webView.goForward() } label: { Image(systemName: "chevron.right") }.disabled(!browser.canGoForward)
                Spacer()
                Button { Task { await askAboutPage() } } label: {
                    Label("Ask AI", systemImage: "sparkles").font(.callout.bold())
                }
                .disabled(browser.url == nil)
                Spacer()
                if let u = browser.url { ShareLink(item: u) { Image(systemName: "square.and.arrow.up") } } else {
                    Image(systemName: "square.and.arrow.up").foregroundStyle(.tertiary)
                }
            }
            .font(.title3)
            .padding(.horizontal, 8)
        }
        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 6)
        .background(.bar)
    }

    private func askAboutPage() async {
        guard let snap = try? await browser.snapshot(maxText: 60_000) else { return }
        let content = "Title: \(snap.title)\nURL: \(snap.url)\n\n\(snap.text)"
        let att = AttachmentStore.save(Data(content.utf8), mimeType: "text/plain", displayName: snap.title.isEmpty ? "Web page" : snap.title)
        onAsk("Summarize this page.", att)
    }
}
