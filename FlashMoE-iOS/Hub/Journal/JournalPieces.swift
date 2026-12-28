/*
 * JournalPieces.swift — the parts the journal's pages are made of: today's question, the numbers,
 * a square for every day, the charts, what it's about, the entries, a question and its cards.
 */

import Charts
import HubKit
import SwiftUI

extension AppPage {
    var isJournal: Bool {
        switch self {
        case .journal, .journalWrite, .journalCare, .journalEntry, .journalAsk, .journalMonth, .journalEarlier: true
        default: false
        }
    }
}

/// How a day was, as five dots.
struct MoodDots: View {
    let mood: Int
    var body: some View {
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { n in
                Circle().fill(n <= mood ? Theme.Palette.text : Theme.Palette.surfaceStrong).frame(width: 6, height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(JournalEntry.moods[min(4, max(0, mood - 1))])
    }
}

extension Date {
    /// "Today", "Yesterday", "Tue 22 Dec". A journal's day ends at four in the morning.
    var journalDay: String { JournalCounts.day(self).journalDayName }

    /// The same for what's a day already: `journalDay` would make the one before of its midnight.
    var journalDayName: String {
        let c = Calendar.current, d = c.startOfDay(for: self), today = JournalCounts.day(Date())
        let n = c.dateComponents([.day], from: d, to: today).day ?? 99
        if n == 0 { return "Today" }
        if n == 1 { return "Yesterday" }
        let year = c.component(.year, from: d) == c.component(.year, from: today)
        return year ? d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) : d.formatted(.dateTime.day().month(.abbreviated).year())
    }
}

/// Today's question: tap to write, the button to talk. Written, it's the way to today's entry.
struct TodayCard: View {
    @Environment(AppRouter.self) private var router
    /// nil in the list down the left: that isn't in the page's own space
    @Environment(\.pageSpace) private var space
    @State private var store = JournalStore.shared

    var body: some View {
        let today = store.counts.wroteToday ? store.entries.first : nil, half = store.draft.flatMap { $0.text.isEmpty ? nil : $0.text }
        HStack(spacing: Theme.Space.l) {
            Button { if let e = today { go(.journalEntry(e.id)) } else { write(talks: false) } } label: {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide))).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                    Text(today != nil ? "Today" : half != nil ? "Continue" : store.question).font(Theme.Typography.title).foregroundStyle(Theme.Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let t = today?.text ?? half, !t.isEmpty {
                        Text(t).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, Theme.Space.xl + 2).padding(.vertical, Theme.Space.l + 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            Button { if let e = today { go(.journalEntry(e.id)) } else { write(talks: true) } } label: {
                Image(systemName: today != nil ? "checkmark" : "microphone").font(.system(size: 19, weight: .medium)).foregroundStyle(Theme.Palette.onProminent)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 50, height: 50).background(Theme.Palette.prominent, in: Circle()).contentShape(Circle())
            }
            .buttonStyle(.press)
            .accessibilityLabel(today != nil ? "Open today" : "Talk")
        }
        .padding(.trailing, Theme.Space.l)
        .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous))
        .modifier(GrowsFrom(id: "today", space: space, radius: Theme.Radius.canvas))
    }

    private func go(_ page: AppPage) { if space == nil { router.path = [.journal, page] } else { router.push(page) } }

    private func write(talks: Bool) {
        store.talks = talks
        let page = AppPage.journalWrite(store.page())
        if space == nil { router.path = [.journal, page] } else { router.grow(page, over: [.journal]) }
    }
}

/// How many, how many in a row, how often.
struct JournalNumbers: View {
    @State private var store = JournalStore.shared
    var body: some View {
        // an entry just written is counted once this page is back
        WhenSeen(value: [Double(store.counts.entries), Double(store.counts.run), store.counts.perWeek]) { n in
            HStack(alignment: .lastTextBaseline, spacing: Theme.Space.xxl) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(Int(n[0]))").font(Theme.Typography.statement(64)).foregroundStyle(Theme.Palette.text).monospacedDigit().contentTransition(.numericText(value: n[0]))
                    Text(n[0] == 1 ? "entry" : "entries").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                }
                .accessibilityElement(children: .combine)
                JournalFigure(value: "\(Int(n[1]))", name: n[1] == 1 ? "day in a row" : "days in a row")
                JournalFigure(value: JournalAsk.short((n[2] * 10).rounded() / 10), name: "a week")
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

/// A number or a word, and what it is.
struct JournalFigure: View {
    let value: String
    let name: String
    var size: CGFloat = 22
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(value).font(Theme.Typography.statement(size)).monospacedDigit().contentTransition(.numericText()).foregroundStyle(Theme.Palette.text)
            Text(name).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A square for each day of the last 18 weeks (more where there's room), brighter the more was written. Slide over it to
/// read a day. `topic`: only the days about that stay bright.
struct JournalCalendar: View {
    var topic: String? = nil
    @State private var store = JournalStore.shared
    @State private var width: CGFloat = 340
    @State private var picked: Date?
    /// Today's square has just filled in: the days before it answer, back to the last gap.
    @State private var inARow: [Date] = []
    @State private var answers = 0

    private struct Month: Identifiable {
        let column: Int, name: String
        var id: Int { column }
    }
    private static let gap: CGFloat = 3
    private var weeks: Int { max(18, Int((width + Self.gap) / (24 + Self.gap))) }
    /// Together they are exactly as wide as the page.
    private var side: CGFloat { max(8, (width - Self.gap * CGFloat(weeks - 1)) / CGFloat(weeks)) }

    var body: some View {
        let c = Calendar.current, today = JournalCounts.day(Date())
        let week = c.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let first = c.date(byAdding: .day, value: -7 * (weeks - 1), to: week) ?? today
        let about = topic.map { t in Set(store.entries.filter { $0.topics.contains(t) }.map { JournalCounts.day($0.at) }) }
        let step = side + Self.gap
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            ZStack(alignment: .topLeading) {
                ForEach(months(from: first, c)) { m in
                    Text(m.name).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary).fixedSize().offset(x: CGFloat(m.column) * step)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 18, alignment: .topLeading)
            Canvas { ctx, _ in
                for col in 0..<weeks {
                    for row in 0..<7 {
                        guard let day = c.date(byAdding: .day, value: col * 7 + row, to: first), day <= today else { continue }
                        let box = CGRect(x: CGFloat(col) * step, y: CGFloat(row) * step, width: side, height: side)
                        let path = Path(roundedRect: box, cornerRadius: 4, style: .continuous)
                        let words = store.days[day] ?? 0
                        if words > 0, day != today {
                            ctx.fill(path, with: .color(Theme.Palette.text.opacity(Self.strength(words, about?.contains(day) ?? true))))
                        } else { ctx.fill(path, with: .color(Theme.Palette.surface)) }
                        if day == picked || (picked == nil && day == today && words == 0) {
                            ctx.stroke(Path(roundedRect: box.insetBy(dx: 0.75, dy: 0.75), cornerRadius: 3.5, style: .continuous), with: .color(Theme.Palette.text), lineWidth: 1.5)
                        }
                    }
                }
            }
            // never a width of its own: the page's width is what `width` is measured from
            .frame(maxWidth: .infinity).frame(height: step * 7 - Self.gap)
            .overlay(alignment: .topLeading) {
                let row = c.dateComponents([.day], from: week, to: today).day ?? 0
                WhenSeen(value: store.days[today] ?? 0) { words in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Theme.Palette.text.opacity(words > 0 ? Self.strength(words, about?.contains(today) ?? true) : 0))
                        .overlay { if picked == today { RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Theme.Palette.text, lineWidth: 1.5) } }
                        .frame(width: side, height: side)
                        .scaleEffect(words > 0 ? 1 : 0.2)
                        .onChange(of: words > 0) { _, on in if on { answer(today) } }
                }
                .offset(x: CGFloat(weeks - 1) * step, y: CGFloat(row) * step)
                .allowsHitTesting(false)
            }
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ForEach(Array(inARow.enumerated()), id: \.element) { i, day in
                        let n = c.dateComponents([.day], from: first, to: day).day ?? 0
                        if n >= 0 { DayAnswers(after: 0.26 + Double(i) * 0.038, side: side).offset(x: CGFloat(n / 7) * step, y: CGFloat(n % 7) * step) }
                    }
                }
                .id(answers)
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { pick($0.location, first, today, c, toggles: true) })
            .simultaneousGesture(DragGesture(minimumDistance: 10).onChanged { g in
                if abs(g.translation.width) > abs(g.translation.height) { pick(g.location, first, today, c, toggles: false) }
            })
            .slidesItself()
            .sensoryFeedback(.selection, trigger: picked)
            .accessibilityElement()
            .accessibilityLabel("Days written")
            .accessibilityValue("\(store.days.keys.filter { $0 >= first }.count) in the last \(weeks) weeks")
            HStack {
                let words = picked.map { store.days[$0] ?? 0 }
                Text(picked?.journalDayName ?? (store.counts.longest == 1 ? "1 day" : "\(store.counts.longest) days")).font(Theme.Typography.body.weight(.semibold)).foregroundStyle(Theme.Palette.text)
                Spacer(minLength: Theme.Space.m)
                Text(words.map { $0 == 0 ? "Nothing written" : $0 == 1 ? "1 word" : "\($0) words" } ?? "Longest run").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
            }
            .monospacedDigit()
            .padding(.top, Theme.Space.xs)
            if store.settings.health, HealthDays.isThere {
                Text(picked.flatMap { HealthDays.shared.line($0) } ?? " ").font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func answer(_ today: Date) {
        let all = Moments.run(Set(store.days.keys), today: today)
        guard all.count > 1, Moment.mayPlay else { return }
        answers += 1
        inARow = all
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            inARow = []
        }
    }

    /// One of them: it swells and goes back.
    private struct DayAnswers: View {
        let after: Double
        let side: CGFloat
        @State private var plays = 0
        private struct Look { var scale: CGFloat = 1, there = 0.0 }

        var body: some View {
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.Palette.text)
                .frame(width: side, height: side)
                .keyframeAnimator(initialValue: Look(), trigger: plays) { v, l in v.scaleEffect(l.scale).opacity(l.there) } keyframes: { _ in
                    KeyframeTrack(\.scale) {
                        LinearKeyframe(1, duration: after)
                        CubicKeyframe(1.42, duration: 0.154)
                        SpringKeyframe(1, duration: 0.286, spring: Spring(response: 0.3, dampingRatio: 0.74))
                    }
                    KeyframeTrack(\.there) {
                        LinearKeyframe(0, duration: after)
                        LinearKeyframe(1, duration: 0.12)
                        LinearKeyframe(0, duration: 0.32)
                    }
                }
                .onAppear { plays += 1 }
        }
    }

    /// How bright a day's square is.
    private static func strength(_ words: Int, _ on: Bool) -> Double { on ? 0.34 + 0.66 * min(1, Double(words) / 200) : 0.16 }

    private func pick(_ at: CGPoint, _ first: Date, _ today: Date, _ c: Calendar, toggles: Bool) {
        let step = side + Self.gap, col = min(weeks - 1, max(0, Int(at.x / step))), row = min(6, max(0, Int(at.y / step)))
        guard let day = c.date(byAdding: .day, value: col * 7 + row, to: first), day <= today else { return }
        picked = toggles && picked == day ? nil : day
    }

    /// The first column of each month, unless the next one is right behind it.
    private func months(from first: Date, _ c: Calendar) -> [Month] {
        var out: [Month] = [], last = -1
        for col in 0..<weeks {
            guard let d = c.date(byAdding: .day, value: col * 7, to: first) else { continue }
            let m = c.component(.month, from: d)
            if m != last {
                if let l = out.last, col - l.column < 3 { out.removeLast() }
                if col <= weeks - 2 { out.append(Month(column: col, name: d.formatted(.dateTime.month(.abbreviated)))) }
                last = m
            }
        }
        return out
    }
}

/// Mood, and whatever else keeps coming up, over the last 30 days; and when you write.
struct JournalCharts: View {
    @State private var store = JournalStore.shared
    @State private var tab = Tab(id: JournalSeries.mood)
    private struct Tab: Identifiable, Hashable { let id: String }
    private static let hours = Tab(id: "Time of day")

    var body: some View {
        let names = store.series.map { Tab(id: $0.name) } + [Self.hours], shown = names.contains(tab) ? tab : names[0]
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            FilterRow(all: names, picked: Binding(get: { shown }, set: { tab = $0 })) { $0.id }
                .padding(.horizontal, -Theme.Space.page)
            ZStack(alignment: .top) {
                if let s = store.series.first(where: { $0.name == shown.id }) {
                    // what was just written comes in once this page is back
                    WhenSeen(value: s) { DayMarks(show: .over($0)) }.transition(.opacity)
                } else { HoursChart(hours: store.counts.hours).transition(.opacity) }
            }
        }
    }
}

/// The value read off a chart, and what it is.
private struct ReadOut: View {
    let value: String, note: String
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(value).font(Theme.Typography.statement(28)).foregroundStyle(Theme.Palette.text)
            Spacer(minLength: Theme.Space.m)
            Text(note).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
        }
        .monospacedDigit()
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

private struct Ends: View {
    let words: [String]
    var body: some View {
        HStack {
            ForEach(Array(words.enumerated()), id: \.offset) { i, w in
                if i > 0 { Spacer(minLength: Theme.Space.s) }
                Text(w)
            }
        }
        .font(Theme.Typography.meta).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
        .accessibilityHidden(true)
    }
}

/// What time of day the entries are from.
private struct HoursChart: View {
    let hours: [Int]
    @State private var at: Double?

    var body: some View {
        let most = hours.indices.max { hours[$0] < hours[$1] } ?? 0
        let hour = at.map { min(23, max(0, Int($0.rounded()))) } ?? most, n = hours[hour]
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            ReadOut(value: at == nil ? "Mostly at \(name(most))" : name(hour), note: n == 1 ? "1 entry" : "\(n) entries")
            Chart(hours.indices, id: \.self) { h in
                RectangleMark(xStart: .value("From", Double(h) - 0.39), xEnd: .value("To", Double(h) + 0.39), yStart: .value("None", 0), yEnd: .value("Entries", hours[h]))
                    .foregroundStyle(h == hour ? Theme.Palette.text : Theme.Palette.chart)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                    .accessibilityLabel(Text(name(h))).accessibilityValue(Text("\(hours[h]) entries"))
            }
            .chartXScale(domain: -0.6...23.6)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartXSelection(value: $at)
            .frame(height: 132)
            .overlay(alignment: .bottom) { Hairline() }
            Ends(words: [name(0), name(12), name(23)])
        }
    }

    private func name(_ h: Int) -> String {
        (Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date()) ?? Date()).formatted(date: .omitted, time: .shortened)
    }
}

/// The subjects, by how many entries they're in. A tap shows only those entries.
struct JournalTopics: View {
    var title = "You write about"
    /// These instead of the whole journal's.
    var only: [JournalCounts.Topic]? = nil
    @Binding var topic: String?
    @State private var store = JournalStore.shared

    var body: some View {
        let all = Array((only ?? store.counts.topics).prefix(6)), most = max(1, all.first?.count ?? 1)
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text(title).font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
            ForEach(all, id: \.name) { t in
                Button { withAnimation(Theme.Motion.quick) { topic = topic == t.name ? nil : t.name } } label: {
                    HStack(spacing: Theme.Space.m) {
                        Text(t.name).font(Theme.Typography.line).foregroundStyle(Theme.Palette.text).lineLimit(1).frame(width: 96, alignment: .leading)
                        GeometryReader { g in
                            UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4)
                                .fill(topic == t.name ? Theme.Palette.text : Theme.Palette.chart)
                                .frame(width: max(4, g.size.width * CGFloat(t.count) / CGFloat(most)))
                        }
                        .frame(height: 14)
                        Text("\(t.count)").font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.text).frame(width: 34, alignment: .trailing)
                    }
                    .opacity(topic == nil || topic == t.name ? 1 : 0.4)
                    .frame(minHeight: 36).contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(t.count == 1 ? "\(t.name), 1 entry" : "\(t.name), \(t.count) entries")
                .accessibilityAddTraits(topic == t.name ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}

/// Everything written, newest first.
struct JournalEntries: View {
    @Binding var topic: String?
    /// These instead of the whole journal.
    var only: [JournalEntry]? = nil
    let open: (UUID) -> Void
    @State private var store = JournalStore.shared
    @State private var all = false

    var body: some View {
        let entries = only ?? topic.map { t in store.entries.filter { $0.topics.contains(t) } } ?? store.entries
        LazyVStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Entries").font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: Theme.Space.m)
                if let t = topic {
                    Button { withAnimation(Theme.Motion.quick) { topic = nil } } label: {
                        Label(t, systemImage: "xmark").font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.text).frame(minHeight: Theme.Size.iconButton).contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Show all, not only \(t)")
                }
            }
            .padding(.bottom, Theme.Space.s)
            ForEach(all ? entries[...] : entries.prefix(20)) { e in
                Button { open(e.id) } label: { row(e) }.buttonStyle(.press)
                if e.id != entries.last?.id { Hairline() }
            }
            if !all, entries.count > 20 { Button("Show all \(entries.count)") { all = true }.buttonStyle(.wideQuiet).padding(.top, Theme.Space.l) }
        }
    }

    private func row(_ e: JournalEntry) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack {
                Text(e.at.journalDay).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                Spacer(minLength: Theme.Space.m)
                if let h = HealthDays.shared.line(JournalCounts.day(e.at)) {
                    Text(h).font(Theme.Typography.meta).monospacedDigit().foregroundStyle(Theme.Palette.textTertiary).lineLimit(1).minimumScaleFactor(0.75)
                }
                if let m = e.mood { MoodDots(mood: m) }
            }
            HStack(alignment: .top, spacing: Theme.Space.m) {
                Text(e.text.isEmpty ? "Photo" : e.text).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).lineLimit(3).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let p = e.photos.first { AttachmentThumb(attachment: p, side: 56).frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)) }
            }
        }
        .padding(.vertical, Theme.Space.l)
        .contentShape(Rectangle())
    }
}

/// What was asked, at the right, like in a chat.
struct JournalQuestion: View {
    let text: String, id: UUID
    var body: some View {
        Text(text).font(Theme.Typography.body).foregroundStyle(Theme.Palette.onProminent)
            .padding(.horizontal, Theme.Space.xl).padding(.vertical, Theme.Space.m)
            .background(Theme.Palette.prominent, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 48)
            .modifier(Arrives(from: CGSize(width: 0, height: 90), scale: 0.94, once: id.uuidString))
    }
}

/// A day and what was written on it. Opens the entry.
struct JournalCard: View {
    let entry: UUID, at: Date, text: String
    var lines: Int? = nil
    @Environment(AppRouter.self) private var router

    var body: some View {
        Button { router.push(.journalEntry(entry)) } label: {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(at.journalDay).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                Text(text).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).lineLimit(lines).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Space.xl)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        }
        .buttonStyle(.press)
    }
}

/// What could be asked next, a row each.
struct JournalIdeas: View {
    let all: [String]
    let ask: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(all, id: \.self) { q in
                Hairline()
                Button { ask(q) } label: {
                    HStack(spacing: Theme.Space.m) {
                        Text(q).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "plus").font(.system(size: 16)).foregroundStyle(Theme.Palette.textTertiary)
                    }
                    .frame(minHeight: 52).contentShape(Rectangle())
                }
                .buttonStyle(.press)
            }
        }
    }
}

extension Remembered {
    /// "2027-01-08" and "05-14" as people write them.
    var dayName: String? {
        guard let p = day?.split(separator: "-").compactMap({ Int($0) }), p.count >= 2 else { return nil }
        let d = Calendar.current.date(from: DateComponents(year: p.count == 3 ? p[0] : 2028, month: p[p.count - 2], day: p[p.count - 1]))
        return d?.formatted(.dateTime.day().month(.abbreviated))
    }
}
