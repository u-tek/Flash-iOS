/*
 * SiteWindow.swift — a site that was made in a chat, live: beside the chat on the unfolded
 * Duo, over it on smaller screens. The page itself, its files, its versions, and sharing.
 */

import SwiftUI
import WebKit
import HubKit

struct SiteWindow: View {
    let id: UUID
    let close: () -> Void
    @State private var shelf = SiteShelf.shared
    @State private var showsCode: Bool
    @State private var file: String?
    @State private var activity: ArtifactActivity
    @State private var bridge: ArtifactBridge
    @State private var shared: URL?

    init(id: UUID, close: @escaping () -> Void) {
        self.id = id; self.close = close
        let a = ArtifactActivity()
        _activity = State(initialValue: a)
        _bridge = State(initialValue: ArtifactBridge(storageKey: "site-\(id.uuidString)", activity: a))
        _showsCode = State(initialValue: UIDemo.scene == "site-code")
    }

    private var site: Site? { shelf.site(id) }

    var body: some View {
        VStack(spacing: 0) {
            bar
            Rectangle().fill(Theme.Palette.hairline).frame(height: 1)
            if let site {
                if showsCode { SiteCode(site: site, file: $file) }
                else if SiteDesk.page(SiteDesk.names(site.url)) != nil {
                    SiteWeb(site: site, bridge: bridge)
                        .overlay(alignment: .bottom) { asking }
                } else { Color.clear }
            } else { Color.clear }
        }
        .background(Theme.Palette.card)
        .sheet(item: Binding(get: { shared.map(SharedFile.init) }, set: { shared = $0?.url })) { ShareSheet(url: $0.url).presentationDetents([.medium, .large]) }
    }

    private var bar: some View {
        HStack(spacing: 0) {
            Button(action: close) { icon("xmark") }.accessibilityLabel("Close")
            VStack(alignment: .leading, spacing: 0) {
                Text(site?.title ?? "").font(Theme.Typography.heading).foregroundStyle(Theme.Palette.text).lineLimit(1)
                if let s = shelf.stages[id] {
                    Text(s.words).font(Theme.Typography.tiny).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1).monospacedDigit()
                }
            }
            .padding(.leading, Theme.Space.xs)
            Spacer(minLength: Theme.Space.s)
            Button { showsCode.toggle() } label: { icon(showsCode ? "eye" : "chevron.left.forwardslash.chevron.right") }
                .accessibilityLabel(showsCode ? "Show the page" : "Show the files")
            if let site, site.versions.count > 1 {
                Menu {
                    ForEach(site.versions.reversed()) { v in
                        Button { shelf.restore(v, of: id) } label: {
                            Label(v.at.formatted(date: Calendar.current.isDateInToday(v.at) ? .omitted : .abbreviated, time: .shortened), systemImage: v.id == site.versions.last?.id ? "checkmark" : "clock")
                        }
                        .disabled(v.id == site.versions.last?.id || shelf.stages[id] != nil)
                    }
                } label: { icon("clock.arrow.circlepath") }
                .accessibilityLabel("Versions")
            }
            Button { shared = site.flatMap(zip) } label: { icon("square.and.arrow.up") }.accessibilityLabel("Share")
        }
        .buttonStyle(.press)
        .padding(.horizontal, Theme.Space.s)
        .frame(height: 52)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.Palette.text)
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    /// Shows when the page is asking the AI, so it never spends quietly.
    @ViewBuilder
    private var asking: some View {
        if activity.asking > 0 {
            Label("Asking \(HubServices.shared.providers.label(HubServices.shared.providers.resolvedDefault()))…", systemImage: "sparkles")
                .font(Theme.Typography.meta)
                .padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.s)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, Theme.Space.xl)
        }
    }

    /// The whole folder in one file.
    private func zip(_ s: Site) -> URL? {
        var out: URL?
        let name = s.folder.split(separator: "/").last.map(String.init) ?? "site"
        NSFileCoordinator().coordinate(readingItemAt: s.url, options: .forUploading, error: nil) { u in
            let to = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).zip")
            try? FileManager.default.removeItem(at: to)
            if (try? FileManager.default.copyItem(at: u, to: to)) != nil { out = to }
        }
        return out
    }
}

private struct SharedFile: Identifiable { let url: URL; var id: URL { url } }

private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

/// The page, loaded again whenever a new version of it is there.
private struct SiteWeb: UIViewRepresentable {
    let site: Site
    let bridge: ArtifactBridge

    final class Coordinator { var at: Date? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.preferredContentMode = .mobile
        config.setURLSchemeHandler(SiteFiles(site.url), forURLScheme: SiteFiles.scheme)
        bridge.install(in: config)
        let v = WKWebView(frame: .zero, configuration: config)
        v.isInspectable = true
        v.allowsBackForwardNavigationGestures = true
        return v
    }

    func updateUIView(_ v: WKWebView, context: Context) {
        guard context.coordinator.at != site.at else { return }
        let first = context.coordinator.at == nil
        context.coordinator.at = site.at
        if first || v.url == nil { v.load(URLRequest(url: SiteFiles.address(site.id))) } else { v.reloadFromOrigin() }
    }

    static func dismantleUIView(_ v: WKWebView, coordinator: Coordinator) {
        v.stopLoading()
        v.configuration.userContentController.removeAllScriptMessageHandlers()
    }
}

/// The site's files: their names in a row, and the one that's picked.
private struct SiteCode: View {
    let site: Site
    @Binding var file: String?

    var body: some View {
        let names = SiteDesk.names(site.url).sorted { rank($0) < rank($1) }
        let shown = names.first { $0 == file } ?? names.first
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Space.s) {
                    ForEach(names, id: \.self) { n in
                        Button { file = n } label: {
                            Text(n).font(Theme.Typography.meta).lineLimit(1)
                                .foregroundStyle(n == shown ? Theme.Palette.text : Theme.Palette.textSecondary)
                                .padding(.horizontal, Theme.Space.l).frame(height: 36)
                                .background(n == shown ? Theme.Palette.surfaceStrong : .clear, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.press)
                    }
                }
                .padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.s)
            }
            if let shown { content(site.url.appendingPathComponent(shown)) }
            Spacer(minLength: 0)
        }
        .id(site.at)
    }

    private func rank(_ n: String) -> String {
        n == "index.html" ? "0" : n.contains("/") ? "2" + n : "1" + n
    }

    @ViewBuilder
    private func content(_ u: URL) -> some View {
        if let img = UIImage(contentsOfFile: u.path) {
            Image(uiImage: img).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                .padding(Theme.Space.l)
        } else if let t = try? String(contentsOf: u, encoding: .utf8) {
            ScrollView {
                Text(t.count > 60_000 ? String(t.prefix(60_000)) + "\n…" : t)
                    .font(.system(.footnote, design: .monospaced)).foregroundStyle(Theme.Palette.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Space.l)
            }
        }
    }
}
