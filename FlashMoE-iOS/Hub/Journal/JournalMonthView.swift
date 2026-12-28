/*
 * JournalMonthView.swift — a month of the journal on one page: the days written, how they were,
 * who and where came up, a few sentences from it, its pictures, and what was made in the app that
 * month. Counted here; a model on this phone may put a few words over it.
 */

import HubKit
import NaturalLanguage
import SwiftUI

struct JournalMonthView: View {
    @Environment(AppRouter.self) private var router
    @Environment(ConversationStore.self) private var chats
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var store = JournalStore.shared
    @State private var mind = JournalMind.shared
    /// The month that's picked; nil: the one it opens on.
    @State private var picked: Date?
    @State private var month: JournalMonth?
    @State private var made: JournalMade?
    @State private var topic: String?
    @State private var show: PictureShow?
    @Namespace private var space

    private struct Choice: Identifiable, Hashable { let id: Date }
    /// What the page is made from.
    private struct Source: Equatable { let first: Date, entries: [JournalEntry] }
    private struct Shelf: Equatable { let first: Date, isShown: Bool }
    /// What a model could say something about.
    private struct Whole: Equatable { let stamp: String?, made: JournalMade? }

    var body: some View {
        let months = JournalMonth.months(store.entries), first = picked ?? JournalMonth.opening(store.entries)
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                if months.count > 1 {
                    FilterRow(all: months.map { Choice(id: $0) }, picked: Binding(get: { Choice(id: first) }, set: { c in topic = nil; picked = c.id })) { Self.name($0.id) }
                        .padding(.horizontal, -Theme.Space.page)
                }
                if let m = month, m.first == first { VStack(alignment: .leading, spacing: 36) { page(m) }.id(m.first).transition(.opacity) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, sizeClass == .regular ? Theme.Space.xxxl : Theme.Space.page).padding(.vertical, Theme.Space.m)
            .readableWidth()
        }
        .softTop()
        .screenBackground()
        .navigationTitle("My month")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: Source(first: first, entries: store.entries)) { await count(first) }
        // a picture may have been deleted while it was shown large
        .task(id: Shelf(first: first, isShown: show != nil)) { await look(first) }
        .task(id: Whole(stamp: month.map { $0.key + $0.stamp }, made: made)) { await tell() }
        .pictureViewer($show, from: space)
    }

    @ViewBuilder private func page(_ m: JournalMonth) -> some View {
        let made = self.made?.month == m.first ? self.made : nil
        if m.entries.isEmpty {
            Text("Nothing written").font(Theme.Typography.title).foregroundStyle(Theme.Palette.text)
        } else {
            top(m)
            JournalMonthCharts(month: m)
            if !m.lines.isEmpty { sentences(m.lines) }
            names(m)
        }
        if let p = made?.pictures, !p.isEmpty { pictures(p) }
        if let t = made?.things, !t.isEmpty { JournalMadeRows(things: t) }
        if !m.entries.isEmpty { entries(m) }
    }

    /// The numbers, and what a model here says about it, if there's one.
    private func top(_ m: JournalMonth) -> some View {
        let isBusy = mind.telling == m.key
        return VStack(alignment: .leading, spacing: Theme.Space.xxl) {
            JournalMonthNumbers(month: m)
            if let t = store.words(about: m) {
                Text(t).font(Theme.Typography.entry).foregroundStyle(Theme.Palette.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).transition(.opacity)
            } else if isBusy {
                StatusLine(text: ModelActivity.shared.phase == .loading ? "Loading the model" : "Reading \(m.entries.count) entries", color: ModelActivity.shared.color)
                    .transition(.opacity)
            }
        }
        .animation(Theme.Motion.page, value: isBusy)
    }

    private func sentences(_ all: [JournalEarlier.Line]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            JournalGroupTitle("In your words")
            ForEach(all) { l in JournalCard(entry: l.entry, at: l.at, text: l.text) }
        }
    }

    @ViewBuilder private func names(_ m: JournalMonth) -> some View {
        if !m.people.isEmpty { JournalTopics(title: "People", only: m.people, topic: $topic) }
        if !m.places.isEmpty { JournalTopics(title: "Places", only: m.places, topic: $topic) }
        if !m.topics.isEmpty { JournalTopics(title: "You wrote about", only: m.topics, topic: $topic) }
    }

    private func pictures(_ all: [Attachment]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            JournalGroupTitle("Pictures")
            ScrollView(.horizontal) {
                LazyHStack(spacing: Theme.Space.m) {
                    ForEach(all) { a in
                        Button { show = PictureShow(all, first: a.id) } label: {
                            AttachmentThumb(attachment: a, side: 160).frame(width: 160, height: 160).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
                                .modifier(GrowsFrom(id: a.id, space: space, radius: Theme.Radius.row))
                        }
                        .buttonStyle(.press)
                        .accessibilityLabel("Picture")
                    }
                }
            }
            .frame(height: 160)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }

    private func entries(_ m: JournalMonth) -> some View {
        let about = topic.flatMap { m.about[$0] }
        let shown: [JournalEntry] = m.entries.filter { e in about?.contains(e.id) ?? true }.sorted { $0.at > $1.at }
        return JournalEntries(topic: $topic, only: shown) { router.push(.journalEntry($0)) }
    }

    /// "December", and with its year when that's another one.
    private static func name(_ d: Date) -> String {
        let c = Calendar.current
        return c.component(.year, from: d) == c.component(.year, from: Date()) ? d.formatted(.dateTime.month(.wide)) : d.formatted(.dateTime.month(.wide).year())
    }

    // MARK: counting it

    /// Finding the names takes a moment, so not on the main thread.
    private func count(_ first: Date) async {
        let all = store.entries
        let m = await Task.detached(priority: .userInitiated) { JournalMonth(first, of: all) { JournalNames.find(in: $0) } }.value
        guard !Task.isCancelled else { return }
        if let t = topic, m.about[t] == nil { topic = nil }
        withAnimation(Theme.Motion.page) { month = m }
    }

    private func look(_ first: Date) async {
        guard show == nil else { return }
        let m = await JournalMade.of(first, photos: store.entries, chats: chats.conversations)
        guard !Task.isCancelled, m != made else { return }
        withAnimation(Theme.Motion.page) { made = m }
    }

    private func tell() async {
        guard let m = month, let d = made, d.month == m.first else { return }
        await mind.tell(m, made: d.counts)
    }
}

/// The name over a part of the page.
private struct JournalGroupTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
    }
}

/// The days written, the words, and how it was.
private struct JournalMonthNumbers: View {
    let month: JournalMonth
    var body: some View {
        let days = month.days.count
        HStack(alignment: .lastTextBaseline, spacing: Theme.Space.xxl) {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(days)").font(Theme.Typography.statement(64)).foregroundStyle(Theme.Palette.text).monospacedDigit()
                Text(days == 1 ? "day" : "days").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
            }
            .accessibilityElement(children: .combine)
            JournalFigure(value: month.words.formatted(), name: month.words == 1 ? "word" : "words")
            if let m = month.mood { JournalFigure(value: JournalEntry.moods[min(4, max(0, Int(m.rounded()) - 1))], name: "mood") }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

/// Every day of it: how it was, how much was written, and whatever else kept coming up.
private struct JournalMonthCharts: View {
    let month: JournalMonth
    @State private var tab = JournalSeries.mood
    private struct Tab: Identifiable, Hashable { let id: String }

    var body: some View {
        let all = month.charts(health: HealthDays.shared.days), shown = all.first { $0.name == tab } ?? all.first
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if let s = shown {
                if all.count > 1 {
                    FilterRow(all: all.map { Tab(id: $0.name) }, picked: Binding(get: { Tab(id: s.name) }, set: { tab = $0.id })) { $0.id }
                        .padding(.horizontal, -Theme.Space.page)
                }
                DayMarks(show: .over(s), days: month.length, from: month.first)
            }
        }
    }
}

/// What was made, newest first. A tap opens it where it has a page.
private struct JournalMadeRows: View {
    let things: [JournalMade.Thing]
    @Environment(AppRouter.self) private var router
    @State private var all = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            JournalGroupTitle("Made").padding(.bottom, Theme.Space.m)
            ForEach(all ? things[...] : things.prefix(8)) { t in
                if let page = t.page {
                    Button {
                        if t.kind == .song { WidgetShelf.shared.side = .songs; SongShelf.shared.opens = t.id }
                        router.push(page)
                    } label: { PageRow(title: t.title, detail: t.at.journalDay, value: t.kind.name, more: true) }
                    .buttonStyle(.press)
                } else { PageRow(title: t.title, detail: t.at.journalDay, value: t.kind.name) }
            }
            if !all, things.count > 8 { Button("Show all \(things.count)") { all = true }.buttonStyle(.wideQuiet).padding(.top, Theme.Space.l) }
        }
    }
}

/// What was made in the app in a month: read from the shelves, nothing is kept.
struct JournalMade: Equatable {
    enum Kind: CaseIterable {
        case song, site, report, recording
        var name: String {
            switch self {
            case .song: "Song"
            case .site: "Site"
            case .report: "Report"
            case .recording: "Recording"
            }
        }
    }

    struct Thing: Identifiable, Equatable {
        let id: UUID, kind: Kind, title: String, at: Date
        /// Where it's opened.
        let page: AppPage?
    }

    let month: Date
    var things: [Thing]
    /// The ones in the journal, and the ones made here.
    var pictures: [Attachment]

    /// "2 songs", "1 report".
    var counts: [String] {
        var out = Kind.allCases.compactMap { k -> String? in
            let n = things.filter { $0.kind == k }.count
            return n == 0 ? nil : "\(n) \(k.name.lowercased())\(n == 1 ? "" : "s")"
        }
        if !pictures.isEmpty { out.append(pictures.count == 1 ? "1 picture" : "\(pictures.count) pictures") }
        return out
    }

    /// Going through every chat takes a moment, so that's not done on the main thread.
    @MainActor static func of(_ month: Date, photos entries: [JournalEntry], chats: [Conversation]) async -> JournalMade {
        let c = Calendar.current, end = c.date(byAdding: .month, value: 1, to: month) ?? month
        func isIn(_ d: Date) -> Bool { let day = JournalCounts.day(d, c); return day >= month && day < end }
        var things = SongShelf.shared.songs.filter { isIn($0.date) }.map { Thing(id: $0.id, kind: .song, title: $0.title, at: $0.date, page: .create) }
        for s in SiteShelf.shared.sites {
            // when it was first there, not when it was changed
            let at = s.versions.first?.at ?? s.at
            if isIn(at) { things.append(Thing(id: s.id, kind: .site, title: s.title.isEmpty ? s.url.lastPathComponent : s.title, at: at, page: .site(s.id))) }
        }
        for r in RecordingStore.shared.items where isIn(r.date) {
            things.append(Thing(id: r.id, kind: .recording, title: r.title, at: r.date, page: .recording(r.id)))
        }
        let photos = entries.filter { isIn($0.at) }.flatMap(\.photos)
        // a chat's last change is after everything in it; four hours: the last night of the month
        let near = chats.filter { $0.companionId == nil && !$0.isDark && $0.updatedAt >= month }, until = end.addingTimeInterval(4 * 3600)
        let found = await Task.detached(priority: .userInitiated) { () -> ([Thing], [(at: Date, picture: Attachment)]) in
            var reports: [Thing] = [], pictures: [(at: Date, picture: Attachment)] = []
            var seen = Set<UUID>()   // a chat that was split off holds the same messages again
            for chat in near {
                for m in chat.messages where (m.role == .assistant || m.role == .tool) && m.createdAt >= month && m.createdAt < until {
                    let day = JournalCounts.day(m.createdAt)
                    guard day >= month, day < end, seen.insert(m.id).inserted else { continue }
                    if m.research != nil { reports.append(Thing(id: m.id, kind: .report, title: chat.title, at: m.createdAt, page: .chat(chat.id))) }
                    // among what tools brought back are photos that were found and pictures of web pages: those weren't made
                    var made = m.role == .assistant
                    for p in m.parts {
                        switch p {
                        case .toolResult(let r): made = r.name == "generate_image"
                        case .generatedImage(let a): if made { pictures.append((m.createdAt, a)) }
                        default: break
                        }
                    }
                }
            }
            return (reports, pictures.sorted { $0.at < $1.at })
        }.value
        things += found.0
        let pictures = (photos + found.1.map(\.picture)).filter { FileManager.default.fileExists(atPath: AttachmentStore.url($0).path) }
        return JournalMade(month: month, things: things.sorted { $0.at > $1.at }, pictures: pictures)
    }
}

/// People and places in a text, wherever they stand in the sentence. The phone's own tagger, no model.
enum JournalNames {
    static func find(in text: String) -> [JournalMonth.Name] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var out: [JournalMonth.Name] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitPunctuation, .omitWhitespace, .joinNames]) { tag, range in
            if let tag, [.personalName, .placeName].contains(tag) { out.append(JournalMonth.Name(String(text[range]), tag == .personalName ? .person : .place)) }
            return true
        }
        return out
    }
}
