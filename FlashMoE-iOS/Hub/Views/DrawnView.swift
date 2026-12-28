/*
 * DrawnView.swift — what a model draws right in its reply, shown there instead of the code: a
 * drawing (SVG), a diagram (Mermaid), a small thing to play with (HTML). Which block is what,
 * and what may be shown, is in HubKit's InReply; the pictures come from DrawingDesk. Graphs are
 * in GraphView.swift.
 *
 * A drawing stands in the text from the moment its size is known and grows while it's written.
 * A tap opens it large, holding it brings up the menu.
 */

import CoreTransferable
import Observation
import SwiftUI
import UniformTypeIdentifiers
import WebKit
import HubKit

extension EnvironmentValues {
    /// What was asked for, over the reply that answers it.
    @Entry var askedFor: String? = nil
}

/// One block of a reply that is shown instead of its code.
struct DrawnBlock: View {
    let language: String
    let code: String
    let closed: Bool
    let onPreview: ((String, String) -> Void)?
    @Environment(\.isAfterDark) private var isAfterDark   // words only: it stays code

    var body: some View {
        switch isAfterDark ? nil : InReply.form(language, code) {
        case .drawing: DrawingBlock(code: code, closed: closed, onPreview: onPreview)
        case .diagram: DiagramBlock(code: code, closed: closed, onPreview: onPreview)
        case .page: PieceBlock(code: code, closed: closed, onPreview: onPreview)
        default:
            if isAfterDark { CodeBlockView(language: language, code: code, closed: closed, onPreview: nil) }
            else if closed, let g = GraphFigure(code) { GraphBlock(figure: g, code: code) }
            else if closed, let card = TouchCard(code) { TouchCardView(card: card, code: code) }
            else if closed { CodeBlockView(language: language, code: code, closed: true, onPreview: nil) }
            else { DrawnBlock.status("Drawing a graph") }
        }
    }

    static func status(_ words: String) -> some View { StatusLine(text: words, color: Theme.Glows.writing.a) }
}

/// In place of what isn't shown.
private struct NotShown: View {
    var body: some View { Text(InReply.refusal).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
}

// MARK: - A drawing

private struct DrawingBlock: View {
    let code: String
    let closed: Bool
    let onPreview: ((String, String) -> Void)?
    @Environment(\.askedFor) private var asked
    @State private var pace = DrawingPace()
    @State private var showsCode = false

    var body: some View {
        let whole = closed ? DrawingDesk.shared.drawn(code) : nil
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if let d = whole?.drawing ?? (closed ? nil : pace.drawing), !closed || d.shapes > 0 {
                if InReply.mayShow(d, asked: asked) {
                    DrawnPicture(drawing: d, whole: whole, title: d.title ?? "Drawing", showsCode: $showsCode) { onPreview?("svg", d.code) }
                    if showsCode || (closed && InReply.wantsCode(asked)) { CodeBlockView(language: "svg", code: code, closed: closed, onPreview: nil) }
                } else { NotShown() }
            } else if closed {
                CodeBlockView(language: "svg", code: code, closed: true, onPreview: nil)   // broken, or nothing on it
            } else { DrawnBlock.status("Drawing") }
        }
        .onChange(of: code, initial: true) { if !closed { pace.take(code) } }
    }
}

/// Reads a drawing that's being written, now and then: often enough to see it grow, seldom enough
/// that the text beside it keeps flowing.
@MainActor @Observable
private final class DrawingPace {
    private(set) var drawing: SVGDrawing?
    @ObservationIgnored private var latest = ""
    @ObservationIgnored private var work: Task<Void, Never>?

    func take(_ code: String) {
        latest = code
        guard work == nil else { return }
        work = Task {
            var last: String?
            while last != latest {
                let now = latest
                last = now
                let d = await Task.detached(priority: .utility) { SVGDrawing(now) }.value
                if let d, d != drawing { drawing = d }
                try? await Task.sleep(for: .milliseconds(500))
            }
            work = nil
        }
    }
}

/// The picture itself, at the width of the text. Its place is as high as it will be from the start.
private struct DrawnPicture: View {
    let drawing: SVGDrawing
    /// nil while it's being written
    let whole: DrawingDesk.Drawn?
    let title: String
    /// no larger than it was made (a diagram's words are as large as the text's then)
    var natural = false
    @Binding var showsCode: Bool
    let onTap: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var width: CGFloat = 0
    @State private var made: UIImage?
    @State private var isSeen = false
    /// it's shown live until there's a picture of it
    @State private var isLive = false

    private var dark: Bool { scheme == .dark }
    /// What has to be behind it on this page, so it can be seen.
    private var needsPlate: Bool { !natural && (drawing.ground == .light && dark || drawing.ground == .dark && !dark) }
    private var ground: Color { needsPlate ? Theme.Palette.text : Theme.Palette.background }
    private var plays: Bool { drawing.moves && whole != nil && isSeen && !isStill && !DrawingDesk.isBusy }

    var body: some View {
        let inset = needsPlate ? Theme.Space.l : 0
        Color.clear
            // very tall ones are shown whole, but not over several screens
            .aspectRatio(max(drawing.aspect, 0.72), contentMode: .fit)
            .overlay { picture.padding(inset) }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .background(needsPlate ? Theme.Palette.text : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .onTapGesture { if whole != nil { onTap() } }
            .contextMenu { if whole != nil { DrawnMenu(title: title, picture: { await shared() }, showsCode: $showsCode) } }
            .frame(maxWidth: natural ? CGFloat(drawing.width) * 1.15 : .infinity)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onScrollVisibilityChange(threshold: 0.2) { isSeen = $0 }
            .task(id: wanted) { await make(inset) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityAddTraits([.isImage, .isButton])
            .accessibilityAction { if whole != nil { onTap() } }
    }

    @ViewBuilder
    private var picture: some View {
        let image = made ?? whole.flatMap { DrawingDesk.shared.kept($0, dark: dark) }
        ZStack {
            if whole == nil || plays || (isLive && image == nil) {
                LiveDrawing(code: drawing.code, dark: dark, still: !plays)
            } else if let image {
                Image(uiImage: image).resizable().scaledToFit()
            }
            if whole == nil, drawing.shapes == 0 { DrawnBlock.status("Drawing") }
        }
    }

    private var wanted: String { "\(whole?.key ?? "")|\(Int(width))|\(dark)|\(isSeen)" }

    private func make(_ inset: CGFloat) async {
        guard let whole, width > 0 else { if whole == nil { isLive = true }; return }
        // as wide as it stands there: a tall one is narrower than the text
        let box = width - inset * 2, high = width / max(drawing.aspect, 0.72) - inset * 2
        let image = await DrawingDesk.shared.picture(whole, width: min(box, high * drawing.aspect), dark: dark, on: ground)
        guard !Task.isCancelled else { return }
        // only what's on the screen holds on to its picture; the others are kept while there's room
        made = isSeen ? image : nil
        isLive = image == nil
    }

    /// The picture on the colour it's seen on, for Photos and for sharing.
    private func shared() async -> UIImage? {
        // a very tall one would take more memory than there is
        guard let whole, let i = await DrawingDesk.shared.picture(whole, width: min(max(width, 360), CGFloat(2400 * drawing.aspect)), dark: dark, on: ground) else { return nil }
        let look = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        let under = UIColor(ground).resolvedColor(with: look)
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(i.scale, 3)
        format.opaque = true
        return UIGraphicsImageRenderer(size: i.size, format: format).image { c in
            under.setFill()
            c.fill(CGRect(origin: .zero, size: i.size))
            i.draw(in: CGRect(origin: .zero, size: i.size))
        }
    }
}

/// The drawing itself in a web view that runs nothing of it: while it's written, and while it moves.
private struct LiveDrawing: UIViewRepresentable {
    let code: String
    let dark: Bool
    let still: Bool

    func makeCoordinator() -> Keeper { Keeper() }

    func makeUIView(context: Context) -> WKWebView {
        let v = DrawnWeb.view(runs: false)
        v.isUserInteractionEnabled = false
        v.accessibilityElementsHidden = true
        v.navigationDelegate = context.coordinator.guardian
        context.coordinator.show(self, in: v)
        return v
    }

    func updateUIView(_ v: WKWebView, context: Context) { context.coordinator.show(self, in: v) }

    static func dismantleUIView(_ v: WKWebView, coordinator: Keeper) { v.stopLoading(); v.navigationDelegate = nil }

    @MainActor final class Keeper {
        let guardian = DrawnGuard()
        private var page: String?
        private var shown = "", wanted = ""
        private var isThere = false

        func show(_ d: LiveDrawing, in v: WKWebView) {
            let look = "\(d.dark)\(d.still)"
            guard page == look else {
                (page, shown, wanted, isThere) = (look, d.code, d.code, false)
                v.overrideUserInterfaceStyle = d.dark ? .dark : .light
                guardian.arrived = { [weak self, weak v] in
                    guard let self, let v else { return }
                    self.isThere = true
                    self.put(in: v)
                }
                v.loadHTMLString(DrawnWeb.page(d.code, dark: d.dark, still: d.still), baseURL: URL(string: "about:blank"))
                return
            }
            wanted = d.code
            put(in: v)
        }

        private func put(in v: WKWebView) {
            guard isThere, wanted != shown else { return }
            shown = wanted
            v.evaluateJavaScript("document.body.innerHTML = " + PyJSON.string(wanted), in: nil, in: DrawnWeb.world) { _ in }
        }
    }
}

// MARK: - A diagram

private struct DiagramBlock: View {
    let code: String
    let closed: Bool
    let onPreview: ((String, String) -> Void)?
    @Environment(\.colorScheme) private var scheme
    @State private var made: DrawingDesk.Drawn?
    @State private var showsCode = false

    var body: some View {
        let dark = scheme == .dark
        let there = closed ? DrawingDesk.shared.diagram(kept: code, dark: dark) ?? made : nil
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if let d = there?.drawing, d.shapes > 0 {
                DrawnPicture(drawing: d, whole: there, title: d.title ?? "Diagram", natural: true, showsCode: $showsCode) { onPreview?("mermaid", code) }
                if showsCode { CodeBlockView(language: "mermaid", code: code, closed: true, onPreview: nil) }
            } else if there != nil {
                CodeBlockView(language: "mermaid", code: code, closed: true, onPreview: nil)   // nothing to draw in it
            } else { DrawnBlock.status("Drawing a diagram") }
        }
        .task(id: "\(closed)\(dark)\(code.utf8.count)") {
            guard closed else { return }
            // in the background it can't be drawn: again when the app is back
            var tries = 0
            while !Task.isCancelled {
                if let d = await DrawingDesk.shared.diagram(code, dark: dark) { made = d; return }
                if UIApplication.shared.applicationState == .active { tries += 1 }
                if tries == 3 { made = DrawingDesk.Drawn(""); return }   // it can't be done: its code
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}

// MARK: - A small thing to play with

private struct PieceBlock: View {
    let code: String
    let closed: Bool
    let onPreview: ((String, String) -> Void)?
    @Environment(\.askedFor) private var asked
    @State private var showsCode = false

    var body: some View {
        if closed, !InReply.wantsCode(asked), let page = DrawingDesk.shared.page(code) {
            if InReply.mayShow(page, asked: asked) {
                PieceView(page: page, showsCode: $showsCode) { onPreview?("html", code) }
                if showsCode { CodeBlockView(language: "html", code: code, closed: true, onPreview: nil) }
            } else { NotShown() }
        } else if !closed, !InReply.wantsCode(asked), code.utf8.count < 8000, !SmallPage.needsOutside(String(code.prefix(1500))) {
            DrawnBlock.status("Making something to touch")
        } else {
            CodeBlockView(language: "html", code: code, closed: closed, onPreview: onPreview)
        }
    }
}

private struct PieceView: View {
    let page: SmallPage
    @Binding var showsCode: Bool
    let onOpen: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var keeper = PieceKeeper()
    @State private var height: CGFloat
    @State private var isSeen = true
    private let key: String

    init(page: SmallPage, showsCode: Binding<Bool>, onOpen: @escaping () -> Void) {
        self.page = page
        _showsCode = showsCode
        self.onOpen = onOpen
        key = TouchBook.key(page.code)
        _height = State(initialValue: DrawingDesk.shared.heights[key] ?? (page.fills ? 420 : 220))
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            PieceWeb(page: page, dark: scheme == .dark, rests: DrawingDesk.isBusy || !isSeen, keeper: keeper) { h in
                guard !page.fills else { return }
                height = min(560, max(60, h))
                DrawingDesk.shared.heights[key] = height
            }
            .frame(height: height)
            .background(page.look == .light ? Color.white : .clear)
            .clipShape(RoundedRectangle(cornerRadius: page.look == .bare ? 0 : Theme.Radius.control, style: .continuous))
            .onScrollVisibilityChange(threshold: 0.05) { isSeen = $0 }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(page.title ?? "Page")
            HStack(spacing: 0) {
                ActionIcon(symbol: "arrow.up.left.and.arrow.down.right", label: "Open", action: onOpen)
                Menu { DrawnMenu(title: page.title ?? "Page", picture: { [keeper] in await keeper.picture() }, showsCode: $showsCode) } label: { ActionIcon.icon("ellipsis") }
                    .accessibilityLabel("More")
            }
        }
    }
}

/// The page's web view, for a picture of it.
@MainActor
private final class PieceKeeper {
    weak var web: WKWebView?
    func picture() async -> UIImage? { try? await web?.takeSnapshot(configuration: nil) }
}

private struct PieceWeb: UIViewRepresentable {
    let page: SmallPage
    let dark: Bool
    /// its animations stop
    let rests: Bool
    let keeper: PieceKeeper
    let onHeight: (CGFloat) -> Void

    func makeCoordinator() -> Hands { Hands() }

    func makeUIView(context: Context) -> WKWebView {
        let v = DrawnWeb.view(runs: true), c = context.coordinator
        let ucc = v.configuration.userContentController
        ucc.add(c, contentWorld: DrawnWeb.world, name: "height")
        ucc.addUserScript(WKUserScript(source: Self.measure, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: DrawnWeb.world))
        v.navigationDelegate = c.guardian
        keeper.web = v
        c.onHeight = onHeight
        load(v, c)
        return v
    }

    func updateUIView(_ v: WKWebView, context: Context) {
        let c = context.coordinator
        c.onHeight = onHeight
        if c.dark != dark, page.look != .own { load(v, c) }
        c.rest(rests, in: v)
    }

    private func load(_ v: WKWebView, _ c: Hands) {
        c.dark = dark
        let night = dark && page.look == .bare
        v.overrideUserInterfaceStyle = night ? .dark : .light
        // made while a model is still writing: it waits from the start
        c.guardian.arrived = { [weak v, weak c] in if let v, let c, c.rests { c.tell(v) } }
        c.guardian.died = { [weak v, page] in v?.loadHTMLString(Self.document(page, night), baseURL: URL(string: "about:blank")) }
        v.loadHTMLString(Self.document(page, night), baseURL: URL(string: "about:blank"))
    }

    private static func document(_ page: SmallPage, _ dark: Bool) -> String {
        SmallPage.document(page.code, head: """
        <style>:root{color-scheme:\(dark ? "dark" : "light")}body{margin:\(page.look == .bare ? "0" : "14px");color:\(DrawnWeb.hex(Theme.Palette.text, dark));font:16px -apple-system,system-ui,sans-serif;-webkit-text-size-adjust:100%}
        button,input,select,textarea{font:inherit}</style>
        """)
    }

    static func dismantleUIView(_ v: WKWebView, coordinator: Hands) {
        v.stopLoading()
        v.navigationDelegate = nil
        v.configuration.userContentController.removeAllScriptMessageHandlers()
    }

    /// How high its content is, whenever that changes.
    private static let measure = """
    (() => {
      let last = 0, least = 0;
      const look = () => {
        const b = document.body; if (!b) return;
        let h = b.getBoundingClientRect().bottom + (parseFloat(getComputedStyle(b).marginBottom) || 0);
        for (const c of b.children) h = Math.max(h, c.getBoundingClientRect().bottom);
        // what stands out of the page's own height; never less again, or it would go back and forth
        const all = document.documentElement.scrollHeight;
        if (all > innerHeight + 1) least = all;
        h = Math.max(least, Math.ceil(h + scrollY));
        if (Math.abs(h - last) > 1) { last = h; webkit.messageHandlers.height.postMessage(h); }
      };
      const o = new ResizeObserver(look);
      o.observe(document.documentElement); if (document.body) { o.observe(document.body); for (const c of document.body.children) o.observe(c); }
      addEventListener('resize', look);
      look(); setTimeout(look, 400);
    })();
    """

    @MainActor final class Hands: NSObject, WKScriptMessageHandler {
        let guardian = DrawnGuard()
        var onHeight: (CGFloat) -> Void = { _ in }
        var dark = false
        private(set) var rests = false

        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let h = (message.body as? NSNumber)?.doubleValue, h.isFinite, h > 0 else { return }
            message.webView?.scrollView.isScrollEnabled = h > 560
            onHeight(h)
        }

        func rest(_ on: Bool, in v: WKWebView) {
            guard on != rests else { return }
            rests = on
            tell(v)
        }

        func tell(_ v: WKWebView) { v.evaluateJavaScript("window.__rest && window.__rest(\(rests))", in: nil, in: .page) { _ in } }
    }
}

// MARK: - The menu

/// What can be done with something a model made to look at.
struct DrawnMenu: View {
    let title: String
    let picture: @MainActor @Sendable () async -> UIImage?
    @Binding var showsCode: Bool

    var body: some View {
        Button("Copy", systemImage: "doc.on.doc") { Task { if let i = await picture() { UIPasteboard.general.image = i } } }
        Button("Save to Photos", systemImage: "square.and.arrow.down") { Task { if let i = await picture() { UIImageWriteToSavedPhotosAlbum(i, nil, nil, nil) } } }
        ShareLink(item: DrawnExport(picture: picture), preview: SharePreview(title)) { Label("Share", systemImage: "square.and.arrow.up") }
        Button(showsCode ? "Hide code" : "Show code", systemImage: "chevron.left.forwardslash.chevron.right") { showsCode.toggle() }
    }
}

/// The picture as a file, made when it's shared.
struct DrawnExport: Transferable {
    let picture: @MainActor @Sendable () async -> UIImage?

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { (e: DrawnExport) in
            guard let d = await e.picture()?.pngData() else { throw ProviderError("There’s no picture of it") }
            return d
        }
        .suggestedFileName("Drawing.png")
    }
}
