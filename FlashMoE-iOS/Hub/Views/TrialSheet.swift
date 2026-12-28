/*
 * TrialSheet.swift — "What made it say that", from a reply's menu: what the answer was written
 * from and how many runs it takes, the runs, and then the answer with the sentences marked that
 * change without one of its sources. A tap on a sentence shows what it became, a tap on a
 * source shows its sentences. The runs are TrialDesk's (SourceTrials.swift).
 */

import SwiftUI
import HubKit

struct TrialSheet: View {
    let spot: TrialSpot
    @State private var desk = TrialDesk.shared
    @State private var start: TrialStart?
    @State private var offer: TrialDesk.Offer?
    @State private var problem: String?
    /// the source whose sentences are lit
    @State private var picked: Int?
    /// the sentence whose other versions are shown
    @State private var shown: Int?
    @State private var opened: URL?

    /// it's to be run again: what it takes is shown first
    @State private var isAsking = false

    private var trial: Trial? { isAsking ? nil : desk.trials[spot.id] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                if let t = trial {
                    progress(t)
                    answer(t)
                    sources(t.tried.compactMap { t.source($0) }, t)
                } else if let start, let offer {
                    question(start)
                    sources(offer.sources, nil)
                } else if let problem {
                    ErrorNotice(text: problem)
                } else {
                    ProgressRow(text: "Reading its sources")
                }
            }
            .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.xl)
            .frame(maxWidth: 680, alignment: .leading).frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) { foot }
        .background(Theme.Palette.background)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .linkSheet($opened)
        .task { await load() }
    }

    private func load() async {
        await desk.open(spot.id)
        guard trial == nil, start == nil else { return }
        do {
            let s = try await desk.start(spot)
            offer = desk.offer(s)
            start = s
        } catch { problem = error.localizedDescription }
    }

    // MARK: before and while it runs

    private func question(_ s: TrialStart) -> some View {
        Text(s.question).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
            .lineLimit(4).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func progress(_ t: Trial) -> some View {
        if let s = desk.status(t.id) {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                ProgressLine(value: Double(t.runs.count) / Double(t.plan.count))
                StatusLine(text: s, color: Theme.Glows.writing.a)
            }
        } else if let what = desk.troubles[t.id] {
            ErrorNotice(text: what)
        } else if let s = desk.summary(t.id) {
            Text(s).font(Theme.Typography.title).foregroundStyle(Theme.Palette.text).fixedSize(horizontal: false, vertical: true)
        } else {
            StatusLine(text: "\(t.runs.count) of \(t.plan.count) runs", color: Theme.Palette.textTertiary)
        }
    }

    private var foot: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if let t = trial {
                if desk.isRunning(t.id) {
                    Button("Stop") { Feel.stop(); desk.stop(t.id) }.buttonStyle(.wideQuiet)
                } else if !t.isDone {
                    Button("Go on") { Feel.send(); desk.goOn(t.id) }.buttonStyle(.wideMain)
                } else {
                    Button("Run again") { again(t) }.buttonStyle(.wideQuiet)
                }
            } else if let start, let offer {
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text(offer.runs).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                    Text(offer.line).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                }
                Button("Start") { Feel.send(); withAnimation(Theme.Motion.quick) { desk.begin(spot, start); isAsking = false } }.buttonStyle(.wideMain)
            }
        }
        .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.m)
        .frame(maxWidth: 680, alignment: .leading).frame(maxWidth: .infinity)
        .background(Theme.Palette.background)
    }

    /// Back to what it takes: nothing runs before that's been seen, and what came of it stays until then.
    private func again(_ t: Trial) {
        offer = desk.offer(t.start)
        start = t.start
        picked = nil
        shown = nil
        withAnimation(Theme.Motion.quick) { isAsking = true }
    }

    // MARK: the answer

    private struct Paragraph: Identifiable {
        let id: Int
        var lines: [AnswerLine]
    }

    private static func paragraphs(_ lines: [AnswerLine]) -> [Paragraph] {
        var out: [Paragraph] = []
        for l in lines {
            if out.last?.id == l.paragraph { out[out.count - 1].lines.append(l) } else { out.append(Paragraph(id: l.paragraph, lines: [l])) }
        }
        return out
    }

    @ViewBuilder private func answer(_ t: Trial) -> some View {
        if let r = desk.results[t.id] {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                ForEach(Self.paragraphs(r.lines)) { p in paragraph(p, t, r) }
            }
            .environment(\.openURL, OpenURLAction { url in
                guard url.scheme == "trial", let k = Int(url.absoluteString.dropFirst(6)) else { return .systemAction }
                withAnimation(Theme.Motion.quick) { shown = shown == k ? nil : k }
                return .handled
            })
        } else {
            question(t.start)
        }
    }

    private func paragraph(_ p: Paragraph, _ t: Trial, _ r: TrialResult) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text(marked(p, r))
                .font(p.lines.first?.place == .heading ? Theme.Typography.rowTitle : Theme.Typography.body)
                .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            if let k = shown, p.lines.contains(where: { $0.id == k }) { versions(k, t, r) }
        }
    }

    /// Its sentences: underlined are the ones that change without a source, and the ones that
    /// change by themselves stand back.
    private func marked(_ p: Paragraph, _ r: TrialResult) -> AttributedString {
        var all = AttributedString(p.lines.first?.place == .item ? "•  " : "")
        all.swiftUI.foregroundColor = Theme.Palette.textSecondary
        for (i, l) in p.lines.enumerated() {
            if i > 0 { all += AttributedString(" ") }
            var s = AttributedString(l.text)
            let holds = !r.compared.contains(l.id) || r.steady.contains(l.id)
            s.swiftUI.foregroundColor = holds ? Theme.Palette.text : Theme.Palette.textTertiary
            let from = r.sources(of: l.id)
            var isLit = !from.isEmpty
            if let picked { isLit = from.contains(picked) }
            if isLit, let u = URL(string: "trial:\(l.id)") {
                s.link = u
                s.swiftUI.underlineStyle = Text.LineStyle(pattern: .solid, color: Theme.Palette.textTertiary)
                if picked != nil || shown == l.id { s.swiftUI.backgroundColor = Theme.Palette.selected }
            }
            all += s
        }
        return all
    }

    /// What a sentence became without each source it depends on.
    private func versions(_ k: Int, _ t: Trial, _ r: TrialResult) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            ForEach(r.sources(of: k).compactMap { t.source($0) }) { s in
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text("Without \(s.name)").foregroundStyle(Theme.Palette.textSecondary)
                    Text(Self.words(r.effects[s.id]?[k])).foregroundStyle(Theme.Palette.text).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(Theme.Typography.aside)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Space.xl).padding(.vertical, Theme.Space.l)
        .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
        .transition(.opacity.combined(with: .offset(y: -6)))
    }

    private static func words(_ c: LineChange?) -> String {
        if case .now(let s)? = c { return "“\(s)”" }
        return "It’s gone"
    }

    // MARK: the sources

    private func sources(_ all: [TrialSource], _ t: Trial?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading(title: "Sources").padding(.bottom, Theme.Space.m)
            ForEach(all) { s in row(s, t) }
        }
    }

    private func row(_ s: TrialSource, _ t: Trial?) -> some View {
        let changed = t.flatMap { desk.results[$0.id]?.effects[s.id]?.count } ?? 0
        return VStack(spacing: 0) {
            Hairline()
            HStack(spacing: Theme.Space.s) {
                Button { pick(s.id, changed) } label: { label(s, value(s, t, changed)) }
                    .buttonStyle(.press)
                    .accessibilityAddTraits(picked == s.id ? .isSelected : [])
                if !s.url.isEmpty, let u = URL(string: s.url) {
                    Button { opened = u } label: {
                        Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.Palette.textSecondary)
                            .frame(width: 36, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Open the page")
                }
            }
        }
    }

    private func pick(_ id: Int, _ changed: Int) {
        guard changed > 0 else { return }
        Feel.tick()
        withAnimation(Theme.Motion.quick) {
            picked = picked == id ? nil : id
            shown = nil
        }
    }

    private func label(_ s: TrialSource, _ value: String?) -> some View {
        HStack(spacing: Theme.Space.m) {
            if s.url.isEmpty {
                Image(systemName: s.picture == nil ? "doc.text" : "photo").font(.system(size: 15)).foregroundStyle(Theme.Palette.textSecondary)
                    .frame(width: Theme.Size.favicon, height: Theme.Size.favicon)
            } else {
                Favicon(domain: s.place, offline: s.isOffline)
            }
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text(s.title).font(picked == s.id ? Theme.Typography.rowTitle : Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                if !s.place.isEmpty { Text(s.place).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
            }
            Spacer(minLength: Theme.Space.m)
            if let value { Text(value).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary) }
        }
        .lineLimit(1)
        .padding(.vertical, Theme.Space.l)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// What leaving it out did.
    private func value(_ s: TrialSource, _ t: Trial?, _ changed: Int) -> String? {
        guard let t, let said = t.runs[s.id] else { return nil }
        if said.isEmpty { return "No answer" }
        if changed == 0 { return "Nothing changes" }
        return changed == 1 ? "1 sentence" : "\(changed) sentences"
    }
}

/// Under a reply: how its trial is going, or what came of it.
struct TrialLine: View {
    let spot: TrialSpot
    let open: () -> Void
    @State private var desk = TrialDesk.shared

    var body: some View {
        if desk.known.contains(spot.id) {
            Button(action: open) {
                HStack(spacing: Theme.Space.s) {
                    Image(systemName: "text.magnifyingglass").font(.system(size: 13)).frame(width: 18)
                    Text(words).monospacedDigit().lineLimit(1)
                    Image(systemName: "chevron.forward").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.Palette.textTertiary)
                }
                .font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                .frame(minHeight: 36).contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .task(id: spot.id) { await desk.open(spot.id) }
        }
    }

    private var words: String { desk.status(spot.id) ?? desk.troubles[spot.id] ?? desk.summary(spot.id) ?? "What made it say that" }
}

/// What can be looked into about a reply, from its menu.
struct ReplyChecks {
    var trial: (() -> Void)?
    var opinion: (() -> Void)?
}

/// The sheets those open.
struct ReplyCheckSheets: ViewModifier {
    @Binding var trial: TrialSpot?
    @Binding var opinion: OpinionSpot?

    func body(content: Content) -> some View {
        content
            .sheet(item: $trial) { TrialSheet(spot: $0).environment(\.isSealed, HubServices.shared.store.conversation($0.chat)?.sealed == true) }
            .sheet(item: $opinion) { OpinionSheet(spot: $0) }
    }
}
