/*
 * TurnsScroll.swift — how a conversation scrolls, for chats and answers.
 *
 * Each turn is a question and what came back. A question you just asked goes to the top of
 * the screen and stays there while its reply grows under it: the page never runs away from
 * what you're reading. A chat you open starts at its last question.
 */

import SwiftUI

struct TurnsScroll<Turn: Identifiable, Row: View>: View {
    let turns: [Turn]
    /// the last turn is being answered
    let running: Bool
    @ViewBuilder let row: (Turn) -> Row

    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var viewport: CGFloat = 0
    /// the turn asked while this page is open: it gets a screen to itself
    @State private var pinned: Turn.ID?
    @State private var opened = false

    private struct Edge: Equatable { var inset: CGFloat; var atEnd: Bool }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(turns) { t in
                        VStack(alignment: .leading, spacing: Theme.Space.xl) {
                            if t.id != turns.first?.id { Hairline() }
                            row(t)
                        }
                        .padding(.top, t.id == turns.first?.id ? Theme.Space.m : 0)
                        .padding(.bottom, Theme.Space.l)
                        .frame(maxWidth: .infinity, minHeight: t.id == pinned ? viewport : nil, alignment: .topLeading)
                        .id(t.id)
                    }
                }
                .padding(.horizontal, sizeClass == .regular ? Theme.Space.page + Theme.Space.xl : Theme.Space.page)
                .readableWidth()
            }
            .softTop()
            .scrollDismissesKeyboard(.interactively)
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
