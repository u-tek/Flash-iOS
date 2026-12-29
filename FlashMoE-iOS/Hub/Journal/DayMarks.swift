/*
 * DayMarks.swift — the journal's one chart. Every day is one mark, and the marks stay the same ones:
 * for another subject they move to other heights, for a comparison they sort themselves into two groups.
 */

import HubKit
import SwiftUI

struct DayMarks: View {
    enum Show: Equatable {
        /// not known yet: they lie on the ground
        case rest
        case over(JournalSeries)
        /// the days with and the days without
        case apart(JournalSeries, [JournalAsk.Group])

        var series: JournalSeries? {
            switch self {
            case .rest: nil
            case .over(let s), .apart(let s, _): s
            }
        }
    }

    let show: Show
    var days = 30
    /// The first of them. Nil: the last one is today.
    var from: Date? = nil
    @State private var at: Date?
    @State private var width: CGFloat = 330
    /// They rise once they're on the screen.
    @State private var isUp = false
    /// The words down the right grow with the type.
    @ScaledMetric(relativeTo: .footnote) private var words: CGFloat = 48
    @Environment(\.accessibilityReduceMotion) private var still

    private static let height: CGFloat = 150, ground: CGFloat = 142

    private struct Mark: Identifiable, Equatable {
        let day: Date
        var x: CGFloat, y: CGFloat = DayMarks.ground - 4, w: CGFloat = 4, h: CGFloat = 4
        var o = 0.0
        var isHollow = false
        var value: Double?
        var id: Date { day }
    }

    /// A line across, and what it stands for.
    private struct Step: Identifiable { let y: CGFloat, word: String; var id: String { word } }

    private struct Scale {
        let low: Double, high: Double
        func y(_ v: Double) -> CGFloat { DayMarks.ground - CGFloat((v - low) / max(0.0001, high - low)) * (DayMarks.ground - 10) }
    }

    var body: some View {
        let c = Calendar.current, (first, last) = span
        let shown = isUp ? show : .rest, all = marks(shown, first, c), pick = all.first { $0.day == at }
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            head(pick)
            plot(shown, all, pick)
            foot(shown, first, last)
        }
        .animation(Theme.Motion.page, value: shown)
        .onAppear { isUp = true }
        .onChange(of: show) { at = nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(show.series?.name ?? "Chart")
        .accessibilityValue(spoken(pick))
        .accessibilityAdjustableAction { d in
            let has = all.filter { $0.value != nil }.map(\.day), i = at.flatMap { a in has.firstIndex(of: a) } ?? (d == .increment ? -1 : has.count)
            let n = i + (d == .increment ? 1 : -1)
            at = has.indices.contains(n) ? has[n] : nil
        }
    }

    private var span: (first: Date, last: Date) {
        let c = Calendar.current, today = JournalCounts.day(Date())
        if let from { return (from, c.date(byAdding: .day, value: days - 1, to: from) ?? from) }
        return (c.date(byAdding: .day, value: 1 - days, to: today) ?? today, today)
    }

    private func plot(_ shown: Show, _ all: [Mark], _ pick: Mark?) -> some View {
        ZStack(alignment: .topLeading) {
            if case .over(let s) = shown { scale(s, all).transition(.opacity) }
            ForEach(Array(all.enumerated()), id: \.element.id) { i, m in
                mark(m)
                    .animation(still ? Theme.Motion.plain : Theme.Motion.page.delay(Double(i) * 0.009), value: m)
                    .opacity(pick == nil || pick?.day == m.day ? 1 : 0.32)
            }
            if case .apart(let s, let g) = shown { averages(s, g, all).transition(.opacity) }
            if let p = pick, case .over = shown {
                Rectangle().fill(Theme.Palette.hairlineStrong).frame(width: 1, height: Self.height).offset(x: p.x)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        .frame(height: Self.height, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture().onEnded { g in
            let d = nearest(g.location, all)
            at = at == d ? nil : d
        })
        .simultaneousGesture(DragGesture(minimumDistance: 10)
            .onChanged { g in if abs(g.translation.width) > abs(g.translation.height) || at != nil { at = nearest(g.location, all) } }
            .onEnded { _ in at = nil })
        .slidesItself()
        .sensoryFeedback(.selection, trigger: at) { _, new in new != nil }
    }

    // MARK: words

    /// The whole time, or the day under the finger.
    @ViewBuilder private func head(_ pick: Mark?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s + 2) {
            if let s = show.series {
                if let p = pick, let v = p.value {
                    Text(value(v, s)).font(Theme.Typography.statement(28)).contentTransition(.numericText(value: v))
                    Text(p.day.journalDayName).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                } else if case .over = show {
                    let w = whole(s)
                    Text(w.0).font(Theme.Typography.statement(28)).contentTransition(.numericText())
                    Text(w.1).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                } else {
                    Text(s.name).font(Theme.Typography.statement(28))
                }
            }
        }
        .foregroundStyle(Theme.Palette.text)
        .monospacedDigit()
        .lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
        .animation(Theme.Motion.quick, value: at)
    }

    private func value(_ v: Double, _ s: JournalSeries) -> String { s.chart == .dots ? (v > 0 ? "Yes" : "No") : s.shown(v) }

    /// What it comes to over all the days shown.
    private func whole(_ s: JournalSeries) -> (String, String) {
        let v = values(s)
        guard !v.isEmpty else { return ("Nothing yet", "") }
        if s.chart == .dots {
            let n = v.filter { $0 > 0 }.count
            return (n == 1 ? "1 day" : "\(n) days", from == nil ? "of the last \(days)" : "of \(days)")
        }
        return (s.shown(v.reduce(0, +) / Double(v.count)), from == nil ? "average, \(days) days" : "average")
    }

    private func values(_ s: JournalSeries) -> [Double] {
        let (first, last) = span
        return s.days.filter { $0.day >= first && $0.day <= last }.map(\.value)
    }

    private func spoken(_ pick: Mark?) -> String {
        guard let s = show.series else { return "" }
        if let p = pick, let v = p.value { return "\(p.day.journalDayName): \(value(v, s))" }
        if case .apart(_, let g) = show { return g.map { "\($0.label): \(mean($0.average, s)), \($0.days) days" }.joined(separator: ". ") }
        let w = whole(s)
        return "\(w.0) \(w.1)"
    }

    /// An average keeps its decimal here: two words for mood would often be the same one.
    private func mean(_ v: Double, _ s: JournalSeries) -> String {
        JournalAsk.short((v * 10).rounded() / 10) + (s.name == JournalSeries.mood ? " of 5" : s.unit.isEmpty ? "" : " \(s.unit)")
    }

    @ViewBuilder private func foot(_ shown: Show, _ first: Date, _ last: Date) -> some View {
        if case .apart(let s, let g) = shown {
            HStack(alignment: .top, spacing: Theme.Space.m) {
                ForEach(g.indices, id: \.self) { i in
                    VStack(spacing: Theme.Space.xxs) {
                        Text(mean(g[i].average, s)).font(Theme.Typography.title).monospacedDigit().foregroundStyle(Theme.Palette.text)
                        Text(g[i].label).foregroundStyle(Theme.Palette.text)
                        Text("\(g[i].days) days").monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
                    }
                    .font(Theme.Typography.line).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                }
            }
            .transition(.opacity.combined(with: .offset(y: Theme.Space.m)))
        } else {
            HStack {
                Text(first.journalDayName)
                Spacer()
                Text(last.journalDayName)
            }
            .font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
            .padding(.trailing, words + 6)
            .transition(.opacity)
        }
    }

    // MARK: marks

    private func mark(_ m: Mark) -> some View {
        let r = min(m.w, m.h) / 2
        return RoundedRectangle(cornerRadius: min(r, 5), style: .continuous).fill(Theme.Palette.text)
            .overlay { RoundedRectangle(cornerRadius: min(r, 5), style: .continuous).fill(Theme.Palette.background).padding(2).opacity(m.isHollow ? 1 : 0) }
            .frame(width: m.w, height: m.h)
            .opacity(m.o)
            .offset(x: m.x - m.w / 2, y: m.y)
    }

    private func marks(_ show: Show, _ first: Date, _ c: Calendar) -> [Mark] {
        let step = max(1, width - words - 6) / CGFloat(days)
        var out = (0..<days).map { n in Mark(day: c.date(byAdding: .day, value: n, to: first) ?? first, x: (CGFloat(n) + 0.5) * step) }
        switch show {
        case .rest:
            for i in out.indices { out[i].o = 0.3 }
        case .over(let s):
            let there = Dictionary(s.days.map { ($0.day, $0.value) }) { $1 }, k = scale(s), dot = min(7, max(3, step * 0.8))
            for i in out.indices {
                guard let v = there[out[i].day] else { continue }
                out[i].value = v
                out[i].o = 1
                switch s.chart {
                case .line: out[i].w = dot; out[i].h = dot; out[i].y = k.y(v) - dot / 2
                case .columns, .dots:
                    let top = s.chart == .dots ? Self.ground - 84 : k.y(v)
                    if v > 0 { out[i].w = dot; out[i].y = min(top, Self.ground - 4); out[i].h = Self.ground - out[i].y } else { out[i].o = 0.3 }
                }
            }
        case .apart(let s, let g):
            let all = g.flatMap { $0.marks.map(\.value) }, k = Scale(low: all.min() ?? 0, high: all.max() ?? 1)
            let d: CGFloat = (g.map(\.days).max() ?? 0) > 40 ? 7 : 10, place = Dictionary(out.indices.map { (out[$0].day, $0) }) { $1 }
            for (side, group) in g.enumerated() {
                let middle = width * (side == 0 ? 0.25 : 0.75)
                var used: [(n: Int, y: CGFloat)] = []
                for m in group.marks {
                    guard let i = place[m.day] else { continue }
                    // side by side where they'd lie on each other
                    let y = k.y(m.value) - d / 2
                    var n = 0
                    while used.contains(where: { $0.n == n && abs($0.y - y) < d + 1 }) { n += 1 }
                    used.append((n, y))
                    let off = CGFloat((n + 1) / 2) * (n % 2 == 1 ? 1 : -1) * (d + 1)
                    out[i] = Mark(day: m.day, x: middle + off, y: y, w: d, h: d, o: 1, isHollow: side == 0, value: s.chart == .dots ? (m.value > 0 ? 1 : 0) : m.value)
                }
            }
        }
        return out
    }

    private func nearest(_ p: CGPoint, _ all: [Mark]) -> Date? {
        let isApart = if case .apart = show { true } else { false }
        return all.filter { $0.value != nil }.min { a, b in
            func far(_ m: Mark) -> CGFloat { isApart ? hypot(m.x - p.x, m.y + m.h / 2 - p.y) : abs(m.x - p.x) }
            return far(a) < far(b)
        }?.day
    }

    // MARK: what stands behind them

    private func scale(_ s: JournalSeries) -> Scale {
        if s.name == JournalSeries.mood { return Scale(low: 0.6, high: 5.2) }
        let v = values(s), high = v.max() ?? 1, least = v.min() ?? 0
        // a number that hardly moves (a weight): from zero up it would look flat
        if s.chart == .line { let room = max((high - least) * 0.15, 0.5); return Scale(low: least - room, high: high + room) }
        return Scale(low: 0, high: max(high, 1) * 1.08)
    }

    private func steps(_ s: JournalSeries) -> [Step] {
        guard s.chart != .dots else { return [] }
        let k = scale(s), v = values(s), high = v.max() ?? 1, least = v.min() ?? 0
        let at: [Double] = s.name == JournalSeries.mood ? [5, 3, 1] : s.chart == .line ? (high > least ? [high, least] : [high]) : Self.ticks(max(high, 1))
        return at.map { Step(y: k.y($0), word: s.shown($0)) }
    }

    /// The whole and the half of a round number near the top.
    private static func ticks(_ top: Double) -> [Double] {
        let size = pow(10, floor(log10(top)))
        let n = [8, 6, 4, 2, 1].map { $0 * size }.first { $0 <= top } ?? top
        return n >= 2 || n != n.rounded() ? [n, n / 2] : [n]
    }

    private func scale(_ s: JournalSeries, _ all: [Mark]) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(steps(s)) { l in
                HStack(spacing: Theme.Space.s) {
                    Rectangle().fill(Theme.Palette.hairline).frame(height: 1)
                    Text(l.word).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.8).frame(width: words, height: 18, alignment: .trailing)
                }
                .offset(y: l.y - 9)
            }
            if s.chart == .line {
                DrawnLine(points: all.filter { $0.value != nil }.map { CGPoint(x: $0.x, y: $0.y + $0.h / 2) })
            }
        }
        .id(s.name)
    }

    private func averages(_ s: JournalSeries, _ g: [JournalAsk.Group], _ all: [Mark]) -> some View {
        let v = g.flatMap { $0.marks.map(\.value) }, k = Scale(low: v.min() ?? 0, high: v.max() ?? 1)
        return ForEach(g.indices, id: \.self) { i in
            Pill().fill(Theme.Palette.text).frame(width: width * 0.36, height: 2)
                .offset(x: width * (i == 0 ? 0.07 : 0.57), y: k.y(g[i].average) - 1)
        }
    }
}

/// The line between the days, drawn from the left once.
private struct DrawnLine: View {
    let points: [CGPoint]
    @State private var part: CGFloat = 0

    var body: some View {
        Path { p in p.addLines(points) }
            .trim(from: 0, to: part)
            .stroke(Theme.Palette.text.opacity(0.34), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .onAppear { withAnimation(.easeInOut(duration: 0.95).delay(0.18)) { part = 1 } }
    }
}
