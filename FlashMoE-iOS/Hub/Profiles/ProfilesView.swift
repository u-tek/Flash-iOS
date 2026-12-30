/*
 * ProfilesView.swift — your versions of the app, each as a small picture of Home the way it
 * looks there. A tap puts one on, its "…" has the rest; the box at the bottom changes the one
 * that's on from what you say, or makes a new one. On the open phone they're on the left half
 * and the one that's on is large on the right.
 * And what a profile changes, what it may use, what each of its pages may see of the user's own,
 * how it was before.
 */

import SwiftUI
import UniformTypeIdentifiers
import HubKit

struct ProfilesView: View {
    @State private var shelf = ProfileShelf.shared
    @State private var stage = AskStage.shared
    @State private var importing = false
    @Environment(AppRouter.self) private var router
    @Environment(\.roomForSources) private var beside
    /// The left half has them all: here is the one that's on.
    private var isLarge: Bool { beside && router.path.first == .profiles }

    var body: some View {
        ScrollView {
            Group {
                if isLarge {
                    ProfileFace(profile: shelf.current, radius: 30).aspectRatio(ProfileGrid.shape, contentMode: .fit)
                } else {
                    ProfileGrid(hasMenus: !beside, importing: $importing)
                }
            }
            .padding(.horizontal, Theme.Space.page).padding(.top, Theme.Space.m)
        }
        .scrollIndicators(.hidden)
        .roomForAskBox()
        .screenBackground()
        .navigationTitle(isLarge ? shelf.current?.name ?? ProfileGrid.standard : SettingEntry.Page.profiles.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !beside { ToolbarItem(placement: .topBarTrailing) { ProfilesMenu(importing: $importing) } }
        }
        .besideSettings(.profiles)
        .onAppear(perform: fillAskBox)
        .onChange(of: shelf.active) { fillAskBox() }
        .onChange(of: beside) { fillAskBox() }
    }

    private func fillAskBox() {
        let on = shelf.active, isLarge = isLarge, hasIdeas = isLarge || !beside
        stage.model(for: .profiles).takesWishes(for: on) {
            guard let on else { return hasIdeas ? Self.ideas.map { i in AskChip(title: i.title) { ProfileChat.begin(i.says) } } : [] }
            guard isLarge else { return [] }
            let undo = shelf.canGoBack(on) ? [AskChip(title: "Undo last change") { shelf.undo(on) }] : []
            return undo + [AskChip(title: "What it changes") { router.push(.profile(on)) }]
        }
    }

    /// A tap makes one of these.
    private static let ideas: [(title: String, says: String)] = [
        ("Only the basics", "Strip the app down to the least: no tiles, no greeting, only the ask box and a clock on Home, and hide the places I use least: Companions, Browser and Routines (tonight)."),
        ("Habit page", "Add a page where I tick off habits each day and see my streaks, put it on Home as a card and among the places."),
        ("My week", "Make a page with my week: what’s on in my calendar, my open reminders and my mood from the journal. Put it on Home as a card and among the places."),
        ("Warm paper", "Make the app feel like a warm paper notebook: cream pages, brown ink, a serif, soft corners."),
        ("Green terminal", "Make the app look like an old green terminal: black, monospaced, square corners, scan lines, no animations."),
        ("For studying", "Make a study version of the app: calm colours, a focus timer page on Home, short clear answers, and a button under answers that quizzes me on it."),
    ]
}

/// What the box makes of what's said: a change to this profile, or with none a new one.
private extension AskModel {
    func takesWishes(for id: UUID?, chips: @escaping () -> [AskChip] = { [] }) {
        configure { a in
            a.modes = [.chat]; a.mode = .chat
            a.placeholder = id == nil ? "How should the app be?" : "What should change?"
            a.photosOnly = true
            a.onSend = {
                let text = a.text, atts = a.attachments, stage = AskStage.shared
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !atts.isEmpty else { return }
                a.text = ""; a.attachments = []
                stage.takeCursorOut(); stage.sent()
                // "I wish the app was calmer" is for a profile here
                if id == nil, atts.isEmpty, AppWish.read(text) == nil, AppDesk.shared.obey(text) != nil { return }
                ProfileChat.begin(text.isEmpty ? "Make the app look like this picture" : text, atts, for: id)
            }
            a.onVoice = {
                AskStage.shared.takeCursorOut()
                let p = id ?? ProfileShelf.shared.create()
                ProfileShelf.shared.wear(p)
                VoiceStage.shared.start(ProfileChat.chat(p))
            }
            a.canTalk = { !HubServices.shared.runner.isRunning }
            a.chips = { typing in typing ? [] : chips() }
        }
    }
}

/// What can be done with all of them.
struct ProfilesMenu: View {
    @Binding var importing: Bool
    @Environment(AppRouter.self) private var router
    @Environment(\.roomForSources) private var beside

    var body: some View {
        MoreMenu(ground: beside ? .none : .bar) {
            Button("Add from a file", systemImage: "square.and.arrow.down") { importing = true }
            Button(SettingsDesk.name("app.changes"), systemImage: "hammer") { router.push(.changes) }
        }
    }
}

/// All of them with their names, the one that's on with a tick.
struct ProfileGrid: View {
    /// how a picture of Home is cut
    static let shape: CGFloat = 0.85
    /// the app as it came
    static let standard = "Standard"

    var hasMenus = true
    @Binding var importing: Bool
    @State private var shelf = ProfileShelf.shared
    @State private var renaming: AppProfile?
    @State private var name = ""
    @State private var deleting: AppProfile?
    @Environment(AppRouter.self) private var router
    @Environment(\.isCover) private var cover

    var body: some View {
        FoldGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Space.l), count: 2), count: 2, gap: Theme.Space.l, spacing: Theme.Space.m) {
            card(nil)
            ForEach(shelf.all) { p in
                card(p)
            }
        }
        .animation(Theme.Motion.page, value: shelf.all.map(\.id))
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { r in
            guard case .success(let u) = r else { return }
            let open = u.startAccessingSecurityScopedResource()
            defer { if open { u.stopAccessingSecurityScopedResource() } }
            AskStage.shared.say(shelf.take(u) == nil ? "That isn’t a profile" : "Added")
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { p in
            TextField("Name", text: $name)
            Button("Save") { shelf.rename(p.id, name) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { p in
            Button("Delete", role: .destructive) {
                router.path.removeAll { $0 == .profile(p.id) }
                shelf.delete(p.id)
            }
        } message: { _ in Text("Its pages and what they keep go too.") }
    }

    /// `nil`: the app as it came.
    private func card(_ p: AppProfile?) -> some View {
        let isOn = shelf.active == p?.id, name = p?.name ?? Self.standard
        return VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            Button { wear(p) } label: {
                ProfileFace(profile: p, radius: 26, isOn: isOn)
                    .aspectRatio(cover ? 0.97 : Self.shape, contentMode: .fit)
                    .overlay(alignment: .topTrailing) { mark(p, isOn: isOn).padding(Theme.Space.m) }
            }
            .buttonStyle(.press)
            .accessibilityLabel(name).accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
            HStack(spacing: 0) {
                Text(name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).lineLimit(1).accessibilityHidden(true)
                Spacer(minLength: 0)
                if hasMenus, let p { MoreMenu(of: p.name) { items(p) } }
            }
            .padding(.leading, Theme.Space.xs).frame(minHeight: Theme.Size.iconButton)
        }
        .contextMenu { if let p { items(p) } }
    }

    @ViewBuilder private func mark(_ p: AppProfile?, isOn: Bool) -> some View {
        if let p, shelf.painting.contains(p.id) {
            ProgressView().controlSize(.small)
        } else if isOn {
            Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.Palette.onProminent)
                .frame(width: 28, height: 28).background(Theme.Palette.prominent, in: Circle())
        }
    }

    /// Beside the list, the right half is for the one that's on.
    private func wear(_ p: AppProfile?) {
        shelf.wear(p?.id)
        if router.path.first == .profiles, router.path.count > 1 { router.open(.profiles) }
    }

    @ViewBuilder private func items(_ p: AppProfile) -> some View {
        Button("Change", systemImage: "wand.and.stars") { ProfileChat.open(p.id) }
        Button("What it changes", systemImage: "list.bullet") { router.push(.profile(p.id)) }
        if shelf.canGoBack(p.id) { Button("Undo last change", systemImage: "arrow.uturn.backward") { shelf.undo(p.id) } }
        Divider()
        Button("Duplicate", systemImage: "plus.square.on.square") { shelf.copy(p.id) }
        ShareLink(item: ProfileExport(profile: p), preview: SharePreview(p.name)) { Label("Share", systemImage: "square.and.arrow.up") }
        Button("Rename", systemImage: "pencil") { name = p.name; renaming = p }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = p }
    }
}

/// Home, small, the way it looks with a profile: its page, its type, its corners, its light.
struct ProfileFace: View {
    let profile: AppProfile?
    let radius: CGFloat
    var isOn = false
    /// for a profile's own mode, light or dark
    private var scheme: ColorScheme? { profile?.settings["look.scheme"]?.stringValue == "dark" ? .dark : profile?.settings["look.scheme"]?.stringValue == "light" ? .light : nil }
    @Environment(\.colorScheme) private var now

    var body: some View {
        let look = profile?.look ?? .init(), c = Skin.paint(look)
        let text = c[.text] ?? Theme.Base.text, card = c[.surface] ?? Theme.Base.surface, main = c[.prominent] ?? Theme.Base.prominent
        let glow = Skin.glow(look.glow) ?? Appearance.shared.glowColour.glow
        let r = 9 * CGFloat(look.corners), blocks = profile?.home.show, shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let picture = profile.flatMap { $0.id == ProfileShelf.shared.active ? Skin.shared.picture : ProfileShelf.shared.picture($0.id) }
        GeometryReader { g in
            let w = g.size.width, u = w / 160   // everything is drawn for 160 points across
            ZStack(alignment: .bottom) {
                Backdrop(look: look, picture: picture, scale: 0.42)
                Ellipse().fill(LinearGradient(colors: [glow.a, glow.b], startPoint: .leading, endPoint: .trailing)).frame(width: w * 1.1, height: 46 * u).blur(radius: 22 * u).opacity(0.75).offset(y: 14 * u)
                VStack(alignment: look.isCentred(profile) ? .center : .leading, spacing: 7 * u) {
                    if blocks?.contains(.clock) == true { Text("9:41").font(face(look, 27 * u, .light)).foregroundStyle(text) }
                    if blocks == nil || blocks?.contains(.greeting) == true {
                        Text(HomeWords.greeting(profile)).font(face(look, 14.5 * u, .semibold)).foregroundStyle(text).lineLimit(2).minimumScaleFactor(0.6)
                    }
                    ForEach((profile?.pages ?? []).filter { p in blocks?.contains(.page(p.id)) == true }.prefix(2)) { p in
                        HStack(spacing: 4 * u) {
                            Image(systemName: p.symbol ?? "doc").font(.system(size: 8 * u))
                            Text(p.title).font(face(look, 8.5 * u, .medium)).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(text).padding(7 * u).background(c[.card] ?? Theme.Base.card, in: RoundedRectangle(cornerRadius: r * u, style: .continuous))
                    }
                    if blocks == nil || blocks?.contains(.tiles) == true {
                        HStack(spacing: 5 * u) { ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: r * u, style: .continuous).fill(card).frame(height: 32 * u) } }
                    }
                    HStack {
                        Text(profile?.home.hint ?? "Ask anything").font(face(look, 8 * u, .regular)).foregroundStyle(text.opacity(0.6)).lineLimit(1)
                        Spacer(minLength: 0)
                        RoundedRectangle(cornerRadius: 9 * u * min(1, look.corners), style: .continuous).fill(main).frame(width: 18 * u, height: 18 * u)
                    }
                    .padding(.leading, 9 * u).padding([.vertical, .trailing], 4 * u)
                    .background(c[.elevated] ?? Theme.Base.elevated, in: RoundedRectangle(cornerRadius: 13 * u * min(1, look.corners), style: .continuous))
                }
                .padding(9 * u)
            }
            .frame(width: w, height: g.size.height)
        }
        .environment(\.colorScheme, scheme ?? now)
        .clipShape(shape)
        .overlay { shape.strokeBorder(isOn ? Theme.Palette.text : Theme.Palette.hairline, lineWidth: isOn ? 2.5 : 1) }
        .contentShape(shape)
        .accessibilityHidden(true)
    }

    private func face(_ l: AppProfile.Look, _ size: CGFloat, _ w: Font.Weight) -> Font {
        switch l.font {
        case "serif": return .system(size: size, weight: w, design: .serif)
        case let f?: return .custom(f, fixedSize: size).weight(w)
        case nil:
            let own = profile?.settings["look.font"]?.stringValue
            return .system(size: size, weight: w, design: own == "mono" ? .monospaced : own == "rounded" ? .rounded : .default)
        }
    }
}

private extension AppProfile.Look {
    func isCentred(_ p: AppProfile?) -> Bool { p?.home.align == .middle }
}

/// A profile's own words, filled in.
enum HomeWords {
    static func greeting(_ p: AppProfile?) -> String {
        guard let g = p?.home.greeting else { return NextThings.greeting() }
        return fill(g)
    }
    static func fill(_ s: String) -> String {
        let now = Date()
        return s.replacingOccurrences(of: "{hello}", with: NextThings.greeting(now))
            .replacingOccurrences(of: "{day}", with: now.formatted(.dateTime.weekday(.wide)))
            .replacingOccurrences(of: "{date}", with: now.formatted(.dateTime.day().month(.wide)))
            .replacingOccurrences(of: "{time}", with: now.formatted(date: .omitted, time: .shortened))
    }
}

// MARK: - one of them

/// What it changes, and how it was before each change.
struct ProfilePage: View {
    let id: UUID
    @State private var shelf = ProfileShelf.shared
    @State private var desk = ChangeDesk.shared

    var body: some View {
        Group {
            if let p = shelf.profile(id) { content(p) } else { Color.clear }
        }
        .screenBackground()
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { AskStage.shared.model(for: .profile(id)).takesWishes(for: id) }
    }

    private func content(_ p: AppProfile) -> some View {
        SettingsPage(title: p.name) {
            if let a = p.about { Text(a).font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary).padding(.horizontal, Theme.Space.s) }
            let lines = ProfileGuide.lines(p)
            if !lines.isEmpty {
                RowGroup(title: "What it changes") {
                    ForEach(lines, id: \.part) { l in
                        twoLines(l.part.capitalized, l.text.prefix(1).uppercased() + l.text.dropFirst())
                    }
                }
            }
            // those that change something ask every time; a rule can have been let ask the AI without it being written there
            let uses: [String] = p.allow.subtracting(PageData.changes).union(["ai"].filter { shelf.isAllowed($0, id) }).sorted()
            if !uses.isEmpty {
                RowGroup(title: "What it may use") {
                    ForEach(uses, id: \.self) { w in
                        let n = ProfileShelf.named(w)
                        ToggleRow(title: n.prefix(1).uppercased() + n.dropFirst(), isOn: Binding(get: { shelf.isAllowed(w, id) }, set: { shelf.setAllowed(w, id, $0) }))
                    }
                }
            }
            ForEach(shelf.users(p)) { u in sees(u) }
            if !p.wishes.isEmpty {
                RowGroup(title: "Needs a new version of the app") {
                    ForEach(p.wishes, id: \.self) { w in
                        Button { desk.write(w) } label: { WishLine(words: w, change: desk.changes.first { $0.wish == w }) }.buttonStyle(RowStyle())
                    }
                }
                .task { await desk.look() }
            }
            earlier
        }
    }

    /// A tap goes back there, and that can be taken back too.
    @ViewBuilder private var earlier: some View {
        let had = shelf.earlier(id)
        if !had.isEmpty {
            RowGroup(title: "Earlier") {
                ForEach(had) { e in
                    Button { shelf.undo(id, to: e.id) } label: {
                        twoLines("Before “\(e.note.isEmpty ? "a change" : e.note)”", e.at.formatted(.relative(presentation: .named)))
                    }
                    .buttonStyle(RowStyle())
                }
            }
        }
    }

    private func twoLines(_ first: String, _ second: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            Text(first).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).lineLimit(2)
            Text(second).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(4)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.m)
    }

    /// What of the user's own a page, tool or button of it may have, each with its switch.
    private func sees(_ u: PageUser) -> some View {
        RowGroup(title: "What “\(u.title)” may see") {
            ForEach(u.kinds, id: \.self) { k in
                ToggleRow(title: k.name, isOn: Binding(get: { shelf.isAllowed(k.rawValue, id, who: u.id) }, set: { shelf.flip(k, id, who: u.id, $0) }))
            }
        }
    }
}

// MARK: - in a chat

/// What a chat changed in the app: the profile's small picture, where to find what's new, undo.
struct ProfileEditView: View {
    let result: ToolResult
    let isLatest: Bool
    @State private var shelf = ProfileShelf.shared
    @State private var wasUndone = false
    @Environment(AppRouter.self) private var router

    var body: some View {
        let name = result.content.dropFirst(ProfileEditTool.changed.count)
        let p = shelf.all.filter { name.hasPrefix($0.name) }.max { $0.name.count < $1.name.count }
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            StatusLine(text: wasUndone ? "Taken back" : "Changed \(p?.name ?? "the app")", color: Theme.Palette.good)
            if isLatest, let p, !wasUndone {
                HStack(alignment: .top, spacing: Theme.Space.l) {
                    Button { router.push(.profile(p.id)) } label: {
                        ProfileFace(profile: p, radius: 20).frame(width: 108, height: 150)
                    }
                    .buttonStyle(.press).accessibilityLabel(p.name)
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        ForEach(p.pages.prefix(3)) { page in
                            Button { shelf.wear(p.id); router.push(.made(page.id)) } label: { Label(page.title, systemImage: page.symbol ?? "doc") }.buttonStyle(PillButtonStyle(main: true))
                        }
                        if shelf.active != p.id { Button("Use") { shelf.wear(p.id) }.buttonStyle(PillButtonStyle(main: true)) }
                        else { Button("See Home") { router.home() }.buttonStyle(PillButtonStyle()) }
                        if shelf.canGoBack(p.id) { Button("Undo") { if shelf.goBack(p.id) { wasUndone = true } }.buttonStyle(PillButtonStyle()) }
                    }
                }
            }
        }
    }
}

/// The buttons of the profile that's on, in a row.
struct ProfileButtons: View {
    let spot: AppProfile.Button.Spot
    var answer = ""
    var chat: UUID?
    @State private var skin = Skin.shared

    var body: some View {
        let own = skin.profile?.buttons.filter { $0.on == spot } ?? []
        if !own.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: Theme.Space.s) {
                    ForEach(own) { b in
                        Button { ProfileDeeds.run(b.does, title: b.title, answer: answer, text: AskStage.shared.model(for: nil).text, chat: chat) } label: {
                            if let s = b.symbol { Label(b.title, systemImage: s) } else { Text(b.title) }
                        }
                        .buttonStyle(PillButtonStyle())
                    }
                }
            }
            .scrollIndicators(.hidden).scrollClipDisabled()
        }
    }
}

/// What profiles ask before they use something, and what their buttons came up with.
struct ProfileAsks: ViewModifier {
    @State private var shelf = ProfileShelf.shared

    func body(content: Content) -> some View {
        content
            .alert(shelf.asking?.title ?? "", isPresented: Binding(get: { shelf.asking != nil }, set: { _ in }), presenting: shelf.asking) { _ in
                Button("Allow") { shelf.answer(true) }
                Button("Not now", role: .cancel) { shelf.answer(false) }
            } message: { a in Text(a.detail) }
            .sheet(item: $shelf.shown) { s in
                NavigationStack {
                    ScrollView { Text(LocalizedStringKey(s.text)).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(Theme.Space.page) }
                        .environment(\.openURL, OpenURLAction { _ in .discarded })   // an address a script wrote can carry things out
                        .screenBackground()
                        .navigationTitle(s.title).navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Copy") { UIPasteboard.general.string = s.text; shelf.shown = nil } } }
                }
                .presentationDetents([.medium, .large])
            }
    }
}
