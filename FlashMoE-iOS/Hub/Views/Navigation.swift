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
        case .compare(let id):
            CompareView(chat: id).id(id)
        case .chatPicture(let id): ChatPicturePage(first: id).id(id)
        case .create:
            CreateView()   // pictures or widgets
        case .edit(let id):
            if let s = PictureSessions.shared.session(id) { PictureEditorView(session: s).id(id) }
        case .site(let id):
            SitePage(id: id).id(id).modifier(GrownPage(page: page, grew: router.growing == page))
        case .browser:
            BrowserView(onAsk: ask)
                .navigationTitle(NavItem.browser.title)
                .navigationBarTitleDisplayMode(.inline)
        case .files:
            LibraryView(onOpenChat: { router.push(.chat($0)) }, standalone: false)
        case .folder(let url): WorkspaceView(dir: url, inPages: true).id(url)
        case .file(let ref): FilePage(ref: ref).id(ref)
        case .recording(let id): RecordingPage(id: id).id(id)
        case .console(let id): ConsolePage(id: id).id(id)
        case .pcScreen: PCScreenPage()
        case .settings:
            SettingsView()
        case .setting(let p):
            SettingPageView(page: p)
        case .outbox: OutboxView()
        case .sent(let e): SentView(entry: e).id(e.id)
        case .comfy:
            ComfyUIScreen()
        case .tonight:
            TonightView()
        case .looseEnds: LooseEndsView()
        case .style:
            StyleView()
        case .offline: OfflineLibraryView()
        case .quiz(let id): QuizPage(id: id).id(page)
        case .exam: ExamView()
        case .examRound(let id): ExamRoundView(id: id).id(id)
        case .companions: CompanionsView()
        case .companion(let id): CompanionTalkView(id: id).id(id).modifier(GrownPage(page: page, grew: router.growing == page))
        case .companionAbout(let id): CompanionAboutView(id: id).id(id)
        case .companionSetup(let id): CompanionSetupView(id: id).id(id)
        case .learn: LearnPage()
        case .learnAbout: LearnAboutView()
        case .journal: JournalView().modifier(JournalDoor())
        case .journalWrite(let id):
            JournalWriteView(id: id).id(id).modifier(JournalDoor()).modifier(GrownPage(page: page, grew: router.growing == page))
        case .journalCare: JournalCareView()
        case .journalEntry(let id): JournalEntryView(id: id).id(id).modifier(JournalDoor())
        case .journalAsk: JournalAskView().modifier(JournalDoor())
        case .journalMonth: JournalMonthView().modifier(JournalDoor())
        case .journalEarlier: JournalEarlierView().modifier(JournalDoor())
        case .profiles: ProfilesView()
        case .profile(let id): ProfilePage(id: id).id(id)
        case .changes: ChangesView()
        case .change(let id): ChangePage(id: id).id(id)
        case .made(let id): MadePage(id: id).id(id)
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
enum NavItem: String, CaseIterable, Identifiable {
    case journal, companions, create, learn, tonight, browser, files, settings
    /// The ones with a tile in the panel (Settings is at its foot), with the pages of the profile
    /// that's on, and in its order.
    static var places: [NavPlace] {
        guard let p = Skin.shared.profile else { return [.journal, .companions, .create, .learn, .tonight, .browser, .files].map { NavPlace($0) } }
        return p.shownPlaces.compactMap { id in
            NavItem(rawValue: id).map { NavPlace($0) } ?? p.pages.first { $0.id == id }.map { NavPlace(id: id, title: p.title(of: id), symbol: p.places.symbols[id] ?? $0.symbol ?? "doc", page: .made(id)) }
        }
    }
    var id: Self { self }
    /// a profile may call it something else
    var title: String { Skin.shared.profile?.places.names[rawValue] ?? own }
    var symbol: String { Skin.shared.profile?.places.symbols[rawValue] ?? ownSymbol }
    private var own: String {
        switch self {
        case .journal: return "Journal"
        case .companions: return "Companions"
        case .create: return "Create"
        case .learn: return "Learn"
        case .browser: return "Browser"
        case .files: return "Files"
        case .tonight: return "Tonight"
        case .settings: return "Settings"
        }
    }
    private var ownSymbol: String {
        switch self {
        case .journal: return "book.closed"
        case .companions: return "heart"
        case .create: return "paintbrush.pointed"
        case .learn: return "drop.fill"   // drawn where there's room for it (LearnMark)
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
        case .learn: return .learn
        case .browser: return .browser
        case .files: return .files
        case .tonight: return .tonight
        case .settings: return .settings
        }
    }
}

/// Somewhere to go: one of the app's places, or a page that was made for a profile.
struct NavPlace: Identifiable {
    let id: String, title: String, symbol: String, page: AppPage
    var item: NavItem?

    init(id: String, title: String, symbol: String, page: AppPage) { self.id = id; self.title = title; self.symbol = symbol; self.page = page }
    init(_ i: NavItem) { id = i.rawValue; title = i.title; symbol = i.symbol; page = i.page; item = i }

    /// The teacher is its picture, unless a profile gave it another one.
    @MainActor var isTeacher: Bool { item == .learn && Skin.shared.profile?.places.symbols[id] == nil }
}

// MARK: - status

extension ModelActivity {
    /// A model is at work: a language model, or one making a picture or a song.
    var isBusy: Bool { phase != nil || PhoneWork.isMaking }

    /// The state's colour: loading, reading, thinking, writing, a picture, or ready.
    var color: Color {
        switch phase {
        case .loading: return Theme.Glows.loading.a
        case .reading: return Theme.Glows.reading.a
        case .thinking: return Theme.Glows.thinking.a
        case .writing: return Theme.Glows.writing.a
        case nil: return PhoneWork.isMaking ? Theme.Glows.image.a : Theme.Glows.ready.a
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
            if case .making(let stage, let part)? = SongMaker.shared.phase { return Songs.percent(Songs.whole(stage, part)) }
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
    /// fills up while the phone loads a model
    var loads = false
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
            .background { if loads { LoadingFill() } }
            .glassEffect(.regular.interactive(), in: Pill())
            .contentShape(Pill())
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

/// As much of the pill as has been loaded, or a band going across while that isn't known.
private struct LoadingFill: View {
    private let activity = ModelActivity.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let on = activity.phase == .loading
        GeometryReader { g in
            if on, let share = activity.progress {
                Rectangle().fill(Theme.Palette.selected).frame(width: g.size.width * CGFloat(share))
                    .animation(.smooth(duration: 0.4), value: share)
            } else if on, reduceMotion {
                Rectangle().fill(Theme.Palette.selected.opacity(0.6))
            } else if on { Band(width: g.size.width) }
        }
        .clipShape(Pill())
        .animation(Theme.Motion.page, value: on)
        .allowsHitTesting(false)
    }

    private struct Band: View {
        let width: CGFloat
        @State private var across = false
        var body: some View {
            LinearGradient(colors: [.clear, Theme.Palette.selected, .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: width * 0.7)
                .offset(x: across ? width : -width * 0.7)
                .onAppear { withAnimation(.easeInOut(duration: 1.3).repeatForever(autoreverses: false)) { across = true } }
        }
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
/// bezel, with the model's status on top, the pages under it and a thermometer beside them.
struct NavRail: View {
    @Environment(AppRouter.self) private var router
    @Environment(ConversationStore.self) private var store
    @Environment(ChatRunner.self) private var runner
    @State private var activity = ModelActivity.shared
    @State private var watch = HeatWatch.shared
    let onNewChat: () -> Void
    /// there's room for the chat list on the left (else its button opens the panel)
    var hasSide = true
    /// the chat list on the left is showing
    @Binding var sideOpen: Bool
    /// how far down the system's clock and battery reach, when they're in the same corner
    var clock: CGFloat?

    /// the button under a finger that slides along the rail
    @State private var over: String?
    @State private var frames: [String: CGRect] = [:]
    @Namespace private var mark

    private struct Item: Identifiable {
        let id: String, symbol: String, title: String
        /// the teacher stands there herself
        var isTeacher = false
        var dot: Color?
        let go: () -> Void
    }

    private var current: AppPage? { router.path.first }
    /// with every place on it there's no room to spare
    private var isTight: Bool { clock != nil || Self.places.count > 7 }
    private var side: CGFloat { isTight ? 44 : 48 }

    /// the thermometer's tube and the gap to the buttons
    private static let tubeRoom: CGFloat = 15
    private var items: [Item] {
        var all = [Item(id: "new", symbol: "square.and.pencil", title: "New chat", go: onNewChat),
         Item(id: "chats", symbol: "bubble.left.and.text.bubble.right", title: !hasSide ? "Chats" : sideOpen ? "Hide chats" : "Show chats",
              dot: ChatsNow(runner).waitsForYou(store.conversations)?.dot) {
             if !hasSide { PanelState.shared.toggle() }
             // on a page without the list, go back to where it is
             else if !SideChats.shows(on: router.path) { router.home(); sideOpen = true }
             else { sideOpen.toggle() }
         },
        ]
        all += Self.places.map { p in
            Item(id: p.id, symbol: p.symbol, title: p.title, isTeacher: p.isTeacher, dot: p.item == .companions && CompanionStore.shared.hasNew ? Theme.Palette.newReply : nil) {
                // the list is beside the page: open whoever wrote last
                if p.item == .companions, hasSide, let c = CompanionStore.shared.latest { router.open(.companion(c)) } else { router.open(p.page) }
            }
        }
        return all
    }

    /// As many as there's room for; without a profile in an order of the rail's own.
    private static var places: [NavPlace] {
        let all = Skin.shared.profile == nil ? [NavItem.journal, .companions, .learn, .create, .browser, .files, .tonight].map { NavPlace($0) } : NavItem.places
        return Array(all.prefix(7)) + [NavPlace(.settings)]
    }

    /// Where you are.
    private var here: String? {
        if router.path.isEmpty { return "new" }
        if router.openChat != nil { return "chats" }
        if current?.companion != nil { return NavItem.companions.rawValue }
        return Self.places.first { $0.page == current }?.id
    }

    var body: some View {
        let items = self.items
        VStack(spacing: 0) {
            if let clock { Color.clear.frame(height: clock) }
            Spacer(minLength: 0)
            BezelRail(attached: true, spacing: isTight ? 3 : Theme.Space.s) {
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

                VStack(spacing: isTight ? 3 : Theme.Space.s) { ForEach(items) { button($0) } }
                    .coordinateSpace(.named("rail"))
                    .contentShape(Rectangle())
                    .highPriorityGesture(slide(items))
                    .overlay(alignment: .topLeading) { label(items) }
                    .padding(.leading, Self.tubeRoom)
                    .overlay(alignment: .leading) { HeatTube(heat: watch.heat) }   // as tall as the buttons

                Text(watch.heat.word)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .contentTransition(.opacity)
                    .animation(Theme.Motion.quick, value: watch.heat)
                    .frame(width: 60, height: 14)
                    .accessibilityLabel("Phone temperature")
                    .accessibilityValue(watch.heat.word)
            }
            Spacer(minLength: 0)
        }
        .frame(width: BezelRail<EmptyView>.width)
    }

    private func button(_ i: Item) -> some View {
        let isHere = i.id == here, isMarked = i.id == (over ?? here)
        return Button(action: i.go) {
            Group {
                if i.isTeacher { LearnMark(side: 26) } else { Image(systemName: i.symbol).font(.system(size: 20, weight: .regular)) }
            }
                .foregroundStyle(.white.opacity(isMarked ? 1 : 0.55))
                .scaleEffect(over == i.id ? 1.12 : 1)
                .frame(width: side, height: side)
                .background { if isMarked { Circle().fill(.white.opacity(over == nil ? 0.14 : 0.24)).matchedGeometryEffect(id: "mark", in: mark) } }
                .overlay(alignment: .topTrailing) { if let dot = i.dot { GlowDot(color: dot).padding(Theme.Space.s + 2) } }
                .contentShape(Circle())
        }
        .buttonStyle(.press)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("rail")) } action: { frames[i.id] = $0 }
        .animation(Theme.Motion.quick, value: isMarked)
        .accessibilityLabel(i.title)
        .accessibilityValue(i.dot == nil ? "" : "New")
        .accessibilityAddTraits(isHere ? .isSelected : [])
    }

    /// Slide along the rail to see what each one is; let go on it to go there. Off to the side, nothing.
    private func slide(_ items: [Item]) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named("rail"))
            .onChanged { g in
                let at = abs(g.location.x - side / 2) > 110 ? nil
                    : items.min { abs((frames[$0.id]?.midY ?? .infinity) - g.location.y) < abs((frames[$1.id]?.midY ?? .infinity) - g.location.y) }?.id
                guard at != over else { return }
                if at != nil { Feel.notch() }
                withAnimation(Theme.Motion.quick) { over = at }
            }
            .onEnded { _ in
                let to = items.first { $0.id == over }
                withAnimation(Theme.Motion.quick) { over = nil }
                if let to { Feel.tick(); to.go() }
            }
    }

    @ViewBuilder private func label(_ items: [Item]) -> some View {
        if let i = items.first(where: { $0.id == over }), let f = frames[i.id] {
            Text(i.title).font(Theme.Typography.heading).foregroundStyle(Theme.Palette.text)
                .padding(.horizontal, Theme.Space.l).frame(height: 40)
                .glassEffect(.regular, in: Pill())
                .contentTransition(.opacity)
                .fixedSize()
                .frame(width: 0, alignment: .trailing)   // out to the left of the rail
                .offset(x: -Theme.Space.xxl - Self.tubeRoom / 2, y: f.midY - 20)
                .transition(.scale(scale: 0.7, anchor: .trailing).combined(with: .opacity))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// How wide the list down the left is.
@MainActor
@Observable
final class SideRoom {
    static let shared = SideRoom()
    private static let key = "hub.sideWidth"
    var width: CGFloat

    private init() {
        let w = UserDefaults.standard.double(forKey: Self.key)
        width = Theme.Size.sideListRange.contains(w) ? w : Theme.Size.sideList
    }

    func keep() { UserDefaults.standard.set(Double(width), forKey: Self.key) }
}

/// The list down the left: as wide as you drag its edge, and put away when that's dragged
/// far to the left.
struct SidePane: ViewModifier {
    /// it can be put away (Settings' can't: it's the way around in there)
    var folds = true
    @AppStorage(SideListButton.key) private var out = true
    @State private var room = SideRoom.shared
    /// its width while the finger is on the edge, and before
    @State private var held: CGFloat?
    @State private var from: CGFloat = 0
    @State private var folding = false
    /// the Duo partly folded: it ends on the fold, and stays there
    @Environment(\.foldPane) private var atFold

    func body(content: Content) -> some View {
        let w = atFold ?? held ?? room.width, least = Theme.Size.sideListRange.lowerBound
        content
            .frame(width: max(w, least))
            .opacity(folding ? 0.35 : 1)
            .frame(width: w, alignment: .leading)
            .overlay(alignment: .trailing) { Theme.Palette.hairline.frame(width: 1).ignoresSafeArea() }
            .overlay(alignment: .trailing) { if atFold == nil { edge } }
    }

    private var edge: some View {
        Pill().fill(held == nil ? Theme.Palette.textTertiary.opacity(0.5) : Theme.Palette.text)
            .frame(width: 4, height: held == nil ? 34 : 52)
            .padding(.trailing, Theme.Space.s)
            .frame(width: 22, alignment: .trailing)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { g in
                        if held == nil { from = room.width; Feel.ready() }
                        let to = from + g.translation.width, range = Theme.Size.sideListRange
                        held = to > range.upperBound ? range.upperBound + (to - range.upperBound) * 0.12
                            : folds ? max(60, to) : max(range.lowerBound - 10, to)
                        let f = folds && to < Theme.Size.sideListFolds
                        if f != folding { Feel.notch(); withAnimation(Theme.Motion.quick) { folding = f } }
                    }
                    .onEnded { _ in
                        let range = Theme.Size.sideListRange
                        let away = folding
                        withAnimation(Theme.Motion.page) {
                            if away { out = false } else { room.width = min(range.upperBound, max(range.lowerBound, held ?? room.width)) }
                            held = nil; folding = false
                        }
                        room.keep()
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("Width of the list")
            .accessibilityAdjustableAction { d in
                let by: CGFloat = d == .increment ? 30 : -30
                room.width = min(Theme.Size.sideListRange.upperBound, max(Theme.Size.sideListRange.lowerBound, room.width + by))
                room.keep()
            }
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
        case nil, .chat, .answer, .chatPicture: return true
        default: return false
        }
    }

    var body: some View {
        ChatRows(list: list, leading: Theme.Space.page, trailing: Theme.Panel.edge, current: router.openChat, open: { router.open(.chat($0)) }) { EmptyView() }
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: Theme.Space.s + 2) {
                    SearchField(text: $list.search, focus: $searching)
                    if !searching { SideListButton(glass: true).buttonStyle(.press).transition(.scale(scale: 0.6).combined(with: .opacity)) }
                }
                .animation(Theme.Motion.quick, value: searching)
                .padding(.leading, Theme.Space.page).padding(.trailing, Theme.Panel.edge)
                .padding(.top, Theme.Space.xl).padding(.bottom, Theme.Space.s)
                .background { Backdrop().ignoresSafeArea() }
            }
            .overlay(alignment: .bottom) { UndoToast(list: list).padding(.bottom, Theme.Space.xxl) }
            .modifier(SidePane())
            .modifier(InboxDialogs(list: list))
            .onChange(of: router.searchTick) { searching = true }
    }
}

// MARK: - Duo cover

/// While a model works, its dot and number at the foot of the cover's right-hand column, level
/// with the ask box (there is no island there, and the page's buttons are at the top). Not
/// while the chat's own status line can be seen.
struct CoverStatus: View {
    var enabled = true
    @Environment(ChatRunner.self) private var runner
    @State private var activity = ModelActivity.shared

    var body: some View {
        GeometryReader { g in
            let column = g.safeAreaInsets.trailing
            if enabled, g.isDuoCover {
                let on = (activity.isBusy || runner.isRunning) && !activity.isInView
                VStack(spacing: Theme.Space.xs) {
                    GlowDot(color: runner.isRunning && !activity.isBusy ? Theme.Glows.thinking.a : activity.color, size: 8)
                    Text(activity.shortReadout ?? "").font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.Palette.text).lineLimit(1).minimumScaleFactor(0.6)
                        .rolling(activity.shortReadout)
                }
                .frame(width: column)
                .opacity(on ? 1 : 0)
                // the system's buttons sit a little left of the column's middle
                .position(x: g.size.width + column / 2 - 7, y: g.size.height - AskBar.gap(under: g.safeAreaInsets.bottom) - Theme.Size.footBar / 2)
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
                .background(Pill().fill(.black))
                .opacity(on ? 1 : 0)
                .position(x: g.size.width / 2, y: 11 + Self.islandHeight / 2 - origin)   // the island sits 11 pt from the top
                .animation(.smooth(duration: 0.35), value: on)
                .accessibilityHidden(true)
            }
        }
        .allowsHitTesting(false)
    }
}
