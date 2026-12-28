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
                    ListTile(symbol: symbol, strong: dot != nil)
                        .overlay { if let progress { StateRing(progress: progress) } }
                        .overlay(alignment: .topTrailing) {
                            if let dot {
                                Circle().fill(dot).frame(width: 12, height: 12)
                                    .overlay { Circle().stroke(Theme.Palette.background, lineWidth: 3) }
                                    .offset(x: 4, y: -4)
                            }
                        }
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        Text(title).font(Theme.Typography.rowTitle.weight(dot == nil ? .medium : .semibold)).foregroundStyle(Theme.Palette.text)
                        Text(line).font(Theme.Typography.line).monospacedDigit()
                            .foregroundStyle(dot == nil ? Theme.Palette.textSecondary : Theme.Palette.text)
                            .contentTransition(.numericText())
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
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
                        .contextMenu { Button("Put away", systemImage: "eye.slash") { shelf.putAway(t) } }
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

    var body: some View {
        Button(action: tap) {
            VStack(alignment: .leading, spacing: 0) {
                look.frame(height: 58, alignment: .leading)
                Spacer(minLength: 0)
                Text(thing.name).font(Theme.Typography.heading).foregroundStyle(Theme.Palette.text)
                    .lineLimit(thing.detail.isEmpty ? 2 : 1).multilineTextAlignment(.leading)
                if !thing.detail.isEmpty { Text(thing.detail).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1) }
            }
            .padding(Theme.Space.m + 3)
            .frame(width: 142, height: 128, alignment: .leading)
            .background(Theme.Palette.surface)
            .overlay(alignment: .topTrailing) { if isBusy { ProgressView().controlSize(.small).padding(Theme.Space.l) } }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        }
        .buttonStyle(.press)
        .disabled(isBusy)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(thing.detail.isEmpty ? thing.name : "\(thing.name), \(thing.detail)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Put away") { shelf.putAway(thing) }
    }

    @ViewBuilder private var look: some View {
        switch thing.kind {
        case .shot:
            Group {
                if let i = shelf.shot { Image(uiImage: i).resizable().scaledToFill() } else { Theme.Palette.surfaceStrong }
            }
            .frame(width: 44, height: 62)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.Palette.hairline) }
            .shadow(color: .black.opacity(0.24), radius: 8, y: 6)
            .rotationEffect(.degrees(-5))
            .padding(.leading, Theme.Space.xs)
        case .event(_, let starts):
            VStack(spacing: 0) {
                Text(starts, format: .dateTime.weekday(.abbreviated)).font(Theme.Typography.tiny.weight(.semibold)).foregroundStyle(Theme.Palette.danger)
                Text(starts, format: .dateTime.day()).font(Theme.Typography.title).foregroundStyle(Theme.Palette.text)
            }
            .frame(width: 52, height: 56)
            .background(Theme.Palette.surfaceStrong, in: RoundedRectangle(cornerRadius: Theme.Radius.tileSmall, style: .continuous))
        case .picture:
            if let p = shelf.picture {
                FilePicture(file: AttachmentStore.url(p), side: 58)
                    .frame(width: 58, height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            } else { symbol("photo") }
        case .journal:
            // the last seven days; today's is still open
            HStack(spacing: 5) {
                ForEach(Array(shelf.week.enumerated()), id: \.offset) { i, wrote in
                    let square = RoundedRectangle(cornerRadius: 4, style: .continuous)
                    square.fill(Theme.Palette.text.opacity(wrote ? 0.85 : i == 6 ? 0 : 0.14))
                        .overlay { if i == 6, !wrote { square.strokeBorder(Theme.Palette.text, lineWidth: 1.5) } }
                        .frame(width: 12, height: 12)
                }
            }
        case .link: symbol("link")
        case .tonight: symbol("moon")
        case .askPhoto: symbol("photo")
        case .makePicture: symbol("paintbrush.pointed")
        case .companion: symbol("person")
        case .importChats: symbol("square.and.arrow.down")
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 21)).foregroundStyle(Theme.Palette.text)
            .frame(width: 48, height: 48)
            .background(Theme.Palette.surfaceStrong, in: RoundedRectangle(cornerRadius: Theme.Radius.tileSmall, style: .continuous))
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
        var out = NavItem.places.filter { starts($0.title, q) }.map { p in
            Found(id: "p \(p.title)", title: p.title, detail: "Go to", symbol: p.symbol) { router.open(p.page) }
        }
        if q.count > 2, starts("Interpreter", q) || starts("Translate", q) {
            out.append(Found(id: "p interpreter", title: "Interpreter", detail: "Go to", symbol: "translate") { router.push(.interpreter) })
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
