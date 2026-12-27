/*
 * JournalPieces.swift — the parts the journal's pages are made of: today's question, the numbers,
 * a square for every day, the charts, what it's about, the entries.
 */

import Charts
import HubKit
import SwiftUI

extension AppPage {
    var isJournal: Bool {
        switch self {
        case .journal, .journalWrite, .journalBrief, .journalEntry, .journalAsk: true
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
    var journalDay: String {
        let c = Calendar.current, d = JournalCounts.day(self), today = JournalCounts.day(Date())
        let n = c.dateComponents([.day], from: d, to: today).day ?? 99
        if n == 0 { return "Today" }
        if n == 1 { return "Yesterday" }
        let year = c.component(.year, from: d) == c.component(.year, from: today)
        return year ? d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) : d.formatted(.dateTime.day().month(.abbreviated).year())
    }
}

/// Today's question, with the way in.
struct TodayCard: View {
    @Environment(AppRouter.self) private var router
    /// nil in the list down the left: that isn't in the page's own space
    @Environment(\.pageSpace) private var space
    @State private var store = JournalStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide))).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                Text(store.question).font(.system(size: 26, weight: .semibold)).foregroundStyle(Theme.Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Theme.Space.m) {
                Button(store.draft?.text.isEmpty == false ? "Continue" : "Write") { open(talks: false) }.buttonStyle(.wideMain)
                Button { open(talks: true) } label: {
                    Image(systemName: "mic").font(.system(size: 19)).foregroundStyle(Theme.Palette.text)
                        .frame(width: 50, height: 50).background(Theme.Palette.surfaceStrong, in: Circle()).contentShape(Circle())
                }
                .buttonStyle(.press)
                .accessibilityLabel("Talk")
            }
        }
        .padding(Theme.Space.xl + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous))
        .modifier(GrowsFrom(id: "today", space: space, radius: Theme.Radius.canvas))
    }

    private func open(talks: Bool) {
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
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(value).font(.system(size: 22, weight: .semibold)).monospacedDigit().contentTransition(.numericText()).foregroundStyle(Theme.Palette.text)
            Text(name).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A square for each day of the last 18 weeks (more where there's room), brighter the more was written. Slide over it to
/// read a day. `topic`: only the days about that stay bright.
struct JournalCalendar: View {
    var topic: String? = nil
    /// right after writing: today's square fills in once it's on the screen
    var fills = false
    @State private var store = JournalStore.shared
    @State private var width: CGFloat = 340
    @State private var picked: Date?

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
                WhenSeen(value: store.days[today] ?? 0, from: fills ? 0 : nil) { words in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Theme.Palette.text.opacity(words > 0 ? Self.strength(words, about?.contains(today) ?? true) : 0))
                        .overlay { if picked == today { RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Theme.Palette.text, lineWidth: 1.5) } }
                        .frame(width: side, height: side)
                        .scaleEffect(words > 0 ? 1 : 0.2)
                }
                .offset(x: CGFloat(weeks - 1) * step, y: CGFloat(row) * step)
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
                Text(picked?.journalDay ?? (store.counts.longest == 1 ? "1 day" : "\(store.counts.longest) days")).font(Theme.Typography.body.weight(.semibold)).foregroundStyle(Theme.Palette.text)
                Spacer(minLength: Theme.Space.m)
                Text(words.map { $0 == 0 ? "Nothing written" : $0 == 1 ? "1 word" : "\($0) words" } ?? "Longest run").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
            }
            .monospacedDigit()
            .padding(.top, Theme.Space.xs)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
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
    @State private var tab = JournalSeries.mood
    private static let hours = "Time of day"

    var body: some View {
        let names = store.series.map(\.name) + [Self.hours], shown = names.contains(tab) ? tab : names[0]
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            ScrollView(.horizontal) {
                HStack(spacing: Theme.Space.xl + 4) {
                    ForEach(names, id: \.self) { n in
                        Button { withAnimation(Theme.Motion.quick) { tab = n } } label: {
                            Text(n).font(Theme.Typography.body.weight(.semibold)).foregroundStyle(n == shown ? Theme.Palette.text : Theme.Palette.textTertiary)
                                .frame(minHeight: Theme.Size.iconButton).contentShape(Rectangle())
                        }
                        .buttonStyle(.press)
                        .accessibilityAddTraits(n == shown ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            if shown == Self.hours { HoursChart(hours: store.counts.hours) }
            else if let s = store.series.first(where: { $0.name == shown }) { SeriesChart(series: s, days: 30).id(shown) }
        }
    }
}

/// The value read off a chart, and what it is.
private struct ReadOut: View {
    let value: String, note: String
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(value).font(.system(size: 24, weight: .semibold)).foregroundStyle(Theme.Palette.text)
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

/// One thing over the last days: a line for mood, bars for amounts, dots for what's done or not.
struct SeriesChart: View {
    let series: JournalSeries
    let days: Int
    @State private var at: Date?
    /// The words down the right grow with the type.
    @ScaledMetric(relativeTo: .footnote) private var words: CGFloat = 44

    var body: some View {
        let c = Calendar.current, today = JournalCounts.day(Date())
        let first = c.date(byAdding: .day, value: 1 - days, to: today) ?? today
        let shown = series.days.filter { $0.day >= first && $0.day <= today }
        let pick = at.flatMap { a in shown.min { abs($0.day.timeIntervalSince(a)) < abs($1.day.timeIntervalSince(a)) } }
        let mean = shown.isEmpty ? 0 : shown.reduce(0) { $0 + $1.value } / Double(shown.count)
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            switch series.chart {
            case .dots:
                ReadOut(value: pick.map { $0.value > 0 ? "Yes" : "No" } ?? "\(shown.filter { $0.value > 0 }.count) days", note: pick?.day.journalDay ?? "Last \(days) days")
                dots(first, shown, c)
            case .line, .columns:
                ReadOut(value: shown.isEmpty ? "Nothing yet" : series.shown(pick?.value ?? mean), note: pick?.day.journalDay ?? "Average, \(days) days")
                chart(shown, first, today, pick, c)
                Ends(words: [first, c.date(byAdding: .day, value: days / 2, to: first) ?? first, today].map { $0.formatted(.dateTime.day().month(.abbreviated)) })
                    .padding(.trailing, words + 6)
            }
        }
    }

    private func chart(_ shown: [JournalSeries.Day], _ first: Date, _ today: Date, _ pick: JournalSeries.Day?, _ c: Calendar) -> some View {
        let isMood = series.name == JournalSeries.mood
        let isLine = series.chart == .line, values = shown.map(\.value)
        let high = values.max() ?? 1, least = values.min() ?? 0, room = max((high - least) * 0.15, 0.5)
        // a line that isn't mood is a number that hardly moves (a weight): from zero up it would look flat
        let low: Double = isMood ? 1 : isLine ? least - room : 0
        let scale: ClosedRange<Double> = isMood ? 0.8...5.2 : isLine ? low...(high + room) : 0...(max(high, 1) * 1.08)
        let marks: [Double] = isMood ? [1, 3, 5] : isLine ? (high > least ? [least, high] : [high]) : Self.ticks(max(high, 1))
        // a bar is a day wide, a point stands at its start
        let end = c.date(byAdding: .hour, value: isLine ? 12 : 24, to: today) ?? today
        return Chart {
            if isLine { line(shown, pick, from: low) } else { bars(shown, pick) }
        }
        .chartXScale(domain: first...end)
        .chartYScale(domain: scale)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: marks) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Theme.Palette.hairline)
                AxisValueLabel(horizontalSpacing: Theme.Space.s) {
                    Text(v.as(Double.self).map(series.shown) ?? "").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.8).frame(width: words, alignment: .trailing)
                }
            }
        }
        .chartXSelection(value: $at)
        .frame(height: 132)
    }

    @ChartContentBuilder private func line(_ shown: [JournalSeries.Day], _ pick: JournalSeries.Day?, from low: Double) -> some ChartContent {
        ForEach(shown, id: \.day) { d in
            AreaMark(x: .value("Day", d.day), yStart: .value("Low", low), yEnd: .value("Value", d.value)).foregroundStyle(Theme.Palette.surface)
        }
        ForEach(shown, id: \.day) { d in
            LineMark(x: .value("Day", d.day), y: .value("Value", d.value)).foregroundStyle(Theme.Palette.text)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .accessibilityLabel(Text(d.day.journalDay)).accessibilityValue(Text(series.shown(d.value)))
        }
        if let pick { RuleMark(x: .value("Day", pick.day)).foregroundStyle(Theme.Palette.hairlineStrong).lineStyle(StrokeStyle(lineWidth: 1)) }
        if let d = pick ?? shown.last {
            PointMark(x: .value("Day", d.day), y: .value("Value", d.value)).symbolSize(196).foregroundStyle(Theme.Palette.background)
            PointMark(x: .value("Day", d.day), y: .value("Value", d.value)).symbolSize(78).foregroundStyle(Theme.Palette.text)
        }
    }

    @ChartContentBuilder private func bars(_ shown: [JournalSeries.Day], _ pick: JournalSeries.Day?) -> some ChartContent {
        ForEach(shown, id: \.day) { d in
            BarMark(x: .value("Day", d.day, unit: .day), y: .value("Value", d.value), width: .ratio(0.78))
                .foregroundStyle(d.day == pick?.day ? Theme.Palette.text : Theme.Palette.chart)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                .accessibilityLabel(Text(d.day.journalDay)).accessibilityValue(Text(series.shown(d.value)))
        }
    }

    /// The whole and the half of a round number near the top.
    private static func ticks(_ top: Double) -> [Double] {
        let size = pow(10, floor(log10(top)))
        let n = [8, 6, 4, 2, 1].map { $0 * size }.first { $0 <= top } ?? top
        return n >= 2 || n != n.rounded() ? [n / 2, n] : [n]
    }

    private func dots(_ first: Date, _ shown: [JournalSeries.Day], _ c: Calendar) -> some View {
        let there = Dictionary(shown.map { ($0.day, $0.value) }) { $1 }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Space.xs), count: 10), spacing: Theme.Space.m) {
            ForEach(0..<days, id: \.self) { n in
                let day = c.date(byAdding: .day, value: n, to: first) ?? first, v = there[day]
                Button { at = at == day || v == nil ? nil : day } label: {
                    ZStack {
                        if let v {
                            if v > 0 { Circle().fill(Theme.Palette.text) } else { Circle().strokeBorder(Theme.Palette.hairlineStrong, lineWidth: 1.5) }
                        } else { Circle().fill(Theme.Palette.surfaceStrong).frame(width: 5, height: 5) }
                    }
                    .frame(width: 26, height: 26)
                    .overlay { if at == day { Circle().strokeBorder(Theme.Palette.text, lineWidth: 1.5).padding(-4) } }
                    .frame(maxWidth: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(day.journalDay): \(v.map { $0 > 0 ? "yes" : "no" } ?? "nothing written")")
            }
        }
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
    @Binding var topic: String?
    @State private var store = JournalStore.shared

    var body: some View {
        let all = Array(store.counts.topics.prefix(6)), most = max(1, all.first?.count ?? 1)
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text("You write about").font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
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
                .accessibilityLabel("\(t.name), \(t.count) entries")
                .accessibilityAddTraits(topic == t.name ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}

/// Everything written, newest first.
struct JournalEntries: View {
    @Binding var topic: String?
    let open: (UUID) -> Void
    @State private var store = JournalStore.shared
    @State private var all = false

    var body: some View {
        let entries = topic.map { t in store.entries.filter { $0.topics.contains(t) } } ?? store.entries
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

extension Remembered {
    /// "2027-01-08" and "05-14" as people write them.
    var dayName: String? {
        guard let p = day?.split(separator: "-").compactMap({ Int($0) }), p.count >= 2 else { return nil }
        let d = Calendar.current.date(from: DateComponents(year: p.count == 3 ? p[0] : 2028, month: p[p.count - 2], day: p[p.count - 1]))
        return d?.formatted(.dateTime.day().month(.abbreviated))
    }
}
