/*
 * ReplyParts.swift — what a reply is made of besides plain text: the short answer in large
 * type, a table, bars, the panel under a doubted word, and the marks at the screen's edge
 * for the questions in a long chat. Sizes and colours are in Theme.swift.
 */

import SwiftUI
import HubKit

/// The short answer a reply starts with, in large type.
struct LeadText: View {
    let source: String
    var fading = false
    var part: Double?
    @ScaledMetric(relativeTo: .title) private var large = Theme.Size.lead
    @ScaledMetric(relativeTo: .title) private var long = Theme.Size.leadLong

    var body: some View {
        let size = AnswerShape.plain(source).count > 64 ? long : large
        InlineText(source: Self.words(source), fading: fading, part: part)
            .font(.system(size: size, weight: .semibold))
            .tracking(-size * 0.025)
            .foregroundStyle(Theme.Palette.text)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    /// It's in bold as it is.
    nonisolated static func words(_ source: String) -> String { source.replacingOccurrences(of: "**", with: "") }
}

// MARK: - Tables and bars

/// A table on the page itself: a hairline over each row, amounts lined up on the right.
struct FactTable: View {
    let header: [String]
    let alignments: [TableAlignment]
    let rows: [[String]]

    var body: some View {
        // up to three columns share the page's width; more of them scroll sideways
        if (rows.first?.count ?? header.count) <= 3 {
            grid(fill: true)
        } else {
            ScrollView(.horizontal, showsIndicators: false) { grid(fill: false) }
        }
    }

    private func grid(fill: Bool) -> some View {
        let columns = max(header.count, rows.map(\.count).max() ?? 0)
        let amounts = (0..<columns).map { i in i > 0 && TableNumbers.isAmounts(rows.map { $0.indices.contains(i) ? $0[i] : "" }) }
        return Grid(alignment: .topLeading, horizontalSpacing: Theme.Space.xl, verticalSpacing: 0) {
            if header.contains(where: { !$0.isEmpty }) {
                GridRow {
                    ForEach(0..<columns, id: \.self) { i in
                        cell(header.indices.contains(i) ? header[i] : "", amount: amounts[i], at: i, fill: fill)
                            .font(Theme.Typography.line)
                            .foregroundStyle(Theme.Palette.textSecondary)
                            .tapWords(ink: Theme.Palette.textSecondary)
                    }
                }
                .padding(.bottom, Theme.Space.m)
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                Hairline().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    ForEach(0..<columns, id: \.self) { i in
                        cell(row.indices.contains(i) ? row[i] : "", amount: amounts[i], at: i, fill: fill)
                            .font(Theme.Typography.secondary)
                    }
                }
                .padding(.vertical, Theme.Space.m + 1)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func cell(_ text: String, amount: Bool, at i: Int, fill: Bool) -> some View {
        InlineText(source: text)
            .monospacedDigit()
            .multilineTextAlignment(amount ? .trailing : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: fill && !amount ? .infinity : fill ? nil : 220, alignment: amount ? .trailing : .leading)
            .gridColumnAlignment(amount || (alignments.indices.contains(i) && alignments[i] == .trailing) ? .trailing : .leading)
    }
}

/// Names with one amount each, longest bar in colour.
struct BarChart: View {
    let figure: BarFigure

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l + 1) {
            ForEach(Array(figure.bars.enumerated()), id: \.offset) { _, b in
                VStack(alignment: .leading, spacing: Theme.Space.s + 1) {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                        InlineText(source: b.name)
                        Spacer(minLength: 0)
                        InlineText(source: b.label).foregroundStyle(Theme.Palette.textSecondary).monospacedDigit().tapWords(ink: Theme.Palette.textSecondary)
                    }
                    .font(Theme.Typography.aside)
                    GeometryReader { g in
                        UnevenRoundedRectangle(bottomTrailingRadius: 3, topTrailingRadius: 3)
                            .fill(b.share == 1 ? Theme.Palette.barTop : Theme.Palette.bar)
                            .frame(width: max(3, g.size.width * b.share))
                    }
                    .frame(height: Theme.Size.bar)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, Theme.Space.xs)
    }
}

// MARK: - Doubt

/// The words a reply's model wasn't sure of: which one is open, and what a look online said.
@MainActor @Observable
final class DoubtDesk {
    enum Check: Equatable { case asking, right(String), other(String), unclear }

    static let key = HubSettings.showDoubtKey

    var doubts: [Doubt] = []
    var open: Int?
    var checks: [Int: Check] = [:]
    /// a doubt was checked and holds: remember it, the dotted line goes
    @ObservationIgnored var onSettled: (Int) -> Void = { _ in }

    /// "It nearly wrote 38,000 or 53,000."
    func about(_ k: Int) -> String {
        guard doubts.indices.contains(k) else { return "" }
        switch checks[k] {
        case .asking: return "Checking…"
        case .right(let s), .other(let s): return s
        case .unclear: return "Couldn’t find it online."
        case nil: break
        }
        let d = doubts[k]
        let isWord = !(d.text.first?.isNumber ?? false)
        let list = d.nearly.map { isWord ? "“\($0)”" : $0 }.joined(separator: " or ")
        return list.isEmpty ? "It wasn’t sure of this." : "It nearly wrote \(list)."
    }

    func check(_ k: Int) {
        guard doubts.indices.contains(k), checks[k] == nil else { return }
        let d = doubts[k]
        withAnimation(Theme.Motion.quick) { checks[k] = .asking }
        _ = Seal.work(HubServices.shared.router.path.last?.chatOn) { [self] in
            let found = await Self.look(up: d)
            withAnimation(Theme.Motion.quick) { checks[k] = found }
            if case .right = found { onSettled(k) }
        }
    }

    private static func look(up d: Doubt) async -> Check {
        if UIDemo.isOn { return .right("Checked: \(d.text).") }
        guard let hits = try? await WebSearch.search(d.sentence.isEmpty ? d.text : d.sentence, count: 6), !hits.isEmpty else { return .unclear }
        let sources = hits.prefix(4).enumerated().map { AnswerSource(id: $0.offset, title: $0.element.title, url: $0.element.url, snippet: $0.element.snippet) }
        let texts = await AnswerSession.readPages(sources, limit: 60_000)
        let pages = sources.map { "\($0.snippet)\n\(texts[$0.id] ?? "")" }
        func site(_ i: Int) -> String { SourceChip.name(sources[i].domain) }
        switch await Task.detached(operation: { DoubtCheck.settle(d, pages: pages) }).value {
        case .agrees(let p): return .right("Checked: \(d.text), says \(site(p)).")
        case .says(let other, let p): return .other("\(site(p)) says \(other).")
        case .unclear: return .unclear
        }
    }
}

/// Under a paragraph: the panel for the doubted word in it that was tapped.
struct DoubtSlot: View {
    let desk: DoubtDesk?
    let text: [String]
    @Environment(\.isSealed) private var isSealed

    var body: some View {
        if let desk, let k = desk.open, text.contains(where: { $0.contains("](doubt:\(k))") }) {
            VStack(alignment: .leading, spacing: 0) {
                Text(desk.about(k))
                    .font(Theme.Typography.aside)
                    .foregroundStyle(Theme.Palette.text)
                    .contentTransition(.opacity)
                if desk.checks[k] == nil, !isSealed {
                    Button { desk.check(k) } label: {
                        HStack(spacing: Theme.Space.s + 2) {
                            Image(systemName: "globe").font(.system(size: 16))
                            Text("Check online").fontWeight(.medium)
                        }
                        .font(Theme.Typography.aside)
                        .foregroundStyle(Theme.Palette.text)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    .padding(.bottom, -Theme.Space.s)
                }
                if desk.doubts.indices.contains(k) { OtherWordsButton(doubt: desk.doubts[k]) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Space.xl).padding(.vertical, Theme.Space.l)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
            .transition(.opacity.combined(with: .offset(y: -6)))
        }
    }
}

// MARK: - Questions at the edge

/// Marks down the screen's edge, one per question. Slide along them to jump; a glass tip
/// names the question under your thumb.
struct QuestionTicks<ID: Hashable>: View {
    let items: [(id: ID, text: String)]
    let current: ID?
    let onPick: (ID) -> Void
    @State private var held: Int?

    private var gap: CGFloat { 22 }
    private var width: CGFloat { 34 }

    var body: some View {
        GeometryReader { g in
            let step = min(gap, g.size.height / CGFloat(max(1, items.count)))
            let height = step * CGFloat(items.count)
            let top = (g.size.height - height) / 2
            ZStack(alignment: .topTrailing) {
                VStack(alignment: .trailing, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                        let on = held.map { $0 == i } ?? (item.id == current)
                        Pill()
                            .fill(on ? Theme.Palette.text : Theme.Palette.tick)
                            .frame(width: on ? 16 : 8, height: 2)
                            .frame(width: width, height: step, alignment: .trailing)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let i = min(items.count - 1, max(0, Int(v.location.y / step)))
                        guard i != held else { return }
                        held = i
                        onPick(items[i].id)
                    }
                    .onEnded { _ in held = nil })
                .offset(y: top)
                if let held, items.indices.contains(held) {
                    Text(items[held].text)
                        .font(Theme.Typography.aside).foregroundStyle(Theme.Palette.text).lineLimit(1)
                        .padding(.horizontal, Theme.Space.xl).padding(.vertical, Theme.Space.m)
                        .glassPane(Theme.Radius.row)
                        .frame(maxWidth: 280, alignment: .trailing)
                        .fixedSize(horizontal: false, vertical: true)
                        .offset(x: -width - Theme.Space.m, y: top + step * (CGFloat(held) + 0.5) - 20)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .animation(Theme.Motion.quick, value: held)
        .animation(Theme.Motion.quick, value: current)
        .sensoryFeedback(.selection, trigger: held) { _, new in new != nil }
        .accessibilityHidden(true)   // VoiceOver moves by heading: every question is one
    }
}
