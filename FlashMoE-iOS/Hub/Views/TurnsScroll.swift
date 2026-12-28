/*
 * TurnsScroll.swift — how a conversation scrolls, for chats and answers.
 *
 * Each turn is a question and what came back. A question you just asked goes to the top of
 * the screen and stays there while its reply grows under it: the page never runs away from
 * what you're reading. A chat you open starts at its last question. With a few questions,
 * marks at the screen's edge jump between them. Pinching shortens the replies and opens them
 * again; on the Duo's cover they start short. Pulling past the end starts a new chat.
 * Opening or closing the Duo keeps the paragraph you're reading at the top.
 */

import SwiftUI
import HubKit

/// Where a search leads to: a turn, and the paragraph in it. Another `id` each time.
struct TurnStop<ID: Hashable>: Equatable {
    let id: UUID
    var turn: ID
    var spot: ReadingPlace.Spot?
}

struct TurnsScroll<Turn: Identifiable, Row: View>: View {
    let turns: [Turn]
    /// the last turn is being answered
    let running: Bool
    let question: (Turn) -> String
    /// goes there, instead of to the last question; and when it has
    var stop: TurnStop<Turn.ID>?
    var onStop: () -> Void = {}
    /// the turn being read changed
    var onCurrent: (Turn.ID) -> Void = { _ in }
    /// pulled past the end and let go
    var onPastEnd: (() -> Void)?
    @ViewBuilder let row: (Turn) -> Row

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.isCover) private var cover
    @Environment(\.fold) private var fold
    @Environment(\.pageLift) private var lift
    /// short replies: nil follows the screen (the cover)
    @State private var brief: Bool?
    @State private var visible: Set<Turn.ID> = []
    /// turns whose top is in the upper part of the screen, or above it
    @State private var reached: Set<Turn.ID> = []
    @State private var viewport: CGFloat = 0
    /// the turn asked while this page is open: it gets a screen to itself
    @State private var pinned: Turn.ID?
    @State private var opened = false
    /// how far past the end it's pulled, 0 to 1
    @State private var pull: CGFloat = 0
    @State private var isHeld = false
    @State private var place = ReadingPlace()
    /// counts up while the page moves, 0 once it has rested for a moment
    @State private var moves = 0

    /// this far past the end
    private static var far: CGFloat { 96 }

    private struct Edge: Equatable { var inset: CGFloat; var atEnd: Bool }
    private struct Pose: Equatable { let size: UserInterfaceSizeClass?; let fold: Fold }

    /// The turn being read.
    private var current: Turn.ID? {
        turns.last { visible.contains($0.id) && reached.contains($0.id) }?.id ?? turns.first { visible.contains($0.id) }?.id
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(turns) { t in
                        row(t)
                            .padding(.top, Theme.Space.m)
                            .padding(.bottom, t.id == turns.last?.id ? Theme.Space.l : Theme.Space.turn - Theme.Space.m)
                            .frame(maxWidth: .infinity, minHeight: t.id == pinned ? viewport : nil, alignment: .topLeading)
                            .onGeometryChange(for: Bool.self) { [viewport] g in g.frame(in: .scrollView).minY < viewport * 0.4 } action: { above in
                                if above { reached.insert(t.id) } else { reached.remove(t.id) }
                            }
                            .id(t.id)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, sizeClass == .regular ? Theme.Space.page + Theme.Space.xl : Theme.Space.page)
                .readableWidth()
                .onChange(of: stop, initial: true) { _, s in if let s { go(to: s, proxy) } }
                .offset(y: -lift)
            }
            .clearTop()
            .scrollDismissesKeyboard(.interactively)
            .onScrollTargetVisibilityChange(idType: Turn.ID.self, threshold: 0.01) { visible = Set($0) }
            .onChange(of: current) { _, id in if let id { onCurrent(id) } }
            .environment(\.briefReplies, brief ?? cover)
            .environment(\.readingPlace, place)
            .simultaneousGesture(MagnifyGesture().onEnded { g in
                if g.magnification > 1.15 { brief = false } else if g.magnification < 0.87 { brief = true }
            })
            // folded or unfolded: that screen's own way, but what's being read isn't cut short
            .onChange(of: cover) { _, c in brief = c && (place.kept?.block ?? 0) > 0 ? false : nil }
            // partly folded, only what's beside the page may give it another width
            .onChange(of: Pose(size: sizeClass, fold: fold)) { old, new in goBack(proxy, turn: current, ifTurned: old.size == new.size) }
            .overlay(alignment: .trailing) {
                if turns.count > 2 {
                    // on the cover the clock, the buttons and the thermometer stand right beside
                    // them: there they come while the page moves, like a scroll bar
                    let shows = !cover || moves > 0
                    QuestionTicks(items: turns.map { ($0.id, question($0)) }, current: current) { id in
                        if cover { moved() }
                        proxy.scrollTo(id, anchor: .top)
                    }
                    .padding(.vertical, Theme.Space.xxxl)
                    .padding(.trailing, Theme.Space.xs)
                    .opacity(shows ? 1 : 0)
                    .allowsHitTesting(shows)
                    .animation(Theme.Motion.quick, value: shows)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 }
            .onScrollGeometryChange(for: Edge.self) { g in
                Edge(inset: g.contentInsets.bottom,
                     atEnd: g.visibleRect.maxY - g.contentInsets.bottom >= g.contentSize.height - 40)
            } action: { old, new in
                // the keyboard came up while you were at the end: keep the end in view
                if new.inset > old.inset + 100, old.atEnd, let last = turns.last?.id {
                    withAnimation(Theme.Motion.quick) { proxy.scrollTo(last, anchor: .bottom) }
                }
            }
            .onScrollGeometryChange(for: CGFloat.self) { g in
                let end = max(-g.contentInsets.top, g.contentSize.height + g.contentInsets.bottom - g.containerSize.height)
                // in steps: the page isn't drawn again for each point
                return (min(1, max(0, (g.contentOffset.y - end) / Self.far)) * 24).rounded() / 24
            } action: { old, new in
                guard onPastEnd != nil, isHeld || pull > 0 else { return }
                if isHeld, new == 1 || old == 1, new != old { Feel.notch() }
                pull = isHeld ? new : min(pull, new)
            }
            .onScrollPhaseChange { old, new in
                if cover { moved() }
                if new == .interacting { isHeld = true; Feel.ready(); return }
                guard old == .interacting else { return }
                isHeld = false
                let goes = pull == 1
                withAnimation(Theme.Motion.quick) { pull = 0 }
                if goes { onPastEnd?() }
            }
            .overlay(alignment: .bottom) { if pull > 0 { NewChatPull(part: pull).clearOfFold() } }
            .onAppear {
                guard !opened else { return }   // back from a page opened over this one
                opened = true
                guard !running, stop == nil, turns.count > 1, let last = turns.last?.id else { return }
                proxy.scrollTo(last, anchor: .top)
                Task { if pinned == nil { proxy.scrollTo(last, anchor: .top) } }   // again with its real height
            }
            .onChange(of: running ? turns.last?.id : nil, initial: true) { _, id in
                guard let id else { return }
                pinned = id
                Task {   // once the turn has its height
                    withAnimation(Theme.Motion.page) { proxy.scrollTo(id, anchor: .top) }
                }
            }
        }
        .roomForAskBox()
    }

    private func moved() {
        moves += 1
        let mine = moves
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if moves == mine { moves = 0 }
        }
    }

    /// To the turn first, and to the paragraph once that's there with its real height.
    private func go(to s: TurnStop<Turn.ID>, _ proxy: ScrollViewProxy) {
        if s.spot != nil, cover { brief = false }
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            proxy.scrollTo(s.turn, anchor: .top)
            for _ in 0..<2 {
                try? await Task.sleep(for: .milliseconds(220))
                guard !isHeld else { break }
                if let spot = s.spot { proxy.scrollTo(spot, anchor: UnitPoint(x: 0.5, y: 0.15)) } else { proxy.scrollTo(s.turn, anchor: .top) }
            }
            onStop()
        }
    }

    /// To what was at the top before the screen changed, and again once everything has its new height.
    /// `ifTurned`: only when the page got another width, or it would move for nothing.
    private func goBack(_ proxy: ScrollViewProxy, turn: Turn.ID?, ifTurned: Bool = false) {
        let was = place.kept
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            let spot = place.kept ?? was
            for _ in 0..<2 {
                guard !isHeld else { return }
                if !ifTurned || place.isTurned {
                    if let spot { proxy.scrollTo(spot, anchor: .top) } else if let turn { proxy.scrollTo(turn, anchor: .top) }
                }
                try? await Task.sleep(for: .milliseconds(320))
            }
        }
    }
}

/// What letting go will do, coming up from under the last reply.
private struct NewChatPull: View {
    let part: CGFloat

    var body: some View {
        let on = part == 1
        HStack(spacing: Theme.Space.s + 2) {
            Image(systemName: "square.and.pencil").font(.system(size: 15, weight: .medium))
            Text("New chat").font(Theme.Typography.line.weight(.semibold))
        }
        .foregroundStyle(on ? Theme.Palette.onProminent : Theme.Palette.text)
        .padding(.horizontal, Theme.Space.xl).frame(height: 40)
        .background(on ? Theme.Palette.prominent : Theme.Palette.surfaceStrong, in: Pill())
        .scaleEffect(on ? 1.06 : 0.8 + part * 0.2)
        .opacity(min(1, Double(part) * 1.6))
        .offset(y: (1 - part) * 26 - Theme.Space.l)
        .animation(Theme.Motion.pop, value: on)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
