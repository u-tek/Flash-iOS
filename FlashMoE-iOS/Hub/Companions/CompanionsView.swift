/*
 * CompanionsView.swift — everyone you made up, with their portraits, and "+" for someone new.
 * A page of its own on phones; down the left of the unfolded Duo, beside the one that's open.
 */

import SwiftUI
import HubKit

extension CompanionStore {
    var hasNew: Bool { shown.contains(where: isNew) }
    func isNew(_ c: Companion) -> Bool { HubServices.shared.store.chat(with: c.id)?.isNew == true }
    /// Who to open: whoever wrote something you haven't seen, or the last one you talked to.
    var latest: UUID? {
        let store = HubServices.shared.store
        return (shown.first(where: isNew) ?? shown.max { (store.chat(with: $0.id)?.updatedAt ?? $0.created) < (store.chat(with: $1.id)?.updatedAt ?? $1.created) })?.id
    }
}

struct CompanionsView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.isCover) private var cover

    var body: some View {
        ScrollView {
            CompanionGrid(current: nil) { router.grow($0) }
                .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.m)
        }
        .softTop()
        .screenBackground()
        .navigationTitle(NavItem.companions.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .title) {
                Text(NavItem.companions.title).font(cover ? Theme.Typography.pageTitle : Theme.Typography.body.weight(.semibold))
                    .foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
            }
            .sharedBackgroundVisibility(.hidden)
        }
    }
}

struct CompanionsSide: View {
    let current: UUID
    @Environment(AppRouter.self) private var router

    var body: some View {
        ScrollView {
            CompanionGrid(current: current) { router.open($0) }
                .padding(.leading, Theme.Space.wideEdge).padding(.trailing, Theme.Space.page).padding(.vertical, Theme.Space.m)
        }
        .sideTop(NavItem.companions.title) {}
        .modifier(SidePane())
    }
}

extension View {
    /// The head of a list down the left. `more`: buttons before the one that puts the list away.
    func sideTop<More: View>(_ title: String, @ViewBuilder more: () -> More) -> some View {
        let more = more()
        return scrollIndicators(.hidden).safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: Theme.Space.s) {
                Text(title).font(Theme.Typography.title).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: Theme.Space.s)
                more
                SideListButton(glass: true).buttonStyle(.press)
            }
            .frame(minHeight: Theme.Size.iconButton)
            .padding(.leading, Theme.Space.wideEdge).padding(.trailing, Theme.Space.xl).padding(.top, Theme.Space.xl).padding(.bottom, Theme.Space.s)
            .background { Backdrop().ignoresSafeArea() }
        }
    }
}

private struct CompanionGrid: View {
    let current: UUID?
    let open: (AppPage) -> Void
    @State private var store = CompanionStore.shared
    @Environment(\.pageSpace) private var space

    var body: some View {
        TimelineView(.everyMinute) { t in
            FoldGrid(columns: [GridItem(.adaptive(minimum: 144, maximum: 240), spacing: Theme.Space.m + 2)], least: 144, gap: Theme.Space.m + 2,
                     spacing: Theme.Space.m + 2) {
                ForEach(store.shown) { c in
                    Button { open(.companion(c.id)) } label: { card(c, at: t.date) }
                        .buttonStyle(.press)
                        .modifier(GrowsFrom(id: AppPage.companion(c.id).card, space: space, radius: 24))
                        .accessibilityLabel("\(c.name), \(c.doing(at: t.date))\(store.isNew(c) ? ", new" : "")")
                }
                Button { open(.companionSetup(store.draft())) } label: {
                    Image(systemName: "plus").font(.system(size: 24, weight: .light)).foregroundStyle(Theme.Palette.text)
                        .frame(maxWidth: .infinity).frame(height: 206)
                        .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
                .buttonStyle(.press)
                .accessibilityLabel("New companion")
            }
        }
    }

    private func card(_ c: Companion, at now: Date) -> some View {
        CompanionFace(companion: c, side: 200)
            .frame(height: 206)
            .pictureFade()
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text(c.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                    Text(c.doing(at: now)).font(.system(size: 14)).foregroundStyle(.white.opacity(0.8))
                }
                .lineLimit(1)
                .padding(Theme.Space.xl)
            }
            .overlay(alignment: .topTrailing) { if store.isNew(c) { GlowDot(color: Theme.Palette.newReply, size: 10).padding(Theme.Space.xl) } }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay { if c.id == current { RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Theme.Palette.text, lineWidth: 2).padding(-4) } }
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}
