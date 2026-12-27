/*
 * ReportView.swift — a research report with its receipts: the short answer, how much was
 * read and checked, then each part. A number opens the exact words behind it, right under
 * the paragraph; from there the page itself opens at those words. At the end: what was left
 * out, and a switch to be told when a source changes.
 */

import SwiftUI
import HubKit

/// The quotes behind a report's numbers, and which one is open.
@MainActor @Observable
final class QuoteDesk {
    struct Quote: Hashable {
        var claim: ResearchJob.Claim
        var page: ResearchJob.Page
        /// what the page says now, when it no longer says this (nil inside: nothing like it)
        var changed: SourceWatch.Change?
    }
    /// one for each number in the text, in order (the k in "cite:k")
    var quotes: [Quote?] = []
    var open: Int?
    @ObservationIgnored var onOpen: (Int) -> Void = { _ in }
}

extension EnvironmentValues {
    /// Set inside a report: its numbers open quotes in the text.
    @Entry var quoteDesk: QuoteDesk? = nil
}

struct ReportText: View {
    /// the message the report is in
    let id: UUID
    let run: ResearchRun
    var onCite: (SourceStop) -> Void = { _ in }
    @Environment(\.briefReplies) private var brief
    @Environment(\.openURL) private var openURL
    @State private var desk = QuoteDesk()
    @State private var expanded = false
    @State private var watching = false
    /// It has just been written: its parts come one after the other.
    @State private var comes: Bool
    @State private var isThere: Bool
    /// where the sources are, for the marks to run into
    @State private var sites: CGRect?

    init(id: UUID, run: ResearchRun, onCite: @escaping (SourceStop) -> Void = { _ in }) {
        self.id = id; self.run = run; self.onCite = onCite
        let new = Moment.shared.report == id
        _comes = State(initialValue: new)
        _isThere = State(initialValue: !new)
    }

    private struct Rises: ViewModifier {
        let isThere: Bool
        let after: Double
        func body(content: Content) -> some View {
            content.opacity(isThere ? 1 : 0).offset(y: isThere ? 0 : 22).animation(Theme.Motion.page.delay(after), value: isThere)
        }
    }

    /// The first few places it read.
    private var places: [String] {
        guard run.job.kind == .web else { return [] }
        var seen = Set<String>()
        return Array(run.job.sources.map(\.site).filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(5))
    }
    private static let face: CGFloat = 22, step: CGFloat = 16

    /// How long the short answer takes to come in.
    private static func time(_ s: String) -> Double { min(1.2, 0.3 + Double(s.count) * 0.006) }

    private func marks(_ n: Int, _ s: CGRect) -> some View {
        let read = run.job.pages.filter(\.opened).count
        let first = s.minX + Self.face / 2
        let points: [CGPoint] = (0..<n).map { i in CGPoint(x: first + CGFloat(i) * Self.step, y: s.midY) }
        return MarksRun(marks: Moments.marks(pages: read, sources: n), sources: points)
    }

    private func faces(_ all: [String]) -> some View {
        HStack(spacing: Self.step - Self.face) {
            ForEach(Array(all.enumerated()), id: \.element) { i, s in
                Favicon(domain: s).padding(2).frame(width: Self.face, height: Self.face).background(Theme.Palette.background, in: Circle())
                    .zIndex(Double(-i))
                    .scaleEffect(isThere ? 1 : 0.4).opacity(isThere ? 1 : 0)
                    .animation(Theme.Motion.pop.delay(0.26 + Double(i) * 0.08), value: isThere)
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("report")) } action: { sites = $0 }
        .accessibilityHidden(true)
    }

    var body: some View {
        let places = places
        let report = Report(run.job)
        let parts = AnswerShape.headline(report.answer, asked: run.job.question)
        let known = Set(report.claims.indices.map { $0 + 1 })
        let short = brief && !expanded && !report.parts.isEmpty
        let lead = ReplyMarkup.link(parts.lead, known: known, doubts: [])
        let rest = ReplyMarkup.link([parts.rest, short ? "" : report.body].filter { !$0.isEmpty }.joined(separator: "\n\n"), known: known, doubts: [], firstCite: lead.cites.count)
        let numbers = (lead.cites + rest.cites).map(\.number)

        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if !lead.text.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    LeadText(source: lead.text, part: comes ? (isThere ? 1 : 0) : nil)
                        .animation(.linear(duration: Self.time(lead.text)).delay(0.42), value: isThere)
                    QuoteSlot(text: [lead.text])
                }
            }
            HStack(spacing: Theme.Space.m) {
                if !places.isEmpty { faces(places) }
                Text(report.counts).font(Theme.Typography.aside).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
                    .modifier(Rises(isThere: isThere, after: 0.5))
            }
            if !rest.text.isEmpty { MarkdownView(text: rest.text).equatable().modifier(Rises(isThere: isThere, after: 0.9)) }
            if short {
                MoreButton { withAnimation(Theme.Motion.page) { expanded = true } }.modifier(Rises(isThere: isThere, after: 0.96))
            } else {
                end(report).modifier(Rises(isThere: isThere, after: 0.96))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .coordinateSpace(.named("report"))
        .overlay(alignment: .topLeading) { if comes, let s = sites { marks(places.count, s) } }
        .task {
            guard comes else { return }
            isThere = true
            try? await Task.sleep(for: .seconds(2.6))
            comes = false
        }
        .environment(\.quoteDesk, desk)
        .environment(\.openCite, desk.open)
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "cite" else { openURL(url); return .handled }
            let k = Int(url.absoluteString.split(separator: ":").last ?? "")
            withAnimation(Theme.Motion.quick) { desk.open = desk.open == k ? nil : k }
            return .handled
        })
        .onChange(of: numbers, initial: true) { _, n in
            desk.quotes = n.map { quote(report, $0) }
            if UIDemo.scene == "report" { desk.open = 0 }
        }
        .onAppear {
            watching = run.watch != nil
            desk.onOpen = { k in
                guard desk.quotes.indices.contains(k), let q = desk.quotes[k] else { return }
                onCite(SourceStop(reply: id, cite: k, source: Self.source(q.page, q.claim.quote), claim: q.claim.text))
            }
        }
    }

    private func quote(_ r: Report, _ number: Int) -> QuoteDesk.Quote? {
        guard r.claims.indices.contains(number - 1) else { return nil }
        let c = r.claims[number - 1]
        return run.job.page(c.page).map { .init(claim: c, page: $0, changed: run.watch?.changes.first { $0.claim == c.id }) }
    }

    @ViewBuilder private func end(_ r: Report) -> some View {
        let changes = run.watch?.changes.count ?? 0
        VStack(alignment: .leading, spacing: 0) {
            if let o = r.omissions { note(o) }
            if changes > 0 { note(changes == 1 ? "1 quote has changed on its page since." : "\(changes) quotes have changed on their pages since.") }
            if run.job.kind == .web, !r.claims.isEmpty {
                Hairline()
                Toggle("Tell me if a source changes", isOn: Binding(get: { watching }, set: { on in
                    watching = on
                    SourceWatcher.set(run.id, watching: on)
                }))
                .font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                .padding(.vertical, Theme.Space.l)
            }
        }
        .padding(.top, Theme.Space.m)
    }

    private func note(_ s: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            Text(s).font(Theme.Typography.aside).foregroundStyle(Theme.Palette.textSecondary).padding(.vertical, Theme.Space.l)
        }
    }

    static func source(_ p: ResearchJob.Page, _ quote: String?) -> AnswerSource {
        AnswerSource(id: p.id, title: p.title, url: p.url, snippet: p.snippet, read: true, quote: quote)
    }

    /// The pages it cites, each with the first words used from it: the list beside the page.
    static func sources(_ run: ResearchRun) -> [AnswerSource] {
        run.job.sources.map { p in source(p, run.job.claims.first { $0.page == p.id }?.quote) }
    }
}

/// Under a paragraph: the words behind the number in it that was tapped.
struct QuoteSlot: View {
    let text: [String]
    @Environment(\.quoteDesk) private var desk

    var body: some View {
        if let desk, let k = desk.open, desk.quotes.indices.contains(k), let q = desk.quotes[k],
           text.contains(where: { $0.contains("](cite:\(k))") }) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Theme.Space.s + 2) {
                    Favicon(domain: q.page.site, offline: false)
                    Text(q.page.title).lineLimit(1)
                }
                .foregroundStyle(Theme.Palette.textSecondary)
                Text("“\(q.claim.quote)”").font(Theme.Typography.body).lineSpacing(Theme.Space.xxs)
                    .foregroundStyle(Theme.Palette.text).textSelection(.enabled)
                    .padding(.top, Theme.Space.m)
                HStack(spacing: Theme.Space.s) {
                    if let c = q.changed {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.Palette.doubt)
                        Text(c.now == nil ? "Not on the page any more" : "The page has changed").foregroundStyle(Theme.Palette.text)
                    } else {
                        Image(systemName: "checkmark").fontWeight(.semibold)
                        Text("On the page")
                    }
                    Spacer(minLength: Theme.Space.m)
                    Button { desk.onOpen(k) } label: {
                        HStack(spacing: Theme.Space.s) {
                            Text("Open").fontWeight(.medium)
                            Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(Theme.Palette.text)
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Open the page")
                }
                .foregroundStyle(Theme.Palette.good)
                .padding(.top, Theme.Space.xs)
                .padding(.bottom, -Theme.Space.s)
            }
            .font(Theme.Typography.aside)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Space.xl).padding(.vertical, Theme.Space.l)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
            .transition(.opacity.combined(with: .offset(y: -6)))
        }
    }
}
