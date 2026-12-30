/*
 * HomePieces.swift — what stands on Home between the greeting and the ask box: rows for what's
 * waiting for you, the tiles of what the phone has right now (Store/HomeShelf.swift), and, while
 * a name is being typed, the chats, places and settings that have it.
 */

import SwiftUI
import HubKit

/// A tile, a name, a line under it, and perhaps a word to tap: something that's waiting.
struct HomeRow: View {
    let symbol: String
    let title: String
    let line: String
    /// a chat's last word, as in the list of chats
    var time: Date?
    var dot: Color?
    /// how far it is, for work that's going on
    var progress: Double?
    var act: Act?
    let open: () -> Void

    /// the word beside it
    struct Act {
        var word: String
        var main = false
        var run: () -> Void
    }

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Button(action: open) {
                HStack(spacing: Theme.Space.m + 3) {
                    ListTile(symbol: symbol, strong: dot != nil, round: time != nil)
                        .overlay { if let progress { StateRing(progress: progress) } }
                        .overlay(alignment: .topTrailing) {
                            if let dot {
                                Circle().fill(dot).frame(width: 12, height: 12)
                                    .overlay { Circle().stroke(Theme.Palette.background, lineWidth: 3) }
                                    .offset(x: time == nil ? 4 : 0, y: time == nil ? -4 : 0)
                            }
                        }
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                            Text(title).font(Theme.Typography.rowTitle.weight(dot == nil ? .medium : .semibold)).foregroundStyle(Theme.Palette.text)
                            Spacer(minLength: 0)
                            if let time { Text(Inbox.when(time)).font(Theme.Typography.meta).monospacedDigit().foregroundStyle(Theme.Palette.textTertiary).fixedSize() }
                        }
                        Text(line).font(Theme.Typography.line).monospacedDigit()
                            .foregroundStyle(dot == nil ? Theme.Palette.textSecondary : Theme.Palette.text)
                            .contentTransition(.numericText())
                    }
                    .lineLimit(1)
                }
                .padding(.vertical, Theme.Space.m)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityElement(children: .combine)
            if let act {
                Button(act.word, action: act.run).buttonStyle(PillButtonStyle(main: act.main))
            }
        }
        .animation(Theme.Motion.quick, value: line)
    }
}

/// The tiles in a row that goes sideways under the edges of the screen.
struct NextTiles: View {
    let things: [NextThing]
    let shelf: HomeShelf
    /// the one that's being got ready
    let busy: String?
    let tap: (NextThing) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Theme.Space.m) {
                ForEach(things) { t in
                    NextTile(thing: t, shelf: shelf, isBusy: busy == t.id) { tap(t) }
                        .background { if case .loose(let id) = t.kind, LooseEndDesk.shared.staysHere(id) { SealedMark() } }
                        .transition(.scale(scale: 0.86).combined(with: .opacity))
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        .scrollClipDisabled()
        .contentMargins(.horizontal, Theme.Space.page, for: .scrollContent)
        .padding(.horizontal, -Theme.Space.page)
    }
}

private struct NextTile: View {
    let thing: NextThing
    let shelf: HomeShelf
    let isBusy: Bool
    let tap: () -> Void
    @ScaledMetric(relativeTo: .headline) private var width: CGFloat = 136

    var body: some View {
        Button(action: tap) {
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                look.frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tileSmall, style: .continuous))
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                Text(thing.name).font(Theme.Typography.heading).foregroundStyle(Theme.Palette.text)
                    .lineLimit(thing.detail.isEmpty ? 2 : 1).multilineTextAlignment(.leading)
                if !thing.detail.isEmpty { Text(thing.detail).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1) }
            }
            .padding(Theme.Space.l)
            .frame(width: width, height: width * 0.9, alignment: .leading)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        }
        .buttonStyle(.press)
        .disabled(isBusy)
        .overlay(alignment: .topTrailing) {
            if isBusy { ProgressView().controlSize(.small).frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton) }
            else { CrossButton(label: "Hide \(thing.name)", quiet: true) { shelf.putAway(thing) } }
        }
    }

    @ViewBuilder private var look: some View {
        if case .shot = thing.kind, let i = shelf.shot { Image(uiImage: i).resizable().scaledToFill() }
        else if case .picture = thing.kind, let p = shelf.picture { FilePicture(file: AttachmentStore.url(p), side: 44) }
        else {
            Image(systemName: symbol).font(.system(size: 21)).foregroundStyle(Theme.Palette.text)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.Palette.surfaceStrong)
        }
    }

    private var symbol: String {
        switch thing.kind {
        case .shot: "camera.viewfinder"
        case .event: "calendar"
        case .picture, .askPhoto: "photo"
        case .journal: NavItem.journal.symbol
        case .link: "link"
        case .tonight: NavItem.tonight.symbol
        case .loose: "checklist"
        case .quiz: "questionmark.circle"
        case .makePicture: NavItem.create.symbol
        case .companion: NavItem.companions.symbol
        case .importChats: "square.and.arrow.down"
        }
    }
}

/// Chats, places and settings with the name that's being typed: a way there without looking for it.
struct TypedFinds: View {
    struct Found: Identifiable {
        let id: String, title: String, detail: String, symbol: String
        var isSealed = false
        let open: () -> Void
    }
    let found: [Found]

    /// The nearest four, at once: nothing here reads the chats themselves.
    @MainActor static func find(_ typed: String, _ store: ConversationStore, _ router: AppRouter) -> [Found] {
        guard let q = NextThings.maybeAName(typed) else { return [] }
        var out = NavItem.all.filter { starts($0.title, q) }.map { p in
            Found(id: "p \(p.title)", title: p.title, detail: "Go to", symbol: p.symbol) { router.open(p.page) }
        }
        out += SettingsIndex.find(q, in: SettingsDesk.shared.entries, limit: 2).map { e in
            Found(id: "s \(e.id)", title: e.name, detail: "Settings", symbol: e.page.symbol) { SettingsDesk.shared.show(e) }
        }
        if q.count > 2 {
            out += store.conversations.filter { !$0.isBlank && !$0.isPictureStudio && starts($0.title, q) }.sorted { $0.updatedAt > $1.updatedAt }.prefix(3).map { c in
                Found(id: c.id.uuidString, title: c.title, detail: Inbox.when(c.updatedAt), symbol: Inbox.symbol(for: c.title), isSealed: c.sealed) { router.open(.chat(c.id)) }
            }
        }
        return Array(out.prefix(4))
    }

    /// One of its words starts with what was typed.
    private static func starts(_ name: String, _ q: String) -> Bool {
        var from = name.startIndex
        while let r = name.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], range: from..<name.endIndex) {
            if r.lowerBound == name.startIndex || !name[name.index(before: r.lowerBound)].isLetter { return true }
            from = name.index(after: r.lowerBound)
        }
        return false
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(found) { f in
                HomeRow(symbol: f.symbol, title: f.title, line: f.detail, open: f.open)
                    .background { if f.isSealed { SealedMark() } }
                    .transition(.offset(y: 8).combined(with: .opacity))
            }
        }
        .animation(Theme.Motion.page, value: found.map(\.id))
    }
}
