/*
 * ProfilePages.swift — the pages, buttons and tools that were made for a profile, at work.
 *
 * A page is one HTML file, shown with the app's own type, colours and controls already in it
 * (`base`), so it looks like the rest and follows the profile and dark mode. It can't reach
 * anything by itself: no connection, no other pages. What it may use of the app goes through
 * `hub`, and the first time each thing is used you're asked.
 */

import SwiftUI
import UIKit
import WebKit
import HubKit

// MARK: - how a page looks

enum ProfilePageStyle {
    /// The whole document: the page as it was written, with the app's look and its rules in front.
    @MainActor static func whole(_ html: String, card: Bool, online: Bool) -> String {
        let head = """
        <meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval'; style-src 'unsafe-inline'; img-src data: blob:\(online ? " https:" : ""); media-src data: blob:; font-src data:; form-action 'none'; frame-src 'none'; connect-src 'none'">
        <style>\(vars())\(base)</style>\(card ? "<script>document.documentElement.classList.add('card')</script>" : "")
        """
        // right after <head>, so what the page says itself comes later and wins
        if let h = html.range(of: "<head>", options: .caseInsensitive) { return String(html[..<h.upperBound]) + head + html[h.upperBound...] }
        if let b = html.range(of: "<html", options: .caseInsensitive), let e = html.range(of: ">", range: b.upperBound..<html.endIndex) { return String(html[..<e.upperBound]) + "<head>\(head)</head>" + html[e.upperBound...] }
        return "<!doctype html><html><head>\(head)</head><body>\(html)</body></html>"
    }

    /// The colours, type and measures that are on now.
    @MainActor static func vars() -> String {
        let p = Theme.Palette.self
        let named: [(String, Color)] = [("bg", p.background), ("card", p.card), ("text", p.text), ("quiet", p.textSecondary), ("accent", p.prominent), ("on-accent", p.onProminent),
                                        ("line", p.hairline), ("fill", p.surface), ("good", p.good), ("warn", p.fitWarn), ("danger", p.danger)]
        func block(_ dark: Bool) -> String { named.map { "--\($0.0):\(css($0.1, dark))" }.joined(separator: ";") }
        let font: String
        switch Skin.shared.profile?.look.font {
        case "serif": font = "ui-serif,Georgia,serif"
        case let f?: font = "\"\(f.filter { $0 != "\"" })\",-apple-system,sans-serif"
        case nil:
            switch Appearance.shared.font {
            case .rounded: font = "ui-rounded,-apple-system,sans-serif"
            case .mono: font = "ui-monospace,Menlo,monospace"
            default: font = "-apple-system,sans-serif"
            }
        }
        return ":root{\(block(false));--radius:\(Int(Theme.Radius.tile))px;--control:\(Int(24 * Skin.shared.corners))px;--gap:\(Int(Theme.Space.l))px;--page:\(Int(Theme.Space.page))px;--font:\(font);color-scheme:light dark}@media(prefers-color-scheme:dark){:root{\(block(true))}}"
    }

    private static func css(_ c: Color, _ dark: Bool) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light)).getRed(&r, green: &g, blue: &b, alpha: &a)
        func n(_ x: CGFloat) -> Int { Int((min(1, max(0, x)) * 255).rounded()) }
        return "rgba(\(n(r)),\(n(g)),\(n(b)),\((a * 1000).rounded() / 1000))"
    }

    private static let base = """
    *{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
    html{-webkit-text-size-adjust:100%;background:transparent}
    body{margin:0;padding:8px var(--page) 48px;font:17px/1.45 var(--font);color:var(--text);background:transparent;overflow-wrap:break-word}
    h1{font-size:30px;line-height:1.15;font-weight:600;letter-spacing:-.02em;margin:4px 0 var(--gap)}
    h2{font-size:21px;line-height:1.25;font-weight:600;margin:calc(var(--gap)*1.6) 0 calc(var(--gap)*.6)} h3{font-size:17px;font-weight:600;margin:var(--gap) 0 6px}
    p{margin:0 0 var(--gap)} small,.quiet{color:var(--quiet);font-size:14px} a{color:inherit}
    section,.card-box{background:var(--card);border-radius:var(--radius);padding:var(--gap);margin:0 0 var(--gap)}
    section>:first-child{margin-top:0} section>:last-child{margin-bottom:0}
    button,input[type=submit]{font:inherit;font-weight:600;border:0;border-radius:var(--control);min-height:44px;padding:10px 18px;background:var(--accent);color:var(--on-accent);touch-action:manipulation}
    button:active{opacity:.7} button.quiet,button.secondary{background:var(--fill);color:var(--text);font-size:inherit} button:disabled{opacity:.4}
    input:not([type=checkbox]):not([type=radio]):not([type=range]):not([type=color]),textarea,select{font:inherit;font-size:17px;color:var(--text);background:var(--fill);border:0;border-radius:calc(var(--control)*.6);padding:11px 14px;width:100%;min-height:44px;outline:none;-webkit-appearance:none;appearance:none}
    input:focus,textarea:focus{box-shadow:0 0 0 1.5px var(--text)} ::placeholder{color:var(--quiet)}
    input[type=checkbox],input[type=radio]{width:24px;height:24px;accent-color:var(--accent);margin:0} input[type=range]{width:100%;accent-color:var(--accent)}
    label{display:block;margin:0 0 6px} ul,ol{margin:0 0 var(--gap);padding:0;list-style:none} li{padding:12px 0;border-bottom:1px solid var(--line)} li:last-child{border-bottom:0}
    table{width:100%;border-collapse:collapse} td,th{text-align:left;padding:10px 0;border-bottom:1px solid var(--line);font-weight:400} th{color:var(--quiet);font-size:14px}
    hr{border:0;border-top:1px solid var(--line);margin:var(--gap) 0} img,canvas,svg,video{max-width:100%} progress{width:100%;accent-color:var(--accent)}
    html.card body{padding:14px 16px;font-size:15px;overflow:hidden} html.card h1{font-size:19px;margin:0 0 8px} html.card h2{font-size:16px;margin:10px 0 4px} html.card li{padding:7px 0}

    """
}

// MARK: - what a page can use

@MainActor
final class ProfileBridge: NSObject, WKScriptMessageHandler {
    let profile: UUID
    let activity = ArtifactActivity()
    /// It was given an answer from a private chat: only a model on the phone or the PC may be asked.
    var staysHere = false
    private var said = Date.distantPast
    /// This one's own saves: no reason to load it again.
    private(set) var ownTurns = 0

    init(_ profile: UUID) { self.profile = profile }

    func install(in config: WKWebViewConfiguration, card: Bool) {
        let ucc = config.userContentController
        ucc.add(self, contentWorld: .page, name: "hub")
        for js in [ArtifactBridge.script, Self.more(card)] { ucc.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page)) }
    }

    private static func more(_ card: Bool) -> String {
        """
        (() => { const call = window.__hubCall, hub = window.hub; delete window.__hubCall;
          hub.tool = (name, args) => call('tool', { name: String(name), args: JSON.stringify(args || {}) }).then(v => { try { return JSON.parse(v) } catch { return v } });
          hub.say = text => call('say', { text: String(text) }); hub.chat = text => call('chat', { text: String(text) }); hub.toast = text => call('toast', { text: String(text) });
          hub.isCard = \(card); })();
        """
    }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body as? [String: Any] ?? [:], id = (body["id"] as? NSNumber)?.intValue ?? 0
        let op = body["op"] as? String ?? "", s = body.compactMapValues { $0 as? String }
        let headers = (body["headers"] as? [String: Any])?.compactMapValues { $0 as? String } ?? [:]
        Task { @MainActor [weak self, weak web = message.webView] in
            guard let self else { return }
            var ok = true, value: Any = NSNull()
            do { value = try await self.answer(op, s, headers) } catch { ok = false; value = error.localizedDescription }
            _ = try? await web?.callAsyncJavaScript("window.__hubReply(id, ok, value)", arguments: ["id": id, "ok": ok, "value": value], in: nil, contentWorld: .page)
        }
    }

    private func answer(_ op: String, _ s: [String: String], _ headers: [String: String]) async throws -> Any {
        let shelf = ProfileShelf.shared
        switch op {
        case "get": return shelf.kept(profile)[s["key"] ?? ""] ?? NSNull()
        case "set":
            let v = s["value"] ?? ""
            let was = shelf.dataTurn
            shelf.keep(profile, s["key"] ?? "", v.isEmpty ? nil : v)
            if shelf.dataTurn != was { ownTurns = shelf.dataTurn }
        case "ask":
            try await may("ai")
            return try await ask(s["prompt"] ?? "", s["system"] ?? "")
        case "fetch":
            try await may("internet")
            return try await ArtifactBridge.fetch(s["url"] ?? "", method: s["method"] ?? "GET", body: s["body"] ?? "", headers: headers)
        case "tool": return try await tool(s["name"] ?? "", s["args"] ?? "{}")
        case "say":
            // not a stream of them
            guard Date().timeIntervalSince(said) > 0.4 else { throw ProviderError("Too many at once.") }
            said = Date()
            guard let done = AppDesk.shared.obey(s["text"] ?? "") else { throw ProviderError("The app doesn’t know how to do “\(s["text"] ?? "")”.") }
            return done
        case "chat": ProfileDeeds.write(s["text"] ?? "")
        case "toast": AskStage.shared.say(String((s["text"] ?? "").prefix(80)))
        default: throw ProviderError("Unknown request \(op)")
        }
        return NSNull()
    }

    private func may(_ what: String) async throws {
        guard ProfileShelf.shared.profile(profile)?.allow.contains(what) == true else { throw ProviderError("Add “\(what)” to allow in the profile first.") }
        guard await ProfileShelf.shared.permit(what, profile) else { throw ProviderError("You didn’t allow that.") }
    }

    private func tool(_ name: String, _ args: String) async throws -> String {
        guard let e = HubServices.shared.tools.entry(name), e.available() else { throw ProviderError("There’s no tool called \(name).") }
        try await may(name)
        let a = JSONValue.parse(args) ?? .object([:])
        // what it wants to do is shown every time when the tool would ask in a chat
        if e.tool.asksFirst(a, after: []) {
            guard await ProfileShelf.shared.permit(name, profile, detail: [e.status(a).replacingOccurrences(of: "…", with: ""), Inbox.details(args)].compactMap { $0 }.joined(separator: "\n")) else { throw ProviderError("You didn’t allow that.") }
        }
        let out = try await e.tool.run(a, context: ToolContext(conversationId: UUID()))
        if out.isError { throw ProviderError(out.text) }
        return out.text
    }

    private func ask(_ prompt: String, _ system: String) async throws -> String {
        guard activity.asked < ArtifactBridge.maxAsks else { throw ProviderError("This page has asked the AI \(ArtifactBridge.maxAsks) times. Close and reopen it to continue.") }
        let hub = HubServices.shared
        guard let ref = staysHere ? JournalMind.shared.model : hub.providers.resolvedDefault() else {
            throw ProviderError(staysHere ? "That needs a model on this phone." : "Choose a default model in Settings first.")
        }
        if ref.providerId == ProviderStore.onDeviceId, hub.runner.isRunning { throw ProviderError("The model is busy with a chat. Try again when it’s done.") }
        activity.asked += 1; activity.asking += 1
        defer { activity.asking -= 1 }
        return try await ProfileDeeds.askQuietly(prompt, system: system, ref)
    }
}

// MARK: - showing one

/// A page in the profile's folder, in the app or as a card on Home.
struct ProfileWeb: UIViewRepresentable {
    let profile: UUID
    let page: String
    var card = false
    let bridge: ProfileBridge

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        var shown: Key?
        var data = 0
        var profile: UUID?
        func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let u = a.request.url, let s = u.scheme?.lowercased(), s == "http" || s == "https" else { return .allow }
            // a link opens in the browser, once you've let the profile online: an address can carry things out
            if a.navigationType == .linkActivated, let profile { Task { if await ProfileShelf.shared.permit("internet", profile) { await UIApplication.shared.open(u) } } }
            return .cancel
        }
    }
    struct Key: Equatable { var page: String; var turn: Int; var look: String; var online: Bool }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        bridge.install(in: config, card: card)
        let v = WKWebView(frame: .zero, configuration: config)
        v.isOpaque = false
        v.backgroundColor = .clear
        v.scrollView.backgroundColor = .clear
        v.scrollView.isScrollEnabled = !card
        v.isInspectable = true
        v.navigationDelegate = context.coordinator
        context.coordinator.profile = profile
        return v
    }

    func updateUIView(_ v: WKWebView, context: Context) {
        let shelf = ProfileShelf.shared, c = context.coordinator
        let key = Key(page: page, turn: shelf.turns["\(profile)/\(page)"] ?? 0, look: ProfilePageStyle.vars(), online: shelf.isAllowed("internet", profile))
        let data = shelf.dataTurn
        let isStale = data != c.data && data != bridge.ownTurns   // another page or a tool changed what's kept
        c.data = data
        guard c.shown != key || isStale else { return }
        c.shown = key
        v.loadHTMLString(ProfilePageStyle.whole(shelf.html(page, profile) ?? "<p class=quiet>This page is empty.</p>", card: card, online: key.online), baseURL: URL(string: "about:blank"))
    }

    static func dismantleUIView(_ v: WKWebView, coordinator: Coordinator) {
        v.stopLoading()
        v.navigationDelegate = nil
        v.configuration.userContentController.removeAllScriptMessageHandlers()
    }
}

/// A page of the profile that's on, as a page of the app.
struct MadePage: View {
    let id: String
    @State private var shelf = ProfileShelf.shared
    @State private var bridge: ProfileBridge?
    @Environment(AppRouter.self) private var router

    var body: some View {
        Group {
            if let p = shelf.current, let page = p.pages.first(where: { $0.id == id }), let bridge, bridge.profile == p.id {
                ProfileWeb(profile: p.id, page: id, bridge: bridge)
                    .ignoresSafeArea(.container, edges: .bottom)
                    .navigationTitle(page.title)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { ProfileChat.open(p.id, about: page.title) } label: { Image(systemName: "wand.and.stars") }.accessibilityLabel("Change this page")
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if bridge.activity.asking > 0 {
                            StatusLine(text: "Asking \(HubServices.shared.providers.label(HubServices.shared.providers.resolvedDefault()))", color: Theme.Glows.thinking.a)
                                .padding(.horizontal, Theme.Space.l).frame(height: 40).background(Theme.Palette.elevated, in: Pill()).padding(.bottom, Theme.Space.l)
                                .clearOfFold()
                        }
                    }
            } else if shelf.current?.pages.contains(where: { $0.id == id }) != true {
                Text("This page belongs to a profile that’s off").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .screenBackground()
        .task(id: shelf.active) { if let a = shelf.active, bridge?.profile != a { bridge = ProfileBridge(a) } }
        .onAppear { ProfileRules.shared.happened(.page(id)) }
    }
}

/// A page as a card on Home.
struct MadeCard: View {
    let profile: AppProfile
    let page: AppProfile.Page
    @State private var bridge: ProfileBridge
    @Environment(AppRouter.self) private var router

    init(profile: AppProfile, page: AppProfile.Page) {
        self.profile = profile; self.page = page
        _bridge = State(initialValue: ProfileBridge(profile.id))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
        ProfileWeb(profile: profile.id, page: page.id, card: true, bridge: bridge)
            .frame(height: page.height)
            .background(Theme.Palette.card, in: shape)
            .clipShape(shape)
            .overlay(alignment: .topTrailing) {
                Button { router.push(.made(page.id)) } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Palette.textSecondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.press).accessibilityLabel("Open \(page.title)")
            }
            .id(profile.id)
    }
}

// MARK: - scripts

/// Runs a tool's or a button's script where nobody sees it.
@MainActor
enum ProfileScript {
    static func run(_ code: String, _ args: [String: JSONValue], _ profile: UUID, staysHere: Bool = false) async throws -> String {
        let config = WKWebViewConfiguration(), bridge = ProfileBridge(profile)
        bridge.staysHere = staysHere
        config.websiteDataStore = .nonPersistent()
        bridge.install(in: config, card: false)
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        defer { web.stopLoading(); web.configuration.userContentController.removeAllScriptMessageHandlers() }
        web.loadHTMLString(ProfilePageStyle.whole("", card: false, online: ProfileShelf.shared.isAllowed("internet", profile)), baseURL: URL(string: "about:blank"))
        for _ in 0..<60 where web.isLoading { try await Task.sleep(for: .milliseconds(25)) }
        let names = args.keys.filter { $0.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil }.sorted()
        let body = """
        const __a = JSON.parse(__args); \(names.map { "const \($0) = __a[\"\($0)\"];" }.joined(separator: " "))
        const __r = await (async () => { \(code)
        })();
        return __r === undefined || __r === null ? '' : typeof __r === 'string' ? __r : JSON.stringify(__r);
        """
        do {
            return try await withTimeout(90) {
                try await web.callAsyncJavaScript(body, arguments: ["__args": JSONValue.object(args).jsonString], in: nil, contentWorld: .page) as? String ?? ""
            }
        } catch let e as NSError where e.domain == WKError.errorDomain {
            throw ProviderError(e.userInfo["WKJavaScriptExceptionMessage"] as? String ?? e.localizedDescription)
        }
    }
}

// MARK: - what buttons and rules do

@MainActor
enum ProfileDeeds {
    /// `answer`: the one a button is under; `chat`: where it is.
    static func run(_ d: AppProfile.Deed, title: String, answer: String = "", text: String = "", chat: UUID? = nil) {
        let hub = HubServices.shared, shelf = ProfileShelf.shared
        guard let profile = shelf.active else { return }
        switch d {
        case .open(let id): open(id)
        case .say(let all):
            for s in all where AppDesk.shared.obey(s, chat: chat) == nil { AskStage.shared.say("Can’t do “\(s)”"); return }
        case .ask(let prompt):
            let day = Date().formatted(date: .complete, time: .omitted)
            var p = prompt.replacingOccurrences(of: "{date}", with: day).replacingOccurrences(of: "{text}", with: text)
            if let chat {
                // the answer is in the chat: it's named, not said again, and stays with the chat's model
                p = p.replacingOccurrences(of: "{answer}", with: "your last answer")
                AskStage.shared.sent()
                hub.runner.submit(p, attachments: [], mode: .chat, in: chat)
                return
            }
            p = p.replacingOccurrences(of: "{answer}", with: answer)
            let id = hub.store.create(model: hub.providers.resolvedDefault(), toolsEnabled: hub.newChatTools)
            AskStage.shared.sent()
            hub.runner.submit(p, attachments: [], mode: .chat, in: id)
            hub.router.open(.chat(id))
        case .run(let code, let then):
            // a script can hand it on to anyone
            guard Sealing.may(hub.store.conversation(chat)?.sealed ?? false, .share) else { AskStage.shared.say(Sealing.word); return }
            let stays = chat.map { AppPage.chat($0).staysHere } ?? false
            Task {
                do {
                    let out = try await ProfileScript.run(code, ["answer": .string(answer), "text": .string(text), "date": .string(ISO8601DateFormatter().string(from: Date()))], profile, staysHere: stays)
                    switch then {
                    case .show: if !out.isEmpty { shelf.shown = .init(title: title, text: out) }
                    case .copy: UIPasteboard.general.string = out; AskStage.shared.say("Copied")
                    case .chat: if let chat { hub.runner.submit(out, attachments: [], mode: .chat, in: chat) } else { write(out) }
                    case .nothing: break
                    }
                } catch { AskStage.shared.say("\(title) didn’t work: \(error.localizedDescription)") }
            }
        }
    }

    static func open(_ id: String) {
        if ProfileShelf.shared.current?.pages.contains(where: { $0.id == id }) == true { AppDesk.shared.run(.page(id)) }
        else if let p = AppPlace(rawValue: id) { AppDesk.shared.run(.open(p)) }
    }

    /// Text in Home's ask box, for you to send.
    static func write(_ text: String) {
        HubServices.shared.router.home()
        AskStage.shared.model(for: nil).text = String(text.prefix(20_000))
        AskStage.shared.putCursorIn()
    }

    static func askQuietly(_ prompt: String, system: String, _ ref: ModelRef) async throws -> String {
        let hub = HubServices.shared, r = try ProviderFactory.make(ref, providers: hub.providers, engine: hub.engine)
        var out = ""
        for try await ev in r.provider.stream(ChatRequest(model: ref.model, system: system.isEmpty ? nil : system, messages: [.user(prompt)], maxTokens: 4000)) { out.collect(ev) }
        return out
    }
}
