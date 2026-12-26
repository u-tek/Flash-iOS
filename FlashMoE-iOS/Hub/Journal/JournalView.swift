/*
 * JournalView.swift — the journal's own page: today's question, how often you write, the charts,
 * the entries, what it remembers and its settings. On the unfolded Duo the question and the
 * entries are down the left, beside the rest.
 */

import HubKit
import SwiftUI

struct JournalView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.isCover) private var cover
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.roomForSources) private var room
    @AppStorage(SideListButton.key) private var sideOpen = true
    @State private var store = JournalStore.shared
    @State private var topic: String?

    private var wide: Bool { sizeClass == .regular }
    /// The question and the entries are in the list beside this page.
    private var beside: Bool { wide && room && sideOpen }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                if !beside, !store.counts.wroteToday { TodayCard() }
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    JournalNumbers()
                    JournalCalendar(topic: topic)
                }
                if !store.entries.isEmpty { JournalCharts() }
                if !store.counts.topics.isEmpty { JournalTopics(topic: $topic) }
                if !store.entries.isEmpty, !beside || topic != nil { JournalEntries(topic: $topic) { router.push(.journalEntry($0)) } }
                if !store.known.isEmpty { JournalKnows() }
                JournalSettings()
            }
            .padding(.horizontal, wide ? Theme.Space.xxxl : Theme.Space.page).padding(.vertical, Theme.Space.m)
            .readableWidth()
        }
        .softTop()
        .scrollDismissesKeyboard(.interactively)
        .roomForAskBox()
        .screenBackground()
        .navigationTitle(beside ? "" : "Journal")   // the list beside it says so
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !beside {
                ToolbarItem(placement: .title) {
                    Text("Journal").font(cover ? Theme.Typography.pageTitle : Theme.Typography.body.weight(.semibold))
                        .foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
                }
                .sharedBackgroundVisibility(.hidden)
                if store.counts.wroteToday {
                    ToolbarItem(placement: .topBarTrailing) { WriteMore() }
                }
            }
        }
        .onAppear {
            store.open()
            store.count()
            JournalMind.shared.catchUp()
            JournalAskBox.fill(.journal) { router.push(.journalAsk) }
        }
    }
}

/// Another entry on a day that has one.
private struct WriteMore: View {
    @Environment(AppRouter.self) private var router
    var body: some View {
        Button { router.path = [.journal, .journalWrite(JournalStore.shared.page())] } label: { Image(systemName: "square.and.pencil") }
            .accessibilityLabel("Write")
    }
}

/// Down the left of the unfolded Duo.
struct JournalSide: View {
    @Environment(AppRouter.self) private var router
    @State private var store = JournalStore.shared
    @State private var topic: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xxxl) {
                if !store.counts.wroteToday { TodayCard() }
                if !store.entries.isEmpty { JournalEntries(topic: $topic) { router.path = [.journal, .journalEntry($0)] } }
            }
            .padding(.leading, Theme.Space.wideEdge).padding(.trailing, Theme.Space.page).padding(.vertical, Theme.Space.m)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: Theme.Space.s) {
                Text("Journal").font(Theme.Typography.title).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: Theme.Space.s)
                if store.counts.wroteToday {
                    WriteMore().font(.system(size: 19)).foregroundStyle(Theme.Palette.text)
                        .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Circle()).buttonStyle(.press)
                }
                SideListButton(glass: true).buttonStyle(.press)
            }
            .frame(minHeight: Theme.Size.iconButton)
            .padding(.leading, Theme.Space.wideEdge).padding(.trailing, Theme.Space.xl).padding(.top, Theme.Space.xl).padding(.bottom, Theme.Space.s)
            .background { Theme.Palette.background.ignoresSafeArea() }
        }
        .modifier(JournalDoor())
        .frame(width: Theme.Size.sideList)
        .overlay(alignment: .trailing) { Theme.Palette.hairline.frame(width: 1).ignoresSafeArea() }
    }
}

/// What it knows from the entries. A cross forgets it.
struct JournalKnows: View {
    @State private var store = JournalStore.shared
    @State private var all = false

    var body: some View {
        let known = store.known.sorted { $0.learned > $1.learned }
        VStack(alignment: .leading, spacing: 0) {
            Text("Remembers").font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader).padding(.bottom, Theme.Space.s)
            ForEach(all ? known[...] : known.prefix(8)) { m in
                HStack(spacing: Theme.Space.m) {
                    Text(m.text).foregroundStyle(Theme.Palette.text).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    if let d = m.dayName { Text(d).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
                    Button { withAnimation(Theme.Motion.quick) { store.forget(m.text) } } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.Palette.textSecondary)
                            .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Forget \(m.text)")
                }
                .font(Theme.Typography.body)
                .frame(minHeight: 52)
                .padding(.trailing, -Theme.Space.l)
                Hairline()
            }
            if !all, known.count > 8 { Button("Show all \(known.count)") { all = true }.buttonStyle(.wideQuiet).padding(.top, Theme.Space.l) }
        }
    }
}

private struct JournalSettings: View {
    @Environment(AppRouter.self) private var router
    @Environment(ProviderStore.self) private var providers
    @State private var store = JournalStore.shared
    @State private var mind = JournalMind.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings").font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader).padding(.bottom, Theme.Space.s)
            HStack(spacing: Theme.Space.m) {
                Text("Asks at")
                Spacer(minLength: Theme.Space.m)
                if let at = store.settings.asksAt {
                    DatePicker("Asks at", selection: Binding(get: { time(at) }, set: { store.settings.asksAt = minutes($0) }), displayedComponents: .hourAndMinute).labelsHidden()
                }
                Toggle("Asks at", isOn: Binding(get: { store.settings.asksAt != nil }, set: { on in
                    store.settings.asksAt = on ? 21 * 60 + 30 : nil
                    if on { BackgroundRun.requestNotifications() }
                })).toggleStyle(InkSwitch()).labelsHidden()
            }
            .frame(minHeight: 54)
            if store.settings.asksAt != nil { NotificationsOff() }
            Hairline()
            Toggle(JournalLock.name, isOn: Binding(get: { store.settings.locked }, set: { on in
                Task { if await JournalLock.shared.unlock(on ? "Lock your journal" : "Unlock your journal") { store.settings.locked = on } }
            })).toggleStyle(InkSwitch()).frame(minHeight: 54)
            Hairline()
            Toggle("Companions can read it", isOn: Binding(get: { store.settings.companions }, set: { store.settings.companions = $0 })).toggleStyle(InkSwitch()).frame(minHeight: 54)
            if mind.choices.isEmpty {
                Button { router.push(.setting(.models)) } label: { PageRow(title: "Model", value: "None", more: true) }.buttonStyle(.press)
            } else {
                Menu {
                    ForEach(mind.choices, id: \.self) { m in
                        Button { store.settings.model = m } label: { if m == mind.model { Label(name(m), systemImage: "checkmark") } else { Text(name(m)) } }
                    }
                } label: { PageRow(title: "Model", value: mind.model.map(name) ?? "None", more: true) }
                .buttonStyle(.press)
            }
            if !store.entries.isEmpty {
                ShareLink(item: JournalExport(), preview: SharePreview("Journal")) { PageRow(title: "Export", more: true) }.buttonStyle(.press)
            }
        }
        .font(Theme.Typography.body)
        .foregroundStyle(Theme.Palette.text)
        .task { if providers.localModels.isEmpty { await providers.refreshLocalModels() } }
    }

    private func name(_ m: ModelRef) -> String {
        if PCLink.shared.runs(m) { return PCLink.shared.pc?.name ?? "PC" }
        return m.providerId == ProviderStore.appleId ? "Apple Intelligence" : m.model
    }
    private func time(_ n: Int) -> Date { Calendar.current.date(bySettingHour: n / 60, minute: n % 60, second: 0, of: Date()) ?? Date() }
    private func minutes(_ d: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
}

// MARK: - Asking it

@MainActor
enum JournalAskBox {
    static func fill(_ page: AppPage, then: @escaping () -> Void) {
        let ask = AskStage.shared.model(for: page), mind = JournalMind.shared
        ask.configure { a in
            a.modes = [.chat]; a.mode = .chat
            a.placeholder = "Ask your journal"
            a.allowsAttachments = false
            a.onVoice = nil
            a.context = { JournalStore.shared.known.map(\.text).joined(separator: ". ") }
            a.light = { mind.isAsking ? ModelActivity.shared.light ?? .thinking : .rest }
            a.isRunning = { mind.isAsking }
            a.canSend = { !JournalLock.shared.isShut }
            a.onStop = { mind.stop() }
            a.onSend = {
                let q = ask.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !q.isEmpty else { return }
                ask.text = ""
                AskStage.shared.sent()
                AskStage.shared.takeCursorOut()
                mind.ask(q)
                then()
            }
        }
    }
}

struct JournalAskView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var mind = JournalMind.shared
    @State private var store = JournalStore.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xxxl) {
                ForEach(mind.asked) { a in answer(a) }
            }
            .padding(.horizontal, sizeClass == .regular ? Theme.Space.xxxl : Theme.Space.page).padding(.vertical, Theme.Space.m)
            .readableWidth()
        }
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .softTop()
        .scrollDismissesKeyboard(.interactively)
        .roomForAskBox()
        .screenBackground()
        .navigationTitle("Journal")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { JournalAskBox.fill(.journalAsk) {} }
    }

    @ViewBuilder private func answer(_ a: JournalMind.Asked) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            Text(a.question).font(Theme.Typography.body).foregroundStyle(Theme.Palette.onProminent)
                .padding(.horizontal, Theme.Space.xl).padding(.vertical, Theme.Space.m)
                .background(Theme.Palette.prominent, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 48)
            if a.isDone { Text(a.text).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            else { StatusLine(text: ModelActivity.shared.phase == .loading ? "Loading the model" : "Reading your journal", color: ModelActivity.shared.color) }
            if a.groups.count == 2 { Compared(asked: a) }
            else if let s = a.series { SeriesChart(series: s, days: a.span) }
            let from = a.entries.compactMap { store.entry($0) }
            if a.isDone, !from.isEmpty {
                Wrap {
                    ForEach(from) { e in
                        Button { router.push(.journalEntry(e.id)) } label: {
                            Text(e.at.journalDay).font(Theme.Typography.line).foregroundStyle(Theme.Palette.text)
                                .padding(.horizontal, Theme.Space.xl).frame(minHeight: Theme.Size.iconButton)
                                .background(Theme.Palette.surface, in: Capsule()).contentShape(Capsule())
                        }
                        .buttonStyle(.press)
                    }
                }
            }
        }
    }
}

/// Two averages side by side.
private struct Compared: View {
    let asked: JournalMind.Asked
    var body: some View {
        let top = max(0.001, asked.groups.map(\.average).max() ?? 1), high = asked.groups.indices.max { asked.groups[$0].average < asked.groups[$1].average }
        VStack(spacing: Theme.Space.m) {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(asked.groups.indices, id: \.self) { i in
                    VStack(spacing: Theme.Space.s) {
                        Text(asked.shown(asked.groups[i].average)).font(Theme.Typography.body.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.Palette.text)
                        UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                            .fill(i == high ? Theme.Palette.chart : Theme.Palette.text)
                            .frame(width: 24, height: max(3, 126 * asked.groups[i].average / top))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.Palette.hairlineStrong).frame(height: 1) }
            HStack(alignment: .top, spacing: Theme.Space.m) {
                ForEach(asked.groups.indices, id: \.self) { i in
                    VStack(spacing: Theme.Space.xxs) {
                        Text(asked.groups[i].label).foregroundStyle(Theme.Palette.text)
                        Text("\(asked.groups[i].days) days").foregroundStyle(Theme.Palette.textSecondary)
                    }
                    .font(Theme.Typography.line).monospacedDigit().multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private extension JournalMind.Asked {
    /// The days its chart goes back.
    var span: Int {
        guard let first = series?.days.first?.day else { return 30 }
        return min(90, max(7, (Calendar.current.dateComponents([.day], from: first, to: Date()).day ?? 29) + 1))
    }
    /// An average keeps its decimal here: two words for mood would often be the same one.
    func shown(_ v: Double) -> String { JournalAsk.short((v * 10).rounded() / 10) + (name == JournalSeries.mood ? " of 5" : unit.isEmpty ? "" : " \(unit)") }
}
