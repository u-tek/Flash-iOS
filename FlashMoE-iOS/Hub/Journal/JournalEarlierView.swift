/*
 * JournalEarlierView.swift — asking an earlier you: a day, a question, and the sentences of the
 * journal up to that day that answer it, just as they were written. Each opens its entry.
 */

import HubKit
import SwiftUI

@MainActor
enum JournalEarlierBox {
    /// The day that's asked about.
    static var day: Date { JournalMind.shared.earlierDay ?? JournalEarlier.start(JournalStore.shared.entries) }

    static func ideas(most: Int) -> [String] {
        JournalEarlier.ideas(JournalEarlier.upTo(day, JournalStore.shared.entries), not: JournalMind.shared.earlier.map(\.question), most: most)
    }

    static func ask(_ question: String) {
        AskStage.shared.takeCursorOut()
        AskStage.shared.sent()
        JournalMind.shared.recall(question, upTo: day)
    }

    static func fill() {
        let box = AskStage.shared.model(for: .journalEarlier), mind = JournalMind.shared
        box.configure { a in
            a.modes = [.chat]; a.mode = .chat
            a.placeholder = "Ask an earlier me"
            a.allowsAttachments = false
            a.onVoice = nil
            a.context = { JournalStore.shared.known.map(\.text).joined(separator: ". ") }
            a.chips = { typing in
                guard typing, box.text.isEmpty, !mind.isRecalling, !mind.earlier.isEmpty, !JournalLock.shared.isShut else { return [] }
                return ideas(most: 3).map { q in AskChip(title: q) { ask(q) } }
            }
            a.light = { mind.isRecalling ? ModelActivity.shared.light ?? .thinking : .rest }
            a.isRunning = { mind.isRecalling }
            a.canSend = { !JournalLock.shared.isShut }
            a.onStop = { mind.stopRecalling() }
            a.onSend = {
                let q = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !q.isEmpty else { return }
                box.text = ""
                ask(q)
            }
        }
    }
}

struct JournalEarlierView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var mind = JournalMind.shared
    @State private var store = JournalStore.shared

    private var margin: CGFloat { sizeClass == .regular ? Theme.Space.xxxl : Theme.Space.page }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xxxl) {
                if mind.earlier.isEmpty { JournalIdeas(all: JournalEarlierBox.ideas(most: 4)) { q in JournalEarlierBox.ask(q) } }
                ForEach(mind.earlier) { e in answer(e) }
            }
            .padding(.horizontal, margin).padding(.vertical, Theme.Space.m)
            .readableWidth()
        }
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .softTop()
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) { until }
        .roomForAskBox()
        .screenBackground()
        .navigationTitle("An earlier me")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { JournalEarlierBox.fill() }
    }

    /// Nothing from after this day.
    private var until: some View {
        let today = JournalCounts.day(Date()), first = min(store.entries.last.map { JournalCounts.day($0.at) } ?? today, today)
        return HStack(spacing: Theme.Space.m) {
            Text("Up to").font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
            Spacer(minLength: Theme.Space.m)
            DatePicker("Up to", selection: Binding(get: { JournalEarlierBox.day }, set: { mind.earlierDay = $0 }), in: first...today, displayedComponents: .date).labelsHidden()
        }
        .frame(minHeight: 54)
        .padding(.horizontal, margin)
        .readableWidth()
        .background { Backdrop().ignoresSafeArea() }
    }

    private func answer(_ e: JournalMind.Earlier) -> some View {
        // what was changed or deleted since isn't theirs any more
        let lines = e.lines.filter { l in JournalEarlier.stands(l, in: store.entry(l.entry)) }
        return VStack(alignment: .leading, spacing: Theme.Space.xl) {
            JournalQuestion(text: e.question, id: e.id)
            if !e.isDone {
                StatusLine(text: ModelActivity.shared.phase == .loading ? "Loading the model" : "Up to \(e.day.journalDayName)", color: ModelActivity.shared.color)
            } else if lines.isEmpty {
                Text("You hadn’t written about that yet.").font(Theme.Typography.entry).foregroundStyle(Theme.Palette.text).fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity.combined(with: .offset(y: Theme.Space.m)))
            } else {
                VStack(spacing: Theme.Space.m) {
                    ForEach(lines) { l in JournalCard(entry: l.entry, at: l.at, text: l.text) }
                }
                .transition(.opacity.combined(with: .offset(y: Theme.Space.m)))
            }
        }
        .animation(Theme.Motion.page, value: e.isDone)
    }
}
