/*
 * ChatMenu.swift — "…" at the top of a chat: what can be done with the chat, and how it answers.
 * Rows with more behind them go on in the same pane. The list of chats does the same with a chat
 * (InboxState), so what's put away or deleted here can be undone the same way.
 */

import SwiftUI
import HubKit

struct ChatMore: View {
    let chat: UUID
    let isBar: Bool
    let list: InboxState
    @Binding var writing: PromptDraft?
    @State private var isOpen = false
    private let desk = MoodDesk.shared

    var body: some View {
        Button { open() } label: { if isBar { Image(systemName: "ellipsis") } else { ActionIcon.icon("ellipsis") } }
            .accessibilityLabel("More")
            .popover(isPresented: $isOpen) {
                ChatMenu(chat: chat, list: list, writing: $writing).presentationCompactAdaptation(.popover)
            }
            .onChange(of: desk.open, initial: true) { if desk.open == chat { open() } }
    }

    private func open() {
        AskStage.shared.takeCursorOut()
        isOpen = true
    }
}

/// What its rows open. The page has these: the button is another one when something comes to stand beside the
/// chat, and what's being written would go with the old one.
struct ChatMoreSheets: ViewModifier {
    let chat: UUID
    let list: InboxState
    @Binding var writing: PromptDraft?

    func body(content: Content) -> some View {
        content
            .sheet(item: $writing) { SystemPromptSheet(chat: chat, isNew: $0 == .new) }
            .modifier(InboxDialogs(list: list))
            .onChange(of: list.undo?.id) {   // put off: the chat stays open
                guard let u = list.undo, HubServices.shared.router.openChat == chat else { return }
                AskStage.shared.say(u.word) { HubServices.shared.store.restore(u.was) }
            }
    }
}

private struct ChatMenu: View {
    let chat: UUID
    let list: InboxState
    @Binding var writing: PromptDraft?
    @Environment(ConversationStore.self) private var store
    @Environment(ChatRunner.self) private var runner
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var page: Page?
    @State private var thinking = Thinking.now
    private let desk = MoodDesk.shared

    enum Page: String {
        case thinking = "Thinking", tone = "Tone", prompt = "System prompt", project = "Move to project", later = "Remind me later"
    }

    init(chat: UUID, list: InboxState, writing: Binding<PromptDraft?>) {
        self.chat = chat; self.list = list; _writing = writing
        _page = State(initialValue: MoodDesk.shared.open == chat ? .tone : nil)
    }

    var body: some View {
        MenuPane {
            if let c = store.conversation(chat) {
                if let page { inside(page, c) } else { front(c) }
            }
        }
        .onDisappear { desk.hide() }
    }

    // MARK: the front

    @ViewBuilder private func front(_ c: Conversation) -> some View {
        quick(c)
        MenuLine()
        answers(c)
        MenuLine()
        switches(c)
        MenuLine()
        places
        MenuLine()
        away(c)
    }

    private func quick(_ c: Conversation) -> some View {
        let isDone = !c.messages.isEmpty && runner.activeConversation != chat   // the export is the whole chat
        return HStack(spacing: 0) {
            if isDone, !c.isDark {
                ShareLink(item: ChatExport.markdown(c)) { face("Share", "square.and.arrow.up") }.buttonStyle(.press)
            }
            if isDone {
                tile("Copy", "doc.on.doc") { UIPasteboard.general.string = ChatExport.markdown(c); dismiss(); AskStage.shared.say("Copied") }
            }
            tile(c.pinned ? "Unpin" : "Pin", c.pinned ? "pin.slash" : "pin") { list.perform(c.pinned ? .unpin : .pin, on: chat) }
            tile("Rename", "pencil") { dismiss.andThen { list.renaming = c } }
        }
        .padding(.horizontal, Theme.Space.s)
    }

    private func tile(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { face(title, symbol) }.buttonStyle(.press)
    }

    private func face(_ title: String, _ symbol: String) -> some View {
        VStack(spacing: Theme.Space.s) {
            Image(systemName: symbol).font(.system(size: 18)).frame(height: 22)
            Text(title).font(Theme.Typography.meta.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
        }
        .foregroundStyle(Theme.Palette.text)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 62)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func answers(_ c: Conversation) -> some View {
        MenuRow(title: Page.thinking.rawValue, symbol: "lightbulb", value: thinking.rawValue.capitalized, more: true) { go(.thinking) }
        if desk.has(c) { MenuRow(title: Page.tone.rawValue, symbol: "slider.horizontal.3", more: true) { desk.show(chat); go(.tone) } }
        MenuRow(title: Page.prompt.rawValue, symbol: "text.quote", more: true) { go(.prompt) }
    }

    @ViewBuilder private func switches(_ c: Conversation) -> some View {
        toggle("Tools", "wrench.and.screwdriver", Binding(get: { c.toolsEnabled }, set: { v in store.update(chat, touch: false) { $0.toolsEnabled = v } }))
        // nothing leaves a private chat but to the user's own PC, and only this switch opens it again
        if Seal.fits(c) {
            toggle("Private", "lock", Binding(get: { c.sealed }, set: { v in if v { Seal.close(chat) } else { Seal.open(byHand: chat) } }))
        }
    }

    private func toggle(_ title: String, _ symbol: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: Theme.Space.m + 2) {
                Image(systemName: symbol).font(.system(size: 17)).frame(width: 24)
                Text(title).font(Theme.Typography.body)
            }
        }
        .toggleStyle(InkSwitch())
        .foregroundStyle(Theme.Palette.text)
        .padding(.horizontal, MenuRow.side)
        .frame(minHeight: Theme.Size.iconButton)
    }

    @ViewBuilder private var places: some View {
        MenuRow(title: Page.project.rawValue, symbol: "folder", more: true) { go(.project) }
        MenuRow(title: Page.later.rawValue, symbol: "clock", more: true) { go(.later) }
        if ExpertShelf.shared.chats[chat] != nil {
            MenuRow(title: "Chat picture", symbol: "circle.circle") { dismiss.andThen { router.push(.chatPicture(chat)) } }
        }
    }

    @ViewBuilder private func away(_ c: Conversation) -> some View {
        if c.isAway { MenuRow(title: "Put back", symbol: "tray.and.arrow.up") { put(.putBack) } }
        else { MenuRow(title: "Archive", symbol: "archivebox") { put(.archive) } }
        MenuRow(title: "Delete", symbol: "trash", danger: true) { put(.delete) }
    }

    /// As from the list. The page goes with the chat, and Undo opens it again.
    private func put(_ act: InboxAct) {
        dismiss.andThen {
            list.perform(act, on: chat)
            guard act != .putBack, let u = list.undo else { return }
            router.path.removeAll { $0 == .chat(chat) }
            AskStage.shared.say(u.word) { store.restore(u.was); router.open(.chat(chat)) }
        }
    }

    // MARK: behind a row

    private func go(_ to: Page?) { withAnimation(Theme.Motion.quick) { page = to } }

    @ViewBuilder private func inside(_ page: Page, _ c: Conversation) -> some View {
        Button { go(nil) } label: {
            HStack(spacing: Theme.Space.m + 2) {
                Image(systemName: "chevron.backward").font(.system(size: 15, weight: .semibold)).frame(width: 24)
                Text(page.rawValue).font(Theme.Typography.rowTitle.weight(.semibold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.Palette.text)
            .padding(.horizontal, MenuRow.side)
            .frame(minHeight: Theme.Size.iconButton)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityLabel("\(page.rawValue), back")
        MenuLine()
        switch page {
        case .thinking:
            ForEach(Thinking.allCases) { t in
                PickRow(title: t.rawValue.capitalized, isOn: t == thinking) { thinking = t; Thinking.now = t; self.page = nil }
            }
        case .tone: MoodPanel(c)
        case .prompt: prompts(c)
        case .project: projects(c)
        case .later: later
        }
    }

    @ViewBuilder private func prompts(_ c: Conversation) -> some View {
        let text = c.systemPrompt ?? ""
        PickRow(title: "None", isOn: text.isEmpty) { tell(nil) }
        ForEach(PromptShelf.shared.prompts) { p in PickRow(title: p.name, isOn: p.says(text, alone: c.promptAlone)) { tell(p) } }
        MenuLine()
        MenuRow(title: "New", symbol: "plus") { dismiss.andThen { writing = .new } }
        if !text.isEmpty { MenuRow(title: "Edit", symbol: "pencil") { dismiss.andThen { writing = .edit } } }
    }

    private func tell(_ p: SavedPrompt?) {
        store.update(chat, touch: false) { $0.systemPrompt = p?.text; $0.promptAlone = p?.alone ?? false }
        page = nil
    }

    @ViewBuilder private func projects(_ c: Conversation) -> some View {
        PickRow(title: "None", isOn: c.projectId == nil) { move(to: nil) }
        ForEach(ProjectStore.shared.projects) { p in PickRow(title: p.name, isOn: p.id == c.projectId) { move(to: p.id) } }
        MenuLine()
        MenuRow(title: "New project", symbol: "plus") { dismiss.andThen { list.naming = .init(chat: chat) } }
    }

    private func move(to project: UUID?) {
        store.update(chat, touch: false) { $0.projectId = project }
        page = nil
    }

    @ViewBuilder private var later: some View {
        ForEach(Inbox.snoozeChoices()) { c in
            MenuRow(title: c.name, value: c.detail) { dismiss(); list.putOff(chat, until: c.date) }
        }
        MenuRow(title: "Pick a time") { dismiss.andThen { list.picking = chat } }
    }
}

// MARK: - its pieces, and the model menu's

/// As high as its rows, and it scrolls where they don't fit.
struct MenuPane<Rows: View>: View {
    @ViewBuilder let rows: () -> Rows
    @State private var height: CGFloat = 300

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { rows() }
                .padding(.vertical, Theme.Space.s)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 310)
        .frame(idealHeight: height, maxHeight: height)
    }
}

struct MenuRow: View {
    let title: String
    var symbol: String? = nil
    var value: String? = nil
    /// it goes on
    var more = false
    var danger = false
    let action: () -> Void
    static var side: CGFloat { Theme.Space.l + Theme.Space.xs }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.s) {
                if let symbol { Image(systemName: symbol).font(.system(size: 17)).frame(width: 24).padding(.trailing, Theme.Space.s) }
                Text(title).font(Theme.Typography.body)
                Spacer(minLength: Theme.Space.s)
                if let value { Text(value).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
                if more { Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Palette.textTertiary) }
            }
            .lineLimit(2).multilineTextAlignment(.leading)
            .foregroundStyle(danger ? Theme.Palette.danger : Theme.Palette.text)
            .padding(.horizontal, Self.side)
            .frame(minHeight: Theme.Size.iconButton)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
    }
}

struct MenuLine: View {
    var body: some View { Hairline().padding(.horizontal, MenuRow.side).padding(.vertical, Theme.Space.s) }
}

extension DismissAction {
    /// Closed first: what comes next may open a sheet of its own.
    func andThen(_ go: @escaping @MainActor () -> Void) {
        self()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(420))
            go()
        }
    }
}
