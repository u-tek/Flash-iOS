/*
 * BrowserView.swift — the browser: the page, and one bar under it with the address and a
 * question about the page. With no page open, or with the cursor in the address, the start
 * page is there: the sites you open most and what you read today.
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
    @State private var marked: TextSelection?
    @State private var asking = false
    @FocusState private var editing: Bool

    private var hasPage: Bool { browser.url != nil || browser.isLoading }
    /// What was typed, not the address that was there.
    private var typed: String { address == browser.url?.absoluteString ? "" : address.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if hasPage { WebViewHost(webView: browser.webView) }
                if !hasPage || editing {
                    BrowserStart(typed: typed) { go($0) }
                        .transition(.opacity)
                }
            }
            .animation(Theme.Motion.quick, value: editing)
            .animation(Theme.Motion.pane, value: hasPage)
            if let doing = browser.agentActivity {
                StatusLine(text: doing, color: Theme.Palette.working)
                    .padding(.horizontal, Theme.Space.page).padding(.top, Theme.Space.s)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            bar
        }
        .screenBackground()
        .animation(Theme.Motion.pane, value: browser.agentActivity)
        .onAppear { settle() }
        .onChange(of: browser.url) { if !editing { settle() } }
        .onChange(of: editing) { _, on in
            guard on else { settle(); return }
            address = browser.url?.absoluteString ?? ""
            if !address.isEmpty { marked = TextSelection(range: address.startIndex..<address.endIndex) }
        }
    }

    /// Only the site's name while it isn't being edited.
    private func settle() {
        marked = nil
        address = browser.url.map(Visits.host) ?? ""
    }

    private func go(_ to: String) {
        editing = false
        browser.open(to)
    }

    // MARK: the bar

    private var bar: some View {
        HStack(spacing: Theme.Space.xxs) {
            if browser.canGoBack, !editing {
                button("chevron.left", "Back") { browser.webView.goBack() }
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            TextField("Search or address", text: $address, selection: $marked)
                .font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                .multilineTextAlignment(editing || !hasPage ? .leading : .center)
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($editing)
                .submitLabel(.go)
                .onSubmit { go(address) }
                .padding(.leading, Theme.Space.l)
                .frame(maxWidth: .infinity, minHeight: Theme.Size.iconButton)
            if editing {
                if !address.isEmpty { button("xmark", "Clear") { marked = nil; address = "" } }
            } else if browser.isLoading {
                button("xmark", "Stop") { browser.webView.stopLoading() }
            } else if let u = browser.url {
                button("arrow.clockwise", "Reload") { browser.webView.reload() }
                ShareLink(item: u) { icon("square.and.arrow.up") }.buttonStyle(.press).accessibilityLabel("Share")
                Button { Task { await askAboutPage() } } label: {
                    Text("Ask").font(Theme.Typography.heading).foregroundStyle(Theme.Palette.onProminent)
                        .opacity(asking ? 0 : 1)
                        .overlay { if asking { ProgressView().tint(Theme.Palette.onProminent) } }
                        .padding(.horizontal, Theme.Space.l).frame(height: Theme.Size.iconButton)
                        .background(Theme.Palette.prominent, in: Pill())
                }
                .buttonStyle(.press)
                .disabled(asking)
                .accessibilityLabel("Ask about this page")
            }
        }
        .padding(5)
        .overlay(alignment: .bottom) {
            if browser.isLoading {
                GeometryReader { g in
                    Pill().fill(Theme.Palette.text).frame(width: max(0, (g.size.width - 44) * browser.progress), height: 2)
                        .animation(Theme.Motion.pane, value: browser.progress)
                        .frame(maxHeight: .infinity, alignment: .bottom).padding(.horizontal, 22)
                }
                .allowsHitTesting(false).accessibilityHidden(true).transition(.opacity)
            }
        }
        .askGlass()
        .padding(.horizontal, Theme.Space.askBox).padding(.vertical, Theme.Space.s)
        .readableOffFold(margin: Theme.Space.askBox)
        .animation(Theme.Motion.quick, value: browser.canGoBack)
        .animation(Theme.Motion.quick, value: editing)
        .animation(Theme.Motion.quick, value: browser.isLoading)
    }

    private func button(_ symbol: String, _ name: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { icon(symbol) }.buttonStyle(.press).accessibilityLabel(name)
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(Theme.Palette.text)
            .frame(width: Theme.Size.iconButton - 4, height: Theme.Size.iconButton).contentShape(Rectangle())
    }

    private func askAboutPage() async {
        asking = true
        defer { asking = false }
        guard let snap = try? await browser.snapshot(maxText: 60_000) else { return }
        let content = "Title: \(snap.title)\nURL: \(snap.url)\n\n\(snap.text)"
        let att = AttachmentStore.save(Data(content.utf8), mimeType: "text/plain", displayName: snap.title.isEmpty ? "Web page" : snap.title)
        onAsk("Summarize this page.", att)
    }
}

// MARK: - the start page

struct BrowserStart: View {
    let typed: String
    let open: (String) -> Void
    @State private var visits = Visits.shared

    var body: some View {
        ScrollView {
            TwoSides(AnyLayout(VStackLayout(spacing: Theme.Space.xxl)), open: true, at: .top) { _ in
                if typed.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Space.m), count: 4), spacing: Theme.Space.xl) {
                        ForEach(visits.places) { p in
                            Button { open(p.url.absoluteString) } label: { place(p) }.buttonStyle(.press)
                        }
                    }
                } else {
                    VStack(spacing: 0) { ForEach(visits.find(typed)) { row($0, says: $0.host) } }
                }
            } second: { _ in
                if typed.isEmpty { history }
            }
            .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.xl)
            .animation(Theme.Motion.quick, value: typed)
        }
        .scrollDismissesKeyboard(.interactively)
        .softTop()
        .screenBackground()
    }

    private var history: some View {
        let today = visits.all.filter { Calendar.current.isDateInToday($0.at) }
        let before = visits.all.dropFirst(today.count).prefix(20)
        return VStack(alignment: .leading, spacing: 0) {
            if !today.isEmpty { section("Today", today) }
            if !before.isEmpty { section("Earlier", Array(before)) }
            if !visits.all.isEmpty {
                Button("Clear history") { withAnimation(Theme.Motion.pane) { visits.clear() } }
                    .buttonStyle(.pillQuiet).padding(.top, Theme.Space.xl)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func place(_ p: Visits.Place) -> some View {
        VStack(spacing: Theme.Space.s) {
            SiteMark(host: p.host, ink: p.ink, side: 60)
            Text(SourceChip.name(p.host)).font(Theme.Typography.tiny).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SourceChip.name(p.host))
    }

    @ViewBuilder private func section(_ title: String, _ all: [Visits.Visit]) -> some View {
        Heading(title: title).padding(.top, Theme.Space.l).padding(.bottom, Theme.Space.xs)
        ForEach(all) { v in row(v, says: "\(v.host), \(v.at.formatted(date: title == "Today" ? .omitted : .abbreviated, time: title == "Today" ? .shortened : .omitted))") }
    }

    private func row(_ v: Visits.Visit, says: String) -> some View {
        HStack(spacing: 0) {
            Button { open(v.url.absoluteString) } label: {
                HStack(spacing: Theme.Space.l) {
                    SiteMark(host: v.host, ink: v.ink, side: Theme.Size.tile)
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        Text(v.title).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).lineLimit(1)
                        Text(says).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, Theme.Space.s)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .contextMenu { choices(v) }
            MoreMenu(of: v.title) { choices(v) }
        }
    }

    @ViewBuilder private func choices(_ v: Visits.Visit) -> some View {
        ShareLink(item: v.url) { Label("Share", systemImage: "square.and.arrow.up") }
        Button("Remove", systemImage: "trash", role: .destructive) { withAnimation(Theme.Motion.pane) { visits.forget(v) } }
    }
}

/// A site's first letter on its own colour. Not its icon: fetching that would tell someone
/// else where you've been.
struct SiteMark: View {
    let host: String
    var ink: Int?
    let side: CGFloat

    var body: some View {
        let r = Double((ink ?? 0) >> 16 & 255) / 255, g = Double((ink ?? 0) >> 8 & 255) / 255, b = Double((ink ?? 0) & 255) / 255
        let isLight = 0.299 * r + 0.587 * g + 0.114 * b > 0.62
        let shape = RoundedRectangle(cornerRadius: side * 0.3, style: .continuous)
        Text(SourceChip.name(host).prefix(1).uppercased())
            .font(.system(size: side * 0.4, weight: .semibold))
            .foregroundStyle(ink == nil ? Theme.Palette.text : isLight ? .black : .white)
            .frame(width: side, height: side)
            .background(ink == nil ? Theme.Palette.surfaceStrong : Color(red: r, green: g, blue: b), in: shape)
            .overlay { shape.strokeBorder(Theme.Palette.hairline, lineWidth: 1) }
            .accessibilityHidden(true)
    }
}
