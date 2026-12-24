/*
 * Navigation.swift — how you get around. Home is the root; every other page slides in
 * over it (swipe from the left edge or tap back to return).
 *
 * - Phones: the hamburger on Home opens into a glass menu (NavMenuPanel).
 * - iPhone Duo unfolded: your chats down the left (SideChats) and a black rail on the
 *   right edge that reads as part of the bezel (NavRail), with the model's status on top.
 * - While a model works, a dot in the state's colour and a number show in the Dynamic
 *   Island (IslandStatus), or under the back button on the Duo's cover (CoverStatus).
 *
 * Layout only: colours, type and spacing come from Theme.
 */

import SwiftUI
import HubKit

// MARK: - pages

/// The page for an AppPage, pushed over Home.
struct PageView: View {
    let page: AppPage
    @Binding var model: ModelRef?
    /// Chats' rows, for a chat that opens out of one
    let zoom: Namespace.ID
    @Environment(AppRouter.self) private var router
    @Environment(ConversationStore.self) private var store
    @Environment(ProviderStore.self) private var providers
    @Environment(ChatRunner.self) private var runner

    var body: some View {
        switch page {
        case .chat(let id):
            HubChatView(conversationId: id).id(id)
                .modifier(OpensFromRow(id: id, space: zoom))
        case .answer(let id):
            if let s = router.answers[id] {
                AnswerThreadView(session: s, id: id, model: $model, onOpenChat: { router.push(.chat($0)) })
            }
        case .library:
            ChatListView(zoom: zoom, onOpen: { router.pushFromRow($0) })
        case .create:
            CreateView()   // pictures or widgets
        case .edit(let id):
            if let s = PictureSessions.shared.session(id) { PictureEditorView(session: s).id(id) }
        case .browser:
            BrowserView(onAsk: ask)
                .navigationTitle("Browser")
                .navigationBarTitleDisplayMode(.inline)
        case .files:
            LibraryView(onOpenChat: { router.push(.chat($0)) }, standalone: false)
        case .settings:
            SettingsView(standalone: false)
        case .models:
            ModelListView()
        case .diagnostics:
            DiagnosticsView()
        case .spending:
            SpendingView()
        case .comfy:
            ComfyUIScreen()
        case .tonight:
            TonightView()
        case .style:
            StyleView()
        case .context:
            ContextWindowView()
        case .voice:
            VoiceSettingsView()
        case .companions: CompanionsView()
        case .companion(let id): CompanionTalkView(id: id).id(id)
        case .companionAbout(let id): CompanionAboutView(id: id).id(id)
        case .companionSetup(let id, let step): CompanionSetupView(id: id, step: step).id(id)
        case .companionPortrait(let id): CompanionPortraitView(id: id).id(id)
        case .journal: JournalView().modifier(JournalDoor())
        case .journalWrite(let id): JournalWriteView(id: id).id(id).modifier(JournalDoor())
        case .journalBrief(let id, let step): JournalBriefView(id: id, step: step).id(page).modifier(JournalDoor())
        case .journalEntry(let id): JournalEntryView(id: id).id(id).modifier(JournalDoor())
        case .journalAsk: JournalAskView().modifier(JournalDoor())
        }
    }

    /// "Ask AI" from the browser: a new chat with the page attached.
    private func ask(_ text: String, _ attachment: Attachment?) {
        let id = store.create(model: providers.resolvedDefault(), toolsEnabled: true)
        router.push(.chat(id))
        runner.submit(text, attachments: attachment.map { [$0] } ?? [], mode: .chat, in: id)
    }
}

/// A chat opened from its row in Chats grows out of the row, and closes back into it (by
/// the back button or a swipe). Others slide in as usual.
private struct OpensFromRow: ViewModifier {
    let id: UUID
    let space: Namespace.ID
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// decided once: the transition can't change while the page is open
    @State private var zooms: Bool?

    func body(content: Content) -> some View {
        let on = zooms ?? (router.fromRow == id && !reduceMotion)
        Group {
            if on { content.navigationTransition(.zoom(sourceID: id, in: space)) } else { content }
        }
        .onAppear { if zooms == nil { zooms = on } }
    }
}

/// A page's own NavigationStack when it's shown on its own (a sheet). Pages pushed over
/// Home use Home's stack instead.
struct PageStack<Content: View>: View {
    var own: Bool
    @ViewBuilder var content: Content

    var body: some View {
        if own { NavigationStack { content } } else { content }
    }
}

/// The pages the menu and the rail lead to, in order.
enum NavItem: CaseIterable, Identifiable {
    case chats, journal, companions, create, browser, files, tonight, settings
    var id: Self { self }
    var title: String {
        switch self {
        case .chats: return "Chats"
        case .journal: return "Journal"
        case .companions: return "Companions"
        case .create: return "Create"
        case .browser: return "Browser"
        case .files: return "Files"
        case .tonight: return "Tonight"
        case .settings: return "Settings"
        }
    }
    var symbol: String {
        switch self {
        case .chats: return "clock.arrow.circlepath"
        case .journal: return "book.closed"
        case .companions: return "heart"
        case .create: return "paintbrush.pointed"
        case .browser: return "safari"
        case .files: return "folder"
        case .tonight: return "moon"
        case .settings: return "gearshape"
        }
    }
    var page: AppPage {
        switch self {
        case .chats: return .library
        case .journal: return .journal
        case .companions: return .companions
        case .create: return .create
        case .browser: return .browser
        case .files: return .files
        case .tonight: return .tonight
        case .settings: return .settings
        }
    }
}

// MARK: - status

extension ModelActivity {
    /// A model is at work: a language model, or one making a picture.
    var isBusy: Bool { phase != nil || LocalDiffusion.shared.isBusy }

    /// The state's colour: loading, reading, thinking, writing, a picture, or ready.
    var color: Color {
        switch phase {
        case .loading: return Theme.Glows.loading.a
        case .reading: return Theme.Glows.reading.a
        case .thinking: return Theme.Glows.thinking.a
        case .writing: return Theme.Glows.writing.a
        case nil: return LocalDiffusion.shared.isBusy ? Theme.Glows.image.a : Theme.Glows.ready.a
        }
    }

    /// A few characters for small places: "42%" while loading or reading, "11.4" (tokens a
    /// second) while writing, "3/8" for a picture's steps.
    var shortReadout: String? {
        switch phase {
        case .loading, .reading: return progress.map { "\(Int(($0 * 100).rounded()))%" }
        case .thinking: return nil
        case .writing: return readout?.replacingOccurrences(of: " tok/s", with: "")
        case nil:
            let art = LocalDiffusion.shared
            return art.isBusy && art.step > 0 ? "\(art.step)/\(art.stepCount)" : nil
        }
    }
}

/// The model at the top of a chat or answer: a glass pill with a dot in the colour of what
/// it's doing. Tap to change it.
struct ModelTitle: View {
    let label: String
    let color: Color
    /// marks a model that takes images (voice mode, where the camera depends on it)
    var images = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.s + 2) {
                GlowDot(color: color, size: 7).animation(Theme.Glows.change, value: color)
                Text(ModelTitle.short(label)).font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.text)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: 200)
                if images { ImagesMark() }
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
            .padding(.horizontal, Theme.Space.l)
            .frame(height: 36)
            .glassEffect(.regular.interactive(), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(images ? "Model: \(label), takes images" : "Model: \(label)")
        .accessibilityHint("Changes the model")
    }

    /// A model's name for the title: no owner ("org/"), no file format or quant suffix;
    /// the full name is in the picker.
    static func short(_ name: String) -> String {
        if let known = known[name] { return known }
        var s = name.components(separatedBy: " · ").first ?? name
        if let slash = s.lastIndex(of: "/") { s = String(s[s.index(after: slash)...]) }
        if let known = known[s] { return known }
        for suffix in ["-GGUF", "-gguf", "_GGUF", ".gguf", "-MLX", "-mlx", "-4bit", "-8bit"] where s.hasSuffix(suffix) {
            s.removeLast(suffix.count)
        }
        return s.isEmpty ? name : s
    }

    /// The models the app offers, by the name of their folder or repository.
    private static let known: [String: String] = {
        var names = Dictionary(ModelCatalog.models.map { ($0.id, $0.displayName.replacingOccurrences(of: "-A3B", with: "")) }, uniquingKeysWith: { a, _ in a })
        for m in SuggestedModels.all { names[m.repo.components(separatedBy: "/").last ?? m.repo] = m.title }
        return names
    }()
}

// MARK: - phone menu

/// The Home menu: a glass pane that opens out of the hamburger, with a new chat, your latest
/// chats, the other pages and Settings.
struct NavMenuPanel: View {
    @Environment(AppRouter.self) private var router
    @Environment(ConversationStore.self) private var store
    @State private var activity = ModelActivity.shared
    let modelLabel: String
    let hasModel: Bool
    let onNewChat: () -> Void
    @Environment(\.isCover) private var cover

    private var recent: [Conversation] {
        Array(store.conversations.filter { !$0.isBlank && !$0.isAway }.sorted { $0.updatedAt > $1.updatedAt }.prefix(cover ? 3 : 4))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button { router.menuOpen = false } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(Theme.Palette.text)
                        .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                        .contentShape(Circle())
                }
                .buttonStyle(.press)
                .accessibilityLabel("Close menu")
                Spacer()
                Button(action: onNewChat) {
                    Label("New chat", systemImage: "square.and.pencil")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Theme.Palette.onProminent)
                        .padding(.horizontal, Theme.Space.xl + 1)
                        .frame(height: Theme.Size.iconButton)
                        .background(Theme.Palette.prominent, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.press)
            }

            VStack(alignment: .leading, spacing: 0) {
                if recent.isEmpty {
                    Text("No chats yet")
                        .font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                        .padding(.vertical, Theme.Space.m + 1)
                }
                ForEach(recent) { c in
                    Button { router.open(.chat(c.id)) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.xl) {
                            Text(c.title).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(Self.when(c.updatedAt)).font(Theme.Typography.line).monospacedDigit()
                                .foregroundStyle(Theme.Palette.textSecondary).lineLimit(1).fixedSize()
                        }
                        .padding(.vertical, Theme.Space.m + 1)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                }
                Button { router.open(.library) } label: {
                    HStack(spacing: Theme.Space.xs + 1) {
                        Text("All chats")
                        Image(systemName: "chevron.forward").font(.system(size: 11, weight: .semibold))
                    }
                    .font(Theme.Typography.line.weight(.medium))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .padding(.vertical, Theme.Space.m + 1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
            }
            .padding(.horizontal, Theme.Space.m + 2)
            .padding(.top, Theme.Space.m)

            HStack(spacing: Theme.Space.s + 2) {
                ForEach([NavItem.create, .browser, .files]) { item in
                    Button { router.open(item.page) } label: {
                        VStack(alignment: .leading, spacing: Theme.Space.m) {
                            Image(systemName: item.symbol).font(.system(size: 20, weight: .regular)).frame(height: 22)   // same height, so the labels line up
                            Text(item.title).font(Theme.Typography.line.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(Theme.Palette.text)
                        .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
                        .padding(.leading, Theme.Space.xl)
                        .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                    }
                    .buttonStyle(.press)
                }
            }
            .padding(.top, Theme.Space.s)

            Button { router.open(.journal) } label: {
                HStack(spacing: Theme.Space.m + 2) {
                    Image(systemName: NavItem.journal.symbol).font(.system(size: 19, weight: .regular)).frame(width: 24)
                    Text(NavItem.journal.title).font(Theme.Typography.body)
                    Spacer(minLength: Theme.Space.s)
                }
                .foregroundStyle(Theme.Palette.text)
                .padding(.horizontal, Theme.Space.m + 2)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .padding(.top, Theme.Space.s + 2)

            Button { router.open(.companions) } label: {
                HStack(spacing: Theme.Space.m + 2) {
                    Image(systemName: NavItem.companions.symbol).font(.system(size: 19, weight: .regular)).frame(width: 24)
                    Text(NavItem.companions.title).font(Theme.Typography.body)
                    Spacer(minLength: Theme.Space.s)
                    if CompanionStore.shared.hasNew { GlowDot(color: Theme.Palette.newReply) }
                }
                .foregroundStyle(Theme.Palette.text)
                .padding(.horizontal, Theme.Space.m + 2)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .padding(.top, Theme.Space.s + 2)

            Button { router.open(.tonight) } label: {
                HStack(spacing: Theme.Space.m + 2) {
                    Image(systemName: NavItem.tonight.symbol).font(.system(size: 19, weight: .regular)).frame(width: 24)
                    Text(NavItem.tonight.title).font(Theme.Typography.body)
                    Spacer(minLength: Theme.Space.s)
                    let n = Tonight.shared.planned.count
                    if Tonight.shared.isRunning { Text("Working").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
                    else if n > 0 { Text("\(n) to do").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
                }
                .foregroundStyle(Theme.Palette.text)
                .padding(.horizontal, Theme.Space.m + 2)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .padding(.top, Theme.Space.s + 2)

            Button { router.open(.settings) } label: {
                HStack(spacing: Theme.Space.m + 2) {
                    Image(systemName: NavItem.settings.symbol).font(.system(size: 19, weight: .regular)).frame(width: 24)
                    Text("Settings").font(Theme.Typography.body)
                    Spacer(minLength: Theme.Space.s)
                    if hasModel { GlowDot(color: activity.color, size: 6) }
                    Text(modelLabel).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                .foregroundStyle(Theme.Palette.text)
                .padding(.horizontal, Theme.Space.m + 2)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
        }
        .padding(Theme.Space.m + 2)
        .frame(maxWidth: 480)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .glassPane(Theme.Radius.panel)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    /// "14:02" today, "Mon" this week, "12 Dec" before.
    static func when(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
        if let days = cal.dateComponents([.day], from: d, to: .now).day, days < 7 { return d.formatted(.dateTime.weekday(.abbreviated)) }
        return d.formatted(.dateTime.day().month(.abbreviated))
    }
}

/// Puts the menu over a screen: dims what's behind (tap to close) and opens the pane out of
/// the hamburger, wherever the system put it (top left, or the Duo cover's right column).
struct NavMenuHost: ViewModifier {
    @Environment(AppRouter.self) private var router
    let modelLabel: String
    let hasModel: Bool
    let onNewChat: () -> Void

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { g in
                    let top = g.safeAreaInsets.top
                    let cover = g.safeAreaInsets.trailing > 40   // the cover's clock and buttons sit there
                    if router.menuOpen {
                        ZStack(alignment: .topLeading) {
                            Color.black.opacity(0.4)
                                .ignoresSafeArea()
                                .contentShape(Rectangle())
                                .onTapGesture { router.menuOpen = false }
                                .transition(.opacity)
                                .accessibilityHidden(true)
                            NavMenuPanel(modelLabel: modelLabel, hasModel: hasModel, onNewChat: onNewChat)
                                .padding(.horizontal, Theme.Space.s + 2)
                                .padding(.top, max(Theme.Space.l, top - Theme.Space.m) - top)
                                .transition(.scale(scale: 0.08, anchor: cover ? UnitPoint(x: 1, y: 0.4) : UnitPoint(x: 0.06, y: 0.05))
                                    .combined(with: .opacity))
                        }
                    }
                }
            }
            .animation(Theme.Motion.pane, value: router.menuOpen)
    }
}

// MARK: - iPhone Duo unfolded

/// Bigger type on the Duo's inner screen: the phone's text size, two steps up (Settings →
/// Appearance → Text size still moves both). Without it the big screen reads like a
/// zoomed-out phone.
struct UnfoldedScale: ViewModifier {
    var on = true
    @Environment(\.dynamicTypeSize) private var size
    static let steps = 2

    func body(content: Content) -> some View {
        content.dynamicTypeSize(on ? Self.stepped(size, by: Self.steps) : size)
    }

    /// `n` sizes up, but not into the accessibility sizes unless you're already there.
    static func stepped(_ s: DynamicTypeSize, by n: Int) -> DynamicTypeSize {
        let all = DynamicTypeSize.allCases
        guard let i = all.firstIndex(of: s) else { return s }
        let cap = s >= .accessibility1 ? all.count - 1 : (all.firstIndex(of: .xxxLarge) ?? all.count - 1)
        return all[min(cap, max(i, i + n))]
    }

    /// The phone's own size again, for small print beside a page.
    static func unstepped(_ s: DynamicTypeSize) -> DynamicTypeSize {
        let all = DynamicTypeSize.allCases
        guard let i = all.firstIndex(of: s) else { return s }
        return all[max(0, i - steps)]
    }
}

// MARK: - iPhone Duo rail

/// The unfolded Duo's navigation: a black tab on the right edge of the screen, part of the
/// bezel, with the model's status on top and the pages under it.
struct NavRail: View {
    @Environment(AppRouter.self) private var router
    @Environment(ConversationStore.self) private var store
    @Environment(ChatRunner.self) private var runner
    @State private var activity = ModelActivity.shared
    let onNewChat: () -> Void
    /// there's room for the chat list on the left (else its button opens the Chats page)
    var hasSide = true
    /// the chat list on the left is showing
    @Binding var sideOpen: Bool
    /// how far down the system's clock and battery reach, when they're in the same corner
    var clock: CGFloat?

    private var current: AppPage? { router.path.first }

    var body: some View {
        VStack(spacing: 0) {
            if let clock { Color.clear.frame(height: clock) }
            Spacer(minLength: 0)
            BezelRail(attached: true, spacing: clock == nil ? Theme.Space.s : 3) {
                VStack(spacing: 3) {
                    GlowDot(color: activity.color, size: 7)
                    Text(activity.shortReadout ?? "Ready")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .rolling(activity.shortReadout)
                }
                .frame(width: 60, height: 34)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(activity.phase == nil ? "Model ready" : activity.title)

                railButton("square.and.pencil", "New chat", selected: router.path.isEmpty, action: onNewChat)
                railButton(NavItem.chats.symbol, !hasSide ? "Chats" : sideOpen ? "Hide chats" : "Show chats", selected: current == .library || router.openChat != nil,
                           dot: ChatsNow(runner).waitsForYou(store.conversations)?.dot) {
                    if !hasSide { router.open(.library) }
                    // on a page without the list, go back to where it is
                    else if !SideChats.shows(on: router.path) { router.home(); sideOpen = true }
                    else { sideOpen.toggle() }
                }
                railButton(NavItem.journal.symbol, NavItem.journal.title, selected: current == .journal) { router.open(.journal) }
                railButton(NavItem.companions.symbol, NavItem.companions.title, selected: current == .companions || current?.companion != nil,
                           dot: CompanionStore.shared.hasNew ? Theme.Palette.newReply : nil) {
                    // the list is beside the page: open whoever wrote last
                    if hasSide, let c = CompanionStore.shared.latest { router.open(.companion(c)) } else { router.open(.companions) }
                }
                ForEach([NavItem.create, .browser, .files, .tonight, .settings]) { item in
                    railButton(item.symbol, item.title, selected: current == item.page) { router.open(item.page) }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(width: BezelRail<EmptyView>.width)
    }

    private func railButton(_ symbol: String, _ title: String, selected: Bool, dot: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(.white.opacity(selected ? 1 : 0.55))
                .frame(width: clock == nil ? 48 : 46, height: clock == nil ? 48 : 46)
                .background(Circle().fill(.white.opacity(selected ? 0.14 : 0)))
                .overlay(alignment: .topTrailing) { if let dot { GlowDot(color: dot).padding(Theme.Space.s + 2) } }
                .contentShape(Circle())
        }
        .buttonStyle(.press)
        .accessibilityLabel(title)
        .accessibilityValue(dot == nil ? "" : "New")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Puts the list down the left away, and brings it back: chats and companions alike.
struct SideListButton: View {
    static let key = "hub.sideChats"
    @AppStorage(SideListButton.key) private var out = true
    /// On the list itself, which has no top bar of its own.
    var glass = false

    var body: some View {
        Button { withAnimation(Theme.Motion.page) { out.toggle() } } label: {
            if glass {
                Image(systemName: "sidebar.left").font(.system(size: 19)).foregroundStyle(Theme.Palette.text)
                    .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                    .glassEffect(.regular.interactive(), in: Circle())
                    .contentShape(Circle())
            } else { Image(systemName: "sidebar.left") }
        }
        .accessibilityLabel(out ? "Hide sidebar" : "Show sidebar")
    }
}

/// The way back to the list, in the top bar of the page beside it.
struct SideListReturn: ViewModifier {
    /// The page has a list beside it at all.
    let has: Bool
    @Environment(\.roomForSources) private var room
    @AppStorage(SideListButton.key) private var out = true

    func body(content: Content) -> some View {
        content.toolbar { if has, room, !out { ToolbarItem(placement: .topBarLeading) { SideListButton() } } }
    }
}

/// Your chats down the left of the unfolded Duo, beside Home and the chat that's open.
struct SideChats: View {
    let list: InboxState
    @Environment(AppRouter.self) private var router
    @Environment(ProjectStore.self) private var projects

    /// The list is for getting between chats: pages that need the width go without.
    static func shows(on path: [AppPage]) -> Bool {
        switch path.last {
        case nil, .chat, .answer: return true
        default: return false
        }
    }

    var body: some View {
        ChatRows(list: list, leading: Theme.Space.wideEdge, trailing: Theme.Space.page, current: router.openChat) { router.open(.chat($0)) }
            .safeAreaInset(edge: .top, spacing: 0) { head }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                InboxFoot(list: list, leading: Theme.Space.wideEdge - Theme.Space.xl, trailing: Theme.Space.xl, onNewChat: newChat)
            }
            .frame(width: Theme.Size.sideList)
            .overlay(alignment: .trailing) { Theme.Palette.hairline.frame(width: 1).ignoresSafeArea() }
            .modifier(InboxDialogs(list: list, snoozeSheet: false))
    }

    private var head: some View {
        HStack(spacing: Theme.Space.s) {
            if let p = projects.project(list.project) {
                Button { list.project = nil } label: {
                    HStack(spacing: Theme.Space.s) {
                        Image(systemName: "chevron.backward").font(.system(size: 17, weight: .semibold))
                        Text(p.name).font(Theme.Typography.title).lineLimit(1)
                    }
                    .foregroundStyle(Theme.Palette.text)
                    .frame(minHeight: Theme.Size.iconButton)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityLabel("\(p.name), back to all chats")
            } else {
                InboxTitle(list: list, font: Theme.Typography.title)
            }
            Spacer(minLength: Theme.Space.s)
            Button { list.namingProject = true } label: {
                Image(systemName: "folder.badge.plus").font(.system(size: 19)).foregroundStyle(Theme.Palette.text)
                    .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                    .glassEffect(.regular.interactive(), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.press)
            .accessibilityLabel("New project")
            SideListButton(glass: true).buttonStyle(.press)
        }
        .padding(.leading, Theme.Space.wideEdge).padding(.trailing, Theme.Space.xl)
        .padding(.top, Theme.Space.xl).padding(.bottom, Theme.Space.m)
        .background { Theme.Palette.background.ignoresSafeArea() }
    }

    /// Home's ask box starts a chat; one in a project opens right away.
    private func newChat() {
        if list.project == nil { router.newChat() } else { router.open(.chat(list.newChat())) }
    }
}

// MARK: - Duo cover

/// While a model works, its dot and number under the back button in the cover's right-hand
/// column (there is no island there).
struct CoverStatus: View {
    var enabled = true
    @Environment(ChatRunner.self) private var runner
    @Environment(AppRouter.self) private var router
    @State private var activity = ModelActivity.shared

    var body: some View {
        GeometryReader { g in
            let column = g.safeAreaInsets.trailing
            if enabled, column > 40, g.size.height > g.size.width {
                let on = activity.isBusy || runner.isRunning
                VStack(spacing: Theme.Space.xs) {
                    GlowDot(color: runner.isRunning && !activity.isBusy ? Theme.Glows.thinking.a : activity.color, size: 8)
                    Text(activity.shortReadout ?? "").font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.Palette.text).lineLimit(1).minimumScaleFactor(0.6)
                        .rolling(activity.shortReadout)
                }
                .frame(width: column)
                .opacity(on ? 1 : 0)
                // under the system's clock, battery and back button, which sit a little left of
                // the column's middle (one more button on Create)
                .position(x: g.size.width + column / 2 - 7, y: (router.path.last == .create ? 312 : 252) - g.safeAreaInsets.top)
                .animation(Theme.Motion.quick, value: on)
                .accessibilityHidden(true)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Dynamic Island

/// While a model works, a black band grows out of the Dynamic Island: a dot in the state's
/// colour on the left, the speed or progress on the right. iOS doesn't say where the island
/// is, so it's placed from the screen's top safe area (59–62 pt on island phones, the island
/// 48 pt above it) and only shown in portrait on those.
struct IslandStatus: View {
    /// Told when the band opens or closes: the app hides the status bar while it's open,
    /// as the real island does, so the band doesn't sit on the clock and signal icons.
    var onOpen: (Bool) -> Void = { _ in }
    /// Off on the unfolded Duo (its rail shows the status).
    var enabled = true
    @Environment(ChatRunner.self) private var runner
    @State private var activity = ModelActivity.shared
    /// The screen width an island was seen at. Hiding the status bar can change the top
    /// inset on some screens; remembering keeps the band from flicking on and off.
    @State private var islandWidth: CGFloat?

    private static let islandWidth: CGFloat = 126
    private static let islandHeight: CGFloat = 37
    private static let side: CGFloat = 52

    var body: some View {
        GeometryReader { g in
            // the screen's top inset: where this view starts on screen if it sits inside the
            // safe area, else the inset it overlaps
            let origin = g.frame(in: .global).minY
            let top = max(origin, g.safeAreaInsets.top)
            // island phones have a top inset of about 59-68 pt; notched ones 44-50, and none 20
            let fits = enabled && UIDevice.current.userInterfaceIdiom == .phone && top >= 54 && top <= 76 && g.size.height > g.size.width
            let hasIsland = enabled && (fits || islandWidth == g.size.width)
            let on = hasIsland && (activity.isBusy || runner.isRunning)
            Color.clear
                .onChange(of: fits, initial: true) { _, f in
                    if f { islandWidth = g.size.width } else if islandWidth != g.size.width { islandWidth = nil }
                }
                .onChange(of: on, initial: true) { _, v in onOpen(v) }
            if hasIsland {
                HStack(spacing: 0) {
                    GlowDot(color: runner.isRunning && !activity.isBusy ? Theme.Glows.thinking.a : activity.color, size: 8)
                        .frame(width: Self.side)
                    Spacer(minLength: Self.islandWidth)
                    Text(activity.shortReadout ?? "")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .rolling(activity.shortReadout)
                        .frame(width: Self.side)
                }
                .opacity(on ? 1 : 0)
                .frame(width: on ? Self.islandWidth + Self.side * 2 : Self.islandWidth, height: Self.islandHeight)
                .background(Capsule().fill(.black))
                .opacity(on ? 1 : 0)
                .position(x: g.size.width / 2, y: 11 + Self.islandHeight / 2 - origin)   // the island sits 11 pt from the top
                .animation(.smooth(duration: 0.35), value: on)
                .accessibilityHidden(true)
            }
        }
        .allowsHitTesting(false)
    }
}
