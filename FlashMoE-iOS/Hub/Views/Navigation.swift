/*
 * Navigation.swift — how you get around. Home is the root; a place you go to takes its spot,
 * and what opens inside a place slides in over it (swipe or tap back to return).
 *
 * - Phones: drag the page to the right for your chats and the places (Panel.swift).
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
    @Environment(AppRouter.self) private var router
    @Environment(ConversationStore.self) private var store
    @Environment(ProviderStore.self) private var providers
    @Environment(ChatRunner.self) private var runner

    var body: some View {
        switch page {
        case .chat(let id):
            HubChatView(conversationId: id).id(id)
        case .answer(let id):
            if let s = router.answers[id] {
                AnswerThreadView(session: s, id: id, model: $model, onOpenChat: { router.push(.chat($0)) })
            }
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
            SettingsView()
        case .setting(let p):
            SettingPageView(page: p)
        case .comfy:
            ComfyUIScreen()
        case .tonight:
            TonightView()
        case .style:
            StyleView()
        case .routines: RoutinesView()
        case .offline: OfflineLibraryView()
        case .companions: CompanionsView()
        case .companion(let id): CompanionTalkView(id: id).id(id).modifier(GrownPage(page: page, grew: router.growing == page))
        case .companionAbout(let id): CompanionAboutView(id: id).id(id)
        case .companionSetup(let id, let step): CompanionSetupView(id: id, step: step).id(id)
        case .companionPortrait(let id): CompanionPortraitView(id: id).id(id)
        case .journal: JournalView().modifier(JournalDoor())
        case .journalWrite(let id):
            JournalWriteView(id: id).id(id).modifier(JournalDoor()).modifier(GrownPage(page: page, grew: router.growing == page))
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

/// A page's own NavigationStack when it's shown on its own (a sheet). Pages pushed over
/// Home use Home's stack instead.
struct PageStack<Content: View>: View {
    var own: Bool
    @ViewBuilder var content: Content

    var body: some View {
        if own { NavigationStack { content } } else { content }
    }
}

/// The pages the panel and the rail lead to, in order.
enum NavItem: CaseIterable, Identifiable {
    case journal, companions, create, tonight, browser, files, settings
    /// the ones with a tile in the panel; Settings is at its foot
    static let places: [NavItem] = [.journal, .companions, .create, .tonight, .browser, .files]
    var id: Self { self }
    var title: String {
        switch self {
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
    /// there's room for the chat list on the left (else its button opens the panel)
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
                railButton("bubble.left.and.text.bubble.right", !hasSide ? "Chats" : sideOpen ? "Hide chats" : "Show chats", selected: router.openChat != nil,
                           dot: ChatsNow(runner).waitsForYou(store.conversations)?.dot) {
                    if !hasSide { PanelState.shared.toggle() }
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
    @Bindable var list: InboxState
    @Environment(AppRouter.self) private var router
    @FocusState private var searching: Bool

    /// The list is for getting between chats: pages that need the width go without.
    static func shows(on path: [AppPage]) -> Bool {
        switch path.last {
        case nil, .chat, .answer: return true
        default: return false
        }
    }

    var body: some View {
        ChatRows(list: list, leading: Theme.Space.xxxl, trailing: Theme.Space.xl + Theme.Space.xs, current: router.openChat, open: { router.open(.chat($0)) }) { EmptyView() }
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: Theme.Space.s + 2) {
                    SearchField(text: $list.search, focus: $searching)
                    if !searching { SideListButton(glass: true).buttonStyle(.press).transition(.scale(scale: 0.6).combined(with: .opacity)) }
                }
                .animation(Theme.Motion.quick, value: searching)
                .padding(.leading, Theme.Space.page).padding(.trailing, Theme.Space.xl)
                .padding(.top, Theme.Space.xl).padding(.bottom, Theme.Space.s)
                .background { Theme.Palette.background.ignoresSafeArea() }
            }
            .overlay(alignment: .bottom) { UndoToast(list: list).padding(.bottom, Theme.Space.xxl) }
            .frame(width: Theme.Size.sideList)
            .overlay(alignment: .trailing) { Theme.Palette.hairline.frame(width: 1).ignoresSafeArea() }
            .modifier(InboxDialogs(list: list))
            .onChange(of: router.searchTick) { searching = true }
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
