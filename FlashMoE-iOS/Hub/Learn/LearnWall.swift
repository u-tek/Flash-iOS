/*
 * LearnWall.swift — what's behind today's sheet: the column of the days, with the words that were met, the stories, talks and
 * photos, to be opened again; and the page of all known words, solid, bright where they're sure and faint where they're
 * being lost. A row of that page is one Text, so thousands of words scroll like a book. What Find doesn't mean goes dim.
 */

import HubKit
import ImageIO
import SwiftUI

struct LearnWall: View {
    enum Part { case days, words, both }
    let desk: LearnDesk
    let find: LearnFind
    let shows: Part
    /// What the bar covers, and what the sheet leaves free of itself.
    let top: CGFloat
    let bottom: CGFloat
    @State private var store = LearnStore.shared
    @State private var days: [LearnDay] = []
    @State private var rows = LearnRows()
    @State private var width: CGFloat = 0
    @State private var reading: [LanguageItem: String] = [:]
    @State private var seeking: Task<Void, Never>?

    /// What the page of words is set from.
    private struct Setting: Equatable { let kept: [LearnKept]; let width: CGFloat }

    private var isApart: Bool { desk.pack?.hasSpaces == true }
    private var cell: CGFloat { shows == .both ? 28 : 42.5 }

    var body: some View {
        ScrollViewReader { to in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if shows != .days { words }
                    if shows == .both, !rows.all.isEmpty { Color.clear.frame(height: Theme.Space.xl) }
                    if shows != .words { ForEach(days) { d in day(d).id(d.id) } }
                }
                .padding(.horizontal, Theme.Space.page)
                .padding(.top, top + Theme.Space.m)
                .padding(.bottom, bottom + Theme.Space.xl)
                .onGeometryChange(for: CGFloat.self) { $0.size.width - 2 * Theme.Space.page } action: { width = $0 }
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(shows == .days ? .bottom : .top)
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: top + 24)
                    Color.black
                }
            }
            .onChange(of: find) { _, f in seek(f, to) }
        }
        .task(id: store.days) {
            let all = store.days
            let d = await Task.detached(priority: .userInitiated) { all.days() }.value
            if !Task.isCancelled { days = d }
        }
        .task(id: Setting(kept: desk.kept, width: width)) { await lay() }
    }

    /// The page is broken into rows away from the screen.
    private func lay() async {
        guard shows != .days, width > 40 else { return }
        let kept = desk.kept, w = Double(width), c = Double(cell), apart = isApart, pack = desk.pack, size = letter
        let font = Self.face(size, pack)
        let made = await Task.detached(priority: .userInitiated) {
            let t = kept.map(\.item.text)
            return apart ? LearnRow.spaced(t, width: w, gap: 14) { Double(($0 as NSString).size(withAttributes: [.font: font.value]).width) + 1 } : LearnRow.solid(t, perLine: Int(w / c), cell: c)
        }.value
        guard !Task.isCancelled else { return }
        reading = Dictionary(kept.map { ($0.item, $0.reading) }, uniquingKeysWith: { a, _ in a })
        rows = LearnRows(all: made, kept: kept)
    }

    private struct Face: @unchecked Sendable { let value: UIFont }
    private static func face(_ size: CGFloat, _ p: LanguagePack?) -> Face {
        Face(value: (p?.short == "zh" ? UIFont(name: "STKaitiSC-Regular", size: size) : nil) ?? .systemFont(ofSize: size))
    }
    private var letter: CGFloat { isApart ? (shows == .both ? 19 : 24) : cell - 4 }

    // MARK: the page of words

    private var words: some View {
        ForEach(rows.all) { r in
            LearnRowView(row: r, kept: rows.kept, find: find, letter: letter, cell: isApart ? nil : cell, pack: desk.pack) { desk.open($0) }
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
            else if shows != .words, let d = days.last(where: { d in d.events.contains { fits($0, d, f) } }) { withAnimation(Theme.Motion.page) { to.scrollTo(d.id, anchor: .center) } }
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
            Text(name(d)).font(LearnLook.words(15)).foregroundStyle(Theme.Palette.textSecondary).opacity(any ? 1 : 0.13).accessibilityAddTraits(.isHeader)
            if !words.isEmpty {
                Wrap(gap: Theme.Space.m) {
                    ForEach(words) { e in
                        Button { desk.open(e) } label: {
                            Text(e.title).font(LearnLook.letters(d.isMonth ? 34 : isApart ? 30 : 46, desk.pack)).foregroundStyle(Theme.Palette.text).contentShape(Rectangle())
                        }
                        .buttonStyle(.press).opacity(fits(e, d, find) ? d.isMonth ? 0.7 : 1 : 0.13)
                        .accessibilityHint(e.own)
                        .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { desk.remove(e) } }
                    }
                }
            }
            ForEach(rest) { e in
                Button { desk.open(e) } label: { card(e) }
                    .buttonStyle(.press).opacity(fits(e, d, find) ? 1 : 0.13)
                    .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { desk.remove(e) } }
            }
        }
        .padding(.bottom, Theme.Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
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
            .frame(maxWidth: .infinity, minHeight: cell ?? letter * 1.5, alignment: .leading)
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

/// The last day somebody learned on, over the edge of the sheet.
struct LearnLast: View {
    let days: LearnDays
    let pack: LanguagePack?

    var body: some View {
        let words = days.events.suffix(60).filter { $0.what == .word }, today = Calendar.current.startOfDay(for: Date())
        if let last = words.last(where: { $0.at < today }) ?? words.last {
            let same = words.filter { Calendar.current.isDate($0.at, inSameDayAs: last.at) }.suffix(2)
            HStack(spacing: Theme.Space.m) {
                Text(last.at < today ? last.at.formatted(.dateTime.weekday(.abbreviated)) : "Today").font(LearnLook.words(15)).foregroundStyle(Theme.Palette.textSecondary)
                ForEach(Array(same)) { e in Text(e.title).font(LearnLook.letters(23, pack)).foregroundStyle(Theme.Palette.text) }
            }
            .lineLimit(1)
            .opacity(0.62)
            .accessibilityHidden(true)
        }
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
