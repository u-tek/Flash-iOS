/*
 * OpinionSheet.swift — "Check in my books", from a reply's menu: its sentences that state facts,
 * each with the passage the books on the phone have about it, word for word, or "Not found".
 * It never says that a sentence is wrong. The looking up is BookOpinion's.
 */

import SwiftUI
import HubKit

struct OpinionSheet: View {
    let spot: OpinionSpot
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var opinion: BookOpinion?
    @State private var opened: URL?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                if let o = opinion, !o.statements.isEmpty {
                    Heading(title: "In your books", note: o.isDone ? "\(o.count) of \(o.statements.count) found" : nil)
                    if !o.isDone { ProgressLine(value: Double(o.answers.count) / Double(o.statements.count)) }
                    ForEach(o.statements) { s in row(s, o) }
                } else if opinion?.isDone == true {
                    Text("No facts to look up").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                } else {
                    ProgressRow(text: "Looking in your books")
                }
            }
            .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.xl)
            .frame(maxWidth: 680, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(Theme.Palette.background)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .linkSheet($opened)
        .task {
            let o = opinion ?? BookOpinion.on(spot)
            opinion = o
            let hasBooks = await o.look()
            guard !hasBooks else { return }
            dismiss()
            router.push(.offline)
        }
    }

    private func row(_ s: Statement, _ o: BookOpinion) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Hairline().padding(.bottom, Theme.Space.xs)
            Text(s.text).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if let a = o.answers[s.id] {
                switch a {
                case .found(let f): passage(f).transition(.opacity)
                case .missing: Text("Not found").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                }
            }
        }
    }

    /// The passage as the book has it, and where it stands.
    private func passage(_ f: BookOpinion.Found) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.Space.s + 2) {
                Favicon(domain: "", offline: true)
                Text("\(f.title), \(f.book)").lineLimit(1)
            }
            .foregroundStyle(Theme.Palette.textSecondary)
            Text(Self.quote(f.passage)).font(Theme.Typography.body).lineSpacing(Theme.Space.xxs)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .padding(.top, Theme.Space.m)
            Button { opened = URL(string: f.url) } label: {
                HStack(spacing: Theme.Space.s) {
                    Text("Open").fontWeight(.medium)
                    Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(Theme.Palette.text)
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityLabel("Open \(f.title)")
            .padding(.top, Theme.Space.xs)
            .padding(.bottom, -Theme.Space.s)
        }
        .font(Theme.Typography.aside)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Space.xl).padding(.vertical, Theme.Space.l)
        .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
    }

    /// The sentence itself in full, the ones beside it quieter.
    private static func quote(_ p: BookPassage) -> AttributedString {
        var all = AttributedString("“" + p.before)
        all.swiftUI.foregroundColor = Theme.Palette.textSecondary
        var words = AttributedString(p.words)
        words.swiftUI.foregroundColor = Theme.Palette.text
        var after = AttributedString(p.after + "”")
        after.swiftUI.foregroundColor = Theme.Palette.textSecondary
        all += words
        all += after
        return all
    }
}
