/*
 * OutboxView.swift — What was sent: everything that left the phone, a group for each day, the
 * newest first; and one of them, word for word. It reads HubKit's SentLog, and is the only thing
 * that does. What came from behind the journal's lock is shown once that's open.
 */

import SwiftUI
import HubKit

struct OutboxView: View {
    @Environment(AppRouter.self) private var router
    @State private var all: [SentEntry]?
    @State private var query = ""
    /// the ones with the words that are looked for
    @State private var found: Set<UUID>?
    @State private var clearing = false
    @State private var lock = JournalLock.shared
    @State private var journal = JournalStore.shared
    @FocusState private var searching: Bool

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                SearchField(text: $query, focus: $searching).padding(.bottom, Theme.Space.s)
                if found != nil, days.isEmpty {
                    Text("Nothing found").font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary)
                        .padding(.top, Theme.Space.xxl)
                }
                ForEach(days) { d in
                    Text(Self.name(d.id)).font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, Theme.Space.xxl).padding(.bottom, Theme.Space.s)
                    ForEach(d.entries) { e in
                        Hairline()
                        Button { searching = false; router.push(.sent(e)) } label: { SentRow(entry: e, isShut: e.isShut && isShut) }
                            .buttonStyle(.press)
                    }
                }
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.top, Theme.Space.s).padding(.bottom, Theme.Space.xxxl)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .softTop()
        .screenBackground()
        .navigationTitle(SettingsDesk.name("privacy.outbox"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { clearing = true } label: { Image(systemName: "trash") }.accessibilityLabel("Clear").disabled(all?.isEmpty != false)
            }
        }
        .confirmationDialog("Clear what was sent?", isPresented: $clearing, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { clear() }
        }
        .task { all = await SentLog.shared.entries() }
        .refreshable { all = await SentLog.shared.entries() }
        .task(id: Looking(words: query, isShut: isShut)) { await look() }
    }

    private struct Looking: Equatable { var words: String, isShut: Bool }
    /// Whether the journal is locked isn't known before it's read.
    private var isShut: Bool { lock.isShut || !journal.isOpen }

    private var days: [SentDay] {
        guard let all else { return [] }
        return SentDay.split(found.map { ids in all.filter { ids.contains($0.id) } } ?? all)
    }

    private func look() async {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { found = nil; return }
        try? await Task.sleep(for: .milliseconds(250))   // not for every letter
        guard !Task.isCancelled else { return }
        let ids = await SentLog.shared.search(words, all: !isShut)
        if !Task.isCancelled { found = Set(ids) }
    }

    private func clear() {
        Task {
            await SentLog.shared.clear()
            query = ""
            all = await SentLog.shared.entries()
        }
    }

    private static func name(_ day: Date) -> String {
        let c = Calendar.current
        if c.isDateInToday(day) { return "Today" }
        if c.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}

/// Where it went and when, what for, and how it began.
private struct SentRow: View {
    let entry: SentEntry
    let isShut: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            Image(systemName: isShut ? "lock" : entry.place.symbol).font(.system(size: 16)).foregroundStyle(Theme.Palette.textSecondary)
                .frame(width: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                    Text(entry.name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                    Spacer(minLength: Theme.Space.m)
                    Text(entry.date.formatted(date: .omitted, time: .shortened)).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
                }
                .lineLimit(1)
                Text(about).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
                if !isShut, !entry.line.isEmpty {
                    Text(entry.line).font(Theme.Typography.rowDetail).foregroundStyle(Theme.Palette.text).lineLimit(2).multilineTextAlignment(.leading)
                }
            }
        }
        .padding(.vertical, Theme.Space.l)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var about: String {
        [entry.place.called, entry.kind.title, isShut ? nil : entry.from].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// One of them: where it went, and every word of it.
struct SentView: View {
    let entry: SentEntry
    @Environment(AppRouter.self) private var router
    @Environment(ConversationStore.self) private var store
    @State private var parts: [Part]?
    /// what's unfolded
    @State private var open: Set<Int> = []

    private struct Part: Sendable { let kind: SentPart.Kind, pages: [String], size: Int }

    var body: some View {
        if entry.isShut { page.modifier(JournalDoor()) } else { page }
    }

    private var page: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                facts
                if let parts {
                    ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                        head(i, p)
                        if open.contains(i) { words(p) }
                    }
                }
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.top, Theme.Space.s).padding(.bottom, Theme.Space.xxxl)
            .readableWidth()
        }
        .softTop()
        .screenBackground()
        .navigationTitle(entry.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { copy() } label: { Image(systemName: "doc.on.doc") }.accessibilityLabel("Copy").disabled(parts?.isEmpty != false)
            }
        }
        .task { await read() }
    }

    @ViewBuilder private var facts: some View {
        PageRow(title: "To", value: [entry.name, entry.place.called].compactMap { $0 }.joined(separator: ", "))
        if !entry.host.isEmpty, entry.host != entry.name { PageRow(title: "Address", value: entry.host) }
        if let chat = store.conversation(entry.chat) {
            Button { router.push(chat.companionId.map { .companion($0) } ?? .chat(chat.id)) } label: { PageRow(title: "From", value: chat.shownTitle, more: true) }.buttonStyle(.press)
        } else if !entry.from.isEmpty {
            PageRow(title: "From", value: entry.from)
        }
        PageRow(title: "Kind", value: entry.kind.title)
        PageRow(title: "Sent", value: entry.date.formatted(date: .abbreviated, time: .standard))
        Hairline().padding(.bottom, Theme.Space.m)
    }

    /// Its name folds it away.
    private func head(_ i: Int, _ p: Part) -> some View {
        Button { withAnimation(Theme.Motion.quick) { if open.contains(i) { open.remove(i) } else { open.insert(i) } } } label: {
            HStack(spacing: Theme.Space.m) {
                Heading(title: p.kind.title, note: SentWords.size(p.size))
                RowArrow(down: open.contains(i))
            }
            .frame(minHeight: Theme.Size.iconButton).contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityValue(open.contains(i) ? "Open" : "Closed")
        .padding(.top, Theme.Space.s)
    }

    private func words(_ p: Part) -> some View {
        ForEach(Array(p.pages.enumerated()), id: \.offset) { _, t in
            Text(verbatim: t).font(p.kind.isCode ? Theme.Typography.code : Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func read() async {
        guard parts == nil else { return }
        let said = await SentLog.shared.words(of: entry)
        // long ones a piece at a time, so that only what's on the screen is laid out
        let all = await Task.detached(priority: .userInitiated) { said.map { Part(kind: $0.kind, pages: SentWords.pages($0.text), size: $0.text.utf8.count) } }.value
        // what the app adds to every message is folded away
        open = Set(all.indices.filter { all.count == 1 || ![.instructions, .tools, .settings].contains(all[$0].kind) })
        parts = all
    }

    private func copy() {
        UIPasteboard.general.string = (parts ?? []).map { "\($0.kind.title)\n\($0.pages.joined())" }.joined(separator: "\n\n")
        Feel.tick()
    }
}

private extension SentPart.Kind {
    var isCode: Bool {
        switch self {
        case .call, .tools, .settings, .address: true
        default: false
        }
    }
}

extension SentPlace {
    var symbol: String {
        switch self {
        case .phone: "iphone"
        case .cloud: "cloud"
        case .pc: "desktopcomputer"
        case .near: "server.rack"
        }
    }
    /// It isn't the cloud.
    var called: String? {
        switch self {
        case .phone: "This iPhone"
        case .cloud: nil
        case .pc: "Your PC"
        case .near: "Your network"
        }
    }
}

extension AppPage {
    /// What was sent, or what was hidden in it.
    var isOutbox: Bool {
        switch self {
        case .outbox, .sent, .setting(.sent), .setting(.shield): true
        default: false
        }
    }

    /// What the page something came from is called there.
    @MainActor static func called(_ p: AppPage?) -> String {
        switch p {
        case nil: "Home"
        case .chat(let id): HubServices.shared.store.conversation(id)?.title ?? "Chat"
        case .answer, .compare: "Chat"
        case .edit: "Create"
        case .site: "Site"
        case .file, .folder: "Files"
        case .recording: "Recordings"
        case .quiz: "Quiz"
        case .examRound: SettingsDesk.name("model.exam")
        case .console: "Computer"
        case .comfy: "ComfyUI"
        case .companion, .companionAbout, .companionSetup: "Companions"
        case .journalWrite, .journalCare, .journalEntry, .journalAsk, .journalMonth, .journalEarlier: "Journal"
        case .profiles, .profile: "Profiles"
        case .change: "Changes"
        case .made(let id): ProfileShelf.shared.current?.title(of: id) ?? "Profiles"
        case .setting(let s): s.name
        case .outbox, .sent, .style: "Settings"
        default: p?.place?.name ?? ""
        }
    }
}
