/*
 * LearnWall.swift — behind Words on the Learn page: the days, the last one first, with the words that were met, the stories,
 * talks and photos, to be opened again; and the page of all known words, solid, bright where they're sure and faint where
 * they're being lost. A row of that page is one Text, so thousands of words scroll like a book. What Find doesn't mean goes dim.
 */

import HubKit
import ImageIO
import SwiftUI

struct LearnWall: View {
    enum Part { case days, words, both }
    let desk: LearnDesk
    let find: LearnFind
    let shows: Part
    @State private var store = LearnStore.shared
    @State private var days: [LearnDay] = []
    @State private var rows = LearnRows()
    @State private var width: CGFloat = 0
    @State private var reading: [LanguageItem: String] = [:]
    @State private var seeking: Task<Void, Never>?

    /// What the page of words is set from.
    private struct Setting: Equatable { let kept: [LearnKept]; let width: CGFloat }

    private var isApart: Bool { desk.pack?.hasSpaces == true }
    private static let cell: CGFloat = 44

    var body: some View {
        ScrollViewReader { to in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if shows != .words { ForEach(days) { d in day(d).id(d.id) } }
                    if shows != .days { words }
                }
                .padding(.leading, shows == .days ? Theme.Space.wideEdge : Theme.Space.page).padding(.trailing, Theme.Space.page)
                .padding(.vertical, Theme.Space.xl)
                .onGeometryChange(for: CGFloat.self) { $0.size.width - 2 * Theme.Space.page } action: { width = $0 }
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: Theme.Space.xl)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Theme.Space.xl)
                }
            }
            .onChange(of: find) { _, f in seek(f, to) }
        }
        .task(id: store.days) {
            let all = store.days
            let d = await Task.detached(priority: .userInitiated) { Array(all.days().reversed()) }.value
            if !Task.isCancelled { days = d }
        }
        .task(id: Setting(kept: desk.kept, width: width)) { await lay() }
    }

    /// The page is broken into rows away from the screen.
    private func lay() async {
        reading = Dictionary(desk.kept.map { ($0.item, $0.reading) }, uniquingKeysWith: { a, _ in a })
        guard shows != .days, width > 40 else { return }
        let kept = desk.kept, w = Double(width), c = Double(Self.cell), apart = isApart, pack = desk.pack, size = letter
        let font = Self.face(size, pack)
        let made = await Task.detached(priority: .userInitiated) {
            let t = kept.map(\.item.text)
            return apart ? LearnRow.spaced(t, width: w, gap: 14) { Double(($0 as NSString).size(withAttributes: [.font: font.value]).width) + 1 } : LearnRow.solid(t, perLine: Int(w / c), cell: c)
        }.value
        guard !Task.isCancelled else { return }
        rows = LearnRows(all: made, kept: kept)
    }

    private struct Face: @unchecked Sendable { let value: UIFont }
    private static func face(_ size: CGFloat, _ p: LanguagePack?) -> Face {
        Face(value: (p?.short == "zh" ? UIFont(name: "STKaitiSC-Regular", size: size) : nil) ?? .systemFont(ofSize: size))
    }
    private var letter: CGFloat { isApart ? 24 : Self.cell - 4 }

    // MARK: the page of words

    private var words: some View {
        ForEach(rows.all) { r in
            LearnRowView(row: r, kept: rows.kept, find: find, letter: letter, cell: isApart ? nil : Self.cell, pack: desk.pack) { desk.open($0) }
                .equatable()
                .id(r.id)
        }
    }

    /// To the first word that's meant.
    private func seek(_ f: LearnFind, _ to: ScrollViewProxy) {
        seeking?.cancel()
        guard !f.isEmpty else { return }
        let all = rows
        seeking = Task {
            let row = shows == .days ? nil : await Task.detached(priority: .userInitiated) { () -> Int? in
                guard let w = all.kept.firstIndex(where: { f.fits($0) }) else { return nil }
                return all.all.first { $0.pieces.contains { $0.word == w } }?.id
            }.value
            guard !Task.isCancelled else { return }
            if let row { withAnimation(Theme.Motion.page) { to.scrollTo(row, anchor: .center) } }
            else if shows != .words, let d = days.first(where: { d in d.events.contains { fits($0, d, f) } }) { withAnimation(Theme.Motion.page) { to.scrollTo(d.id, anchor: .center) } }
        }
    }

    // MARK: the days

    private func fits(_ e: LearnEvent, _ d: LearnDay, _ f: LearnFind) -> Bool { f.isEmpty || f.fits(e, day: name(d), reading: reading[e.item] ?? "") }

    private func name(_ d: LearnDay) -> String {
        if d.isMonth { return d.events.first.map { $0.at.formatted(.dateTime.month(.wide).year()) } ?? "" }
        if Calendar.current.isDateInToday(d.start) { return "Today" }
        if Calendar.current.isDateInYesterday(d.start) { return "Yesterday" }
        return Date().timeIntervalSince(d.start) < 6 * 86_400 ? d.start.formatted(.dateTime.weekday(.wide)) : d.start.formatted(.dateTime.day().month(.wide))
    }

    private func day(_ d: LearnDay) -> some View {
        let words = d.events.filter { $0.what == .word }, rest = d.events.filter { $0.what != .word }, any = find.isEmpty || d.events.contains { fits($0, d, find) }
        return VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack {
                Text(name(d)).font(LearnLook.words(17)).fontWeight(.semibold).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: Theme.Space.m)
                MoreMenu(of: name(d)) { ForEach(d.events) { drop($0) } }
            }
            .opacity(any ? 1 : 0.13)
            if !words.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: isApart ? 150 : 100), spacing: Theme.Space.m, alignment: .topLeading)], alignment: .leading, spacing: Theme.Space.xl) {
                    ForEach(words) { e in
                        Button { desk.open(e) } label: { word(e) }
                            .buttonStyle(.press).opacity(fits(e, d, find) ? 1 : 0.13)
                            .contextMenu { drop(e) }
                    }
                }
            }
            ForEach(rest) { e in
                Button { desk.open(e) } label: { card(e) }
                    .buttonStyle(.press).opacity(fits(e, d, find) ? 1 : 0.13)
                    .contextMenu { drop(e) }
            }
        }
        .padding(.bottom, Theme.Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func drop(_ e: LearnEvent) -> some View { Button("Delete \(e.title)", systemImage: "trash", role: .destructive) { desk.remove(e) } }

    private func word(_ e: LearnEvent) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            Text(e.title).font(LearnLook.letters(isApart ? 22 : 40, desk.pack)).foregroundStyle(Theme.Palette.text)
            if let r = reading[e.item], !r.isEmpty { Text(r).foregroundStyle(LearnLook.reading) }
            Text(e.own).foregroundStyle(isApart ? LearnLook.reading : Theme.Palette.text).lineLimit(2)
        }
        .font(LearnLook.words(15))
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func card(_ e: LearnEvent) -> some View {
        switch e.what {
        case .story:
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(e.title).font(LearnLook.letters(23, desk.pack)).foregroundStyle(LearnLook.ink)
                if !e.own.isEmpty { Text(e.own).font(LearnLook.words(15)).foregroundStyle(LearnLook.ink.opacity(0.7)) }
            }
            .multilineTextAlignment(.leading)
            .padding(Theme.Space.l)
            .frame(maxWidth: 292, alignment: .leading)
            .background(LearnLook.paper, in: UnevenRoundedRectangle(topLeadingRadius: 5, bottomLeadingRadius: 16, bottomTrailingRadius: 16, topTrailingRadius: 5))
        case .photo:
            HStack(spacing: Theme.Space.m) {
                LearnPhoto(file: store.folder.appendingPathComponent(e.file)).frame(width: 76, height: 76).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                Text(e.title).font(LearnLook.letters(23, desk.pack)).foregroundStyle(Theme.Palette.text)
            }
        case .lesson:
            HStack(spacing: Theme.Space.m) {
                Image(systemName: "headphones").font(.system(size: 20, weight: .medium)).foregroundStyle(LearnLook.hers(desk.pack)).frame(width: 30)
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text(e.title).font(LearnLook.letters(20, desk.pack)).foregroundStyle(Theme.Palette.text)
                    if !e.own.isEmpty { Text(e.own).font(LearnLook.words(15)).foregroundStyle(Theme.Palette.textSecondary) }
                }
            }
            .multilineTextAlignment(.leading)
        default:
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                if !e.now.isEmpty {
                    if !e.was.isEmpty { Text(e.was).font(LearnLook.letters(20, desk.pack)).strikethrough(true, color: LearnLook.hers(desk.pack)).foregroundStyle(Theme.Palette.textSecondary) }
                    Text(e.now).font(LearnLook.letters(23, desk.pack)).foregroundStyle(Theme.Palette.text)
                }
                HStack(spacing: Theme.Space.xs) {
                    if e.tape != nil { Image(systemName: "waveform").foregroundStyle(LearnLook.hers(desk.pack)).accessibilityLabel("With your voice") }
                    Text(e.title).foregroundStyle(Theme.Palette.textSecondary)
                }
                .font(LearnLook.words(15))
            }
            .multilineTextAlignment(.leading)
        }
    }
}

/// The rows and the words they're made of, which only change together.
struct LearnRows: Sendable {
    var all: [LearnRow] = []
    var kept: [LearnKept] = []
}

private struct LearnRowView: View, Equatable {
    let row: LearnRow
    let kept: [LearnKept]
    let find: LearnFind
    let letter: CGFloat
    /// How wide a character stands; nil: words with gaps between them.
    let cell: CGFloat?
    let pack: LanguagePack?
    let open: (LearnKept) -> Void

    /// `kept` goes with `row`: a row of the same pieces is of the same words unless one of them has changed.
    nonisolated static func == (a: LearnRowView, b: LearnRowView) -> Bool {
        a.row == b.row && a.find == b.find && a.letter == b.letter && a.cell == b.cell && a.pack?.id == b.pack?.id && a.row.pieces.allSatisfy { p in p.word < a.kept.count && p.word < b.kept.count && a.kept[p.word] == b.kept[p.word] }
    }

    var body: some View {
        text.font(LearnLook.letters(letter, pack)).lineLimit(1).fixedSize()
            .frame(maxWidth: .infinity, minHeight: Theme.Size.iconButton, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { p in if let w = row.word(at: Double(p.x)), kept.indices.contains(w) { open(kept[w]) } }
            .accessibilityChildren {
                ForEach(row.pieces, id: \.x) { p in
                    if kept.indices.contains(p.word) { Button(kept[p.word].item.text) { open(kept[p.word]) }.accessibilityHint(kept[p.word].meaning) }
                }
            }
    }

    private var text: Text {
        var out = AttributedString()
        for (i, p) in row.pieces.enumerated() where kept.indices.contains(p.word) {
            let k = kept[p.word], bright = !find.isEmpty && !find.fits(k) ? 0.13 : k.isFading ? 0.2 + 0.4 * min(1, max(0, k.how)) : 0.62 + 0.38 * min(1, max(0, k.how))
            var s = AttributedString(p.text)
            s.swiftUI.foregroundColor = Theme.Palette.text.opacity(bright)
            // a character stands in a cell of its own; a word is followed by its gap
            if let cell { s.swiftUI.kern = cell - letter } else if i < row.pieces.count - 1 {
                var gap = AttributedString(" "); gap.swiftUI.kern = max(0, 14 - letter * 0.28); s += gap
            }
            out += s
        }
        return Text(out)
    }
}

/// A photo of the days, read small and away from the screen.
private struct LearnPhoto: View {
    let file: URL
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            LearnLook.button
            if let image { Image(uiImage: image).resizable().scaledToFill() }
        }
        .task(id: file) {
            let f = file
            image = await Task.detached(priority: .utility) { () -> UIImage? in
                guard let s = CGImageSourceCreateWithURL(f as CFURL, nil),
                      let c = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 300] as CFDictionary) else { return nil }
                return UIImage(cgImage: c)
            }.value
        }
    }
}
