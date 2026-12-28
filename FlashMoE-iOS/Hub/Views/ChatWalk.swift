/*
 * ChatWalk.swift — sideways on the empty ask box: the chat before or after this one, with Home
 * at the start. Up on the box opens its tray, down closes it.
 */

import SwiftUI
import UIKit
import HubKit

@MainActor
@Observable
final class ChatWalk {
    static let shared = ChatWalk()

    /// where letting go would take you, over the box
    private(set) var name: String?
    /// how far along that is, 0 to 1
    private(set) var part: Double = 0
    /// where the box is, and the page behind it
    private(set) var box: CGFloat = 0
    private(set) var page: CGFloat = 0

    /// Asked by the page's own drag (Panel.swift): this one is the box's.
    @ObservationIgnored fileprivate var leads: (_ right: Bool) -> Bool = { _ in false }
    @ObservationIgnored private var past = false

    /// The box moves this way from here itself.
    func takes(_ at: CGPoint, right: Bool) -> Bool { AskStage.shared.boxFrame.contains(at) && leads(right) }

    /// this far with the finger is far enough
    private static let enough: CGFloat = 84

    fileprivate func drag(_ x: CGFloat, to end: (right: Bool, name: String)?, still: Bool) {
        // back past where it began there's nothing on that side
        let far = end.map { ($0.right ? x : -x) > 0 } == true ? abs(x) : 0
        if name != end?.name { name = end?.name }
        part = min(1, far / Self.enough)
        let way: CGFloat = x < 0 ? -1 : 1
        box = still ? 0 : way * min(far * 0.45, 60)
        page = still ? 0 : way * far * 0.22
        if (far >= Self.enough) != past { past.toggle(); Feel.notch() }
    }

    /// Whether it goes there.
    fileprivate func drop(_ x: CGFloat, _ speed: CGFloat, right: Bool) -> Bool {
        let far = right ? x : -x, fast = right ? speed : -speed
        past = false
        return far > 24 && far + fast * 0.12 > Self.enough
    }

    fileprivate func settle() {
        withAnimation(Theme.Motion.pane) { box = 0; page = 0; part = 0 } completion: { [self] in if part == 0 { name = nil } }
    }

    /// The page that's there now comes in from the side it was on.
    fileprivate func comeIn(right: Bool, still: Bool) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { page = still ? 0 : (right ? -1 : 1) * 120 }
        DispatchQueue.main.async { self.settle() }
    }
}

/// Moves the pages with the finger, a little.
struct WalkedPages: ViewModifier {
    @State private var walk = ChatWalk.shared
    func body(content: Content) -> some View {
        content.offset(x: walk.page).opacity(1 - min(0.6, abs(walk.page) / 200))
    }
}

/// On the box.
struct Walks: ViewModifier {
    /// there's nothing in it that would be left behind
    let isOn: Bool
    /// up opens the tray
    let lifts: Bool
    @State private var walk = ChatWalk.shared
    @State private var stage = AskStage.shared
    @State private var way: Way?
    @Environment(AppRouter.self) private var router
    @Environment(ConversationStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var still

    private struct Way {
        let right: Bool
        let to: Stop
    }

    /// Home, or a chat.
    private struct Stop: Equatable {
        var chat: UUID?
        var name = "Home"
    }

    func body(content: Content) -> some View {
        content
            .offset(x: walk.box)
            .gesture(BoxPan(begins: begins, moved: moved, ended: ended, lifted: { up in
                if up { stage.takeCursorOut() }
                stage.menuOpen = up
            }))
            .onAppear { walk.leads = { isOn && next($0) != nil } }
            .onChange(of: isOn) { walk.leads = { isOn && next($0) != nil } }
            .onChange(of: router.path) { walk.leads = { isOn && next($0) != nil } }
            .accessibilityAction(named: "Next chat") { if isOn, let s = next(false) { go(s, right: false) } }
            .accessibilityAction(named: "Previous chat") { if isOn, let s = next(true) { go(s, right: true) } }
    }

    /// Left goes on to older chats, right comes back to newer ones and then Home.
    private func next(_ right: Bool) -> Stop? {
        let here = router.openChat
        let chats = store.conversations.filter { !$0.isBlank && !$0.isAway && !$0.isPictureStudio && $0.widgetId == nil && $0.profileId == nil }.sorted { $0.updatedAt > $1.updatedAt }
        func stop(_ c: Conversation) -> Stop { Stop(chat: c.id, name: c.title.isEmpty ? "New chat" : c.title) }
        guard let here else { return right ? nil : chats.first.map(stop) }
        // a new chat with nothing in it yet comes before all the others
        guard let i = chats.firstIndex(where: { $0.id == here }) else { return right ? Stop() : chats.first.map(stop) }
        if right { return i == 0 ? Stop() : stop(chats[i - 1]) }
        return i + 1 < chats.count ? stop(chats[i + 1]) : nil
    }

    private func begins(_ d: BoxPan.Direction) -> Bool {
        switch d {
        case .up: return lifts
        case .down: return stage.menuOpen
        case .left, .right:
            guard isOn, let to = next(d == .right) else { return false }
            way = Way(right: d == .right, to: to)
            Feel.ready()
            return true
        }
    }

    private func moved(_ x: CGFloat) {
        guard let way else { return }
        walk.drag(x, to: (way.right, way.to.name), still: still)
    }

    private func ended(_ x: CGFloat, _ speed: CGFloat) {
        guard let w = way else { return }
        way = nil
        if walk.drop(x, speed, right: w.right) { go(w.to, right: w.right) } else { walk.settle() }
    }

    private func go(_ to: Stop, right: Bool) {
        if let id = to.chat { router.swap(to: [.chat(id)]) } else { router.swap(to: []) }
        AccessibilityNotification.Announcement(to.name).post()
        walk.comeIn(right: right, still: still)
    }
}

/// The box under a finger, in UIKit so the words in it can still be tapped and written in.
private struct BoxPan: UIGestureRecognizerRepresentable {
    enum Direction { case left, right, up, down }
    let begins: @MainActor (Direction) -> Bool
    let moved: @MainActor (CGFloat) -> Void
    let ended: @MainActor (_ x: CGFloat, _ speed: CGFloat) -> Void
    let lifted: @MainActor (_ up: Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(begins) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { context.coordinator.begins = begins }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        // in the window: the box moves with the finger, and its own points with it
        let along = context.coordinator.going == .left || context.coordinator.going == .right
        switch pan.state {
        case .began:
            if along { moved(pan.translation(in: nil).x) } else { lifted(context.coordinator.going == .up) }
        case .changed: if along { moved(pan.translation(in: nil).x) }
        case .ended: if along { ended(pan.translation(in: nil).x, pan.velocity(in: nil).x) }
        case .cancelled, .failed: if along { ended(0, 0) }
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var begins: @MainActor (Direction) -> Bool
        var going = Direction.up
        init(_ begins: @escaping @MainActor (Direction) -> Bool) { self.begins = begins }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: nil)
            if abs(v.x) > abs(v.y) * 1.2 { going = v.x < 0 ? .left : .right }
            else if abs(v.y) > abs(v.x) * 1.2 { going = v.y < 0 ? .up : .down }
            else { return false }
            if going == .down, Self.scrollsUp(pan.view?.window?.hitTest(pan.location(in: nil), with: nil)) { return false }
            return begins(going)
        }

        /// A long tray that's scrolled goes back to its top first.
        private static func scrollsUp(_ hit: UIView?) -> Bool {
            var view = hit
            while let u = view {
                if let s = u as? UIScrollView, s.isScrollEnabled, s.contentOffset.y > 1 - s.adjustedContentInset.top { return true }
                view = u.superview
            }
            return false
        }

        /// The other drags in the box wait for this one; the page's has its say before it.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.name != PagePanName.page
        }
    }
}

enum PagePanName { static let page = "page" }
