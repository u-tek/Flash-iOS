/*
 * LooseEndsView.swift — what you said you'd do: each with your own words, where and when. Done,
 * later, not mine, or into Reminders. What comes from the journal is only shown behind its lock.
 * Finding them and the one message a day are LooseEndDesk.swift.
 */

import HubKit
import SwiftUI

struct LooseEndsView: View {
    @Environment(\.scenePhase) private var phase
    @State private var desk = LooseEndDesk.shared
    @State private var lock = JournalLock.shared
    @State private var journal = JournalStore.shared
    /// The one that's to become a reminder.
    @State private var asked: LooseEnd?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xxxl) {
                list
                LooseSettings()
            }
            .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.m)
            .readableWidth()
        }
        .modifier(LeadsToSetting())
        .softTop()
        .screenBackground()
        .navigationTitle(AppPlace.loose.name)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(AsksToRemind(asked: $asked))
        .onChange(of: phase, initial: true) { _, p in
            if p == .background {
                lock.shut()
                if asked?.place.kind == .journal { asked = nil }
            }
            if p == .active { journal.open(); desk.opened() }
        }
    }

    private var list: some View {
        let g = desk.ends.groups(), mine = desk.own.groups()
        let own = mine.due + mine.open + mine.later
        return VStack(alignment: .leading, spacing: Theme.Space.xxxl) {
            if !g.due.isEmpty { LooseGroup(title: "Due", all: g.due, asked: $asked) }
            if !g.open.isEmpty { LooseGroup(title: "Open", all: g.open, asked: $asked) }
            if !g.later.isEmpty { LooseGroup(title: "Later", all: g.later, asked: $asked) }
            if !own.isEmpty { fromJournal(own) }
            if desk.ends.open.isEmpty, own.isEmpty {
                NothingYet("Nothing yet").padding(.vertical, Theme.Space.xxxl)
            }
        }
        .animation(Theme.Motion.page, value: desk.ends)
        .animation(Theme.Motion.page, value: desk.own)
    }

    @ViewBuilder private func fromJournal(_ own: [LooseEnd]) -> some View {
        if lock.isShut {
            HStack {
                Heading(title: NavItem.journal.title)
                Button("Unlock") { Task { _ = await lock.unlock() } }.buttonStyle(.pillQuiet)
            }
        } else {
            LooseGroup(title: NavItem.journal.title, all: own, asked: $asked)
                // what the app switcher shows
                .opacity(journal.settings.locked && phase != .active ? 0 : 1)
        }
    }
}

/// Asks before anything is added to Reminders, as the tool does in a chat.
private struct AsksToRemind: ViewModifier {
    @Binding var asked: LooseEnd?

    func body(content: Content) -> some View {
        content.alert("Add a reminder?", isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }), presenting: asked) { e in
            Button("Add") { add(e) }
            Button("Cancel", role: .cancel) {}
        } message: { e in Text([e.text, e.dueName(on: Date())].compactMap { $0 }.joined(separator: "\n")) }
    }

    private func add(_ e: LooseEnd) {
        Task {
            do {
                try await LooseEndDesk.shared.remind(e)
                Feel.done()
                AskStage.shared.say("Added to Reminders")
            } catch { AskStage.shared.say(error.localizedDescription) }
        }
    }
}

private struct LooseGroup: View {
    let title: String
    let all: [LooseEnd]
    @Binding var asked: LooseEnd?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading(title: title).padding(.bottom, Theme.Space.s)
            ForEach(all) { e in
                VStack(spacing: 0) {
                    Hairline()
                    LooseRow(end: e) { asked = e }
                }
                .transition(.opacity)
            }
        }
    }
}

private struct LooseRow: View {
    let end: LooseEnd
    let remind: () -> Void
    @Environment(AppRouter.self) private var router

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.s) {
            Button { finish(.done, "Done") } label: {
                Image(systemName: "circle").font(.system(size: 23, weight: .light)).foregroundStyle(Theme.Palette.textTertiary)
                    .frame(width: 32, height: Theme.Size.iconButton, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityLabel("Done")
            Button(action: open) { words }.buttonStyle(.press)
            more
        }
        .padding(.vertical, Theme.Space.s)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                Text(end.text).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).frame(maxWidth: .infinity, alignment: .leading)
                if let d = end.dueName(on: Date()) { Text(d).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1) }
            }
            Text("“\(end.quote)”").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
            Text("\(place), \(LooseEnd.when(end.said, from: Date()))").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textTertiary).lineLimit(1)
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, Theme.Space.s + 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var more: some View {
        Menu {
            Button("Make a reminder", systemImage: "checklist", action: remind)
            Menu("Later", systemImage: "clock") {
                Button("Tomorrow") { later(1) }
                Button("In a week") { later(7) }
                Button("In a month") { later(30) }
            }
            Button("Not mine", systemImage: "xmark") { finish(.notMine, "Removed") }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.Palette.textTertiary)
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityLabel("More")
    }

    /// Where it was said, by the name that has now.
    private var place: String {
        switch end.place.kind {
        case .chat: return HubServices.shared.store.conversation(end.place.id)?.title ?? end.place.title
        case .recording:
            let name = RecordingStore.shared.recording(end.place.id)?.title ?? end.place.title
            return end.place.start.map { "\(name) at \(RecordingReading.clock($0))" } ?? name
        case .journal: return NavItem.journal.title
        }
    }

    private func open() {
        switch end.place.kind {
        case .chat: router.push(.chat(end.place.id))
        case .recording: router.push(.recording(end.place.id))
        case .journal: router.push(.journalEntry(end.place.id))
        }
    }

    private func finish(_ state: LooseEnd.State, _ word: String) {
        let was = end
        Feel.done()
        LooseEndDesk.shared.close(was, as: state)
        AskStage.shared.say(word, undo: { LooseEndDesk.shared.restore(was) })
    }

    private func later(_ days: Int) {
        let was = end
        Feel.tick()
        LooseEndDesk.shared.put(was, off: days)
        AskStage.shared.say("Later", undo: { LooseEndDesk.shared.restore(was) })
    }
}

/// Whether it looks for them, and the one message a day with its time.
private struct LooseSettings: View {
    @State private var desk = LooseEndDesk.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RowGroup {
                SwitchRow(id: "loose.find")
                SwitchRow(id: "loose.tell")
                if let at = desk.tellsAt {
                    RowLine(title: "Time") {
                        DatePicker("Time", selection: Binding(get: { time(at) }, set: { desk.tell(at: minutes($0)) }), displayedComponents: .hourAndMinute).labelsHidden()
                    }
                }
            }
            if desk.tellsAt != nil { NotificationsOff().padding(.horizontal, RowSpace.side) }
        }
    }

    private func time(_ n: Int) -> Date { Calendar.current.date(bySettingHour: n / 60, minute: n % 60, second: 0, of: Date()) ?? Date() }
    private func minutes(_ d: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
}
