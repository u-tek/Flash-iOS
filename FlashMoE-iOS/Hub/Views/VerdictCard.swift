/*
 * VerdictCard.swift — under two or three answers: what they all say, where they part, and what
 * only one of them says. A line of a model has its dot and its name.
 */

import SwiftUI
import HubKit

struct VerdictCard: View {
    let state: CompareSession.Judging
    let columns: [CompareSession.Column]
    let onAgain: () -> Void

    var body: some View {
        Group {
            switch state {
            case .off: EmptyView()
            case .reading: StatusLine(text: "Comparing the answers", color: Theme.Glows.thinking.a)
            case .failed(let e):
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    TroubleLine(text: e, trouble: nil, fix: nil)
                    Button("Again", action: onAgain).buttonStyle(.pillQuiet)
                }
            case .done(let v): verdict(v)
            }
        }
        .frame(maxWidth: 640, alignment: .leading)
    }

    private func verdict(_ v: Verdict) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxl) {
            if !v.split.isEmpty {
                part("They differ") {
                    ForEach(Array(v.split.enumerated()), id: \.offset) { _, s in
                        VStack(alignment: .leading, spacing: Theme.Space.s) {
                            Text(s.about).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                            ForEach(s.sides, id: \.who) { side($0) }
                        }
                    }
                }
            }
            if !v.agree.isEmpty {
                part(Verdict.all(columns.count)) {
                    ForEach(v.agree, id: \.self) { Text($0).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).fixedSize(horizontal: false, vertical: true) }
                }
            }
            if !v.alone.isEmpty {
                part("Only one says") { ForEach(Array(v.alone.enumerated()), id: \.offset) { _, s in side(s) } }
            }
        }
    }

    private func part<C: View>(_ title: String, @ViewBuilder _ inside: () -> C) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text(title).font(Theme.Typography.heading).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
            inside()
        }
    }

    private func side(_ s: Verdict.Side) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            Text(name(s.who)).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1).frame(width: 92, alignment: .leading)
            Text(s.says).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func name(_ i: Int) -> String { columns.indices.contains(i) ? ModelTitle.short(columns[i].label) : "" }
}
