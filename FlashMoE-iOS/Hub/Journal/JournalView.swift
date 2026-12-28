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
                if !beside { TodayCard() }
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
        .overlay(alignment: .bottom) {
            ZStack { if let g = store.gone { Toast(word: "Deleted") { withAnimation(Theme.Motion.page) { store.bringBack() } }.id(g.id) } }
                .padding(.bottom, AskStage.shared.height + Theme.Space.m)
                .animation(Theme.Motion.pop, value: store.gone?.id)
        }
        .screenBackground()
        .navigationTitle(beside ? "" : NavItem.journal.title)   // the list beside it says so
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !beside {
                ToolbarItem(placement: .title) {
                    Text(NavItem.journal.title).font(cover ? Theme.Typography.pageTitle : Theme.Typography.body.weight(.semibold))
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
            LooseEndDesk.shared.journalOpened()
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
                TodayCard()
                if !store.entries.isEmpty { JournalEntries(topic: $topic) { router.path = [.journal, .journalEntry($0)] } }
            }
            .padding(.leading, Theme.Space.wideEdge).padding(.trailing, Theme.Space.page).padding(.vertical, Theme.Space.m)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: Theme.Space.s) {
                Text(NavItem.journal.title).font(Theme.Typography.title).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: Theme.Space.s)
                if store.counts.wroteToday {
                    WriteMore().font(.system(size: 19)).foregroundStyle(Theme.Palette.text)
                        .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Circle()).buttonStyle(.press)
                }
                SideListButton(glass: true).buttonStyle(.press)
            }
            .frame(minHeight: Theme.Size.iconButton)
            .padding(.leading, Theme.Space.wideEdge).padding(.trailing, Theme.Space.xl).padding(.top, Theme.Space.xl).padding(.bottom, Theme.Space.s)
            .background { Backdrop().ignoresSafeArea() }
        }
        .modifier(JournalDoor())
        .modifier(SidePane())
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
            if HealthDays.isThere {
                Hairline()
                Toggle(SettingsDesk.name("journal.health"), isOn: Binding(get: { store.settings.health }, set: { HealthDays.shared.turn($0) })).toggleStyle(InkSwitch()).frame(minHeight: 54)
            }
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
    /// What could be asked next.
    static func ideas(_ mind: JournalMind, most: Int = 4) -> [String] {
        let store = JournalStore.shared
        return JournalAsk.ideas(store.series, topics: store.topics, not: mind.asked.map(\.question), most: most)
    }

    static func fill(_ page: AppPage, then: @escaping () -> Void) {
        let ask = AskStage.shared.model(for: page), mind = JournalMind.shared
        ask.configure { a in
            a.modes = [.chat]; a.mode = .chat
            a.placeholder = "Ask your journal"
            a.allowsAttachments = false
            a.onVoice = nil
            a.context = { JournalStore.shared.known.map(\.text).joined(separator: ". ") }
            a.chips = { typing in
                guard typing, ask.text.isEmpty, !mind.isAsking, !JournalLock.shared.isShut else { return [] }
                return ideas(mind).map { q in AskChip(title: q) { AskStage.shared.takeCursorOut(); AskStage.shared.sent(); mind.ask(q); then() } }
            }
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
        .clearTop()
        .scrollDismissesKeyboard(.interactively)
        .roomForAskBox()
        .screenBackground()
        .navigationTitle(NavItem.journal.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { JournalAskBox.fill(.journalAsk) {} }
    }

    private func answer(_ a: JournalMind.Asked) -> some View {
        let from = a.entries.compactMap { store.entry($0) }, isLast = a.id == mind.asked.last?.id
        return VStack(alignment: .leading, spacing: Theme.Space.xl) {
            Text(a.question).font(Theme.Typography.body).foregroundStyle(Theme.Palette.onProminent)
                .padding(.horizontal, Theme.Space.xl).padding(.vertical, Theme.Space.m)
                .background(Theme.Palette.prominent, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 48)
                .modifier(Arrives(from: CGSize(width: 0, height: 90), scale: 0.94, once: a.id.uuidString))
            if a.isDone {
                Text(a.text).font(Theme.Typography.entry).foregroundStyle(Theme.Palette.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity.combined(with: .offset(y: Theme.Space.m)))
            } else {
                StatusLine(text: ModelActivity.shared.phase == .loading ? "Loading the model" : a.groups.count == 2 ? "Comparing \(a.groups[0].days + a.groups[1].days) days"
                           : store.entries.count == 1 ? "Reading 1 entry" : "Reading \(store.entries.count) entries", color: ModelActivity.shared.color)
            }
            // the days lie there from the start, then rise, then part
            if a.series != nil || !a.isPlanned { DayMarks(show: a.show, days: a.span).transition(.opacity) }
            if a.isDone, !from.isEmpty { entries(from, big: a.isFound).transition(.opacity) }
            if a.isDone, isLast {
                VStack(spacing: 0) {
                    ForEach(JournalAskBox.ideas(mind, most: 2), id: \.self) { q in
                        Hairline()
                        Button { AskStage.shared.sent(); mind.ask(q) } label: {
                            HStack(spacing: Theme.Space.m) {
                                Text(q).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "plus").font(.system(size: 16)).foregroundStyle(Theme.Palette.textTertiary)
                            }
                            .frame(minHeight: 52).contentShape(Rectangle())
                        }
                        .buttonStyle(.press)
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(Theme.Motion.page, value: a.isDone)
        .animation(Theme.Motion.page, value: a.isPlanned)
    }

    /// The entries it's from: a day each, or the first few to read when they are the answer.
    @ViewBuilder private func entries(_ from: [JournalEntry], big: Bool) -> some View {
        if big {
            VStack(spacing: Theme.Space.m) {
                ForEach(from.prefix(3)) { e in
                    Button { router.push(.journalEntry(e.id)) } label: {
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text(e.at.journalDay).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                            Text(e.text).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).lineLimit(4).multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Theme.Space.xl)
                        .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                    }
                    .buttonStyle(.press)
                }
            }
        } else {
            Wrap {
                ForEach(from) { e in
                    Button { router.push(.journalEntry(e.id)) } label: {
                        Text(e.at.journalDay).font(Theme.Typography.line).foregroundStyle(Theme.Palette.text)
                            .padding(.horizontal, Theme.Space.xl).frame(minHeight: Theme.Size.iconButton)
                            .background(Theme.Palette.surface, in: Pill()).contentShape(Pill())
                    }
                    .buttonStyle(.press)
                }
            }
        }
    }
}

private extension JournalMind.Asked {
    var show: DayMarks.Show {
        guard let s = series else { return .rest }
        return groups.count == 2 ? .apart(s, groups) : .over(s)
    }

    /// The days its chart goes back.
    var span: Int {
        guard let first = series?.days.first?.day else { return 30 }
        return min(90, max(7, (Calendar.current.dateComponents([.day], from: first, to: Date()).day ?? 29) + 1))
    }
}
