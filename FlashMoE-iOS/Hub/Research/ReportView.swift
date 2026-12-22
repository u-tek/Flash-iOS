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

    var body: some View {
        let report = Report(run.job)
        let parts = AnswerShape.headline(report.answer, asked: run.job.question)
        let known = Set(report.claims.indices.map { $0 + 1 })
        let short = brief && !expanded && !report.parts.isEmpty
        let lead = ReplyMarkup.link(parts.lead, known: known, doubts: [])
        let rest = ReplyMarkup.link(text(parts.rest, short ? [] : report.parts), known: known, doubts: [], firstCite: lead.cites.count)
        let numbers = (lead.cites + rest.cites).map(\.number)

        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if !lead.text.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    LeadText(source: lead.text, fading: false)
                    QuoteSlot(text: [lead.text])
                }
            }
            Text(report.counts).font(Theme.Typography.aside).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
            if !rest.text.isEmpty { MarkdownView(text: rest.text).equatable() }
            if short {
                MoreButton { withAnimation(Theme.Motion.page) { expanded = true } }
            } else {
                end(report)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

    private func text(_ rest: String, _ parts: [Report.Part]) -> String {
        ([rest] + parts.map { "### \($0.question)\n\n\($0.text)" }).filter { !$0.isEmpty }.joined(separator: "\n\n")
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
