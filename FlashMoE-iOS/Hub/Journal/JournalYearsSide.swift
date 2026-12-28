/*
 * JournalYearsSide.swift — this day in the years before, on the left page of the Duo open like a
 * book while today is written on the right one (ContentView puts it there). It's behind the
 * journal's lock like everything of it.
 */

import HubKit
import SwiftUI

extension EnvironmentValues {
    /// This day a year ago stands beside the page.
    @Entry var besideYears = false
}

struct JournalYearsSide: View {
    @State private var store = JournalStore.shared
    /// nil: the last one
    @State private var picked: Int?

    /// Today is being written, and there's something from this day in another year.
    static func shows(on path: [AppPage]) -> Bool {
        guard case .journalWrite? = path.last, !JournalLock.shared.isShut else { return false }
        return !JournalYear.before(in: JournalStore.shared.entries, most: 1).isEmpty
    }

    var body: some View {
        let all = JournalYear.before(in: store.entries)
        ScrollView {
            if let y = all.first(where: { $0.year == picked }) ?? all.last {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    if all.count > 1 {
                        Seg(all: all.map { (value: $0.year, name: String($0.year)) }, picked: y.year) { new in withAnimation(Theme.Motion.page) { picked = new } }
                            .frame(maxWidth: CGFloat(all.count) * 100)
                    }
                    JournalDayName(day: y.day, line: "\(y.day.formatted(.dateTime.weekday(.wide))), \(String(y.year))")
                    ForEach(y.entries) { e in entry(e) }
                }
                .padding(.leading, Theme.Space.wideEdge).padding(.trailing, Theme.Space.page).padding(.vertical, Theme.Space.xl)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .scrollIndicators(.hidden)
        .modifier(JournalDoor())
        .modifier(SidePane(folds: false))
    }

    @ViewBuilder private func entry(_ e: JournalEntry) -> some View {
        if !e.text.isEmpty {
            Text(e.text).font(Theme.Typography.entry).lineSpacing(5).foregroundStyle(Theme.Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        ForEach(e.photos) { a in
            AttachmentThumb(attachment: a, side: 420)
                .frame(maxWidth: .infinity).frame(height: 190)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous))
                .accessibilityLabel("Photo")
        }
    }
}

/// "28 December" and what's to say about it.
struct JournalDayName: View {
    var name: String?
    let day: Date
    let line: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            Text(name ?? day.formatted(.dateTime.day().month(.wide))).font(Theme.Typography.statement(28)).foregroundStyle(Theme.Palette.text)
            Text(line).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
