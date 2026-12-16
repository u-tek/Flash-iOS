/*
 * RoutinesView.swift — Settings → Routines: the list, templates, and the editor.
 * Styling comes from Theme / Components.
 */

import SwiftUI
import HubKit

struct RoutinesView: View {
    @State private var store = RoutineStore.shared
    @State private var editing: Routine?

    var body: some View {
        List {
            Section {
                if store.routines.isEmpty {
                    Text("A routine is a prompt that runs by itself at a set time — the AI checks in first and sends you a notification.")
                        .font(Theme.Typography.secondary).foregroundStyle(.secondary)
                }
                ForEach(store.routines) { r in
                    Button { editing = r } label: { RoutineRow(routine: r, running: store.running == r.id) }
                        .buttonStyle(.plain)
                }
                .onDelete { idx in for i in idx { store.delete(store.routines[i].id) } }
            } header: {
                Text("Your routines")
            }
            Section {
                ForEach(Routine.templates, id: \.name) { t in
                    Button {
                        var r = t
                        r.id = UUID()
                        r.created = Date()
                        editing = r
                    } label: {
                        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                            Label(t.name, systemImage: "plus.circle").font(Theme.Typography.body)
                            Text(t.prompt).font(Theme.Typography.meta).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    editing = Routine(name: "", prompt: "")
                } label: { Label("Blank routine", systemImage: "square.and.pencil") }
            } header: {
                Text("Add")
            } footer: {
                Text(Self.howItRuns)
            }
        }
        .navigationTitle("Routines")
        .sheet(item: $editing) { r in RoutineEditor(routine: r, isNew: store.routine(r.id) == nil) }
    }

    static let howItRuns = """
    iOS decides when apps may wake up, so a routine runs after its time when iOS allows it, or when you next open \
    the app (within 12 hours). To run it exactly on time: Shortcuts app → Automation → + → Time of Day → pick the \
    time → Run Immediately → New Blank Automation → add the Flash-MoE action “Run Routine” and choose the routine. \
    In the background, routines use a cloud model (or Apple Intelligence) and have about 25 seconds.
    """
}

private struct RoutineRow: View {
    let routine: Routine
    let running: Bool

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                HStack(spacing: Theme.Space.xs) {
                    Text(routine.name).font(Theme.Typography.body)
                    if !routine.enabled { TagPill(text: "Off") }
                }
                Text([routine.timeText, routine.repeatText, routine.daysText].compactMap { $0 }.joined(separator: " · ")).font(Theme.Typography.meta).foregroundStyle(.secondary)
                if let e = routine.lastError {
                    Text(e).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.danger).lineLimit(2)
                } else if let r = routine.lastResult {
                    Text(r).font(Theme.Typography.meta).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if running { ProgressView() }
        }
        .contentShape(Rectangle())
    }
}

struct RoutineEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppRouter.self) private var router
    @State private var store = RoutineStore.shared
    @State var routine: Routine
    let isNew: Bool
    @State private var picking = false
    @State private var time = Date()
    @State private var running = false
    @State private var result: RoutineRunner.Outcome?

    init(routine: Routine, isNew: Bool) {
        _routine = State(initialValue: routine)
        self.isNew = isNew
        var c = DateComponents(); c.hour = routine.hour; c.minute = routine.minute
        _time = State(initialValue: Calendar.current.date(from: c) ?? Date())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $routine.name)
                    TextField("What should it do?", text: $routine.prompt, axis: .vertical)
                        .lineLimit(4...12)
                } footer: {
                    Text("Write it like a message. Fill in any ___ blanks (your city, your topics).")
                }
                Section {
                    DatePicker(routine.repeatHours == nil ? "Time" : "Starting at", selection: $time, displayedComponents: .hourAndMinute)
                    Picker("Repeat", selection: $routine.repeatHours) {
                        Text("Once a day").tag(Int?.none)
                        ForEach([1, 2, 3, 4, 6, 12], id: \.self) { n in
                            Text(n == 1 ? "Every hour" : "Every \(n) hours").tag(Int?.some(n))
                        }
                    }
                    WeekdayPicker(days: $routine.weekdays)
                    Toggle("On", isOn: $routine.enabled)
                } header: { Text("When") } footer: {
                    if routine.repeatHours != nil {
                        Text("While the app is open it checks on time. In the background, iOS decides when the app may run, so checks can come later.")
                    }
                }
                Section {
                    Button { picking = true } label: {
                        LabeledContent("Model", value: routine.model?.model ?? "Default model")
                    }
                    Toggle("Use tools (web search, GitHub, Shortcuts…)", isOn: $routine.useTools)
                    Toggle("Only tell me when something's new", isOn: Binding(get: { routine.quiet ?? false }, set: { routine.quiet = $0 }))
                    if routine.useTools {
                        Toggle("Allow actions without asking", isOn: Binding(get: { routine.autoApprove ?? false }, set: { routine.autoApprove = $0 }))
                    }
                } header: { Text("How") } footer: {
                    if routine.autoApprove == true && routine.useTools {
                        Text("It can run commands on your computers, Shortcuts and other actions by itself. Only turn this on for prompts you trust.")
                    } else if routine.quiet == true {
                        Text("No notification when nothing changed or the condition isn't met.")
                    }
                }
                Section {
                    Button {
                        Task { await runNow() }
                    } label: {
                        HStack { Label("Run now", systemImage: "play.fill"); if running { Spacer(); ProgressView() } }
                    }
                    .disabled(running || routine.prompt.trimmingCharacters(in: .whitespaces).isEmpty)
                    if let r = result {
                        if let t = r.text { Text(t).font(Theme.Typography.secondary).textSelection(.enabled) }
                        if let e = r.error { ErrorNotice(text: e) }
                    }
                    if let cid = store.routine(routine.id)?.conversationId {
                        Button("Open its chat", systemImage: "bubble.left.and.bubble.right") {
                            router.pending = .chat(cid)
                            dismiss()
                        }
                    }
                } footer: {
                    if let last = store.routine(routine.id)?.lastRun {
                        Text("Last ran \(last.formatted(.relative(presentation: .named))).")
                    }
                }
                if !isNew {
                    Section {
                        Button("Delete routine", role: .destructive) { store.delete(routine.id); dismiss() }
                    }
                }
            }
            .navigationTitle(isNew ? "New routine" : routine.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(); dismiss() }.disabled(!valid)
                }
            }
            .sheet(isPresented: $picking) { ModelPickerView(selection: $routine.model) }
        }
    }

    private var valid: Bool {
        !routine.name.trimmingCharacters(in: .whitespaces).isEmpty
            && !routine.prompt.trimmingCharacters(in: .whitespaces).isEmpty && !routine.weekdays.isEmpty
    }

    private func save() {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        routine.hour = c.hour ?? 8
        routine.minute = c.minute ?? 0
        routine.name = routine.name.trimmingCharacters(in: .whitespaces)
        // keep what a run stored meanwhile
        if let old = store.routine(routine.id) {
            routine.conversationId = old.conversationId
            routine.lastRun = old.lastRun
            routine.lastResult = old.lastResult
            routine.lastError = old.lastError
        }
        store.save(routine)
        BackgroundRun.requestNotifications()
    }

    private func runNow() async {
        guard valid else { return }
        save()
        running = true
        result = await RoutineRunner.run(routine.id, background: false, notify: false)
        running = false
    }
}

private struct WeekdayPicker: View {
    @Binding var days: Set<Int>

    var body: some View {
        let symbols = Calendar.current.veryShortWeekdaySymbols
        let first = Calendar.current.firstWeekday
        HStack(spacing: Theme.Space.xs) {
            ForEach(0..<7, id: \.self) { k in
                let day = (first - 1 + k) % 7 + 1
                Button {
                    if days.contains(day) { days.remove(day) } else { days.insert(day) }
                } label: {
                    Text(symbols[day - 1])
                        .font(Theme.Typography.chip)
                        .frame(maxWidth: .infinity, minHeight: Theme.Size.iconButton)
                        .background(days.contains(day) ? Theme.Palette.selected : Theme.Palette.surface, in: Circle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
