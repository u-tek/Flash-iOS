/*
 * ProfilePages.swift — the pages, buttons and tools that were made for a profile, at work.
 *
 * A page is one HTML file, shown with the app's own type, colours and controls already in it
 * (`base`), so it looks like the rest and follows the profile and dark mode. It has no internet
 * (ProfileWall). What it may use of the app goes through `hub`, and the first time each thing is
 * used you're asked; what's your own is asked for page by page (ProfileData). A page that was given
 * something private only gets answers from a model on the phone or the PC, and so does whatever
 * reads what it kept.
 */

import SwiftUI
import UIKit
import WebKit
import HubKit

// MARK: - how a page looks

enum ProfilePageStyle {
    /// The whole document: the policy, the app's look and then the page as it was written, so what
    /// it says itself comes later and wins. `trial`: with made-up things in it, to try it out.
    @MainActor static func whole(_ html: String, card: Bool, trial: Bool = false) -> String {
        PageWall.document(html, head: """
        <meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
        <style>\(vars())\(base)</style>\(card ? "<script>document.documentElement.classList.add('card')</script>" : "")\(trial ? "<script>\(PageWall.script)\n\(PageData.trial())</script>" : "")
        """)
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
    /// The page, tool or button it's for (PageUser): what's the user's own is allowed to that alone.
    let who: String
    let activity = ArtifactActivity()
    /// It was given something private, like the calendar or an answer from a chat that stays here:
    /// only a model on the phone or the PC may be asked, and what it keeps is marked.
    private(set) var staysHere = false
    private var said = Date.distantPast
    /// This one's own saves: no reason to load it again.
    private(set) var ownTurns = 0

    init(_ profile: UUID, who: String, staysHere: Bool = false) { self.profile = profile; self.who = who; self.staysHere = staysHere }

    /// Before it's given: from then on nothing it asks leaves the phone and the PC.
    func hasPrivate() { staysHere = true }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame else { return }
        let body = message.body as? [String: Any] ?? [:], id = (body["id"] as? NSNumber)?.intValue ?? 0
        let op = body["op"] as? String ?? "", s = body.compactMapValues { $0 as? String }
        // what goes out for it is in the outbox under its name; what's private can be out of the journal
        let from = SentFrom(page: ProfileShelf.shared.profile(profile)?.title(ofUser: who) ?? "", isShut: staysHere)
        SentFrom.$now.withValue(from) {
            _ = Task { @MainActor [weak self, weak web = message.webView] in
                guard let self else { return }
                var ok = true, value: Any = NSNull()
                do { value = try await self.answer(op, s) } catch { ok = false; value = error.localizedDescription }
                _ = try? await web?.callAsyncJavaScript("window.__hubReply(id, ok, value)", arguments: ["id": id, "ok": ok, "value": value], in: nil, contentWorld: .page)
            }
        }
    }

    private func answer(_ op: String, _ s: [String: String]) async throws -> Any {
        let shelf = ProfileShelf.shared
        switch op {
        case "get":
            guard let key = s["key"], let v = shelf.kept(profile)[key] else { return NSNull() }
            if shelf.keptPrivate(profile).contains(key) { hasPrivate() }
            return v
        case "set":
            let v = s["value"] ?? ""
            let was = shelf.dataTurn
            shelf.keep(profile, s["key"] ?? "", v.isEmpty ? nil : v, isPrivate: staysHere)
            if shelf.dataTurn != was { ownTurns = shelf.dataTurn }
        case "ask":
            try await may("ai")
            return try await ask(s["prompt"] ?? "", s["system"] ?? "")
        case "data":
            guard let k = PageData.Kind(called: s["kind"] ?? "") else { throw ProviderError("hub.data has no “\(s["kind"] ?? "")”. It has: \(PageData.Kind.allCases.map(\.rawValue).joined(separator: ", ")).") }
            let wish = try PageData.Wish(k, JSONValue.parse(s["args"] ?? ""))
            try await maySee(k)
            return try await ProfileData.find(wish, for: self).jsonString
        case "remind": return try await remind(s["args"] ?? "")
        case "file":
            try await maySee(.files)
            guard let f = try await ProfileData.pick(for: self) else { return "null" }
            return f.jsonString
        case "tool": return try await tool(s["name"] ?? "", s["args"] ?? "{}")
        case "say":
            try pace(0.4)
            guard AppDesk.shared.speech.read(s["text"] ?? "")?.steps.allSatisfy(\.isForPages) == true, let done = AppDesk.shared.obey(s["text"] ?? "") else { throw ProviderError("A page can’t have the app do “\(s["text"] ?? "")”.") }
            return done
        case "chat":
            try pace(2)
            ProfileDeeds.write(s["text"] ?? "", staysHere: staysHere)
        case "toast": AskStage.shared.say(String((s["text"] ?? "").prefix(80)))
        default: throw ProviderError("Unknown request \(op)")
        }
        return NSNull()
    }

    /// Not a stream of them.
    private func pace(_ seconds: Double) throws {
        guard Date().timeIntervalSince(said) > seconds else { throw ProviderError("Too many at once.") }
        said = Date()
    }

    private func may(_ what: String) async throws {
        guard ProfileShelf.shared.profile(profile)?.allow.contains(what) == true else { throw ProviderError("Add “\(what)” to allow in the profile first.") }
        guard await ProfileShelf.shared.permit(what, profile) else { throw ProviderError("You didn’t allow that.") }
    }

    private func maySee(_ k: PageData.Kind) async throws {
        guard await ProfileShelf.shared.permit(k, profile, who: who) else { throw ProviderError("You didn’t allow that. It can be switched on in the profile.") }
    }

    /// Shown and asked every time.
    private func remind(_ args: String) async throws -> String {
        let r = try PageData.NewReminder(JSONValue.parse(args) ?? .null)
        let when = r.due.map { $0.formatted(date: .complete, time: r.hasTime ? .shortened : .omitted) }
        guard await ProfileShelf.shared.permit(profile, who: who, to: "add this reminder", [r.title, when, r.list, r.notes].compactMap { $0 }.joined(separator: "\n")) else { throw ProviderError("You didn’t allow that.") }
        let out = try await RemindersAddTool().run(r.arguments(), context: ToolContext(conversationId: UUID()))
        if out.isError { throw ProviderError(out.text) }
        return "Added"
    }

    /// One of the app's that stays on the phone (PageData.tools).
    private func tool(_ name: String, _ args: String) async throws -> String {
        let hub = HubServices.shared, asked = JSONValue.parse(args) ?? .object([:])
        if name == "reminders_add" { return try await remind(args) }
        if let k = PageData.kind(ofTool: name) {
            var w = try PageData.Wish(k, asked)
            if k == .calendar, asked["days"] == nil { w.days = 1 }
            try await maySee(k)
            return PageData.lines(try await ProfileData.find(w, for: self))
        }
        guard PageData.tools.contains(name) else { throw ProviderError("A page can’t use “\(name)”.") }
        guard let e = hub.tools.entry(name), e.group == nil, hub.tools.isEnabled(name), e.available() else { throw ProviderError("There’s no tool called \(name).") }
        let a = try PageData.arguments(name, asked)
        if PageData.changes.contains(name) {
            // what it's about to do is shown every time
            guard ProfileShelf.shared.profile(profile)?.allow.contains(name) == true else { throw ProviderError("Add “\(name)” to allow in the profile first.") }
            guard await ProfileShelf.shared.permit(profile, who: who, to: "do this", [e.status(a).replacingOccurrences(of: "…", with: ""), Inbox.details(a.jsonString)].compactMap { $0 }.joined(separator: "\n")) else { throw ProviderError("You didn’t allow that.") }
        } else { try await may(name) }
        if name == "weather", let w = ProfileData.weather { return w }
        let out = try await e.tool.run(a, context: ToolContext(conversationId: UUID()))
        if out.isError { throw ProviderError(out.text) }
        if name == "weather" { ProfileData.weather = out.text }
        if name == "alarm_list" { hasPrivate() }
        return out.text
    }

    private func ask(_ prompt: String, _ system: String) async throws -> String {
        guard activity.asked < ArtifactBridge.maxAsks else { throw ProviderError("This page has asked the AI \(ArtifactBridge.maxAsks) times. Close and reopen it to continue.") }
        let hub = HubServices.shared
        if staysHere, hub.providers.localModels.isEmpty { await hub.providers.refreshLocalModels() }
        guard let ref = model else {
            throw ProviderError(staysHere ? "That needs a model on this phone." : "Choose a default model in Settings first.")
        }
        if ref.providerId == ProviderStore.onDeviceId, hub.runner.isRunning || PhoneWork.isMaking { throw ProviderError("The model is busy. Try again when it’s done.") }
        activity.asked += 1; activity.asking += 1
        defer { activity.asking -= 1 }
        return try await ProfileDeeds.askQuietly(prompt, system: system, ref)
    }

    /// Who answers it: the default model, or the one the journal has once it was given something private.
    var model: ModelRef? { staysHere ? JournalMind.shared.model : HubServices.shared.providers.resolvedDefault() }
}

// MARK: - showing one

/// A page in the profile's folder, in the app or as a card on Home.
struct ProfileWeb: UIViewRepresentable {
    let profile: UUID
    let page: String
    var card = false
    let bridge: ProfileBridge

    @MainActor final class Coordinator {
        var shown: Key?
        var data = 0
    }
    struct Key: Equatable { var page: String; var turn: Int; var look: String }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let v = WKWebView(frame: .zero, configuration: ProfileWall.configuration(bridge, card: card))
        v.isOpaque = false
        v.backgroundColor = .clear
        v.scrollView.backgroundColor = .clear
        v.scrollView.isScrollEnabled = !card
        v.isInspectable = true
        v.navigationDelegate = ProfileWall.guardian
        v.allowsLinkPreview = false   // a link that's held would be fetched to show it
        return v
    }

    func updateUIView(_ v: WKWebView, context: Context) {
        let shelf = ProfileShelf.shared, c = context.coordinator
        let key = Key(page: page, turn: shelf.turns["\(profile)/\(page)"] ?? 0, look: ProfilePageStyle.vars())
        let data = shelf.dataTurn
        let isStale = data != c.data && data != bridge.ownTurns   // another page or a tool changed what's kept
        c.data = data
        guard c.shown != key || isStale else { return }
        c.shown = key
        v.loadHTMLString(ProfilePageStyle.whole(shelf.html(page, profile) ?? "<p class=quiet>This page is empty.</p>", card: card), baseURL: URL(string: "about:blank"))
    }

    static func dismantleUIView(_ v: WKWebView, coordinator: Coordinator) {
        v.stopLoading()   // it keeps its guardian: its scripts run until it's really gone
        v.configuration.userContentController.removeAllScriptMessageHandlers()
    }
}

/// What the app switcher shows of a page that may see the journal's numbers, when that's locked: as
/// little as of the journal's own pages (JournalDoor).
private struct JournalCover: ViewModifier {
    let profile: UUID, page: String
    @State private var store = JournalStore.shared
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content.overlay {
            if phase != .active, store.settings.locked, !UIDemo.isOn, ProfileShelf.shared.isAllowed(PageData.Kind.journal.rawValue, profile, who: page) { Theme.Palette.background.ignoresSafeArea() }
        }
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
                    .modifier(JournalCover(profile: p.id, page: id))
                    .clearOfFold(least: CGSize(width: Fold.least.width, height: 240))
                    .ignoresSafeArea(.container, edges: .bottom)
                    .navigationTitle(page.title)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { ProfileChat.open(p.id, about: page.title) } label: { Image(systemName: "wand.and.stars") }.accessibilityLabel("Change this page")
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if bridge.activity.asking > 0 {
                            StatusLine(text: "Asking \(HubServices.shared.providers.label(bridge.model))", color: Theme.Glows.thinking.a)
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
        .task(id: shelf.active) { if let a = shelf.active, bridge?.profile != a { bridge = ProfileBridge(a, who: id) } }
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
        _bridge = State(initialValue: ProfileBridge(profile.id, who: page.id))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
        ProfileWeb(profile: profile.id, page: page.id, card: true, bridge: bridge)
            .modifier(JournalCover(profile: profile.id, page: page.id))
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
    /// `who`: what it is (PageUser). `staysHere`: it's handed something that stays on the phone and
    /// the PC. What comes back says whether that, or something private it was given, may be in it.
    static func run(_ code: String, _ args: [String: JSONValue], _ profile: UUID, who: String, staysHere: Bool = false) async throws -> (text: String, staysHere: Bool) {
        let bridge = ProfileBridge(profile, who: who, staysHere: staysHere)
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: ProfileWall.configuration(bridge, card: false))
        web.navigationDelegate = ProfileWall.guardian
        defer { web.stopLoading(); web.configuration.userContentController.removeAllScriptMessageHandlers() }
        web.loadHTMLString(ProfilePageStyle.whole("", card: false), baseURL: URL(string: "about:blank"))
        for _ in 0..<60 where web.isLoading { try await Task.sleep(for: .milliseconds(25)) }
        let names = args.keys.filter { $0.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil }.sorted()
        let body = """
        const __a = JSON.parse(__args); \(names.map { "const \($0) = __a[\"\($0)\"];" }.joined(separator: " "))
        const __r = await (async () => { \(code)
        })();
        return __r === undefined || __r === null ? '' : typeof __r === 'string' ? __r : JSON.stringify(__r);
        """
        do {
            let out = try await withTimeout(90) {
                try await web.callAsyncJavaScript(body, arguments: ["__args": JSONValue.object(args).jsonString], in: nil, contentWorld: .page) as? String ?? ""
            }
            return (out, bridge.staysHere)
        } catch {
            let e = error as NSError
            throw Failed(text: e.domain == WKError.errorDomain ? e.userInfo["WKJavaScriptExceptionMessage"] as? String ?? e.localizedDescription : e.localizedDescription, staysHere: bridge.staysHere)
        }
    }

    /// `staysHere`: a script can put what it was given in the words of an error too.
    struct Failed: LocalizedError {
        let text: String
        let staysHere: Bool
        var errorDescription: String? { text }
    }
}

// MARK: - what buttons and rules do

@MainActor
enum ProfileDeeds {
    /// `answer`: the one a button is under; `chat`: where it is; `byItself`: nobody pressed for it.
    static func run(_ d: AppProfile.Deed, title: String, answer: String = "", text: String = "", chat: UUID? = nil, byItself: Bool = false) {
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
                    let out = try await ProfileScript.run(code, ["answer": .string(answer), "text": .string(text), "date": .string(ISO8601DateFormatter().string(from: Date()))], profile, who: PageUser.deed(title), staysHere: stays)
                    switch then {
                    case .show: if !out.text.isEmpty { shelf.shown = .init(title: title, text: out.text, staysHere: out.staysHere) }
                    case .copy: UIPasteboard.general.string = out.text; AskStage.shared.say("Copied")
                    case .chat:
                        if byItself, let chat {
                            // sent by itself, its answer would send the next one, for ever: it waits in the ask box
                            let box = AskStage.shared.model(for: .chat(chat))
                            if out.staysHere, !AppPage.chat(chat).staysHere { shelf.shown = .init(title: title, text: out.text, staysHere: out.staysHere) } else if box.text.isEmpty { box.text = String(out.text.prefix(20_000)) }
                            return
                        }
                        // something private isn't put in a chat with a model in the cloud
                        if let chat, !out.staysHere || AppPage.chat(chat).staysHere { hub.runner.submit(out.text, attachments: [], mode: .chat, in: chat) } else { write(out.text, staysHere: out.staysHere) }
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

    /// Text in Home's ask box, for you to send. `staysHere`: in a new chat with a model on the phone
    /// or the PC instead, as Home's goes to the default one.
    static func write(_ text: String, staysHere: Bool = false) {
        if staysHere {
            let hub = HubServices.shared
            guard let ref = JournalMind.shared.model else { AskStage.shared.say("That needs a model on this phone"); return }
            let id = hub.store.create(model: ref, toolsEnabled: false)
            AskStage.shared.model(for: .chat(id)).text = String(text.prefix(20_000))
            hub.router.open(.chat(id))
            AskStage.shared.putCursorIn()
            return
        }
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
