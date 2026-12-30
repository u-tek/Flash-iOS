/*
 * ChatRows.swift — your chats, in the menu (Panel.swift) and down the left of the unfolded Duo
 * (SideChats in Navigation.swift): the projects, what's going on now, then the newest first, and
 * what's been put away folded up. A row answers questions and shows how far its work is. A search
 * looks through chats, places and settings, and with Hub/Find through files, recordings, pictures
 * and the journal, by words and by meaning.
 * What the list shows and does is in InboxState; what a chat is up to is in ChatsNow.
 */

import SwiftUI
import HubKit

// MARK: - the list

struct ChatRows<Top: View>: View {
    @Bindable var list: InboxState
    /// from the edges to the text
    let leading: CGFloat
    let trailing: CGFloat
    /// the chat that's open beside the list
    var current: UUID?
    let open: (UUID) -> Void
    /// scrolls with the rows, over them
    @ViewBuilder let top: Top
    @Environment(ConversationStore.self) private var store
    @Environment(ProjectStore.self) private var projects
    @Environment(ChatRunner.self) private var runner
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @State private var adding: AddKind?
    /// the search whose chats are all shown
    @State private var allChats = ""

    var body: some View {
        let now = ChatsNow(runner), groups = list.groups(now), searches = !list.words.isEmpty
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                top
                if searches { found(groups, now) } else { all(groups, now) }
            }
            .padding(.top, Theme.Space.xs).padding(.bottom, Theme.Space.xxxl + Theme.Space.xxl)
            // a chat moving between groups; not while the words of a search change it
            .animation(searches ? nil : Theme.Motion.page, value: order(groups))
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .softTop()
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            list.refresh()
            await list.keepTime(now)
        }
        .task(id: scenePhase) { if scenePhase == .active { await ChatsNow.checkJobs() } }
    }

    /// Which chats, in their order: what the list animates to when it changes.
    private func order(_ groups: [InboxGroup]) -> [UUID] { groups.flatMap(\.entries).map(\.id) }

    // MARK: everything

    @ViewBuilder private func all(_ groups: [InboxGroup], _ now: ChatsNow) -> some View {
        ComingRow().padding(.leading, leading).padding(.trailing, trailing)
        let has = !projects.projects.isEmpty
        if has { projectRows(now) }
        if has || Top.self != EmptyView.self { heading("Chats") }
        ForEach(groups.flatMap(\.entries)) { row($0, now) }
        if groups.isEmpty, !has {
            Button("Import chats") { adding = .chats }.buttonStyle(.pillQuiet)
                .padding(.leading, leading).padding(.vertical, Theme.Space.l)
                .adds($adding)
        }
        let later = list.away(.snoozed, now), archive = list.away(.done, now)
        if !later.isEmpty || !archive.isEmpty {
            Color.clear.frame(height: Theme.Space.xl)
            fold("Later", "clock", .later, later, now)
            fold("Archive", "archivebox", .archive, archive, now)
        }
    }

    @ViewBuilder private func fold(_ title: String, _ symbol: String, _ which: InboxState.Fold, _ entries: [InboxEntry], _ now: ChatsNow) -> some View {
        if !entries.isEmpty {
            let isOpen = list.open.contains(which)
            FoldRow(title: title, symbol: symbol, count: entries.count, isOpen: isOpen) { list.open.formSymmetricDifference([which]) }
                .padding(.leading, leading).padding(.trailing, trailing)
            if isOpen { ForEach(entries) { row($0, now) } }
        }
    }

    @ViewBuilder private func projectRows(_ now: ChatsNow) -> some View {
        heading("Projects") {
            Button { list.naming = .init() } label: {
                Image(systemName: "plus").font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.Palette.textSecondary)
                    .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Circle())
            }
            .buttonStyle(.press)
            .padding(.vertical, -Theme.Space.m).padding(.trailing, -Theme.Space.m)
            .accessibilityLabel("New project")
        }
        ForEach(projects.projects) { p in
            let chats = list.chats(in: p.id, now), isOpen = list.open.contains(.project(p.id))
            FoldRow(title: p.name, symbol: p.symbol, count: chats.count, isOpen: isOpen) { list.open.formSymmetricDifference([.project(p.id)]) }
                .padding(.leading, leading).padding(.trailing, trailing)
            if isOpen {
                HStack(spacing: Theme.Space.s + 2) {
                    Button("New chat") { open(list.newChat(in: p.id)) }.buttonStyle(.pillMain)
                    Button("Instructions and files") { list.editingProject = p.id }.buttonStyle(.pillQuiet)
                }
                .padding(.leading, leading + Theme.Size.tile + Theme.Space.m + 3).padding(.trailing, trailing)
                .padding(.bottom, Theme.Space.s)
                .transition(.opacity)
                ForEach(chats) { row($0, now) }
            }
        }
    }

    private func heading(_ name: String) -> some View { heading(name) { EmptyView() } }

    private func heading<More: View>(_ name: String, @ViewBuilder more: () -> More) -> some View {
        HStack {
            Text(name).font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            more()
        }
        .padding(.leading, leading).padding(.trailing, trailing)
        .padding(.top, Theme.Space.xl + Theme.Space.xs).padding(.bottom, Theme.Space.s + 2)
    }

    private func row(_ e: InboxEntry, _ now: ChatsNow) -> some View {
        Group {
            if let c = store.conversation(e.id) {
                ChatRow(chat: c, entry: e, now: now, list: list, leading: leading, trailing: trailing, isCurrent: current == e.id) {
                    list.opening(e.id)
                    list.goes(to: e.id)
                    if c.isPictureStudio { store.seen(e.id); WidgetShelf.shared.side = .pictures; router.open(.create) } else { open(e.id) }
                }
            }
        }
        .transition(.opacity)
    }

    // MARK: a search

    @ViewBuilder private func found(_ groups: [InboxGroup], _ now: ChatsNow) -> some View {
        let q = list.words
        let places = NavItem.all.filter { $0.title.localizedStandardContains(q) }
        let settings = SettingsIndex.find(q, in: SettingsDesk.shared.entries, limit: 5)
        let chats = groups.flatMap(\.entries)
        if !chats.isEmpty {
            heading("Chats")
            ForEach(allChats == q ? chats : Array(chats.prefix(8))) { row($0, now) }
            if chats.count > 8, allChats != q {
                Button("Show all \(chats.count)") { allChats = q }.buttonStyle(.wideQuiet)
                    .padding(.leading, leading).padding(.trailing, trailing).padding(.top, Theme.Space.s)
            }
        }
        if !places.isEmpty {
            heading("Go to")
            ForEach(places) { p in result(p.title, nil, p.symbol) { router.open(p.page) } }
        }
        if !settings.isEmpty {
            heading("Settings")
            ForEach(settings) { e in result(e.name, e.page.name, e.page.symbol) { SettingsDesk.shared.show(e) } }
        }
        FoundRows(words: q, leading: leading, trailing: trailing)
        if chats.isEmpty, places.isEmpty, settings.isEmpty, list.isDone, !FindDesk.shared.shows(q) {
            Text("Nothing found").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                .frame(maxWidth: .infinity).padding(.top, 60).padding(.horizontal, leading)
        }
    }

    private func result(_ title: String, _ detail: String?, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.m + 3) {
                ListTile(symbol: symbol)
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Found.marked(title, list.words).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                    if let detail { Text(detail).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.vertical, Theme.Space.m)
            .padding(.leading, leading).padding(.trailing, trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
    }
}

/// The words that were searched for, marked where they stand: all of them together, or each.
enum Found {
    static func marked(_ text: String, _ words: String) -> Text {
        let ranges = words.isEmpty ? [] : Finding.marks(in: text, words)
        guard !ranges.isEmpty else { return Text(text) }
        var a = AttributedString(text)
        for r in ranges {
            guard let lo = AttributedString.Index(r.lowerBound, within: a), let hi = AttributedString.Index(r.upperBound, within: a) else { continue }
            a[lo..<hi].backgroundColor = Theme.Palette.selectedBorder.opacity(0.35)
            a[lo..<hi].foregroundColor = Theme.Palette.text
        }
        return Text(a)
    }
}

// MARK: - a row

/// A chat: its picture, or a tile for what it's about, with a ring while it works and a dot when
/// there's something new; its title, when, and a line of it. The picture opens large. A question
/// it's waiting on is answered right here. Holding it brings what the chat's own menu has.
private struct ChatRow: View {
    let chat: Conversation
    let entry: InboxEntry
    let now: ChatsNow
    let list: InboxState
    let leading: CGFloat
    let trailing: CGFloat
    let isCurrent: Bool
    let open: () -> Void
    @Environment(ConversationStore.self) private var store
    @Environment(ProjectStore.self) private var projects
    @Environment(ProviderStore.self) private var providers
    @Environment(ChatRunner.self) private var runner

    private var strong: Bool { entry.standing == .new || entry.standing.needsYou }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: open) {
                label
                    .padding(.leading, leading).padding(.trailing, trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityElement(children: .combine)
            .accessibilityValue(spoken)
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            .overlay(alignment: .leading) { if hasPicture { toPicture } }
            if entry.standing == .asking { answers } else if entry.standing == .stopped, let fix = Fixes.fix(for: chat) { fixes(fix) }
        }
        .contextMenu { menu }
        .background { if isCurrent { currentFill } }
        .background { if chat.sealed { SealedMark() } }
    }

    // MARK: words

    /// Read once a second while it's at work, to follow what it's doing.
    @ViewBuilder private var label: some View {
        if entry.standing == .working { TimelineView(.periodic(from: .now, by: 1)) { words($0.date) } } else { words(Date()) }
    }

    private func words(_ at: Date) -> some View {
        HStack(spacing: Theme.Space.m + 3) {
            tile
                .overlay { if entry.standing == .working { StateRing(progress: now.progress(chat), round: true) } }
                .overlay(alignment: .topTrailing) {
                    if strong, let c = entry.standing.dot {
                        Circle().fill(c).frame(width: 12, height: 12)
                            .overlay { Circle().stroke(Theme.Palette.background, lineWidth: 3) }
                    }
                }
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                    Found.marked(chat.shownTitle, list.words)
                        .font(Theme.Typography.rowTitle.weight(strong ? .semibold : .medium))
                        .foregroundStyle(Theme.Palette.text)
                    Spacer(minLength: 0)
                    if entry.pinned { Image(systemName: "pin").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary) }
                    Text(note(at)).font(Theme.Typography.meta).monospacedDigit().foregroundStyle(Theme.Palette.textTertiary).fixedSize()
                }
                line(at)
                    .font(Theme.Typography.line)
                    .foregroundStyle(strong ? Theme.Palette.text : Theme.Palette.textSecondary)
            }
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: Theme.Size.tile, alignment: .leading)
        .padding(.vertical, Theme.Space.m)
    }

    private var hasPicture: Bool { ExpertShelf.shared.chats[chat.id] != nil }

    @ViewBuilder private var tile: some View {
        if let image = ExpertShelf.shared.image(chat.id) { ChatPictureTile(image: image) }
        else { ListTile(symbol: chat.isPictureStudio ? "photo" : Inbox.symbol(for: chat.title), strong: strong, round: true).equatable() }
    }

    /// Lies over the picture; the rest of the row opens the chat.
    private var toPicture: some View {
        Button(action: showPicture) {
            Color.clear.frame(width: Theme.Size.tile, height: Theme.Size.tile).contentShape(Circle())
        }
        .buttonStyle(.press)
        .padding(.leading, leading)
        .accessibilityHidden(true)
    }

    private func showPicture() { ExpertShelf.shared.open(chat.id) }

    @ViewBuilder private func line(_ at: Date) -> some View {
        if let part = list.part(chat.id), !part.isEmpty { Found.marked(part, list.words) }
        else if let said = now.said(chat) { Text(Inbox.plain(said)).truncationMode(.head) }
        else if let l = now.line(chat, at: at) { Text(l).monospacedDigit() }
        else { PlainLine(markdown: chat.lastWords).equatable() }
    }

    private func note(_ at: Date) -> String {
        switch Inbox.box(entry, now: at) {
        case .snoozed: if let d = entry.snoozedUntil { return Inbox.words(for: d) }
        case .done: if let d = entry.doneAt { return Inbox.when(d) }
        case .chats: if let n = now.note(chat, at: at) { return n }
        }
        return Inbox.when(entry.updated)
    }

    private var spoken: String {
        var s = [chat.updatedAt.formatted(.relative(presentation: .named))]
        if let d = entry.standing.spoken { s.insert(d, at: 0) }
        if entry.pinned { s.append("Pinned") }
        s.append(providers.label(chat.model))
        return s.joined(separator: ", ")
    }

    // MARK: answering

    /// What it wants to do, all of it, and yes or no. When that's too long to read here, the
    /// chat shows it.
    private var answers: some View {
        let what = runner.approvalRequest.flatMap { Inbox.details($0.argumentsJSON) }
        let fits = (what?.count ?? 0) <= 180
        return VStack(alignment: .leading, spacing: Theme.Space.m) {
            if let what, fits {
                Text(what).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Theme.Space.s + 2) {
                if fits { Button(now.yes(chat)) { answer(true) }.buttonStyle(.pillMain) }
                else { Button("Look") { open() }.buttonStyle(.pillMain) }
                Button("Not now") { answer(false) }.buttonStyle(.pillQuiet)
            }
        }
        .padding(.leading, leading + Theme.Size.tile + Theme.Space.m + 3).padding(.trailing, trailing)
        .padding(.bottom, Theme.Space.m)
        .transition(.opacity)
    }

    private func fixes(_ f: Fix) -> some View {
        Button(f.word) { Feel.send(); f.run() }.buttonStyle(.pillMain)
            .padding(.leading, leading + Theme.Size.tile + Theme.Space.m + 3).padding(.trailing, trailing)
            .padding(.bottom, Theme.Space.m)
            .transition(.opacity)
    }

    private func answer(_ ok: Bool) {
        guard runner.activeConversation == chat.id, runner.approvalRequest != nil else { return }
        Feel.send()
        runner.answerApproval(ok)
    }

    private var currentFill: some View {
        // the same space round the tile on every side, and corners that follow its own
        let gap: CGFloat = 8
        return RoundedRectangle(cornerRadius: Theme.Size.tile / 2 + gap, style: .continuous).fill(Theme.Palette.selected)
            .padding(.vertical, Theme.Space.m - gap).padding(.leading, leading - gap).padding(.trailing, trailing - gap)
    }

    @ViewBuilder private var menu: some View {
        Button(chat.pinned ? "Unpin" : "Pin", systemImage: chat.pinned ? "pin.slash" : "pin") { list.perform(chat.pinned ? .unpin : .pin, on: chat.id) }
        Button("Rename", systemImage: "pencil") { list.renaming = chat }
        if hasPicture { Button("Chat picture", systemImage: "circle.circle") { showPicture() } }
        Menu("Move to project", systemImage: "folder") {
            ForEach(projects.projects) { p in
                Button(p.name) { store.update(chat.id, touch: false) { $0.projectId = p.id } }.disabled(chat.projectId == p.id)
            }
            if chat.projectId != nil { Button("No project") { store.update(chat.id, touch: false) { $0.projectId = nil } } }
            Button("New project", systemImage: "plus") { list.naming = .init(chat: chat.id) }
        }
        Menu("Remind me later", systemImage: "clock") {
            ForEach(Inbox.snoozeChoices()) { c in Button("\(c.name), \(c.detail)") { list.putOff(chat.id, until: c.date) } }
            Button("Pick a time") { list.picking = chat.id }
        }
        if Inbox.box(entry) == .chats { Button("Archive", systemImage: "archivebox") { list.perform(.archive, on: chat.id) } }
        else { Button("Put back", systemImage: "tray.and.arrow.up") { list.perform(.putBack, on: chat.id) } }
        Button("Delete", systemImage: "trash", role: .destructive) { list.perform(.delete, on: chat.id) }
    }
}

/// A line of markdown as plain text; worked out again only when the text is another one.
private struct PlainLine: View, Equatable {
    let markdown: String
    var body: some View { Text(Inbox.plain(markdown)) }
}

extension ChatStanding {
    var dot: Color? {
        switch self {
        case .asking, .stopped: Theme.Palette.needsYou
        case .working: Theme.Palette.working
        case .new: Theme.Palette.newReply
        case .quiet: nil
        }
    }
    var spoken: String? {
        switch self {
        case .asking, .stopped: "Needs you"
        case .working: "Working"
        case .new: "New"
        case .quiet: nil
        }
    }
}

// MARK: - undoing

/// What was just done with a chat, and Undo.
struct UndoToast: View {
    let list: InboxState

    var body: some View {
        ZStack {
            if let u = list.undo {
                Toast(word: u.word) { list.undoLast() }.id(u.id)
            }
        }
        .animation(Theme.Motion.pop, value: list.undo?.id)
    }
}

/// What was just done, and Undo.
struct Toast: View {
    let word: String
    var button = "Undo"
    let run: () -> Void

    var body: some View {
        HStack(spacing: Theme.Space.l) {
            Text(word).fontWeight(.medium).lineLimit(1)
            Button(action: run) {
                Text(button).fontWeight(.bold).frame(minHeight: Theme.Size.iconButton).contentShape(Rectangle())
            }
            .buttonStyle(.press)
        }
        .font(Theme.Typography.line)
        .foregroundStyle(Theme.Palette.onProminent)
        .padding(.horizontal, Theme.Space.xl + 2)
        .background(Theme.Palette.prominent, in: Pill())
        .fixedSize()
        .transition(.opacity.combined(with: .scale(scale: 0.86, anchor: .bottom)).combined(with: .offset(y: Theme.Space.l)))
    }
}

// MARK: - the sheets and questions

/// When it should be back, picked by hand.
private struct PickTime: View {
    let onPick: (Date) -> Void
    @State private var date = Inbox.firstPick()
    @State private var height: CGFloat = 300

    var body: some View {
        VStack(spacing: Theme.Space.m) {
            DatePicker("Back", selection: $date, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)
            Button("Back \(Inbox.words(for: date))") { onPick(date) }.buttonStyle(.wideMain)
        }
        .padding(Theme.Space.xl)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .ignoresSafeArea(.container, edges: .horizontal)   // the cover's clock column is above the sheet
        .presentationDetents([.height(height)])
        .presentationSizing(.fitted)
    }
}

/// What opens over the list: a project's page, a name for a project or a chat, and a time to
/// be back.
struct InboxDialogs: ViewModifier {
    @Bindable var list: InboxState
    @Environment(ConversationStore.self) private var store
    @Environment(ProjectStore.self) private var projects
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { list.editingProject.map(IdentifiedUUID.init) }, set: { list.editingProject = $0?.id })) { item in
                ProjectEditorView(projectId: item.id) { list.open.remove(.project(item.id)) }
            }
            .sheet(item: Binding(get: { list.picking.map(IdentifiedUUID.init) }, set: { if $0 == nil { list.picking = nil } })) { item in
                PickTime { list.putOff(item.id, until: $0) }
            }
            .alert("New project", isPresented: Binding(get: { list.naming != nil }, set: { if !$0 { list.naming = nil } }), presenting: list.naming) { made in
                TextField("Name", text: $name)
                Button("Create") { create(made) }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Rename chat", isPresented: Binding(get: { list.renaming != nil }, set: { if !$0 { list.renaming = nil } }), presenting: list.renaming) { c in
                TextField("Title", text: $name)
                Button("Save") {
                    if !name.trimmingCharacters(in: .whitespaces).isEmpty { store.update(c.id, touch: false) { $0.title = name } }
                }
                Button("Cancel", role: .cancel) {}
            }
            .onChange(of: list.naming) { if list.naming != nil { name = "" } }
            .onChange(of: list.renaming?.id) { if let c = list.renaming { name = c.title } }
    }

    /// A chat it was made for goes into it; otherwise its instructions and files come next.
    private func create(_ made: InboxState.Naming) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        let p = projects.create(name: n)
        list.open.insert(.project(p.id))
        if let chat = made.chat { store.update(chat, touch: false) { $0.projectId = p.id } }
        // open the editor once the alert has gone
        else { Task { try? await Task.sleep(for: .milliseconds(450)); list.editingProject = p.id } }
    }
}
