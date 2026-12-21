/*
 * Navigation.swift — how you get around. Home is the root; every other page slides in
 * over it (swipe from the left edge or tap back to return).
 *
 * - Phones: the hamburger on Home drops a glass menu from the top (NavMenuPanel).
 * - iPhone Duo unfolded: a black rail on the right edge that reads as part of the bezel
 *   (NavRail), with the model's status at its top.
 * - Phones with a Dynamic Island: while a model works, a black band grows out of the
 *   island with a dot in the state's colour and its speed (IslandStatus).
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
    @Binding var focus: AnswerFocus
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
                AnswerThreadView(session: s, model: $model, focus: $focus, onOpenChat: { router.push(.chat($0)) })
            }
        case .library:
            ChatListView(onOpen: { router.push(.chat($0)) })
        case .create:
            ImageStudioView(standalone: false)
        case .browser:
            BrowserView(onAsk: ask)
                .navigationTitle("Browser")
                .navigationBarTitleDisplayMode(.inline)
        case .files:
            LibraryView(onOpenChat: { router.push(.chat($0)) }, standalone: false)
        case .settings:
            SettingsView(standalone: false)
        }
    }

    /// "Ask AI" from the browser: a new chat with the page attached.
    private func ask(_ text: String, _ attachment: Attachment?) {
        let id = store.create(model: providers.resolvedDefault(), toolsEnabled: true)
        router.push(.chat(id))
        runner.send(text, attachments: attachment.map { [$0] } ?? [], in: id)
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
    case chats, create, browser, files, settings
    var id: Self { self }
    var title: String {
        switch self {
        case .chats: return "Chats"
        case .create: return "Create"
        case .browser: return "Browser"
        case .files: return "Files"
        case .settings: return "Settings"
        }
    }
    var symbol: String {
        switch self {
        case .chats: return "clock.arrow.circlepath"
        case .create: return "paintbrush.pointed"
        case .browser: return "safari"
        case .files: return "folder"
        case .settings: return "gearshape"
        }
    }
    var page: AppPage {
        switch self {
        case .chats: return .library
        case .create: return .create
        case .browser: return .browser
        case .files: return .files
        case .settings: return .settings
        }
    }
}

// MARK: - status

extension ModelActivity {
    /// The state's colour: loading, reading, thinking, writing, or ready.
    var color: Color {
        switch phase {
        case .loading: return Theme.Glows.loading.a
        case .reading: return Theme.Glows.reading.a
        case .thinking: return Theme.Glows.thinking.a
        case .writing: return Theme.Glows.writing.a
        case nil: return Theme.Glows.ready.a
        }
    }

    /// A few characters for small places: "18.4", "120/340", "…".
    var shortReadout: String? {
        guard phase != nil else { return nil }
        guard let r = readout else { return phase == .loading ? "…" : nil }
        return r.replacingOccurrences(of: " tok/s", with: "")
    }
}

/// The model at the top of a chat or answer, with a dot in the colour of what it's doing;
/// tap to change it.
struct ModelTitle: View {
    let label: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.s) {
                GlowDot(color: color, size: 7)
                Text(ModelTitle.short(label)).font(Theme.Typography.meta.weight(.medium)).foregroundStyle(Theme.Palette.text)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: 220)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
            .padding(.horizontal, Theme.Space.xs)
        }
        .accessibilityLabel("Model: \(label)")
        .accessibilityHint("Changes the model")
    }

    /// A model's name for the title: no owner ("org/"), no file format or quant suffix;
    /// the full name is in the picker.
    static func short(_ name: String) -> String {
        var s = name.components(separatedBy: " · ").first ?? name
        if let slash = s.lastIndex(of: "/") { s = String(s[s.index(after: slash)...]) }
        for suffix in ["-GGUF", "-gguf", "_GGUF", ".gguf", "-MLX", "-mlx", "-4bit", "-8bit"] where s.hasSuffix(suffix) {
            s.removeLast(suffix.count)
        }
        return s.isEmpty ? name : s
    }
}

// MARK: - phone menu

/// The Home menu: a glass pane that drops from the top, about 60% of the screen, with a
/// new chat, your latest chats, the other pages and Settings.
struct NavMenuPanel: View {
    @Environment(AppRouter.self) private var router
    @Environment(ConversationStore.self) private var store
    @Environment(ProviderStore.self) private var providers
    @State private var activity = ModelActivity.shared
    let modelLabel: String
    let hasModel: Bool
    let onNewChat: () -> Void

    private var recent: [Conversation] {
        Array(store.conversations.filter { !$0.messages.isEmpty }.sorted { $0.updatedAt > $1.updatedAt }.prefix(5))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            HStack {
                Button { router.menuOpen = false } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .regular))
                        .foregroundStyle(Theme.Palette.text)
                        .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close menu")
                Spacer()
                Button(action: onNewChat) {
                    Label("New chat", systemImage: "square.and.pencil")
                }
                .buttonStyle(.prominent)
            }

            VStack(alignment: .leading, spacing: 0) {
                Text("Recent").monoLabel(Theme.Palette.textTertiary).padding(.bottom, Theme.Space.s)
                if recent.isEmpty {
                    Text("Your chats and searches show up here.")
                        .font(Theme.Typography.rowDetail).foregroundStyle(Theme.Palette.textSecondary)
                        .padding(.vertical, Theme.Space.s)
                }
                ForEach(recent) { c in
                    Button { router.open(.chat(c.id)) } label: {
                        HStack(spacing: Theme.Space.m) {
                            Text(c.title).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).lineLimit(1)
                            Spacer(minLength: Theme.Space.s)
                            Text(Self.when(c.updatedAt)).monoLabel(Theme.Palette.textTertiary)
                        }
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Button { router.open(.library) } label: {
                    HStack(spacing: Theme.Space.xs) {
                        Text("All chats")
                        Image(systemName: "chevron.forward").font(.caption2.weight(.semibold))
                    }
                    .font(Theme.Typography.rowDetail.weight(.medium))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: Theme.Space.s) {
                ForEach([NavItem.create, .browser, .files]) { item in
                    Button { router.open(item.page) } label: {
                        VStack(alignment: .leading, spacing: Theme.Space.s) {
                            Image(systemName: item.symbol).font(.system(size: 18, weight: .regular)).frame(height: 22)   // same height, so the labels line up
                            Text(item.title).font(Theme.Typography.rowDetail.weight(.medium))
                        }
                        .foregroundStyle(Theme.Palette.text)
                        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                        .padding(.horizontal, Theme.Space.m)
                        .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 0)

            Button { router.open(.settings) } label: {
                HStack(spacing: Theme.Space.m) {
                    Image(systemName: NavItem.settings.symbol).font(.system(size: 16, weight: .regular))
                    Text("Settings").font(Theme.Typography.rowTitle)
                    Spacer(minLength: Theme.Space.s)
                    if hasModel { GlowDot(color: activity.color, size: 6) }
                    Text(modelLabel).lineLimit(1).monoLabel(Theme.Palette.textTertiary)
                }
                .foregroundStyle(Theme.Palette.text)
                .padding(.vertical, Theme.Space.s)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.top, Theme.Space.s)
        .padding(.bottom, Theme.Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .glassEffect(.regular.tint(Theme.Palette.background.opacity(0.55)),
                     in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
    }

    /// "14:02" today, "Mon" this week, "12 Dec" before.
    static func when(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
        if let days = cal.dateComponents([.day], from: d, to: .now).day, days < 7 { return d.formatted(.dateTime.weekday(.abbreviated)) }
        return d.formatted(.dateTime.day().month(.abbreviated))
    }
}

/// Puts the menu over a screen: dims what's behind (tap to close) and drops the pane.
struct NavMenuHost: ViewModifier {
    @Environment(AppRouter.self) private var router
    let modelLabel: String
    let hasModel: Bool
    let onNewChat: () -> Void

    func body(content: Content) -> some View {
        content
            .overlay {
                if router.menuOpen {
                    GeometryReader { g in
                        ZStack(alignment: .top) {
                            Color.black.opacity(0.3)
                                .ignoresSafeArea()
                                .onTapGesture { router.menuOpen = false }
                                .transition(.opacity)
                            NavMenuPanel(modelLabel: modelLabel, hasModel: hasModel, onNewChat: onNewChat)
                                .frame(height: min(g.size.height - Theme.Space.l, max(440, g.size.height * 0.62)))
                                .padding(.horizontal, Theme.Space.s)
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }
                    }
                }
            }
            .animation(.smooth(duration: 0.28), value: router.menuOpen)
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
}

// MARK: - iPhone Duo rail

/// The unfolded Duo's navigation: a black tab on the right edge of the screen, part of the
/// bezel, with the model's status on top and the pages under it.
struct NavRail: View {
    @Environment(AppRouter.self) private var router
    @State private var activity = ModelActivity.shared
    let onNewChat: () -> Void

    private var current: AppPage? { router.path.first }

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            BezelRail(attached: true) {
                VStack(spacing: 3) {
                    GlowDot(color: activity.color, size: 7)
                    Text(activity.shortReadout ?? "Ready")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(height: 30)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(activity.phase == nil ? "Model ready" : activity.title)

                railButton("square.and.pencil", "New chat", selected: router.path.isEmpty, action: onNewChat)
                ForEach(NavItem.allCases) { item in
                    railButton(item.symbol, item.title, selected: current == item.page) { router.open(item.page) }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(width: BezelRail<EmptyView>.width)
    }

    private func railButton(_ symbol: String, _ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(.white.opacity(selected ? 1 : 0.55))
                .frame(width: 48, height: 48)
                .background(Circle().fill(.white.opacity(selected ? 0.14 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
            let on = hasIsland && (activity.phase != nil || runner.isRunning)
            Color.clear
                .onChange(of: fits, initial: true) { _, f in
                    if f { islandWidth = g.size.width } else if islandWidth != g.size.width { islandWidth = nil }
                }
                .onChange(of: on, initial: true) { _, v in onOpen(v) }
            if hasIsland {
                HStack(spacing: 0) {
                    GlowDot(color: runner.isRunning && activity.phase == nil ? Theme.Glows.thinking.a : activity.color, size: 8)
                        .frame(width: Self.side)
                    Spacer(minLength: Self.islandWidth)
                    Text(activity.shortReadout ?? "")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1).minimumScaleFactor(0.6)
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
