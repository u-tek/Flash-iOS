/*
 * DrawingDesk.swift — where what a model drew in a reply becomes a picture. A finished drawing is
 * opened once in a web view nobody sees and kept as an image, so a long chat full of them stays
 * light; diagrams are laid out by the Mermaid that's in the app (Resources/mermaid.min.js).
 *
 * Nothing in one of these web views reaches the internet or the app: no scripts in a drawing, a
 * policy that allows no address, nowhere to go, nothing kept, and as the only way out a proxy
 * that isn't there. What gets into them has been read and cleaned before (SVGDrawing, SmallPage).
 */

import Network
import Observation
import SwiftUI
import UIKit
import WebKit
import HubKit

/// A web view that's closed off.
@MainActor
enum DrawnWeb {
    /// The app's own hands in it: what's shown can't see or change them.
    static let world = WKContentWorld.world(name: "drawn")

    private static let store: WKWebsiteDataStore = {
        let d = WKWebsiteDataStore.nonPersistent()
        d.proxyConfigurations = [ProxyConfiguration(socksv5Proxy: .hostPort(host: "127.0.0.1", port: 9))]
        return d
    }()

    /// `runs`: its own scripts do.
    static func view(runs: Bool, frame: CGRect = .zero) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        config.defaultWebpagePreferences.allowsContentJavaScript = runs
        config.allowsInlineMediaPlayback = true
        if runs { config.userContentController.addUserScript(WKUserScript(source: SmallPage.wall, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)) }
        let v = WKWebView(frame: frame, configuration: config)
        v.isOpaque = false
        v.backgroundColor = .clear
        v.scrollView.backgroundColor = .clear
        v.scrollView.isScrollEnabled = false
        v.scrollView.contentInsetAdjustmentBehavior = .never
        v.allowsLinkPreview = false
        return v
    }

    /// The page around a drawing: as wide as it's given, nothing else on it. `still`: while it's
    /// being written it would start moving again with every new line.
    static func page(_ svg: String, dark: Bool, still: Bool, ground: String = "transparent") -> String {
        SmallPage.document(svg, head: """
        <style>:root{color-scheme:\(dark ? "dark" : "light")}html,body{margin:0;height:100%;overflow:hidden;background:\(ground);color:\(hex(Theme.Palette.text, dark));font-family:-apple-system,system-ui,sans-serif}
        body>svg{display:block;width:100%!important;height:100%!important;max-width:none!important;max-height:none!important;margin:0!important}\(still ? "*{animation:none!important;transition:none!important}" : "")</style>
        """)
    }

    /// One of the app's colours for a page: "#F5F5F5". What can be seen through is as it looks on the page.
    static func hex(_ color: Color, _ dark: Bool) -> String {
        let look = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        func parts(_ c: Color) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(c).resolvedColor(with: look).getRed(&r, green: &g, blue: &b, alpha: &a)
            return (r, g, b, a)
        }
        let c = parts(color), p = parts(Theme.Palette.background)
        func byte(_ x: CGFloat, _ y: CGFloat) -> Int { Int((max(0, min(1, x * c.a + y * (1 - c.a))) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(c.r, p.r), byte(c.g, p.g), byte(c.b, p.b))
    }
}

/// Keeps a closed-off web view where it is, and knows when its page is there.
@MainActor
final class DrawnGuard: NSObject, WKNavigationDelegate {
    var arrived: () -> Void = {}
    /// iOS ended it.
    var died: () -> Void = {}
    /// The page that's waited for: one that was given up on ends too, after the next has begun.
    var only: WKNavigation?

    func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        SmallPage.mayOpen(a.request.url?.absoluteString) ? .allow : .cancel
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { ended(navigation) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { ended(navigation) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { ended(navigation) }
    private func ended(_ n: WKNavigation?) { if only == nil || n === only { arrived() } }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { died(); arrived() }
}

@MainActor
final class DrawingDesk {
    static let shared = DrawingDesk()

    /// Animations stop while a model on this phone, or a picture or song being made, needs it.
    static var isBusy: Bool { ModelActivity.shared.phase != nil || PhoneWork.isMaking }

    // MARK: reading

    /// A drawing that was read, and what it goes by here.
    @MainActor final class Drawn {
        let key: String
        let drawing: SVGDrawing?
        init(_ code: String) { key = TouchBook.key(code); drawing = SVGDrawing(code) }
    }
    private final class Page { let page: SmallPage?; init(_ code: String) { page = SmallPage(code) } }
    private final class Shot { let image: UIImage, width: CGFloat; init(_ i: UIImage, _ w: CGFloat) { image = i; width = w } }

    private let read: NSCache<NSString, Drawn> = { let c = NSCache<NSString, Drawn>(); c.countLimit = 60; return c }()
    private let pages: NSCache<NSString, Page> = { let c = NSCache<NSString, Page>(); c.countLimit = 30; return c }()
    private let shots: NSCache<NSString, Shot> = { let c = NSCache<NSString, Shot>(); c.totalCostLimit = 60 << 20; return c }()
    private var diagrams: [String: Drawn] = [:]

    /// A whole drawing, read once.
    func drawn(_ code: String) -> Drawn {
        if let d = read.object(forKey: code as NSString) { return d }
        let d = Drawn(code)
        read.setObject(d, forKey: code as NSString)
        return d
    }

    func page(_ code: String) -> SmallPage? {
        if let p = pages.object(forKey: code as NSString) { return p.page }
        let p = Page(code)
        pages.setObject(p, forKey: code as NSString)
        return p.page
    }

    // MARK: pictures

    /// The picture there is of it, however wide it was made for.
    func kept(_ d: Drawn, dark: Bool) -> UIImage? { shots.object(forKey: "\(d.key)|\(dark)" as NSString)?.image }

    private var work: Task<UIImage?, Never>?
    private var web: WKWebView?
    private var rest: Task<Void, Never>?
    private let keeper = DrawnGuard()

    /// Whether a picture of a page has nothing behind it, as it should. Tried with the first one.
    private var isClear: Bool?

    /// A picture of it, `width` wide, for where it stands on `ground`. One is made after the other.
    /// Nil when it can't be now (the app is in the background).
    func picture(_ d: Drawn, width: CGFloat, dark: Bool, on ground: Color) async -> UIImage? {
        guard let drawing = d.drawing, width > 1 else { return nil }
        let key = "\(d.key)|\(dark)" as NSString
        @MainActor func there() -> UIImage? { shots.object(forKey: key).flatMap { abs($0.width - width) < width * 0.15 ? $0.image : nil } }
        if let i = there() { return i }
        let before = work
        let next = Task { () -> UIImage? in
            _ = await before?.value
            if let i = there() { return i }
            guard let i = await self.take(drawing, CGSize(width: width, height: max(1, (width / drawing.aspect).rounded())), dark, ground) else { return nil }
            self.shots.setObject(Shot(i, width), forKey: key, cost: Int(i.size.width * i.scale * i.size.height * i.scale) * 4)
            return i
        }
        work = next
        return await next.value
    }

    /// The key window, while the app is in front: a page that isn't in one isn't drawn.
    private static var window: UIWindow? {
        guard UIApplication.shared.applicationState == .active else { return nil }
        return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow }
    }

    private func take(_ d: SVGDrawing, _ size: CGSize, _ dark: Bool, _ ground: Color) async -> UIImage? {
        guard let window = Self.window else { return nil }
        rest?.cancel()
        let v = web ?? DrawnWeb.view(runs: false)
        web = v
        place(v, in: window, size, dark)
        if isClear == nil {
            _ = await Self.within(4) { [keeper] in await Self.load(DrawnWeb.page("", dark: dark, still: true), in: v, keeper); return true }
            isClear = await Self.within(4) { try? await v.takeSnapshot(configuration: nil) }.map { Self.isClear($0) }
        }
        // with something behind it, it's the colour it stands on
        let html = DrawnWeb.page(d.code, dark: dark, still: false, ground: isClear == false ? DrawnWeb.hex(ground, dark) : "transparent")
        _ = await Self.within(6) { [keeper] in await Self.load(html, in: v, keeper); return true }
        // one that moves by itself often starts with nothing on it
        if d.moves { try? await Task.sleep(for: .seconds(1.2)) }
        let how = WKSnapshotConfiguration()
        how.rect = CGRect(origin: .zero, size: size)
        let shot = await Self.within(5) { try? await v.takeSnapshot(configuration: how) }
        letGo()
        return UIApplication.shared.applicationState == .active ? shot : nil
    }

    nonisolated private static func isClear(_ i: UIImage) -> Bool {
        guard let all = i.cgImage else { return true }
        var px = [UInt8](repeating: 0, count: 4)
        px.withUnsafeMutableBytes { b in
            let c = CGContext(data: b.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            c?.draw(all, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return px[3] < 128
    }

    private func place(_ v: WKWebView, in window: UIWindow, _ size: CGSize, _ dark: Bool) {
        v.frame = CGRect(origin: .zero, size: size)
        v.overrideUserInterfaceStyle = dark ? .dark : .light
        v.isUserInteractionEnabled = false
        v.accessibilityElementsHidden = true
        if v.window !== window { window.insertSubview(v, at: 0) }   // behind everything
    }

    private static func load(_ html: String, in v: WKWebView, _ keeper: DrawnGuard) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let once = FirstAnswer(c)
            keeper.arrived = { once.give(()) }
            v.navigationDelegate = keeper
            keeper.only = v.loadHTMLString(html, baseURL: URL(string: "about:blank"))
        }
    }

    /// The web views go when nothing was drawn for a while: they take memory a model needs.
    private func letGo() {
        rest?.cancel()
        rest = Task {
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled else { return }
            for v in [web, drawer] { v?.navigationDelegate = nil; v?.removeFromSuperview() }
            web = nil; drawer = nil; opening = nil
        }
    }

    private static func within<T>(_ seconds: Double, _ work: @escaping @MainActor () async -> T?) async -> T? {
        await withCheckedContinuation { (c: CheckedContinuation<T?, Never>) in
            let once = FirstAnswer(c)
            Task { @MainActor in once.give(await work()) }
            Task { @MainActor in try? await Task.sleep(for: .seconds(seconds)); once.give(nil) }
        }
    }

    // MARK: diagrams

    private var drawer: WKWebView?
    /// Mermaid is being read into it: several diagrams of one reply wait for the same.
    private var opening: Task<Void, Never>?
    private let drawerKeeper = DrawnGuard()

    func diagram(kept code: String, dark: Bool) -> Drawn? { diagrams["\(TouchBook.key(code))|\(dark)"] }

    /// A Mermaid diagram as a drawing. Nil: it can't be now. One without shapes: it's not a diagram.
    func diagram(_ code: String, dark: Bool) async -> Drawn? {
        if let d = diagram(kept: code, dark: dark) { return d }
        guard let window = Self.window else { return nil }
        rest?.cancel()
        if drawer == nil {
            let new = DrawnWeb.view(runs: true)
            drawer = new
            place(new, in: window, CGSize(width: 390, height: 600), dark)
            drawerKeeper.died = { [weak self] in self?.drawer = nil }
            opening = Task { [drawerKeeper] in
                _ = await Self.within(12) { await Self.load(SmallPage.document("<body></body>", head: Diagrams.library), in: new, drawerKeeper); return true }
            }
        }
        await opening?.value
        guard let v = drawer else { return nil }
        let got = await Self.within(10) {
            try? await v.callAsyncJavaScript(Diagrams.draw, arguments: ["codes": [code, InReply.mended(diagram: code)], "look": Diagrams.look(dark: dark)], in: nil, contentWorld: .page) as? String
        }
        // one that never answers would keep the next ones waiting
        if got == nil, drawer === v { v.navigationDelegate = nil; v.removeFromSuperview(); drawer = nil }
        letGo()
        guard let svg = got else { return nil }
        let d = Drawn(SVGDrawing.titled(svg, InReply.diagramTitle(code)))
        if diagrams.count > 40 { diagrams = [:] }
        diagrams["\(TouchBook.key(code))|\(dark)"] = d
        return d
    }

    // MARK: small pages

    /// How high each turned out, so a chat that's opened again stands still.
    var heights: [String: CGFloat] = [:]
}

/// Mermaid, as it's in the app.
@MainActor
enum Diagrams {
    static var library: String {
        guard let u = Bundle.main.url(forResource: "mermaid.min", withExtension: "js"), let js = try? String(contentsOf: u, encoding: .utf8) else { return "" }
        return "<script>" + js.replacingOccurrences(of: "</script", with: "<\\/script") + "</script>"
    }

    /// Tries what was written, then the same with its commonest mistakes mended. "" when neither works.
    static let draw = #"""
    const v = { darkMode: look.dark, background: look.page, primaryColor: look.box, mainBkg: look.box, secondaryColor: look.box, tertiaryColor: look.box, primaryTextColor: look.ink, secondaryTextColor: look.ink, tertiaryTextColor: look.ink,
      primaryBorderColor: look.edge, secondaryBorderColor: look.edge, tertiaryBorderColor: look.edge, nodeBorder: look.edge, clusterBkg: 'transparent', clusterBorder: look.edge, lineColor: look.line, textColor: look.ink, titleColor: look.ink,
      edgeLabelBackground: look.page, noteBkgColor: look.box, noteTextColor: look.ink, noteBorderColor: look.edge, actorBkg: look.box, actorBorder: look.edge, actorTextColor: look.ink, signalColor: look.ink, signalTextColor: look.ink, labelTextColor: look.ink,
      fontFamily: '-apple-system, system-ui, sans-serif', fontSize: '15px', pieStrokeColor: look.page, pieOuterStrokeColor: 'transparent', pieTitleTextColor: look.ink, pieSectionTextColor: look.page, pieLegendTextColor: look.ink, pieOpacity: '1',
      xyChart: { plotColorPalette: look.set.join(','), titleColor: look.ink, xAxisLabelColor: look.ink, yAxisLabelColor: look.ink } };
    look.set.forEach((x, i) => { v['pie' + (i + 1)] = x; });
    for (let i = 0; i < 12; i++) { v['cScale' + i] = look.set[i % look.set.length]; v['cScaleLabel' + i] = look.page; v['cScaleInv' + i] = look.edge; v['git' + i] = look.set[i % look.set.length]; v['gitBranchLabel' + i] = look.page; }
    mermaid.initialize({ startOnLoad: false, securityLevel: 'strict', htmlLabels: false, flowchart: { htmlLabels: false }, theme: 'base', themeVariables: v });
    for (const c of codes) {
      const id = 'm' + Math.random().toString(36).slice(2);
      try { return (await mermaid.render(id, c)).svg; } catch (e) { for (const x of [id, 'd' + id]) document.getElementById(x)?.remove(); }
    }
    return '';
    """#

    /// The app's colours.
    static func look(dark: Bool) -> [String: Any] {
        func c(_ x: Color) -> String { DrawnWeb.hex(x, dark) }
        return ["dark": dark, "page": c(Theme.Palette.background), "ink": c(Theme.Palette.text), "line": c(Theme.Palette.textTertiary), "box": c(Theme.Palette.surfaceStrong), "edge": c(Theme.Palette.bar), "set": Theme.Palette.series.map(c)]
    }

    private static var last: (code: String, page: String)?
    /// The page for the large view, made once: it's two megabytes, and asked for each time the view is laid out.
    static func kept(_ code: String, _ make: () -> String) -> String {
        if let l = last, l.code == code { return l.page }
        let p = make()
        last = (code, p)
        return p
    }

    /// A page of its own with the diagram on it, for the large view.
    static func page(_ code: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [look(dark: false), look(dark: true)])).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        let codes = "[\(PyJSON.string(code)), \(PyJSON.string(InReply.mended(diagram: code)))]".replacingOccurrences(of: "</", with: "<\\/")
        return """
        \(library)<script>addEventListener('load', async () => {
          const looks = \(data), look = looks[matchMedia('(prefers-color-scheme: dark)').matches ? 1 : 0], codes = \(codes);
          const svg = await (async () => { \(draw) })();
          const at = document.getElementById('diagram');
          if (svg) at.innerHTML = svg; else at.textContent = codes[0];
        });</script>
        """
    }
}

/// Answers once: whatever comes first.
@MainActor
private final class FirstAnswer<T> {
    private var c: CheckedContinuation<T, Never>?
    init(_ c: CheckedContinuation<T, Never>) { self.c = c }
    func give(_ v: T) { c?.resume(returning: v); c = nil }
}
