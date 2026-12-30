/*
 * RoutinesView.swift — what the phone does by itself, at set times or when something happens: a
 * card each on the Routines page. It unfolds to what it does, when, with which model and what it
 * may do. A new one is written in the ask box: "What, and when?"
 */

import EventKit
import SwiftUI
import Observation
import HubKit

/// Which routines are unfolded, and whether a new one is being written.
@MainActor @Observable
final class RoutineDesk {
    static let shared = RoutineDesk()

    /// The ask box is on the page, for a new routine.
    private(set) var isWriting = false
    var open: Set<UUID> = []
    /// The one whose days, time and repeats are laid out.
    var laidOut: UUID?
    /// The one that was just added.
    private(set) var fresh: UUID?

    @ObservationIgnored private let store = RoutineStore.shared

    static let ideas = ["My calendar, reminders and the weather every morning at 7:30",
                        "The three biggest news stories on weekdays at 8",
                        "What I should know 10 minutes before every meeting"]

    func write() {
        withAnimation(Theme.Motion.page) { isWriting = true }
        Task { try? await Task.sleep(for: .milliseconds(60)); AskStage.shared.putCursorIn() }
    }

    func stopWriting() {
        guard isWriting else { return }
        withAnimation(Theme.Motion.page) { isWriting = false }
    }

    /// Fills in the ask box for a new routine.
    func set(up ask: AskModel) {
        ask.configure { a in
            a.mode = .chat
            a.modes = [.chat]
            a.placeholder = "What, and when?"
            a.allowsAttachments = false
            a.chips = { [weak self, weak a] _ in
                guard let self, a?.text.isEmpty == true else { return [] }
                return Self.ideas.map { idea in AskChip(title: idea) { self.add(idea) } }
            }
            a.onSend = { [weak self, weak a] in
                guard let self, let a, self.add(a.text) else { return }
                a.text = ""
            }
            a.onCursorOut = { [weak self] in self?.stopWriting() }
        }
    }

    @discardableResult
    func add(_ said: String) -> Bool {
        guard let t = RoutineText(said) else { AskStage.shared.say("What should it do?"); return false }
        var r = Routine(name: t.name, prompt: t.task, hour: t.hour, minute: t.minute, weekdays: t.weekdays)
        r.repeatHours = t.repeatHours
        r.quiet = t.quiet
        r.start = t.start
        AskStage.shared.sent()
        AskStage.shared.takeCursorOut()
        withAnimation(Theme.Motion.page) {
            isWriting = false
            open.insert(r.id)
            fresh = r.id
            // there's something left to do for it: an automation, or access to the calendar
            if let s = r.start, !s.when.isSeen || RoutineWatch.lacksCalendar(s) { laidOut = r.id }
            store.save(r)
        }
        BackgroundRun.requestNotifications()
        let id = r.id
        AskStage.shared.say("Added") { withAnimation(Theme.Motion.page) { RoutineStore.shared.delete(id) } }
        return true
    }

    func turn(_ id: UUID) {
        withAnimation(Theme.Motion.grow) {
            if open.contains(id) { open.remove(id); if laidOut == id { laidOut = nil } } else { open.insert(id) }
        }
    }

    func delete(_ r: Routine) {
        guard let at = store.routines.firstIndex(where: { $0.id == r.id }) else { return }
        let last = store.routines[at]
        withAnimation(Theme.Motion.page) { store.delete(r.id) }
        AskStage.shared.say("Deleted") { withAnimation(Theme.Motion.page) { RoutineStore.shared.put(last, at: at) } }
    }
}

/// Its name, when it runs and a switch, and the rest of it once it's unfolded.
struct RoutineCard: View {
    let routine: Routine
    @Environment(AppRouter.self) private var router
    @Environment(ProviderStore.self) private var providers
    @State private var task = ""
    @State private var name = ""
    @State private var renaming = false
    @State private var picking = false
    @FocusState private var typing: Bool
    private let desk = RoutineDesk.shared
    private let store = RoutineStore.shared

    var body: some View {
        let isOpen = desk.open.contains(routine.id)
        RowGroup {
            VStack(spacing: 0) {
                SwitchHead(name: routine.name, line: status?.text ?? routine.whenText, dot: status?.color, isOpen: isOpen, isOn: binding(\.enabled)) { desk.turn(routine.id) }
                    .contextMenu { more }
                if isOpen { words }
            }
            if isOpen {
                times
                tells
                GoRow(title: "Model", value: ModelTitle.short(providers.label(routine.model ?? providers.resolvedDefault()))) { picking = true }
                ToggleRow(title: "Use tools", isOn: Binding(get: { routine.useTools }, set: { on in change { $0.useTools = on; if !on { $0.autoApprove = false } } }))
                if routine.useTools {
                    ToggleRow(title: "Act without asking", isOn: Binding(get: { routine.autoApprove ?? false }, set: { on in change { $0.autoApprove = on } }))
                }
                foot
            }
        }
        .sheet(isPresented: $picking) { ModelsSheet(selection: binding(\.model)) }
        .alert("Name", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Save") {
                let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !n.isEmpty { change { $0.name = n } }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func binding<V>(_ part: WritableKeyPath<Routine, V>) -> Binding<V> {
        Binding(get: { routine[keyPath: part] }, set: { v in change { $0[keyPath: part] = v } })
    }

    private func change(_ fill: (inout Routine) -> Void) {
        guard var now = store.routine(routine.id) else { return }
        fill(&now)
        withAnimation(Theme.Motion.quick) { store.save(now) }
    }

    private var status: (text: String, color: Color)? {
        if store.running == routine.id { return ("Working", Theme.Palette.working) }
        if routine.lastError != nil { return ("Didn't work", Theme.Palette.danger) }
        if routine.enabled, let s = routine.start, RoutineWatch.lacksCalendar(s) { return ("Needs your calendar", Theme.Palette.needsYou) }
        return nil
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            if let e = routine.lastError { ErrorNotice(text: e) }
            TextField("What it does", text: $task, axis: .vertical)
                .font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                .lineLimit(1...10)
                .focused($typing)
                .submitLabel(.done)
                .frame(minHeight: Theme.Size.iconButton)
                .accessibilityLabel("What it does")
        }
        .padding(.horizontal, RowSpace.side).padding(.bottom, Theme.Space.s)
        .onAppear { task = routine.prompt }
        .onChange(of: routine.prompt) { _, p in if !typing { task = p } }
        .onChange(of: task) { old, new in
            // Return is done, not a new line
            if typing, new.count == old.count + 1, new.hasSuffix("\n") { task = old; typing = false }
        }
        .onChange(of: typing) { _, on in if !on { keep() } }
        .onDisappear { keep() }
    }

    private func keep() {
        let t = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t != routine.prompt else { return }
        guard !t.isEmpty else { task = routine.prompt; return }
        change { r in
            if r.name == RoutineText.name(r.prompt) { r.name = RoutineText.name(t) }   // it was named after the words
            r.prompt = t
        }
    }

    private var times: some View {
        let isLaidOut = desk.laidOut == routine.id
        return VStack(spacing: 0) {
            Button { withAnimation(Theme.Motion.grow) { desk.laidOut = isLaidOut ? nil : routine.id } } label: {
                RowLine(title: "When", value: routine.whenText) { RowArrow(down: isLaidOut) }
            }
            .buttonStyle(RowStyle())
            .accessibilityValue(isLaidOut ? "Open" : "Closed")
            if isLaidOut { RoutineTiming(routine: routine, change: change).padding(.horizontal, RowSpace.side) }
        }
    }

    private var tells: some View {
        let always = "Always", news = "Only when it’s new"
        return Menu {
            Picker("Tell me", selection: Binding(get: { routine.quiet ?? false }, set: { q in change { $0.quiet = q } })) {
                Text(always).tag(false)
                Text(news).tag(true)
            }
        } label: { RowLine(title: "Tell me", value: routine.quiet == true ? news : always) { RowArrow() } }
        .menuStyle(.button).buttonStyle(RowStyle())
    }

    private var foot: some View {
        HStack {
            Button("Run now", systemImage: "play.fill") { run() }
                .buttonStyle(.pillQuiet).disabled(store.running != nil).opacity(store.running == nil ? 1 : 0.4)
            Spacer()
            MoreMenu(of: routine.name) { more }
        }
        .padding(.leading, RowSpace.side).padding(.trailing, Theme.Space.m).padding(.vertical, Theme.Space.m)
    }

    @ViewBuilder private var more: some View {
        if let chat = routine.conversationId, HubServices.shared.store.conversation(chat) != nil {
            Button("Open its chat", systemImage: "bubble.left") { router.push(.chat(chat)) }
        }
        Button("Rename", systemImage: "pencil") { name = routine.name; renaming = true }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { desk.delete(routine) }
    }

    /// In its chat, where you can watch it.
    private func run() {
        Task {
            var opened = false
            let o = await RoutineRunner.run(routine.id, background: false, notify: false) { chat in opened = true; router.push(.chat(chat)) }
            if let e = o.error, !opened { AskStage.shared.say(e) }
        }
    }
}

/// The first row of a routine or a night job: its name, a line under it, the arrow that unfolds the rest, and its switch.
struct SwitchHead: View {
    let name: String
    let line: String
    /// The colour of what it's doing.
    var dot: Color? = nil
    let isOpen: Bool
    /// None once it's done.
    let isOn: Binding<Bool>?
    var isLocked = false
    let turn: () -> Void

    var body: some View {
        HStack(spacing: Theme.Space.l) {
            Button(action: turn) {
                HStack(spacing: Theme.Space.m) {
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        Text(name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).lineLimit(2)
                        if let dot { StatusLine(text: line, color: dot) } else {
                            Text(line).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary).lineLimit(3)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    RowArrow(down: isOpen)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if let isOn { Toggle(name, isOn: isOn).labelsHidden().toggleStyle(InkSwitch()).disabled(isLocked) }
        }
        .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.m)
    }
}

/// What starts it, the days, the exact time and how often, laid out under the first line.
private struct RoutineTiming: View {
    let routine: Routine
    let change: ((inout Routine) -> Void) -> Void

    private static let often: [(name: String, hours: Int?)] =
        [("Once", nil), ("Every hour", 1), ("2 h", 2), ("3 h", 3), ("4 h", 4), ("6 h", 6), ("12 h", 12)]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            starts
            WeekdayPicker(days: routine.weekdays) { day in
                change { r in
                    if r.weekdays.contains(day) { if r.weekdays.count > 1 { r.weekdays.remove(day) } } else { r.weekdays.insert(day) }
                }
            }
            if let s = routine.start { RoutineStartMore(name: routine.name, start: s) { new in change { $0.start = new } } } else { clock }
        }
        .font(Theme.Typography.body)
        .padding(.vertical, Theme.Space.m)
    }

    private var starts: some View {
        Menu {
            Button("At a time", systemImage: "clock") { change { $0.start = nil } }
            Section("When") { ForEach(RoutineStart.When.seen, id: \.self) { choice($0) } }
            Section("Through Shortcuts, when") { ForEach(RoutineStart.When.told, id: \.self) { choice($0) } }
        } label: {
            HStack(spacing: Theme.Space.s) {
                Text("Starts").foregroundStyle(Theme.Palette.text)
                Spacer(minLength: Theme.Space.m)
                Text(routine.start?.words ?? "At a time").multilineTextAlignment(.trailing)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(Theme.Palette.textSecondary)
            .frame(maxWidth: .infinity, minHeight: Theme.Size.iconButton)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func choice(_ w: RoutineStart.When) -> some View {
        Button(w.name, systemImage: w.symbol) { change { $0.start = RoutineStart(w) } }
    }

    @ViewBuilder private var clock: some View {
        DatePicker("Time", selection: Binding(get: {
            Calendar.current.date(bySettingHour: routine.hour, minute: routine.minute, second: 0, of: Date()) ?? Date()
        }, set: { d in
            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
            change { $0.hour = c.hour ?? $0.hour; $0.minute = c.minute ?? $0.minute }
        }), displayedComponents: .hourAndMinute)
        Pills(all: Self.often.map(\.name),
              isOn: { n in Self.often.first { $0.name == n }?.hours == routine.repeatHours },
              tap: { n in let h = Self.often.first { $0.name == n }?.hours; change { $0.repeatHours = h } })
    }
}

/// How long before an event, the calendar's permission, and the automation to make for what only Shortcuts knows.
private struct RoutineStartMore: View {
    let name: String
    let start: RoutineStart
    let pick: (RoutineStart) -> Void
    @State private var lacksCalendar = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if start.when == .begins {
                Pills(all: RoutineStart.leads.map { Self.lead($0) }, isOn: { $0 == Self.lead(start.lead) },
                      tap: { n in if let m = RoutineStart.leads.first(where: { Self.lead($0) == n }) { pick(RoutineStart(.begins, minutes: m)) } })
            }
            if lacksCalendar {
                Button("Allow the calendar") { allow() }.buttonStyle(.pillQuiet)
            }
            if !start.when.isSeen {
                Text(start.recipe(name)).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Open Shortcuts") { if let u = URL(string: "shortcuts://") { UIApplication.shared.open(u) } }.buttonStyle(.pillQuiet)
            }
        }
        .onChange(of: start, initial: true) { _, s in lacksCalendar = RoutineWatch.lacksCalendar(s) }
    }

    private static func lead(_ minutes: Int) -> String { minutes == 0 ? "At its start" : minutes == 60 ? "1 h" : "\(minutes) min" }

    /// iOS asks once; after a no only its Settings can change it.
    private func allow() {
        if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
            Task {
                try? await PersonalData.calendarAccess()
                lacksCalendar = RoutineWatch.lacksCalendar(start)
                RoutineWatch.shared.changed()
            }
        } else if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
    }
}

private struct WeekdayPicker: View {
    let days: Set<Int>
    let tap: (Int) -> Void

    var body: some View {
        let cal = Calendar.current, first = cal.firstWeekday
        HStack(spacing: Theme.Space.xs) {
            ForEach(0..<7, id: \.self) { k in
                let day = (first - 1 + k) % 7 + 1, on = days.contains(day)
                Button { Feel.tick(); tap(day) } label: {
                    Text(cal.veryShortWeekdaySymbols[day - 1])
                        .font(Theme.Typography.chip)
                        .foregroundStyle(on ? Theme.Palette.onProminent : Theme.Palette.text)
                        .frame(maxWidth: .infinity, minHeight: Theme.Size.iconButton)
                        .background(on ? Theme.Palette.prominent : Theme.Palette.surface, in: Circle())
                }
                .buttonStyle(.press)
                .accessibilityLabel(cal.weekdaySymbols[day - 1])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
