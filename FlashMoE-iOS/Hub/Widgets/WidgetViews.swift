/*
 * WidgetViews.swift — widgets in the app: Create's Pictures / Widgets switch, the page of
 * live previews, and what a widget's chat adds to a chat (the widget on top, changes to tap
 * above the ask box). The widgets themselves are drawn by Shared/WidgetCanvas.
 */

import SwiftUI
import HubKit

// MARK: - Create

/// Create: pictures, videos, songs or widgets.
struct CreateView: View {
    @State private var shelf = WidgetShelf.shared
    @State private var ask = AskStage.shared.model(for: .create)
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        VStack(spacing: 0) {
            if !ask.isAway {   // a song on the standing Duo has all of it
                TwoSides(AnyLayout(VStackLayout(spacing: 0)), open: true) { _ in
                    SideSwitch(names: CreateSide.allCases.map(\.name), selected: Binding(get: { CreateSide.allCases.firstIndex(of: shelf.side) ?? 0 }, set: { shelf.side = CreateSide.allCases[$0] }))
                        .frame(maxWidth: 420)
                } second: { _ in EmptyView() }
                .padding(.horizontal, Theme.Space.page)
                .padding(.top, Theme.Space.xs)
                .padding(.bottom, Theme.Space.l)
            }
            switch shelf.side {
            case .pictures: ImageStudioView()
            case .videos: VideosPage()
            case .songs: SongsPage()
            case .widgets: WidgetsPage()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .screenBackground()
        .navigationTitle(sizeClass == .regular ? "" : NavItem.create.title)   // in the middle it would lie on the fold
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Two or three names in a capsule, one of them chosen.
struct SideSwitch: View {
    let names: [String]
    @Binding var selected: Int
    @Namespace private var space

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(names.enumerated()), id: \.offset) { k, name in
                Button { withAnimation(Theme.Motion.quick) { selected = k } } label: {
                    Text(name)
                        .font(Theme.Typography.line.weight(selected == k ? .semibold : .regular))
                        .foregroundStyle(selected == k ? Theme.Palette.text : Theme.Palette.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background {
                            if selected == k { Pill().fill(Theme.Palette.selected).matchedGeometryEffect(id: "chosen", in: space) }
                        }
                        .contentShape(Pill())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected == k ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.Palette.surface, in: Pill())
    }
}

/// Every widget as it looks now; tap one to change it.
struct WidgetsPage: View {
    @Environment(AppRouter.self) private var router
    @Environment(ConversationStore.self) private var store
    @Environment(ChatRunner.self) private var runner
    @State private var shelf = WidgetShelf.shared
    @State private var ask = AskStage.shared.model(for: .create)
    @State private var stage = AskStage.shared

    var body: some View {
        let all = Array(rows.enumerated())
        ScrollView {
            // every other row on the right side of the open phone
            TwoSides(AnyLayout(VStackLayout(spacing: 0)), open: true, at: .top) { way in
                WidgetRows(rows: all.filter { way == .none || $0.offset % 2 == 0 }.map(\.element)) { card($0, width: $1) }
            } second: { way in
                if way != .none { WidgetRows(rows: all.filter { $0.offset % 2 == 1 }.map(\.element)) { card($0, width: $1) } }
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.bottom, Theme.Space.l)
        }
        .scrollDismissesKeyboard(.interactively)
        .roomForAskBox()
        .onAppear { shelf.reload(); fillAskBox() }
    }

    private func card(_ d: WidgetDoc, width: CGFloat) -> some View {
        Button { open(d.id) } label: {
            WidgetPreview(doc: d, width: width).contentShape(RoundedRectangle(cornerRadius: WidgetLook.radius, style: .continuous))
        }
        .buttonStyle(.press)
        .accessibilityLabel(d.name)
        .contextMenu { choices(d) }
        .overlay(alignment: .topTrailing) { MoreMenu(of: d.name, ground: .picture) { choices(d) } }
    }

    @ViewBuilder private func choices(_ d: WidgetDoc) -> some View {
        Button("Change", systemImage: "pencil") { open(d.id) }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { withAnimation(Theme.Motion.quick) { shelf.delete(d.id) } }
    }

    /// Two small ones to a row, or one of the others: a small one fills a gap further up.
    private var rows: [[WidgetDoc]] {
        var left = shelf.shown, out: [[WidgetDoc]] = []
        while !left.isEmpty {
            var row: [WidgetDoc] = [], room = 2
            while room > 0, let k = left.firstIndex(where: { ($0.shownSize == .small ? 1 : 2) <= room }) {
                let d = left.remove(at: k)
                room -= d.shownSize == .small ? 1 : 2
                row.append(d)
            }
            out.append(row)
        }
        return out
    }

    private func open(_ id: UUID) {
        stage.takeCursorOut()
        router.push(.chat(shelf.chat(for: id)))
    }

    private func fillAskBox() {
        ask.configure { a in
            a.modes = [.chat]
            a.mode = .chat
            a.placeholder = "Describe a widget"
            a.attachments = []
            a.allowsAttachments = false
            a.photosOnly = false
            a.light = { .rest }
            a.isRunning = { false }
            a.canTalk = { !runner.isRunning }
            a.onSend = {
                let text = ask.text
                ask.text = ""
                stage.takeCursorOut()
                stage.sent()
                let chat = shelf.chat(for: shelf.create())
                router.push(.chat(chat))
                runner.submit(text, attachments: [], mode: .chat, in: chat)
            }
            a.onStop = {}
            a.onTyping = { _ in }
            a.onVoice = {
                stage.takeCursorOut()
                let chat = shelf.chat(for: shelf.create())
                shelf.talks = chat
                router.push(.chat(chat))
            }
        }
    }
}

// MARK: - a preview

/// Rows of them, as wide as the place they're in.
private struct WidgetRows<Card: View>: View {
    let rows: [[WidgetDoc]]
    @ViewBuilder let card: (WidgetDoc, CGFloat) -> Card
    @State private var width: CGFloat = 0
    private let gap: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: gap) {
            if width > 100 {
                ForEach(rows, id: \.first?.id) { row in
                    HStack(alignment: .top, spacing: gap) {
                        ForEach(row) { d in card(d, d.shownSize == .small ? (width - gap) / 2 : width) }
                    }
                }
            }
        }
        // never wider than its place, or the cards would keep it at an old width
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// A widget as it is on the Home Screen, scaled to the width there is.
struct WidgetPreview: View {
    let doc: WidgetDoc
    let width: CGFloat
    /// its parts can be tapped
    var live = false
    @State private var shelf = WidgetShelf.shared
    @Environment(\.colorScheme) private var scheme

    /// The sizes on most iPhones.
    static func natural(_ s: WidgetSize) -> CGSize {
        switch s {
        case .small: return CGSize(width: 158, height: 158)
        case .medium: return CGSize(width: 338, height: 158)
        case .large: return CGSize(width: 338, height: 354)
        }
    }

    var body: some View {
        let size = doc.shownSize, n = Self.natural(size), k = width / n.width
        let shape = RoundedRectangle(cornerRadius: WidgetLook.radius, style: .continuous)
        ZStack {
            WidgetBackdrop(doc: doc)
            WidgetCanvas(doc: doc, values: shelf.values, size: size, live: live)
                .dynamicTypeSize(.large)
        }
        .frame(width: n.width, height: n.height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(scheme == .dark ? Theme.Palette.hairlineStrong : Theme.Palette.hairline))
        .scaleEffect(k, anchor: .topLeading)
        .frame(width: n.width * k, height: n.height * k, alignment: .topLeading)
        .environment(\.openURL, OpenURLAction { WidgetLinks.handle($0) ? .handled : .systemAction })
    }
}

// MARK: - in a chat

extension EnvironmentValues {
    /// this is a widget's own chat: the widget is on top already
    @Entry var isWidgetChat = false
    @Entry var isProfileChat = false
}

/// What a widget's chat adds: the widget on top and changes to tap above the ask box.
struct WidgetChatFrame: ViewModifier {
    /// nil in every other chat
    let widget: UUID?
    let chat: UUID
    @Environment(ConversationStore.self) private var store
    @Environment(ChatRunner.self) private var runner
    @State private var shelf = WidgetShelf.shared
    @State private var stage = AskStage.shared
    @State private var room = CGSize.zero
    @State private var busy = false

    func body(content: Content) -> some View {
        if let d = shelf.doc(widget) {
            let chips = runner.activeConversation == chat ? [] : WidgetSuggestion.all(for: d)
            content
                .environment(\.isWidgetChat, true)
                .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: chips.isEmpty ? 0 : 56).allowsHitTesting(false) }
                .safeAreaInset(edge: .top, spacing: 0) { if !d.items.isEmpty { pinned(d) } }
                .overlay(alignment: .bottom) { if !chips.isEmpty { row(chips).padding(.bottom, stage.height + Theme.Space.s).clearOfFold() } }
                .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
                .onAppear { shelf.reload() }
        } else {
            content
        }
    }

    /// As wide as there's room for, and never more than half the page.
    private func pinned(_ d: WidgetDoc) -> some View {
        let n = WidgetPreview.natural(d.shownSize)
        let k = min(1.12, max(120, room.width - Theme.Space.page * 2) / n.width, max(150, room.height * 0.5) / n.height)
        return WidgetPreview(doc: d, width: n.width * k, live: true)
            .animation(Theme.Motion.pane, value: d)
            .padding(.horizontal, Theme.Space.page)
            .padding(.top, Theme.Space.xs)
            .padding(.bottom, Theme.Space.l)
            .clearOfFold(.looks, at: room.width > 620 ? .center : .leading, least: CGSize(width: n.width * k + Theme.Space.page * 2, height: 0), tall: false)
            .background {
                LinearGradient(stops: [.init(color: Theme.Palette.background, location: 0), .init(color: Theme.Palette.background, location: 0.93),
                                       .init(color: Theme.Palette.background.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
            }
    }

    private func row(_ chips: [WidgetSuggestion]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: Theme.Space.s + 2) {
                ForEach(chips) { c in
                    Button { apply(c) } label: {
                        Text(c.title).font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.text).lineLimit(1)
                            .padding(.horizontal, Theme.Space.xl)
                            .frame(height: 42)
                            .glassEffect(.regular.interactive(), in: Pill())
                            .contentShape(Pill())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Theme.Space.page)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .disabled(busy)
    }

    private func apply(_ s: WidgetSuggestion) {
        guard !runner.isRunning else { return }
        busy = true
        Task { await WidgetChat.apply(s, in: chat, store); busy = false }
    }
}

/// `widget_edit` in a reply: a status line, and in any other chat the widget it made.
struct WidgetEditView: View {
    let result: ToolResult
    @Environment(\.isWidgetChat) private var own
    @Environment(AppRouter.self) private var router
    @State private var shelf = WidgetShelf.shared

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            StatusLine(text: "Changed", color: Theme.Palette.good)
            if !own, let d = shelf.shown.first(where: { result.content.hasPrefix("\(WidgetEditTool.changed) Now: “\($0.name)”") }) {
                Button { router.push(.chat(shelf.chat(for: d.id))) } label: {
                    WidgetPreview(doc: d, width: d.shownSize == .small ? 158 : 300)
                }
                .buttonStyle(.press)
                .accessibilityLabel(d.name)
            }
        }
    }
}
