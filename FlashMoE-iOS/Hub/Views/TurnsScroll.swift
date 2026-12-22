/*
 * TurnsScroll.swift — how a conversation scrolls, for chats and answers.
 *
 * Each turn is a question and what came back. A question you just asked goes to the top of
 * the screen and stays there while its reply grows under it: the page never runs away from
 * what you're reading. A chat you open starts at its last question. With a few questions,
 * marks at the screen's edge jump between them. Pinching shortens the replies and opens them
 * again; on the Duo's cover they start short.
 */

import SwiftUI

struct TurnsScroll<Turn: Identifiable, Row: View>: View {
    let turns: [Turn]
    /// the last turn is being answered
    let running: Bool
    let question: (Turn) -> String
    /// the turn being read changed
    var onCurrent: (Turn.ID) -> Void = { _ in }
    @ViewBuilder let row: (Turn) -> Row

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.isCover) private var cover
    /// short replies: nil follows the screen (the cover)
    @State private var brief: Bool?
    @State private var visible: Set<Turn.ID> = []
    /// turns whose top is in the upper part of the screen, or above it
    @State private var reached: Set<Turn.ID> = []
    @State private var viewport: CGFloat = 0
    /// the turn asked while this page is open: it gets a screen to itself
    @State private var pinned: Turn.ID?
    @State private var opened = false

    private struct Edge: Equatable { var inset: CGFloat; var atEnd: Bool }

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
            }
            .softTop()
            .scrollDismissesKeyboard(.interactively)
            .onScrollTargetVisibilityChange(idType: Turn.ID.self, threshold: 0.01) { visible = Set($0) }
            .onChange(of: current) { _, id in if let id { onCurrent(id) } }
            .environment(\.briefReplies, brief ?? cover)
            .simultaneousGesture(MagnifyGesture().onEnded { g in
                if g.magnification > 1.15 { brief = false } else if g.magnification < 0.87 { brief = true }
            })
            .onChange(of: cover) { brief = nil }   // folded or unfolded: that screen's own way
            .overlay(alignment: .trailing) {
                if turns.count > 2 {
                    QuestionTicks(items: turns.map { ($0.id, question($0)) }, current: current, cover: cover) { proxy.scrollTo($0, anchor: .top) }
                        // on the cover, in the clock's column under the buttons
                        .padding(.top, cover ? 190 : Theme.Space.xxxl)
                        .padding(.bottom, cover ? 120 : Theme.Space.xxxl)
                        .padding(.trailing, cover ? 28 : Theme.Space.xs)
                        .ignoresSafeArea(.container, edges: .trailing)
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
            .onAppear {
                guard !opened else { return }   // back from a page opened over this one
                opened = true
                guard !running, turns.count > 1, let last = turns.last?.id else { return }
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
}
