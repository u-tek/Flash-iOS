/*
 * Panel.swift — the menu of a phone and the Duo's cover: search, the places to go and your chats.
 * It's a page that comes in over the one you're on, from its button or with a drag to the right,
 * and goes again with the cross or a drag back. Going somewhere else swaps the page under it.
 *
 * One rule for getting around: right is one step out, left is one step in. A page that
 * opened inside another goes back to it the same way (the system's own swipe); a place goes
 * to the menu. What the list shows is in InboxState, its rows are in ChatRows.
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
    /// how far it has come in
    private(set) var x: CGFloat = 0
    /// goes up to put the cursor in its search
    private(set) var searchTick = 0

    /// there is one: not on the unfolded Duo, where the list has its own room
    @ObservationIgnored fileprivate(set) var isHere = true
    /// where it is on the screen right now, on its way or not
    @ObservationIgnored fileprivate var onScreen: CGFloat = 0
    @ObservationIgnored fileprivate var width: CGFloat = 400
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
        x = min(width, max(0, (from ?? 0) + moved))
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
    /// The page's top bar opens the menu. Not where the list has its own room.
    @Entry var hasPanel = false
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

// MARK: - over the page

struct PanelHost: ViewModifier {
    /// false on the unfolded Duo, where the list is beside the page
    let on: Bool
    let list: InboxState
    @State private var panel = PanelState.shared
    @Environment(AppRouter.self) private var router
    @Environment(\.isCover) private var cover
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shows = on && panel.shows
        content
            .environment(\.hasPanel, on)
            .accessibilityHidden(shows && panel.isOpen)
            // to the right from a place
            .gesture(PagePan(begins: { $0 && on && router.path.count <= 1 }, moved: { panel.drag($0) }, ended: { panel.drop($0) }))
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                panel.width = w
                if panel.isOpen { panel.open() }
            }
            .overlay {
                if shows {
                    PanelView(list: list)
                        // the cover's column keeps the page's buttons, and the menu's among them
                        .background { Backdrop().ignoresSafeArea(edges: cover ? [.vertical, .leading] : .all) }
                        .modifier(ComesIn(x: panel.x, width: panel.width))
                        .gesture(PagePan(begins: { !$0 && panel.isOpen }, moved: { panel.drag($0) }, ended: { panel.drop($0) }))
                }
            }
            .onChange(of: reduceMotion, initial: true) { _, r in panel.reducesMotion = r }
            .onChange(of: on, initial: true) { panel.isHere = on; if !on { panel.leave() } }
    }
}

/// Moves the menu in from the left, and remembers where it is while it's on its way.
private struct ComesIn: ViewModifier, @preconcurrency Animatable {
    var x: CGFloat
    let width: CGFloat
    var animatableData: CGFloat {
        get { x }
        set { x = newValue }
    }

    func body(content: Content) -> some View {
        PanelState.shared.onScreen = x
        return content.offset(x: min(0, x - width))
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
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { context.coordinator.begins = begins }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        // in the window: the menu moves with the finger, and its own points with it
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
            return !PanelState.shared.isKept(at) && !Self.isTaken(pan.view?.window?.hitTest(at, with: nil), right: v.x > 0)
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
            other is UIPanGestureRecognizer
        }
    }
}

/// Opens the menu, at the top left of every place, and closes it on the cover, where it stays in
/// sight. A dot when something came in.
struct PanelButton: View {
    @Environment(ConversationStore.self) private var store
    @Environment(ChatRunner.self) private var runner
    @State private var panel = PanelState.shared

    var body: some View {
        let isOpen = panel.isOpen, waits = isOpen ? nil : ChatsNow(runner).waitsForYou(store.conversations)
        Button { panel.toggle() } label: {
            Image(systemName: isOpen ? "xmark" : "line.3.horizontal")
                .overlay(alignment: .topTrailing) {
                    if let c = waits?.dot { GlowDot(color: c, size: 7).offset(x: 6, y: -5) }
                }
        }
        .accessibilityLabel(isOpen ? "Close menu" : "Menu")
        .accessibilityValue(waits?.spoken ?? "")
    }
}

/// A page opened from the menu or the rail is a place: where a page inside it has the way back,
/// its top bar has the menu's button, or nothing beside the rail.
struct PlaceBar: ViewModifier {
    let page: AppPage
    @Environment(AppRouter.self) private var router
    @Environment(\.hasPanel) private var hasPanel
    @Environment(\.roomForSources) private var isOpen
    /// decided once, or the bar would change while the page leaves
    @State private var isPlace: Bool?

    func body(content: Content) -> some View {
        let place = isPlace ?? (router.path.first == page)
        content
            .navigationBarBackButtonHidden(place || isOpen && router.path.starts(with: [.settings, page]))   // the list of Settings is beside it
            .toolbar { if place, hasPanel { ToolbarItem(placement: .topBarLeading) { PanelButton() } } }
            .onAppear { if isPlace == nil { isPlace = router.path.first == page } }
    }
}

// MARK: - what's in it

struct PanelView: View {
    @Bindable var list: InboxState
    @Environment(AppRouter.self) private var router
    @Environment(\.isCover) private var cover
    @Environment(\.accessibilityVoiceOverEnabled) private var speaks
    @State private var panel = PanelState.shared
    /// what the screen keeps free at the bottom
    @State private var inset: CGFloat = 0
    @FocusState private var searching: Bool
    /// The cover's column is beside it already.
    private var trailing: CGFloat { cover ? Theme.Space.m : Theme.Space.page }

    var body: some View {
        ChatRows(list: list, leading: Theme.Space.page, trailing: trailing, current: router.openChat, open: { router.open(.chat($0)) }) {
            if !searching, list.search.isEmpty {
                PlaceTiles().padding(.leading, Theme.Space.page).padding(.trailing, trailing)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(Theme.Motion.page, value: searching || !list.search.isEmpty)
        .safeAreaInset(edge: .top, spacing: 0) { head }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button("New chat", systemImage: "square.and.pencil") { router.newChat() }.buttonStyle(.wideMain)
                .padding(.leading, Theme.Space.page).padding(.trailing, trailing)
                .padding(.top, Theme.Space.m).padding(.bottom, AskBar.gap(under: inset))   // where the ask box stands
                .background(alignment: .top) { FootShade() }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { inset = $0 }
        .overlay(alignment: .bottom) { UndoToast(list: list).padding(.bottom, Theme.Size.footBar + Theme.Space.xxl) }
        .modifier(InboxDialogs(list: list))
        .onChange(of: panel.searchTick) { if panel.takesCursor() { searching = true } }
        .onAppear { if panel.takesCursor() { searching = true } }
        .onChange(of: panel.isOpen) { if !panel.isOpen { searching = false; list.search = "" } }
        .accessibilityAction(.escape) { panel.close() }
    }

    /// The cross is where the page's button is. On the cover that button is the cross itself, for
    /// eyes: VoiceOver finds this one, and so do pages that have the way back there.
    private var head: some View {
        HStack(spacing: Theme.Space.s) {
            if !cover || router.path.count > 1 || speaks {
                CrossButton(label: "Close menu") { panel.close() }.padding(.leading, -Theme.Space.m)
            }
            SearchField(text: $list.search, prompt: "Search chats", focus: $searching)
        }
        .padding(.leading, Theme.Space.page).padding(.trailing, trailing)
        .padding(.top, cover ? Theme.Space.xl : Theme.Space.s).padding(.bottom, Theme.Space.m)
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

/// Where there is to go.
struct PlaceTiles: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Space.s + 2), count: 3), spacing: Theme.Space.s + 2) {
            ForEach(NavItem.all) { tile($0) }
        }
        .padding(.bottom, Theme.Space.s)
    }

    private func tile(_ p: NavPlace) -> some View {
        let isHere = router.path.first == p.page
        return Button { router.open(p.page) } label: {
            VStack(spacing: Theme.Space.s) {
                icon(p).frame(height: 24)
                    .overlay(alignment: .topTrailing) { if p.hasNew { GlowDot(color: Theme.Palette.newReply).offset(x: 6, y: -2) } }
                Text(p.title).font(Theme.Typography.meta.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Theme.Palette.text)
            .padding(.horizontal, Theme.Space.xs)
            .frame(maxWidth: .infinity, minHeight: 66)
            .background(isHere ? Theme.Palette.selected : Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityValue(p.hasNew ? "New" : "")
        .accessibilityAddTraits(isHere ? .isSelected : [])
    }

    /// The teacher falls out of hers.
    @ViewBuilder private func icon(_ p: NavPlace) -> some View {
        let symbol = Image(systemName: p.symbol).font(.system(size: 21))
        if p.item == .learn { symbol.learnSpot() } else { symbol }
    }
}

/// Lets a plain UUID drive `.sheet(item:)`.
struct IdentifiedUUID: Identifiable { let id: UUID }
