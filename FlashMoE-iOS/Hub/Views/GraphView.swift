/*
 * GraphView.swift — figures a model wrote into its reply as a graph (GraphFigure in HubKit reads
 * them): lines, areas, bars, points, the parts of a whole. A finger on it reads the amounts.
 */

import SwiftUI
import Charts
import HubKit

/// A graph on its own in a reply, with its menu.
struct GraphBlock: View {
    let figure: GraphFigure
    let code: String
    @Environment(\.colorScheme) private var scheme
    @State private var showsCode = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            GraphView(figure: figure)
                .contentShape(Rectangle())
                .contextMenu { PictureMenu(title: figure.title ?? "Graph", picture: { picture() }, showsCode: $showsCode) }
            if showsCode { CodeBlockView(language: "chart", code: code, closed: true, onPreview: nil) }
        }
    }

    /// As it stands in the chat, on the page's colour.
    private func picture() -> UIImage? {
        let r = ImageRenderer(content: GraphView(figure: figure).frame(width: 380).padding(Theme.Space.xl).background(Theme.Palette.background).environment(\.colorScheme, scheme))
        r.scale = 3
        return r.uiImage
    }
}

struct GraphView: View {
    let figure: GraphFigure
    /// where the finger is
    @State private var at: Double?
    @State private var bar: String?
    @State private var angle: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            top
            if let rows = figure.rows { BarChart(figure: rows) }
            else if figure.kind == .parts { parts }
            else {
                Group { if figure.kind == .bars { bars } else { lines } }
                    .frame(height: 180)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(figure.title ?? "Graph")
                    .accessibilityValue(figure.spoken)
                if figure.series.count > 1 { legend }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sensoryFeedback(.selection, trigger: reading?.dot.x)
    }

    private func color(_ i: Int) -> Color { figure.series.count == 1 ? Theme.Palette.barTop : Theme.Palette.series[i % Theme.Palette.series.count] }
    private func number(_ y: Double) -> String { TouchCard.number(y, unit: figure.unit) }

    /// What's under the finger.
    private var reading: (dot: GraphFigure.Dot, all: [(name: String, y: Double)])? {
        (at ?? bar.flatMap(Double.init)).flatMap { figure.nearest($0) }
    }

    // MARK: its name, and what the finger reads

    @ViewBuilder
    private var top: some View {
        let read = reading
        if figure.title != nil || (figure.kind != .parts && figure.rows == nil) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                Text(figure.title ?? " ").font(Theme.Typography.heading).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let read {
                    Text(read.dot.label).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
                    if figure.series.count == 1 { Text(number(read.dot.y)).font(Theme.Typography.heading).foregroundStyle(Theme.Palette.text).monospacedDigit().lineLimit(1) }
                }
            }
        }
    }

    private var legend: some View {
        let read = reading
        return Wrap(gap: Theme.Space.l) {
            ForEach(Array(figure.series.enumerated()), id: \.offset) { i, s in
                HStack(spacing: Theme.Space.s) {
                    Circle().fill(color(i)).frame(width: 8, height: 8)
                    Text(s.name.isEmpty ? "\(i + 1)" : s.name).foregroundStyle(Theme.Palette.textSecondary)
                    if let read { Text(s.dots.first { $0.x == read.dot.x }.map { number($0.y) } ?? "–").foregroundStyle(Theme.Palette.text).monospacedDigit() }
                }
                .font(Theme.Typography.line).lineLimit(1)
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: lines, areas, points

    private var lines: some View {
        Chart {
            ForEach(Array(figure.series.enumerated()), id: \.offset) { i, s in one(s, i) }
            if let read = reading { finger(read.dot.x) }
        }
        .chartLegend(.hidden)
        .chartYScale(domain: figure.scale)
        .chartXScale(domain: ends)
        .chartXAxis { bottom }
        .chartYAxis { side }
        .chartXSelection(value: $at)
    }

    private var ends: ClosedRange<Double> {
        let x = figure.series.flatMap { $0.dots.map(\.x) }
        let a = x.min() ?? 0, b = x.max() ?? 1
        let room = figure.kind == .points ? (b - a) * 0.04 : 0
        return b > a ? (a - room)...(b + room) : (a - 1)...(a + 1)
    }

    @ChartContentBuilder
    private func one(_ s: GraphFigure.Series, _ i: Int) -> some ChartContent {
        let c = color(i)
        if figure.kind == .area {
            ForEach(s.dots, id: \.x) { d in
                AreaMark(x: .value("x", d.x), yStart: .value("from", figure.scale.lowerBound), yEnd: .value("y", d.y), series: .value("name", "area \(i)"))
                    .foregroundStyle(LinearGradient(colors: [c.opacity(0.3), c.opacity(0.04)], startPoint: .top, endPoint: .bottom))
            }
        }
        if figure.kind == .points {
            ForEach(Array(s.dots.enumerated()), id: \.offset) { _, d in
                PointMark(x: .value("x", d.x), y: .value("y", d.y)).foregroundStyle(c).symbolSize(60)
            }
        } else {
            ForEach(s.dots, id: \.x) { d in
                LineMark(x: .value("x", d.x), y: .value("y", d.y), series: .value("name", "line \(i)"))
                    .foregroundStyle(c).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            }
        }
    }

    @ChartContentBuilder
    private func finger(_ x: Double) -> some ChartContent {
        if figure.kind != .points { RuleMark(x: .value("x", x)).foregroundStyle(Theme.Palette.tick).lineStyle(StrokeStyle(lineWidth: 1)) }
        ForEach(Array(figure.series.enumerated()), id: \.offset) { i, s in
            ForEach(s.dots.filter { $0.x == x }, id: \.y) { d in
                PointMark(x: .value("x", d.x), y: .value("y", d.y)).foregroundStyle(color(i)).symbolSize(figure.kind == .points ? 160 : 80)
            }
        }
    }

    private var side: some AxisContent {
        AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
            AxisGridLine().foregroundStyle(Theme.Palette.hairline)
            AxisValueLabel {
                if let y = v.as(Double.self) { Text(TouchCard.number(y)).font(Theme.Typography.tiny).foregroundStyle(Theme.Palette.textTertiary) }
            }
        }
    }

    @AxisContentBuilder
    private var bottom: some AxisContent {
        if figure.labels.isEmpty {
            AxisMarks(values: .automatic(desiredCount: 4)) { v in
                AxisValueLabel {
                    // years have no comma in them
                    if let x = v.as(Double.self) { Text(x == x.rounded() && (1000...2200).contains(x) ? String(Int(x)) : TouchCard.number(x)).font(Theme.Typography.tiny).foregroundStyle(Theme.Palette.textTertiary) }
                }
            }
        } else {
            AxisMarks(values: figure.marks().map(\.x)) { v in
                AxisValueLabel {
                    if let x = v.as(Double.self) { name(x) }
                }
            }
        }
    }

    private func name(_ x: Double) -> some View {
        let i = Int(x)
        return Text(figure.labels.indices.contains(i) ? String(figure.labels[i].prefix(18)) : "").font(Theme.Typography.tiny).foregroundStyle(Theme.Palette.textTertiary).lineLimit(1)
    }

    // MARK: bars side by side

    private var bars: some View {
        Chart {
            ForEach(Array(figure.series.enumerated()), id: \.offset) { i, s in
                ForEach(s.dots, id: \.x) { d in
                    BarMark(x: .value("x", String(Int(d.x))), y: .value("y", d.y))
                        .foregroundStyle(color(i))
                        .position(by: .value("name", "\(i)"))
                        .cornerRadius(3)
                        .opacity(bar == nil || bar == String(Int(d.x)) ? 1 : 0.4)
                }
            }
        }
        .chartLegend(.hidden)
        .chartYScale(domain: figure.scale)
        .chartXAxis {
            AxisMarks(values: figure.marks().map { String(Int($0.x)) }) { v in
                AxisValueLabel {
                    if let x = v.as(String.self).flatMap(Double.init) { name(x) }
                }
            }
        }
        .chartYAxis { side }
        .chartXSelection(value: $bar)
    }

    // MARK: parts of a whole

    private var parts: some View {
        let all = figure.parts, on = picked(all)
        return HStack(alignment: .center, spacing: Theme.Space.xl) {
            Chart {
                ForEach(Array(all.enumerated()), id: \.offset) { i, p in
                    SectorMark(angle: .value("y", p.value), innerRadius: .ratio(0.62), angularInset: 1.5)
                        .cornerRadius(3)
                        .foregroundStyle(Theme.Palette.series[i % Theme.Palette.series.count])
                        .opacity(on == nil || on == i ? 1 : 0.35)
                }
            }
            .chartLegend(.hidden)
            .chartAngleSelection(value: $angle)
            .frame(width: 128, height: 128)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                ForEach(Array(all.enumerated()), id: \.offset) { i, p in
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                        Circle().fill(Theme.Palette.series[i % Theme.Palette.series.count]).frame(width: 8, height: 8)
                        Text(p.name).foregroundStyle(on == i ? Theme.Palette.text : Theme.Palette.textSecondary)
                        Spacer(minLength: 0)
                        Text(on == i ? number(p.value) : "\(Int((p.share * 100).rounded()))%").foregroundStyle(Theme.Palette.text).monospacedDigit()
                    }
                    .font(Theme.Typography.line).lineLimit(1)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: on)
    }

    /// The part the finger is on.
    private func picked(_ all: [(name: String, value: Double, share: Double)]) -> Int? {
        guard let angle else { return nil }
        var sum = 0.0
        for (i, p) in all.enumerated() { sum += p.value; if angle <= sum { return i } }
        return nil
    }
}
