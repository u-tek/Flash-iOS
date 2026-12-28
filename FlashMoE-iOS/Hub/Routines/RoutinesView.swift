/*
 * RoutinesView.swift — what the phone does by itself, at set times or when something happens: the
 * rows on Tonight. Each is one sentence that unfolds out of its row, and every part of it changes
 * where it stands: the time by dragging it, the rest with a tap. A new one is written in the ask
 * box: "What, and when?"
 */

import EventKit
import SwiftUI
import Observation
import HubKit

/// Which routines are unfolded, and whether a new one is being written.
@MainActor @Observable
final class RoutineDesk {
    static let shared = RoutineDesk()

    /// The ask box is on Tonight, for a new routine.
    private(set) var isWriting = false
    var open: Set<UUID> = []
    /// The one whose days, time and repeats are laid out.
    var laidOut: UUID?
    /// The one that was just added.
    private(set) var fresh: UUID?
    /// The finger is on a time, and the page holds still.
    var holds = false

    @ObservationIgnored private let store = RoutineStore.shared

    static let ideas = ["My calendar, reminders and the weather every morning at 7:30",
                        "The three biggest news stories on weekdays at 8",
                        "Pull requests and failed builds on my GitHub on weekdays at 9",
                        "One question about my day every evening at 9",
                        "What I should know 10 minutes before every meeting",
                        "What’s left on my list when I plug in the phone"]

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

    func shown(_ id: UUID) { if fresh == id { fresh = nil } }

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

/// Rows for Tonight's list.
struct RoutineRows: View {
    @State private var store = RoutineStore.shared
    private let desk = RoutineDesk.shared

    var body: some View {
        ForEach(store.routines) { r in
            RoutineRow(routine: r)
                .id(r.id)
                .pageRow(margin: Theme.Space.page)
                .swipeActions { Button("Delete", role: .destructive) { desk.delete(r) } }
        }
        Button { desk.write() } label: {
            HStack {
                Text("New routine").font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                Spacer()
                Image(systemName: "plus").font(.system(size: 18, weight: .regular)).foregroundStyle(Theme.Palette.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: Theme.Size.iconButton).contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .pageRow(margin: Theme.Space.page)
    }
}

/// Its name, its time and a switch; the sentence unfolds under them.
private struct RoutineRow: View {
    let routine: Routine
    @Environment(AppRouter.self) private var router
    @State private var renaming = false
    @State private var name = ""
    /// the time under the finger, before it's kept
    @State private var moving: RoutineTime?
    private let desk = RoutineDesk.shared
    private let store = RoutineStore.shared

    var body: some View {
        let r = routine, isOpen = desk.open.contains(r.id)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.Space.l) {
                Button { desk.turn(r.id) } label: { head(r) }
                    .buttonStyle(.press)
                    .accessibilityValue(isOpen ? "Open" : "Closed")
                Toggle(r.name, isOn: Binding(get: { r.enabled }, set: { on in change { $0.enabled = on } })).labelsHidden()
            }
            .contextMenu { more(r) }
            if isOpen {
                RoutineSentence(routine: r, moving: $moving, change: change)
                    .transition(.opacity.combined(with: .offset(y: -Theme.Space.m)))
                foot(r).transition(.opacity)
            }
        }
        .alert("Name", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Save") {
                let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !n.isEmpty { change { $0.name = n } }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func change(_ fill: (inout Routine) -> Void) {
        guard var now = store.routine(routine.id) else { return }
        fill(&now)
        withAnimation(Theme.Motion.quick) { store.save(now) }
    }

    private func head(_ r: Routine) -> some View {
        HStack(spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text(r.name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).lineLimit(1)
                if store.running == r.id {
                    StatusLine(text: "Working", color: Theme.Palette.working)
                } else if r.lastError != nil {
                    StatusLine(text: "Didn't work", color: Theme.Palette.danger)
                } else if r.enabled, let s = r.start, RoutineWatch.lacksCalendar(s) {
                    StatusLine(text: "Needs your calendar", color: Theme.Palette.needsYou)
                }
            }
            Spacer(minLength: Theme.Space.m)
            Text(moving?.text ?? r.sideText).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
        }
        .opacity(r.enabled ? 1 : 0.62)
        .frame(minHeight: RowSpace.height)
        .contentShape(Rectangle())
    }

    private func foot(_ r: Routine) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if let e = r.lastError { ErrorNotice(text: e) }
            if let runs = r.runs, !runs.isEmpty { RunMarks(runs: runs) }
            HStack(spacing: Theme.Space.s) {
                Button("Run now") { run(r) }
                    .buttonStyle(.wideMain).disabled(store.running != nil)
                Button("Delete", role: .destructive) { desk.delete(r) }
                    .buttonStyle(.pillQuiet).foregroundStyle(Theme.Palette.danger)
            }
        }
        .padding(.bottom, Theme.Space.xl)
    }

    @ViewBuilder private func more(_ r: Routine) -> some View {
        Button("Rename", systemImage: "pencil") { name = r.name; renaming = true }
        if let chat = r.conversationId, HubServices.shared.store.conversation(chat) != nil {
            Button("Open its chat", systemImage: "bubble.left") { router.push(.chat(chat)) }
        }
        Toggle("Use tools", systemImage: "wrench.and.screwdriver", isOn: Binding(get: { r.useTools }, set: { on in change { $0.useTools = on; if !on { $0.autoApprove = false } } }))
        if r.useTools {
            Toggle("Act without asking", systemImage: "bolt", isOn: Binding(get: { r.autoApprove ?? false }, set: { on in change { $0.autoApprove = on } }))
        }
        Button("Delete", systemImage: "trash", role: .destructive) { desk.delete(r) }
    }

    /// In its chat, where you can watch it.
    private func run(_ r: Routine) {
        Task {
            var opened = false
            let o = await RoutineRunner.run(r.id, background: false, notify: false) { chat in opened = true; router.push(.chat(chat)) }
            if let e = o.error, !opened { AskStage.shared.say(e) }
        }
    }
}

struct RoutineTime: Equatable {
    var hour: Int, minute: Int
    var text: String { Routine.clock(hour, minute) }
}

/// "Every day at 7:00 / five stories, two lines each / and always tell me / with Qwen4 35B".
/// Or "When my PC is on" in place of the time.
private struct RoutineSentence: View {
    let routine: Routine
    @Binding var moving: RoutineTime?
    let change: ((inout Routine) -> Void) -> Void
    @Environment(ProviderStore.self) private var providers
    @State private var task = ""
    @State private var picking = false
    @FocusState private var typing: Bool
    @GestureState private var held = false
    private let desk = RoutineDesk.shared

    var body: some View {
        let r = routine, isFresh = desk.fresh == r.id, isLaidOut = desk.laidOut == r.id
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            whenItRuns(r, lit: isFresh)
            if isLaidOut { RoutineTiming(routine: r, change: change).transition(.opacity.combined(with: .offset(y: -Theme.Space.s))) }
            TextField("What it does", text: $task, axis: .vertical)
                .lineLimit(1...10)
                .focused($typing)
                .submitLabel(.done)
                .padding(.vertical, Theme.Space.s)
                .frame(maxWidth: .infinity, minHeight: Part.height, alignment: .leading)
                .overlay(alignment: .bottom) { Rectangle().fill(typing ? Theme.Palette.text : Theme.Palette.textTertiary).frame(height: 1.5) }
                .background { Shine(isOn: isFresh, turn: 3) }
                .accessibilityLabel("What it does")
            Part(text: r.quiet == true ? "only when there's something new" : "and always tell me", lit: isFresh, turn: 4) { change { $0.quiet = !($0.quiet ?? false) } }
            if r.useTools, r.autoApprove == true {
                Part(text: "and act without asking", lit: false, turn: 0) { change { $0.autoApprove = false } }
            }
            HStack(spacing: Theme.Space.s) {
                Text("with")
                Part(text: ModelTitle.short(providers.label(r.model ?? providers.resolvedDefault())), lit: isFresh, turn: 5) { picking = true }
            }
        }
        .font(Theme.Typography.entry)
        .foregroundStyle(Theme.Palette.text)
        .padding(.bottom, Theme.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { task = r.prompt }
        .onChange(of: r.prompt) { _, p in if !typing { task = p } }
        .onChange(of: task) { old, new in
            // Return is done, not a new line
            if typing, new.count == old.count + 1, new.hasSuffix("\n") { task = old; typing = false }
        }
        .onChange(of: typing) { _, on in if !on { keep() } }
        .onChange(of: held) { _, h in
            desk.holds = h
            guard !h else { return }
            Task {   // the system took the finger away: the time goes back
                try? await Task.sleep(for: .milliseconds(80))
                if !held, moving != nil { withAnimation(Theme.Motion.quick) { moving = nil } }
            }
        }
        .onDisappear { keep(); desk.holds = false }
        .task(id: isFresh) {
            guard isFresh else { return }
            try? await Task.sleep(for: .seconds(2.4))
            desk.shown(r.id)
        }
        .sheet(isPresented: $picking) { ModelsSheet(selection: Binding(get: { r.model }, set: { m in change { $0.model = m } })) }
    }

    @ViewBuilder private func whenItRuns(_ r: Routine, lit: Bool) -> some View {
        if let s = r.start {
            Part(text: s.words, lit: lit, turn: 0) { layOut() }
            if r.weekdays.count < 7 { Part(text: r.daysText.prefix(1).lowercased() + String(r.daysText.dropFirst()), lit: lit, turn: 1) { layOut() } }
        } else {
            Wrap(gap: Theme.Space.s) {
                Part(text: r.daysText, lit: lit, turn: 0) { layOut() }
                Text(r.repeatHours == nil ? "at" : "from").frame(minHeight: Part.height)
                time(r, lit: lit)
                if let often = r.repeatText { Part(text: often, lit: lit, turn: 2) { layOut() } }
            }
        }
    }

    private func layOut() { withAnimation(Theme.Motion.grow) { desk.laidOut = desk.laidOut == routine.id ? nil : routine.id } }

    private func keep() {
        let t = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t != routine.prompt else { return }
        guard !t.isEmpty else { task = routine.prompt; return }
        change { r in
            if r.name == RoutineText.name(r.prompt) { r.name = RoutineText.name(t) }   // it was named after the words
            r.prompt = t
        }
    }

    /// Up is later, down is earlier, a quarter of an hour at a time. A tap lays out days and repeats too.
    private func time(_ r: Routine, lit: Bool) -> some View {
        let now = moving ?? RoutineTime(hour: r.hour, minute: r.minute)
        return PartWords(text: now.text)
            .monospacedDigit()
            .contentTransition(.numericText())
            .background { Shine(isOn: lit, turn: 1) }
            .background(Theme.Palette.selected.opacity(moving == nil ? 0 : 1), in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
            .scaleEffect(moving == nil ? 1 : 1.12)
            .highPriorityGesture(DragGesture(minimumDistance: 0).updating($held) { _, h, _ in h = true }.onChanged { g in
                let steps = Int((-g.translation.height / 9).rounded())
                guard moving != nil || steps != 0 else { return }
                let t = RoutineText.move(hour: r.hour, minute: r.minute, steps: steps)
                let next = steps == 0 ? RoutineTime(hour: r.hour, minute: r.minute) : RoutineTime(hour: t.hour, minute: t.minute)
                guard next != moving else { return }
                Feel.notch()
                withAnimation(Theme.Motion.quick) { moving = next }
            }.onEnded { g in
                if let m = moving {
                    change { $0.hour = m.hour; $0.minute = m.minute }
                    withAnimation(Theme.Motion.quick) { moving = nil }
                } else if abs(g.translation.width) < 10 { layOut() }
            })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Time").accessibilityValue(now.text)
            .accessibilityAddTraits(.isButton)
            .accessibilityAdjustableAction { way in
                let t = RoutineText.move(hour: r.hour, minute: r.minute, steps: way == .increment ? 1 : -1)
                change { $0.hour = t.hour; $0.minute = t.minute }
            }
            .accessibilityAction { layOut() }
    }
}

/// A part of the sentence that changes with a tap.
private struct Part: View {
    static let height: CGFloat = 40
    let text: String
    let lit: Bool
    let turn: Int
    let action: () -> Void

    var body: some View {
        Button { Feel.tick(); action() } label: { PartWords(text: text).contentTransition(.opacity) }
            .buttonStyle(.press)
            .background { Shine(isOn: lit, turn: turn) }
    }
}

private struct PartWords: View {
    let text: String
    var body: some View {
        Text(text)
            .fixedSize(horizontal: false, vertical: true)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.Palette.textTertiary).frame(height: 1.5).offset(y: 3) }
            .frame(minHeight: Part.height)
            .contentShape(Rectangle())
    }
}

/// What was understood lights up once, one part after another.
private struct Shine: View {
    let isOn: Bool
    let turn: Int
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var glow = 0.0

    var body: some View {
        if isOn, !still {
            RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous).fill(Theme.Palette.selected)
                .padding(.horizontal, -Theme.Space.xs)
                .opacity(glow)
                .task {
                    try? await Task.sleep(for: .milliseconds(450 + turn * 130))
                    withAnimation(.easeOut(duration: 0.3)) { glow = 1 }
                    try? await Task.sleep(for: .milliseconds(300))
                    withAnimation(.easeIn(duration: 0.6)) { glow = 0 }
                }
        }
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
            if start.automation != nil || !start.when.isSeen {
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

/// The last seven runs: filled when there was something, red when it didn't work.
private struct RunMarks: View {
    let runs: [Routine.Run]

    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<7, id: \.self) { i in
                let k = i - (7 - runs.count)
                let run = runs.indices.contains(k) ? runs[k] : nil
                let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
                Group {
                    if run == .news || run == .failed { shape.fill(run == .failed ? Theme.Palette.danger : Theme.Palette.text) }
                    else { shape.strokeBorder(Theme.Palette.hairlineStrong, lineWidth: 1.6) }
                }
                .frame(width: 12, height: 12)
                .opacity(run == nil ? 0.5 : 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(said)
    }

    private var said: String {
        let news = runs.filter { $0 == .news }.count, failed = runs.filter { $0 == .failed }.count
        return "Last \(runs.count) runs: \(news) with news" + (failed > 0 ? ", \(failed) didn't work" : "")
    }
}
