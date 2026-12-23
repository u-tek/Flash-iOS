/*
 * ChatRows.swift — the pieces of Chats, shared by its page (HubRootView.swift) and the list
 * beside a chat on the unfolded Duo (SideChats in Navigation.swift): the grouped rows with
 * their swipes, the title that opens the three lists, the search bar, the snooze choices.
 * What they show and do is in InboxState; what a chat is up to is in ChatsNow.
 */

import SwiftUI
import UIKit
import HubKit

// MARK: - the list

struct ChatRows: View {
    @Bindable var list: InboxState
    /// from the edges to the text
    var leading = Theme.Space.page
    var trailing = Theme.Space.page
    /// the rows a chat opens out of
    var zoom: Namespace.ID?
    /// the chat that's open beside the list
    var current: UUID?
    let open: (UUID) -> Void
    @Environment(ConversationStore.self) private var store
    @Environment(ProjectStore.self) private var projects
    @Environment(ChatRunner.self) private var runner
    @Environment(\.scenePhase) private var scenePhase

    private var showsProjects: Bool { list.box == .chats && list.project == nil && list.search.isEmpty && !projects.projects.isEmpty }

    var body: some View {
        let now = ChatsNow(runner), groups = list.groups(now)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let p = projects.project(list.project), list.search.isEmpty {
                    ProjectHeader(project: p) { list.editingProject = p.id }
                        .padding(.leading, leading).padding(.trailing, trailing).padding(.bottom, Theme.Space.m)
                }
                if showsProjects, groups.first?.heading != .now { projectRows }
                ForEach(groups) { g in
                    if let name = g.heading.name { heading(name) }
                    ForEach(g.entries) { e in row(e, in: g, now) }
                    Color.clear.frame(height: Theme.Space.xxl)
                    if showsProjects, g.heading == .now { projectRows }
                }
            }
            .padding(.top, Theme.Space.s).padding(.bottom, Theme.Space.xxxl)
            // a chat moving between groups; not while the words of a search change it
            .animation(list.search.isEmpty ? Theme.Motion.page : nil, value: order(groups))
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .softTop()
        .onScrollPhaseChange { _, phase in if phase == .interacting { list.openRow = nil } }
        .overlay {
            if groups.isEmpty, !showsProjects {
                Text(nothing).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Theme.Space.page)
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            list.refresh()
            await list.keepTime(now)
        }
        .task(id: scenePhase) { if scenePhase == .active, !UIDemo.isOn { await ChatsNow.checkJobs() } }
        .task { await list.demo() }
    }

    /// Which chats, in which groups: what the list animates to when it changes.
    private func order(_ groups: [InboxGroup]) -> [UUID?] { groups.flatMap { g -> [UUID?] in [nil] + g.entries.map { $0.id } } }

    private var nothing: String {
        if !list.search.isEmpty { return "No chats with “\(list.search)”" }
        if list.box == .chats, list.project != nil || !store.conversations.contains(where: { !$0.isBlank }) { return "No chats yet" }
        return list.box.nothing
    }

    private func heading(_ name: String) -> some View {
        Text(name).font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text)
            .padding(.leading, leading).padding(.bottom, Theme.Space.s)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ e: InboxEntry, in g: InboxGroup, _ now: ChatsNow) -> some View {
        let i = g.entries.firstIndex { $0.id == e.id } ?? 0
        let isCurrent = current == e.id
        return Group {
            if let c = store.conversation(e.id) {
                ChatRow(chat: c, entry: e, now: now, list: list, leading: leading, trailing: trailing, isCurrent: isCurrent,
                        ruled: !isCurrent && (i == 0 || g.entries[i - 1].id != current)) {
                    list.opening(e.id)
                    if !isCurrent { open(e.id) }
                }
                .modifier(OpensOut(id: e.id, space: zoom))
            }
        }
        .transition(.opacity)
    }

    @ViewBuilder private var projectRows: some View {
        heading("Projects")
        ForEach(projects.projects) { p in
            Button { list.project = p.id } label: {
                HStack(spacing: Theme.Space.m) {
                    Image(systemName: p.symbol).frame(width: 24)
                    Text(p.name).font(Theme.Typography.rowTitle).lineLimit(1)
                    Spacer(minLength: 0)
                    let n = store.conversations.filter { $0.projectId == p.id && !$0.messages.isEmpty && !$0.isAway }.count
                    if n > 0 { Text("\(n)").font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary) }
                    Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Palette.textTertiary)
                }
                .foregroundStyle(Theme.Palette.text)
                .padding(.vertical, Theme.Space.l)
                .overlay(alignment: .top) { Hairline() }
                .padding(.leading, leading).padding(.trailing, trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
        }
        Color.clear.frame(height: Theme.Space.xxl)
    }
}

/// The row a chat grows out of, on the pages that open it over the list.
private struct OpensOut: ViewModifier {
    let id: UUID
    let space: Namespace.ID?
    func body(content: Content) -> some View {
        if let space { content.matchedTransitionSource(id: id, in: space) } else { content }
    }
}

// MARK: - a row

/// A chat: a dot when something's going on, its title, when (or how many wait, how long),
/// and a line of it. Swipe left for Snooze and Done, right for Pin; hold for the rest.
private struct ChatRow: View {
    let chat: Conversation
    let entry: InboxEntry
    let now: ChatsNow
    let list: InboxState
    let leading: CGFloat
    let trailing: CGFloat
    let isCurrent: Bool
    /// a line over it
    let ruled: Bool
    let open: () -> Void
    @Environment(ConversationStore.self) private var store
    @Environment(ProjectStore.self) private var projects
    @Environment(ProviderStore.self) private var providers
    @State private var dx: CGFloat = 0
    @State private var from: CGFloat = 0
    @State private var dragging = false
    @State private var dragEnded = Date.distantPast
    /// how wide the buttons on each side are
    @State private var left: CGFloat = 74
    @State private var right: CGFloat = 178

    var body: some View {
        Button(action: tap) {
            label
                .overlay(alignment: .top) { if ruled { Hairline() } }
                .padding(.leading, leading).padding(.trailing, trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { menu }
        .accessibilityElement(children: .combine)
        .accessibilityValue(spoken)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityActions { spokenActs }
        .offset(x: dx)
        .overlay { behind }
        .background { if isCurrent { currentFill } }
        .gesture(RowPan(movesRight: dx < 0 || list.pinAct(entry) != nil, moved: moved, ended: ended))
        .onChange(of: list.openRow, initial: true) { _, o in follow(o) }
    }

    // MARK: words

    /// Read once a second while it's at work, to follow what it's doing.
    @ViewBuilder private var label: some View {
        if entry.standing == .working, !UIDemo.isOn { TimelineView(.periodic(from: .now, by: 1)) { words($0.date) } } else { words(Date()) }
    }

    private func words(_ at: Date) -> some View {
        let strong = entry.standing == .new || entry.standing.needsYou
        return VStack(alignment: .leading, spacing: Theme.Space.xs - 1) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m + 2) {
                Text(chat.title).font(strong ? Theme.Typography.rowTitle.weight(.semibold) : Theme.Typography.rowTitle)
                    .foregroundStyle(Theme.Palette.text)
                    .overlay(alignment: .leading) { if let c = entry.standing.dot { GlowDot(color: c).offset(x: -Theme.Space.dot) } }
                Spacer(minLength: 0)
                Text(note(at)).font(Theme.Typography.meta).monospacedDigit().foregroundStyle(Theme.Palette.textTertiary).fixedSize()
            }
            Group {
                if let l = now.line(chat, at: at) { Text(l).monospacedDigit() }
                else { PlainLine(markdown: chat.messages.last { !$0.text.isEmpty }?.text ?? "").equatable() }
            }
            .font(Theme.Typography.line)
            .foregroundStyle(strong ? Theme.Palette.text : Theme.Palette.textSecondary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Theme.Space.l)
    }

    private func note(_ at: Date) -> String {
        switch Inbox.box(entry, now: at) {
        case .snoozed: if let d = entry.snoozedUntil { return Inbox.words(for: d) }
        case .done: if let d = entry.doneAt { return NavMenuPanel.when(d) }
        case .chats: if let n = now.note(chat, at: at) { return n }
        }
        return NavMenuPanel.when(entry.updated)
    }

    private var spoken: String {
        var s = [chat.updatedAt.formatted(.relative(presentation: .named))]
        if let d = entry.standing.spoken { s.insert(d, at: 0) }
        if entry.pinned { s.append("Pinned") }
        s.append(providers.label(chat.model))
        return s.joined(separator: ", ")
    }

    // MARK: what's behind it

    @ViewBuilder private var behind: some View {
        if dx < 0 {
            let acts = list.acts(entry)
            HStack(spacing: Theme.Space.s + 2) {
                if let q = acts.quiet { Button(q.name) { act(q) }.buttonStyle(.pillQuiet) }
                Button(acts.main.name) { act(acts.main) }.buttonStyle(.pillMain)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                right = width + Theme.Space.m
                if !dragging, dx < 0 { dx = -right }
            }
            .opacity(shown(-dx, of: right))
            .padding(.trailing, trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .allowsHitTesting(!dragging)
        } else if dx > 0, let pin = list.pinAct(entry) {
            Button(pin.name) { act(pin) }.buttonStyle(.pillQuiet)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                    left = width + Theme.Space.m
                    if !dragging, dx > 0 { dx = left }
                }
                .opacity(shown(dx, of: left))
                .padding(.leading, leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .allowsHitTesting(!dragging)
        }
    }
    /// The buttons come up as the row makes way for them.
    private func shown(_ way: CGFloat, of width: CGFloat) -> Double { min(1, max(0, (way - width * 0.35) / (width * 0.5))) }

    private var currentFill: some View {
        RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Theme.Palette.selected)
            .padding(.leading, leading - Theme.Space.xxl).padding(.trailing, Theme.Space.s + 2)
            .padding(.vertical, Theme.Space.xxs + 1)
    }

    @ViewBuilder private var menu: some View {
        Button("Rename", systemImage: "pencil") { list.renaming = chat }
        if !projects.projects.isEmpty {
            Menu("Move to project", systemImage: "folder") {
                ForEach(projects.projects) { p in
                    Button(p.name) { store.update(chat.id, touch: false) { $0.projectId = p.id } }.disabled(chat.projectId == p.id)
                }
                if chat.projectId != nil {
                    Button("No project") { store.update(chat.id, touch: false) { $0.projectId = nil } }
                }
            }
        }
        Button(chat.pinned ? "Unpin" : "Pin", systemImage: chat.pinned ? "pin.slash" : "pin") { act(chat.pinned ? .unpin : .pin) }
        Button("Delete", systemImage: "trash", role: .destructive) { act(.delete) }
    }

    /// The swipes, for VoiceOver.
    @ViewBuilder private var spokenActs: some View {
        let acts = list.acts(entry)
        Button(acts.main.name) { act(acts.main) }
        if let q = acts.quiet { Button(q.name) { act(q) } }
        if let p = list.pinAct(entry) { Button(p.name) { act(p) } }
    }

    // MARK: swiping

    private func tap() {
        guard Date().timeIntervalSince(dragEnded) > 0.25 else { return }
        if list.openRow != nil { list.openRow = nil } else { open() }
    }

    private func act(_ a: InboxAct) {
        settle(0)
        list.perform(a, on: chat.id)
    }

    private func settle(_ x: CGFloat) { withAnimation(Theme.Motion.pane) { dx = x } }

    /// Another row was swiped, or the list scrolled: this one closes.
    private func follow(_ o: InboxState.OpenRow?) {
        guard !dragging else { return }
        let x: CGFloat = o?.id != chat.id ? 0 : o?.side == .trailing ? -right : left
        if x != dx { settle(x) }
    }

    private func moved(_ x: CGFloat) {
        if !dragging {
            dragging = true
            from = dx
            if list.openRow?.id != chat.id { list.openRow = nil }
        }
        let to = from + x
        dx = list.pinAct(entry) == nil ? min(0, to) : to
    }

    private func ended(_ speed: CGFloat) {
        dragging = false
        dragEnded = Date()
        // a full swipe does it; a shorter one, or a flick, leaves the buttons showing
        if dx < -right * 1.55 { Feel.send(); act(list.acts(entry).main) }
        else if dx > left * 2.2, let pin = list.pinAct(entry) { Feel.send(); act(pin) }
        else if dx < 0, speed < 500, dx < -right * 0.4 || speed < -500 { rest(.trailing) }
        else if dx > 0, speed > -500, dx > left * 0.4 || speed > 500 { rest(.leading) }
        else { settle(0); if list.openRow?.id == chat.id { list.openRow = nil } }
    }

    private func rest(_ side: HorizontalEdge) {
        settle(side == .trailing ? -right : left)
        list.openRow = .init(id: chat.id, side: side)
    }
}

/// A line of markdown as plain text; worked out again only when the text is another one.
private struct PlainLine: View, Equatable {
    let markdown: String
    var body: some View { Text(ChatListView.plain(markdown)) }
}

/// The sideways swipe on a row. In UIKit, so that scrolling goes on working through it and
/// the swipe back to the page before keeps the screen's left edge.
private struct RowPan: UIGestureRecognizerRepresentable {
    let movesRight: Bool
    let moved: @MainActor (CGFloat) -> Void
    let ended: @MainActor (_ speed: CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        context.coordinator.movesRight = movesRight
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { context.coordinator.movesRight = movesRight }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .began, .changed: moved(pan.translation(in: pan.view).x)
        case .ended: ended(pan.velocity(in: pan.view).x)
        case .cancelled, .failed: ended(0)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var movesRight = true

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            guard abs(v.x) > abs(v.y) else { return false }
            return v.x < 0 || (movesRight && pan.location(in: nil).x > 32)
        }

        /// The swipe back from anywhere on the page waits to see whether a row takes it.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && !(other is UIScreenEdgePanGestureRecognizer) && !(other.view is UIScrollView)
        }
    }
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

// MARK: - the title

/// "Chats ⌄": opens the three lists.
struct InboxTitle: View {
    @Bindable var list: InboxState
    var font = Theme.Typography.body.weight(.semibold)

    var body: some View {
        Button { list.openRow = nil; list.boxesOpen.toggle() } label: {
            HStack(spacing: Theme.Space.xs + 1) {
                Text(list.box.name).font(font)
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold))
                    .rotationEffect(.degrees(list.boxesOpen ? 180 : 0))
                    .animation(Theme.Motion.pane, value: list.boxesOpen)
            }
            .foregroundStyle(Theme.Palette.text)
            .frame(minHeight: Theme.Size.iconButton)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .popover(isPresented: $list.boxesOpen, arrowEdge: .top) {
            BoxMenu(list: list).presentationCompactAdaptation(.popover)
        }
        .accessibilityAddTraits(.isHeader)
        .accessibilityHint("Chats, snoozed and done")
    }
}

private struct BoxMenu: View {
    let list: InboxState
    @Environment(ChatRunner.self) private var runner

    var body: some View {
        let now = ChatsNow(runner)
        VStack(spacing: 0) {
            ForEach(InboxBox.allCases) { b in
                let on = list.box == b
                Button { list.box = b; list.boxesOpen = false } label: {
                    HStack {
                        Text(b.name).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                        Spacer(minLength: Theme.Space.m)
                        let n = b == .chats ? 0 : list.count(b, now)
                        if n > 0 { Text("\(n)").font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary) }
                    }
                    .padding(.horizontal, Theme.Space.l)
                    .frame(minHeight: Theme.Size.paneRow)
                    .background(on ? Theme.Palette.selected : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(Theme.Space.m)
        .frame(width: Theme.Size.titleMenu)
    }
}

// MARK: - the foot

/// Search and New chat at the bottom, on the page's colour: rows end above them. What was
/// just put away can be undone from here.
struct InboxFoot: View {
    @Bindable var list: InboxState
    var leading = Theme.Space.askBox
    var trailing = Theme.Space.askBox
    let onNewChat: () -> Void
    /// how far above the bar the rows fade out
    private let fade: CGFloat = 60

    var body: some View {
        HStack(spacing: Theme.Space.s + 2) {
            field
            Button(action: onNewChat) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Theme.Palette.onProminent)
                    .frame(width: Theme.Size.footBar, height: Theme.Size.footBar)
                    .background(Theme.Palette.prominent, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.press)
            .accessibilityLabel("New chat")
        }
        .overlay(alignment: .top) {
            undo.alignmentGuide(.top) { $0[.bottom] + Theme.Space.xl }
        }
        .padding(.leading, leading).padding(.trailing, trailing)
        .frame(maxWidth: Theme.Size.readableWidth)
        .frame(maxWidth: .infinity)
        .padding(.top, Theme.Space.m)
        .padding(.bottom, Theme.Space.s)
        .background(alignment: .top) {
            Theme.Palette.background.ignoresSafeArea()
                .overlay(alignment: .top) {
                    LinearGradient(colors: [Theme.Palette.background.opacity(0), Theme.Palette.background], startPoint: .top, endPoint: .bottom)
                        .frame(height: fade).offset(y: -fade)
                        .allowsHitTesting(false)
                }
        }
    }

    private var field: some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.Palette.textSecondary)
            TextField("Search", text: $list.search, prompt: Text("Search").foregroundStyle(Theme.Palette.textSecondary))
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !list.search.isEmpty {
                Button { list.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.Palette.textSecondary) }
                    .buttonStyle(.press)
                    .accessibilityLabel("Clear")
            }
        }
        .font(Theme.Typography.body)
        .padding(.horizontal, Theme.Space.xl + 2)
        .frame(height: Theme.Size.footBar)
        .glassEffect(.regular.interactive(), in: Capsule())
    }

    private var undo: some View {
        ZStack {
            if let u = list.undo {
                HStack(spacing: Theme.Space.l) {
                    Text(u.word).fontWeight(.medium)
                    Button { list.undoLast() } label: {
                        Text("Undo").fontWeight(.bold).frame(minHeight: Theme.Size.iconButton).contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                }
                .font(Theme.Typography.line)
                .foregroundStyle(Theme.Palette.onProminent)
                .padding(.horizontal, Theme.Space.xl + 2)
                .background(Theme.Palette.prominent, in: Capsule())
                .fixedSize()
                .id(u.id)
                .transition(.opacity.combined(with: .offset(y: Theme.Space.m)))
            }
        }
        .animation(Theme.Motion.pane, value: list.undo?.id)
    }
}

// MARK: - snoozing

/// When to come back: three moments, or one you pick.
struct SnoozeChoices: View {
    let onPick: (Date) -> Void
    @State private var choices = Inbox.snoozeChoices()
    @State private var picking = false
    @State private var date = Inbox.firstPick()

    var body: some View {
        VStack(spacing: 0) {
            if picking {
                DatePicker("Back", selection: $date, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                Button("Snooze") { onPick(date) }.buttonStyle(.wideMain)
            } else {
                ForEach(choices) { c in row(c.name, c.detail) { onPick(c.date) } }
                row("Pick a time", nil) { withAnimation(Theme.Motion.pane) { picking = true } }
            }
        }
        .padding(Theme.Space.m)
    }

    private func row(_ name: String, _ detail: String?, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(name).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                Spacer(minLength: Theme.Space.m)
                if let detail { Text(detail).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary) }
            }
            .padding(.horizontal, Theme.Space.l)
            .frame(minHeight: Theme.Size.choiceRow)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityElement(children: .combine)
    }
}

/// The choices at the foot of the screen (phones, the Duo's cover).
private struct SnoozeSheet: View {
    let list: InboxState
    @State private var height: CGFloat = 230

    var body: some View {
        ScrollView {
            SnoozeChoices { list.snooze(until: $0) }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .ignoresSafeArea(.container, edges: .horizontal)   // the cover's clock column is above the sheet
        .presentationDetents([.height(height)])
        .presentationSizing(.fitted)
    }
}

/// The choices over the list beside a chat (Duo unfolded); the rest of the screen dims.
struct SnoozeOver: View {
    let list: InboxState
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if list.snoozing != nil {
                Color.black.opacity(0.35).ignoresSafeArea()
                    .onTapGesture { list.snoozing = nil }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                SnoozeChoices { list.snooze(until: $0) }
                    .frame(width: Theme.Size.sidePane)
                    .glassPane(Theme.Radius.panel)
                    .padding(Theme.Space.askBox)
                    .accessibilityAddTraits(.isModal)
                    .accessibilityAction(.escape) { list.snoozing = nil }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Theme.Motion.pane, value: list.snoozing)
    }
}

// MARK: - the sheets and questions

/// What opens over the list: a project's page, a name for a project or a chat, and the
/// snooze choices where they're a sheet.
struct InboxDialogs: ViewModifier {
    @Bindable var list: InboxState
    var snoozeSheet = true
    @Environment(ConversationStore.self) private var store
    @Environment(ProjectStore.self) private var projects
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { list.editingProject.map(IdentifiedUUID.init) }, set: { list.editingProject = $0?.id })) { item in
                ProjectEditorView(projectId: item.id) { if list.project == item.id { list.project = nil } }
            }
            .sheet(item: Binding(get: { snoozeSheet ? list.snoozing.map(IdentifiedUUID.init) : nil }, set: { if $0 == nil { list.snoozing = nil } })) { _ in
                SnoozeSheet(list: list)
            }
            .alert("New project", isPresented: $list.namingProject) {
                TextField("Name", text: $name)
                Button("Create", action: create)
                Button("Cancel", role: .cancel) {}
            }
            .alert("Rename chat", isPresented: Binding(get: { list.renaming != nil }, set: { if !$0 { list.renaming = nil } })) {
                TextField("Title", text: $name)
                Button("Save") {
                    if let c = list.renaming, !name.trimmingCharacters(in: .whitespaces).isEmpty { store.update(c.id, touch: false) { $0.title = name } }
                    list.renaming = nil
                }
                Button("Cancel", role: .cancel) { list.renaming = nil }
            }
            .onChange(of: list.namingProject) { if list.namingProject { name = "" } }
            .onChange(of: list.renaming?.id) { if let c = list.renaming { name = c.title } }
    }

    private func create() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        let p = projects.create(name: n)
        list.box = .chats
        list.project = p.id
        // open the editor once the alert has gone
        Task { try? await Task.sleep(for: .milliseconds(450)); list.editingProject = p.id }
    }
}
