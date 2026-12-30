/*
 * TouchCardView.swift — the part of a reply that can be used: sliders, choices, switches, what
 * comes out of them, a chart, a timer, things to tick off (TouchCard in HubKit reads and works
 * it out). What it's set to stays with it, and the next question knows it.
 */

import SwiftUI
import Charts
import Observation
import HubKit

/// What each card is set to, also after the app was closed.
@MainActor @Observable
final class TouchBook {
    static let shared = TouchBook()

    struct Page: Codable, Equatable {
        var set: [String: Double] = [:]
        var ticked: Set<String> = []
        var at = Date()
    }
    private let kept = KeptFile(HubPaths.root.appendingPathComponent("touched.json"), "touched", [String: Page]())
    private(set) var pages: [String: Page] {
        get { kept.value }
        set { kept.value = newValue }
    }
    @ObservationIgnored private var saves: Task<Void, Never>?

    private init() {}

    /// The same card written again is the same card.
    static func key(_ code: String) -> String {
        var h: UInt64 = 14_695_981_039_346_656_037
        for b in code.trimmingCharacters(in: .whitespacesAndNewlines).utf8 { h = (h ^ UInt64(b)) &* 1_099_511_628_211 }
        return String(h, radix: 36)
    }

    func change(_ key: String, _ how: (inout Page) -> Void) {
        var p = pages[key] ?? Page()
        how(&p)
        p.at = Date()
        pages[key] = p
        saves?.cancel()
        saves = Task {
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            if pages.count > 300 { for (k, _) in pages.sorted(by: { $0.value.at < $1.value.at }).prefix(pages.count - 250) { pages[k] = nil } }
            kept.save()
        }
    }

    /// What the cards in a reply were set to, for the next question. Nil: nobody touched them.
    func note(_ reply: String) -> String? {
        guard reply.contains("```") else { return nil }
        let said = Markdown.parse(reply).compactMap { b -> String? in
            guard case .code(let lang, let code, true) = b, TouchCard.isCard(lang), let p = pages[Self.key(code)], let c = TouchCard(code) else { return nil }
            var parts = p.set.isEmpty ? [] : [c.state(p.set)]
            if !p.ticked.isEmpty { parts.append("ticked off: " + p.ticked.sorted().joined(separator: ", ")) }
            return parts.isEmpty ? nil : (c.title.map { "“\($0)”, " } ?? "") + parts.joined(separator: "; ")
        }
        return said.isEmpty ? nil : "(In the card they’ve set: \(said.joined(separator: ". ")))"
    }
}

extension EnvironmentValues {
    /// Asks this next in the chat the reply is in.
    @Entry var askNext: ((String) -> Void)? = nil
}

struct TouchCardView: View {
    let card: TouchCard
    let id: String
    @State private var book = TouchBook.shared
    @Environment(\.askNext) private var askNext

    init(card: TouchCard, code: String) { self.card = card; id = TouchBook.key(code) }

    var body: some View {
        let page = book.pages[id] ?? .init(), v = card.values(page.set)
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            HStack(spacing: 0) {
                if let t = card.title { Text(t).font(Theme.Typography.heading).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader) }
                Spacer(minLength: 0)
                MoreMenu(of: card.title) { menu(page) }
            }
            .padding(.vertical, -Theme.Space.m).padding(.trailing, -Theme.Space.m)
            ForEach(Array(grouped.enumerated()), id: \.offset) { _, g in
                if g.count > 1 {
                    // results side by side
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: Theme.Space.l, alignment: .topLeading)], alignment: .leading, spacing: Theme.Space.l) {
                        ForEach(Array(g.enumerated()), id: \.offset) { _, p in piece(p, v, page) }
                    }
                } else { piece(g[0], v, page) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Space.xl)
        .background(Theme.Palette.card, in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
        .animation(Theme.Motion.quick, value: v)
        .contextMenu { menu(page) }
    }

    @ViewBuilder private func menu(_ page: TouchBook.Page) -> some View {
        Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = card.state(page.set) }
        if !page.set.isEmpty || !page.ticked.isEmpty { Button("Start again", systemImage: "arrow.counterclockwise") { book.change(id) { $0 = .init() } } }
    }

    /// Results that follow each other stand together.
    private var grouped: [[TouchCard.Piece]] {
        var out: [[TouchCard.Piece]] = []
        for p in card.pieces {
            if case .result(_, _, _, _, _, false) = p, case .result(_, _, _, _, _, false)? = out.last?.last { out[out.count - 1].append(p) }
            else if case .ask = p, case .ask? = out.last?.last { out[out.count - 1].append(p) }
            else { out.append([p]) }
        }
        return out
    }

    private func set(_ name: String, _ x: Double) { if book.pages[id]?.set[name] != x { book.change(id) { $0.set[name] = x } } }

    @ViewBuilder
    private func piece(_ p: TouchCard.Piece, _ v: [String: Double], _ page: TouchBook.Page) -> some View {
        switch p {
        case .slider(let name, let label, let from, let to, let step, let unit):
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                line(label, TouchCard.number(v[name] ?? from, unit: unit))
                Slider(value: Binding(get: { v[name] ?? from }, set: { x in
                    // steps from its beginning, without 0.30000000000000004
                    let k = from + ((x - from) / step).rounded() * step
                    set(name, min(to, max(from, (k * 1e6).rounded() / 1e6)))
                }), in: from...to, step: step) { Text(label) }
                .tint(Theme.Palette.prominent)
                .accessibilityValue(TouchCard.number(v[name] ?? from, unit: unit))
            }
            .sensoryFeedback(.selection, trigger: v[name])
        case .choice(let name, let label, let all):
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                if !label.isEmpty { Text(label).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
                if all.count <= 4, all.map(\.name.count).max() ?? 0 <= 40 / all.count {
                    Seg(all: all.map { ($0.value, $0.name) }, picked: v[name] ?? all[0].value) { set(name, $0) }
                } else {
                    Wrap(gap: Theme.Space.s) { ForEach(all, id: \.value) { o in AddChip(title: o.name, isOn: v[name] == o.value) { set(name, o.value) } } }
                }
            }
        case .flip(let name, let label):
            Toggle(label, isOn: Binding(get: { v[name] == 1 }, set: { set(name, $0 ? 1 : 0) }))
                .toggleStyle(InkSwitch()).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
        case .result(_, let label, let sum, let unit, let digits, let big):
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text(sum.value(v).map { TouchCard.number($0, unit: unit, digits: digits) } ?? "–")
                    .font(big ? Theme.Typography.figure : Theme.Typography.answerTitle).monospacedDigit().foregroundStyle(Theme.Palette.text)
                    .contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.5)
                if !label.isEmpty { Text(label).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        case .curve(let label, let sum, let over, let from, let to, let unit):
            let range = card.ends(over: over, from, to), points = card.points(sum, over: over, range, v), now = v[over].map { min(range.upperBound, max(range.lowerBound, $0)) }
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                if !label.isEmpty { Text(label).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
                Chart {
                    ForEach(points, id: \.x) { p in
                        AreaMark(x: .value("x", p.x), y: .value("y", p.y)).foregroundStyle(LinearGradient(colors: [Theme.Palette.chart.opacity(0.28), Theme.Palette.chart.opacity(0)], startPoint: .top, endPoint: .bottom))
                        LineMark(x: .value("x", p.x), y: .value("y", p.y)).foregroundStyle(Theme.Palette.chart).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    }
                    if let now, let y = card.points(sum, over: over, now...(now + 1), v, count: 1).first?.y {
                        PointMark(x: .value("x", now), y: .value("y", y)).foregroundStyle(Theme.Palette.text).symbolSize(70)
                            .annotation(position: now > (range.lowerBound + range.upperBound) / 2 ? .topLeading : .topTrailing) {
                                Text(TouchCard.number(y, unit: unit)).font(Theme.Typography.label).foregroundStyle(Theme.Palette.text).monospacedDigit()
                            }
                    }
                }
                .chartYAxis(.hidden)
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisValueLabel().font(Theme.Typography.tiny).foregroundStyle(Theme.Palette.textTertiary) } }
                .chartXScale(domain: range)
                .frame(height: 150)
            }
        case .bars(let label, let all, let unit):
            let sums = all.map { $0.sum.value(v) ?? 0 }, top = max(sums.max() ?? 1, 0.000001)
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                if !label.isEmpty { Text(label).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
                ForEach(Array(all.enumerated()), id: \.offset) { i, b in
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        line(b.name, TouchCard.number(sums[i], unit: unit))
                        GeometryReader { g in
                            UnevenRoundedRectangle(bottomTrailingRadius: 3, topTrailingRadius: 3).fill(sums[i] == top ? Theme.Palette.barTop : Theme.Palette.bar)
                                .frame(width: max(3, g.size.width * max(0, sums[i]) / top))
                        }
                        .frame(height: Theme.Size.bar)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        case .graph(let g): GraphView(figure: g)
        case .timer(let label, let seconds): TouchTimer(label: label, seconds: max(1, seconds.value(v) ?? 60))
        case .checks(let label, let all):
            VStack(alignment: .leading, spacing: 0) {
                if let label { Text(label).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
                ForEach(Array(all.enumerated()), id: \.offset) { _, raw in
                    let isDone = page.ticked.contains(raw)
                    Button { Feel.tick(); book.change(id) { if isDone { $0.ticked.remove(raw) } else { $0.ticked.insert(raw) } } } label: {
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                            Image(systemName: isDone ? "checkmark.circle.fill" : "circle").foregroundStyle(isDone ? Theme.Palette.good : Theme.Palette.textTertiary).contentTransition(.symbolEffect(.replace))
                            Text(card.fill(raw, v)).font(Theme.Typography.body).foregroundStyle(isDone ? Theme.Palette.textSecondary : Theme.Palette.text).strikethrough(isDone, color: Theme.Palette.textTertiary)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: Theme.Size.iconButton).contentShape(Rectangle())
                    }
                    .buttonStyle(.press).accessibilityAddTraits(isDone ? .isSelected : [])
                }
            }
        case .words(let t): Text(InlineMarkdown.attributed(card.fill(t, v))).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).fixedSize(horizontal: false, vertical: true)
        case .ask(let title, let says):
            if let askNext { Button(card.fill(title, v)) { Feel.tick(); askNext(card.fill(says, v)) }.buttonStyle(PillButtonStyle()) }
        }
    }

    private func line(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
            Spacer(minLength: Theme.Space.m)
            Text(value).font(Theme.Typography.heading).foregroundStyle(Theme.Palette.text).monospacedDigit().contentTransition(.numericText())
        }
    }
}

/// Counts down in the reply; the phone rings when it's over, also with the app closed.
private struct TouchTimer: View {
    let label: String
    let seconds: Double
    @State private var ends: Date?
    @State private var wrong: String?
    @State private var busy = false

    var body: some View {
        HStack(spacing: Theme.Space.l) {
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Group {
                    if let ends, ends > Date() { Text(timerInterval: Date()...ends, countsDown: true) }
                    else { Text(Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))) }
                }
                .font(Theme.Typography.answerTitle).monospacedDigit().foregroundStyle(Theme.Palette.text)
                Text(wrong ?? label).font(Theme.Typography.line).foregroundStyle(wrong == nil ? Theme.Palette.textSecondary : Theme.Palette.danger)
            }
            Spacer(minLength: 0)
            Button(ends == nil ? "Start" : "Stop") { tap() }.buttonStyle(PillButtonStyle(main: ends == nil)).disabled(busy)
        }
        .onAppear { ends = AlarmBook.notes.values.first { $0.isTimer && $0.label == label && ($0.ends ?? .distantPast) > Date() }?.ends }
        .task(id: ends) {
            guard let ends else { return }
            try? await Task.sleep(for: .seconds(max(0, ends.timeIntervalSinceNow)))
            if !Task.isCancelled { self.ends = nil }
        }
    }

    private func tap() {
        if ends != nil {
            ends = nil
            for i in (try? AlarmBook.items()) ?? [] where i.alarm.id.uuidString == AlarmBook.notes.first(where: { $0.value.label == label && $0.value.isTimer })?.key { try? AlarmTools.cancel(i.alarm) }
            return
        }
        busy = true
        Task {
            defer { busy = false }
            let end = Date().addingTimeInterval(seconds)
            do {
                _ = try await AlarmTools.set(label: label, isTimer: true, schedule: nil, countdown: .init(preAlert: seconds, postAlert: nil), ends: end)
                Feel.done()
                ends = end; wrong = nil
            } catch { wrong = error.localizedDescription }
        }
    }
}
