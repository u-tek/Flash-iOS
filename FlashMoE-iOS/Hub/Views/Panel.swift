/*
 * Panel.swift — what's under every page on a phone and the Duo's cover: search, the places
 * to go and your chats. The page is dragged to the right to see it, and pushed back or
 * tapped to go on where you were. Going somewhere else swaps the page while it's aside.
 *
 * One rule for getting around: right is one step out, left is one step in. A page that
 * opened inside another goes back to it the same way (the system's own swipe); a place goes
 * to the panel. What the list shows is in InboxState, its rows are in ChatRows.
 */

import SwiftUI
import UIKit
import WebKit
import HubKit

// MARK: - where it is

@MainActor
@Observable
final class PanelState {
    static let shared = PanelState()

    /// open, or on its way there
    private(set) var isOpen = false
    /// some of it can be seen
    private(set) var shows = false
    /// how far the page has been moved aside
    private(set) var x: CGFloat = 0
    /// goes up to put the cursor in its search
    private(set) var searchTick = 0

    /// under the page: not on the unfolded Duo, where the list has its own room
    @ObservationIgnored fileprivate(set) var isHere = true
    /// where the page is on the screen right now, on its way or not
    @ObservationIgnored fileprivate var onScreen: CGFloat = 0
    @ObservationIgnored fileprivate var width = Theme.Panel.width
    @ObservationIgnored fileprivate var reducesMotion = false
    /// where on the screen something moves sideways itself
    @ObservationIgnored fileprivate var keeps: [UUID: CGRect] = [:]
    @ObservationIgnored private var from: CGFloat?
    @ObservationIgnored private var past = false
    @ObservationIgnored private var cursor = false

    func open(search: Bool = false, speed: CGFloat = 0) {
        Self.putKeyboardAway()
        isOpen = true
        if search { cursor = true; searchTick += 1 }
        guard !shows else { move(to: width, speed); return }
        shows = true
        // once it's there, or it would begin where it should end up
        Task {
            try? await Task.sleep(for: .milliseconds(20))
            if isOpen, from == nil { move(to: width, speed) }
        }
    }

    func close(speed: CGFloat = 0) {
        guard shows else { return }
        isOpen = false
        move(to: 0, speed)
    }

    func toggle() { isOpen ? close() : open() }
    /// Opened to search: once.
    func takesCursor() -> Bool { defer { cursor = false }; return cursor }

    /// Gone at once: the list has its own room on the unfolded Duo.
    func leave() {
        from = nil
        isOpen = false; shows = false; x = 0
    }

    private func move(to end: CGFloat, _ speed: CGFloat) {
        let way = end - x
        let how = reducesMotion ? Theme.Motion.plain : Theme.Motion.thrown(abs(way) > 1 ? Double(speed / way) : 0)
        withAnimation(how) { x = end } completion: { [self] in
            if !isOpen, from == nil, x == 0 { shows = false }
        }
    }

    // MARK: under a finger

    fileprivate func drag(_ moved: CGFloat) {
        if from == nil {
            Self.putKeyboardAway()
            Feel.ready()
            // caught on its way, it goes on from where it is
            from = onScreen
            past = onScreen > width / 2
            shows = true
        }
        let to = (from ?? 0) + moved
        x = to < 0 ? 0 : to > width ? width + (to - width) * 0.16 : to
        if (x > width / 2) != past { past.toggle(); Feel.notch() }
    }

    fileprivate func drop(_ speed: CGFloat) {
        guard from != nil else { return }
        from = nil
        if x + speed * 0.14 > width / 2 { open(speed: speed) } else { close(speed: speed) }
    }

    fileprivate func isKept(_ p: CGPoint) -> Bool { keeps.values.contains { $0.contains(p) } }

    private static func putKeyboardAway() {
        AskStage.shared.takeCursorOut()
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

extension EnvironmentValues {
    /// The panel is under this page: its top bar opens it. Not where the list has its own room.
    @Entry var hasPanel = false
    /// The list can be seen, so what's at work in it moves.
    @Entry var listMoves = true
}

extension View {
    /// Something that's slid along itself (a chart, a row of choices): a drag on it doesn't
    /// move the page.
    func slidesItself() -> some View { modifier(SlidesItself()) }
}

private struct SlidesItself: ViewModifier {
    @State private var id = UUID()
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { PanelState.shared.keeps[id] = $0 }
            .onDisappear { PanelState.shared.keeps[id] = nil }
    }
}

// MARK: - the page over it

struct PanelHost: ViewModifier {
    /// false on the unfolded Duo, where the list is beside the page
    let on: Bool
    let list: InboxState
    @State private var panel = PanelState.shared
    @Environment(AppRouter.self) private var router
    @Environment(\.isCover) private var cover
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var width: CGFloat { cover ? Theme.Panel.cover : Theme.Panel.width }

    func body(content: Content) -> some View {
        let shows = on && panel.shows
        let x = on ? panel.x : 0
        let part = min(1, max(0, x / width))
        content
            .environment(\.hasPanel, on)
            .accessibilityHidden(shows && panel.isOpen)
            .overlay { if shows { PageAside(part: part, moves: !cover) } }
            // on the cover the page stays and the panel comes over it: the page's buttons are in
            // the clock's column there, which doesn't move
            .modifier(Moved(x: x, moves: !cover))
            .gesture(PagePan(begins: begins, moved: { panel.drag($0) }, ended: { panel.drop($0) }))
            .background(alignment: .leading) {
                if shows, !cover {
                    under
                        .offset(x: reduceMotion ? 0 : (part - 1) * Theme.Panel.slide)
                        .opacity(0.25 + Double(part) * 0.75)
                }
            }
            .background { if shows, !cover { Theme.Palette.background.ignoresSafeArea() } }
            .overlay(alignment: .leading) {
                if shows, cover {
                    under
                        .background { Theme.Palette.background.ignoresSafeArea() }
                        .overlay(alignment: .trailing) { Theme.Palette.hairline.frame(width: 1).ignoresSafeArea() }
                        .offset(x: x - width - 1)
                }
            }
            .onChange(of: width, initial: true) { _, w in
                panel.width = w
                if panel.isOpen { panel.open() }
            }
            .onChange(of: reduceMotion, initial: true) { _, r in panel.reducesMotion = r }
            .onChange(of: on, initial: true) { panel.isHere = on; if !on { panel.leave() } }
    }

    /// A drag on it closes it too, where no row wants it.
    private var under: some View {
        PanelView(list: list)
            .frame(width: width)
            .gesture(PagePan(begins: { !$0 && panel.isOpen }, moved: { panel.drag($0) }, ended: { panel.drop($0) }))
    }

    /// To the right from a place, or either way once it's aside.
    private func begins(_ right: Bool) -> Bool {
        guard on, !FirstLaunch.shared.isUp else { return false }
        if panel.isOpen { return true }
        return right && router.path.count <= 1 && !AskStage.shared.menuOpen
    }
}

/// Moves the page, and remembers where it is while it's on its way.
private struct Moved: ViewModifier, @preconcurrency Animatable {
    var x: CGFloat
    let moves: Bool
    var animatableData: CGFloat {
        get { x }
        set { x = newValue }
    }

    func body(content: Content) -> some View {
        PanelState.shared.onScreen = x
        return content.offset(x: moves ? x : 0)
    }
}

/// The moved page: darker, with its corners rounded by the panel's colour (a mask would have
/// the whole page drawn twice), and a soft edge. Tap it to go back.
private struct PageAside: View {
    let part: CGFloat
    let moves: Bool

    var body: some View {
        let r = Theme.Panel.corner * min(1, part * 6)
        ZStack(alignment: .leading) {
            Theme.Palette.shade.opacity(part)
                .contentShape(Rectangle())
                .onTapGesture { PanelState.shared.close() }
                .allowsHitTesting(PanelState.shared.isOpen)
                .accessibilityElement()
                .accessibilityLabel("Back to the page")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { PanelState.shared.close() }
            if moves {
                VStack(spacing: 0) {
                    Notch().frame(width: r, height: r)
                    Spacer(minLength: 0)
                    Notch().frame(width: r, height: r).scaleEffect(x: 1, y: -1)
                }
                .foregroundStyle(Theme.Palette.background)
                .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .leading) {
            if moves {
                LinearGradient(colors: [.black.opacity(0), .black.opacity(0.16)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 28).offset(x: -28).opacity(part)
                    .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
    }

    /// What's outside a round corner at the top left.
    private struct Notch: Shape {
        func path(in r: CGRect) -> Path {
            Path { p in
                p.move(to: CGPoint(x: r.minX, y: r.minY))
                p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
                p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY), control: CGPoint(x: r.minX + r.width * 0.12, y: r.minY + r.height * 0.12))
                p.closeSubpath()
            }
        }
    }
}

/// The page under a finger. In UIKit, so that scrolling goes on working through it, and so
/// that it can look at what's under the finger first: a strip that can still scroll that way,
/// a web page, a slider and a text being edited keep their own drags.
private struct PagePan: UIGestureRecognizerRepresentable {
    let begins: @MainActor (_ right: Bool) -> Bool
    let moved: @MainActor (CGFloat) -> Void
    let ended: @MainActor (_ speed: CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(begins) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.name = PagePanName.page
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { context.coordinator.begins = begins }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        // in the window: the page moves with the finger, and its own points with it
        switch pan.state {
        case .began: pan.setTranslation(.zero, in: nil); moved(0)
        case .changed: moved(pan.translation(in: nil).x)
        case .ended: ended(pan.velocity(in: nil).x)
        case .cancelled, .failed: ended(0)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var begins: @MainActor (Bool) -> Bool
        init(_ begins: @escaping @MainActor (Bool) -> Bool) { self.begins = begins }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: nil), at = pan.location(in: nil)
            guard abs(v.x) > abs(v.y) * 1.2, begins(v.x > 0) else { return false }
            if PanelState.shared.isOpen { return true }
            return !PanelState.shared.isKept(at) && !ChatWalk.shared.takes(at, right: v.x > 0) && !Self.isTaken(pan.view?.window?.hitTest(at, with: nil), right: v.x > 0)
        }

        /// Something under the finger moves that way itself.
        private static func isTaken(_ hit: UIView?, right: Bool) -> Bool {
            var view = hit
            while let u = view {
                if u is WKWebView || u is UISlider { return true }
                if u.isFirstResponder, u is UITextView || u is UITextField { return true }
                if let s = u as? UIScrollView, s.isScrollEnabled, s.contentSize.width > s.bounds.width + 1 {
                    let start = -s.adjustedContentInset.left, end = s.contentSize.width + s.adjustedContentInset.right - s.bounds.width
                    if right ? s.contentOffset.x > start + 1 : s.contentOffset.x < end - 1 { return true }
                }
                view = u.superview
            }
            return false
        }

        /// The other drags on the page wait to see whether this one is it: a strip at its
        /// start, scrolling, the swipe back.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && !(other.delegate is RowPan.Coordinator)
        }
    }
}

/// Opens the panel, at the top left of every place. A dot when something came in.
struct PanelButton: View {
    @Environment(ConversationStore.self) private var store
    @Environment(ChatRunner.self) private var runner

    var body: some View {
        Button { PanelState.shared.open() } label: {
            Image(systemName: "line.3.horizontal")
                .overlay(alignment: .topTrailing) {
                    if let c = ChatsNow(runner).waitsForYou(store.conversations)?.dot { GlowDot(color: c, size: 7).offset(x: 6, y: -5) }
                }
        }
        .accessibilityLabel("Chats and pages")
    }
}

/// A page opened from the panel is a place: its top bar has the panel's button where a page
/// inside it has the way back.
struct PlaceBar: ViewModifier {
    let page: AppPage
    @Environment(AppRouter.self) private var router
    @Environment(\.hasPanel) private var hasPanel
    /// decided once, or the bar would change while the page leaves
    @State private var isPlace: Bool?

    func body(content: Content) -> some View {
        let place = hasPanel && (isPlace ?? (router.path.first == page))
        content
            .navigationBarBackButtonHidden(place)
            .toolbar { if place { ToolbarItem(placement: .topBarLeading) { PanelButton() } } }
            .onAppear { if isPlace == nil { isPlace = router.path.first == page } }
    }
}

// MARK: - what's in it

struct PanelView: View {
    @Bindable var list: InboxState
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isCover) private var cover
    @State private var panel = PanelState.shared
    /// what the screen keeps free at the bottom
    @State private var inset: CGFloat = 0
    @FocusState private var searching: Bool

    var body: some View {
        ChatRows(list: list, leading: Theme.Panel.edge, trailing: Theme.Panel.edge, current: router.openChat, open: { router.open(.chat($0)) }) {
            if !searching, list.search.isEmpty {
                PlaceTiles().padding(.horizontal, Theme.Panel.edge)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(Theme.Motion.page, value: searching || !list.search.isEmpty)
        .safeAreaInset(edge: .top, spacing: 0) {
            SearchField(text: $list.search, prompt: "Search", focus: $searching)
                .padding(.horizontal, Theme.Panel.edge)
                .padding(.top, cover ? Theme.Panel.edge : Theme.Space.s).padding(.bottom, Theme.Space.m)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { foot }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { inset = $0 }
        .overlay(alignment: .bottom) { UndoToast(list: list).padding(.bottom, Theme.Size.footBar + Theme.Space.xxl) }
        .environment(\.listMoves, !reduceMotion)
        .modifier(InboxDialogs(list: list))
        .onChange(of: panel.searchTick) { if panel.takesCursor() { searching = true } }
        .onAppear { if panel.takesCursor() { searching = true } }
        .onChange(of: panel.isOpen) { if !panel.isOpen { searching = false; list.search = ""; list.openRow = nil } }
    }

    private var foot: some View {
        HStack {
            Button { router.open(.settings) } label: {
                Image(systemName: "gearshape").font(.system(size: 21)).foregroundStyle(Theme.Palette.text)
                    .frame(width: Theme.Size.footBar, height: Theme.Size.footBar)
                    .glassEffect(.regular.interactive(), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.press)
            .accessibilityLabel("Settings")
            Button { router.open(.profiles) } label: {
                Image(systemName: Skin.shared.profile?.symbol ?? "theatermasks").font(.system(size: 20)).foregroundStyle(Theme.Palette.text)
                    .frame(width: Theme.Size.footBar, height: Theme.Size.footBar)
                    .glassEffect(.regular.interactive(), in: Circle())
                    .contentShape(Circle())
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.press)
            .accessibilityLabel("Profiles")
            .accessibilityValue(Skin.shared.profile?.name ?? "Standard")
            Spacer(minLength: Theme.Space.m)
            Button { router.newChat() } label: {
                Label("New chat", systemImage: "square.and.pencil")
                    .font(Theme.Typography.body.weight(.semibold))
                    .foregroundStyle(Theme.Palette.onProminent)
                    .padding(.leading, Theme.Space.xl + 2).padding(.trailing, Theme.Space.xl + 6)
                    .frame(height: Theme.Size.footBar)
                    .background(Theme.Palette.prominent, in: Pill())
                    .contentShape(Pill())
            }
            .buttonStyle(.press)
        }
        .padding(.horizontal, Theme.Panel.edge)
        .padding(.top, Theme.Space.m).padding(.bottom, AskBar.gap(under: inset))   // where the ask box stands
        .background(alignment: .top) { FootShade() }
    }
}

/// The page's colour under what stands at its foot, fading out over the rows above.
struct FootShade: View {
    private let fade: CGFloat = 56
    var body: some View {
        Theme.Palette.background.ignoresSafeArea()
            .overlay(alignment: .top) {
                LinearGradient(colors: [Theme.Palette.background.opacity(0), Theme.Palette.background], startPoint: .top, endPoint: .bottom)
                    .frame(height: fade).offset(y: -fade)
            }
            .allowsHitTesting(false)
    }
}

/// Where there is to go. Each shows a little of what's there.
struct PlaceTiles: View {
    @Environment(AppRouter.self) private var router
    @Environment(ConversationStore.self) private var store
    @Environment(\.isCover) private var cover

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Space.s + 2), count: cover ? max(6, NavItem.places.count) : 3), spacing: Theme.Space.s + 2) {
            ForEach(NavItem.places) { item in
                Button { router.open(item.page) } label: { tile(item) }
                    .buttonStyle(.press)
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(router.path.first == item.page ? .isSelected : [])
            }
        }
        .padding(.bottom, Theme.Space.s)
    }

    private func tile(_ item: NavPlace) -> some View {
        let shape = RoundedRectangle(cornerRadius: cover ? 17 : 20, style: .continuous)
        let picture = item.item == .create && !cover ? latest : nil
        return VStack(alignment: .leading, spacing: 0) {
            inside(item).frame(height: 26)
            if !cover {
                Spacer(minLength: 0)
                Text(item.title).font(Theme.Typography.meta.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .foregroundStyle(picture == nil ? Theme.Palette.text : .white)
        .padding(.horizontal, cover ? 0 : Theme.Space.m).padding(.vertical, cover ? 0 : Theme.Space.m)
        .frame(maxWidth: .infinity, alignment: cover ? .center : .leading)
        .frame(height: cover ? Theme.Size.placeSmall : Theme.Size.place)
        .background {
            if let picture {
                AttachmentThumb(attachment: picture, side: 100)
                    .overlay { LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom) }
            } else { Theme.Palette.surface }
        }
        .clipShape(shape)
        .overlay { if router.path.first == item.page { shape.strokeBorder(Theme.Palette.text, lineWidth: 1.5) } }
        .contentShape(shape)
    }

    @ViewBuilder private func inside(_ item: NavPlace) -> some View {
        switch item.item {
        case .journal where !cover && !JournalStore.shared.days.isEmpty: week
        case .companions where !CompanionStore.shared.shown.isEmpty && !cover: faces
        case .tonight:
            HStack(spacing: 0) {
                symbol(item)
                let n = Tonight.shared.planned.count
                if n > 0, !cover {
                    Spacer(minLength: 0)
                    Text("\(n)").font(Theme.Typography.body.weight(.semibold)).monospacedDigit().rolling("\(n)")
                }
            }
        default:
            symbol(item).overlay(alignment: .topTrailing) {
                if item.item == .companions, CompanionStore.shared.hasNew { GlowDot(color: Theme.Palette.newReply).offset(x: 4, y: -2) }
            }
        }
    }

    @ViewBuilder private func symbol(_ item: NavPlace) -> some View {
        if item.isTeacher { LearnMark(side: 28).learnSpot() } else { Image(systemName: item.symbol).font(.system(size: 19)) }
    }

    /// The last seven days: full where something was written.
    private var week: some View {
        let days = JournalStore.shared.days, today = JournalCounts.day(Date())
        return HStack(spacing: 3) {
            ForEach((0..<7).reversed(), id: \.self) { back in
                let d = Calendar.current.date(byAdding: .day, value: -back, to: today) ?? today
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(Theme.Palette.text.opacity((days[d] ?? 0) > 0 ? 0.95 : 0.2))
                    .frame(width: 7, height: 7)
            }
        }
    }

    private var faces: some View {
        HStack(spacing: -7) {
            ForEach(CompanionStore.shared.shown.prefix(3)) { c in
                CompanionFace(companion: c, side: 26).frame(width: 26, height: 26).clipShape(Circle())
                    .overlay { Circle().strokeBorder(Theme.Palette.background, lineWidth: 1.5) }
            }
            if CompanionStore.shared.hasNew { GlowDot(color: Theme.Palette.newReply).padding(.leading, Theme.Space.m + 3) }
        }
    }

    /// The newest picture made in Create.
    private var latest: Attachment? {
        guard let c = store.conversations.first(where: \.isPictureStudio) else { return nil }
        for m in c.messages.reversed() {
            for p in m.parts.reversed() { if case .generatedImage(let a) = p { return a } }
        }
        return nil
    }
}

/// Lets a plain UUID drive `.sheet(item:)`.
struct IdentifiedUUID: Identifiable { let id: UUID }
