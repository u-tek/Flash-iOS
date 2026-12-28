/*
 * ProfilesView.swift — your versions of the app, each as a small picture of Home the way it
 * looks there. A tap puts one on; the box at the bottom makes a new one from what you say.
 * A profile's own page: what it changes, what it may use, what each of its pages may see of the
 * user's own, how it was before.
 */

import SwiftUI
import UniformTypeIdentifiers
import HubKit

struct ProfilesView: View {
    @State private var shelf = ProfileShelf.shared
    @State private var stage = AskStage.shared
    @State private var importing = false
    @State private var naming: AppProfile?
    @State private var name = ""
    @State private var deleting: AppProfile?
    @Environment(AppRouter.self) private var router
    @Environment(\.isCover) private var cover
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var ask: AskModel { stage.model(for: .profiles) }

    var body: some View {
        ScrollView {
            let across = cover || sizeClass == .regular ? 4 : 2
            FoldGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Space.l), count: across), count: across, gap: Theme.Space.l, spacing: Theme.Space.xl) {
                card(nil)
                ForEach(shelf.all) { p in
                    card(p).contextMenu {
                        Button("Change", systemImage: "wand.and.stars") { ProfileChat.open(p.id) }
                        Button("Rename", systemImage: "pencil") { name = p.name; naming = p }
                        Button("Duplicate", systemImage: "plus.square.on.square") { shelf.copy(p.id) }
                        if let f = shelf.file(p.id) { ShareLink(item: f) { Label("Share", systemImage: "square.and.arrow.up") } }
                        Button("Delete", systemImage: "trash", role: .destructive) { deleting = p }
                    }
                }
            }
            .padding(.horizontal, Theme.Space.page).padding(.top, Theme.Space.m)
            .animation(Theme.Motion.page, value: shelf.all.map(\.id))
        }
        .scrollIndicators(.hidden)
        .roomForAskBox()
        .screenBackground()
        .navigationTitle("Profiles")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { importing = true } label: { Image(systemName: "square.and.arrow.down") }.accessibilityLabel("Add one from a file")
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { r in
            guard case .success(let u) = r else { return }
            let open = u.startAccessingSecurityScopedResource()
            defer { if open { u.stopAccessingSecurityScopedResource() } }
            stage.say(shelf.take(u) == nil ? "That isn’t a profile" : "Added")
        }
        .alert("Name", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $name)
            Button("Save") { if let p = naming { shelf.rename(p.id, name) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let p = deleting { withAnimation(Theme.Motion.page) { shelf.delete(p.id) } } }
        } message: { Text("Its pages and what they keep go too.") }
        .onAppear(perform: fillAskBox)
    }

    private func fillAskBox() {
        ask.configure { a in
            a.modes = [.chat]; a.mode = .chat
            a.placeholder = "How should the app be?"
            a.photosOnly = true
            a.onSend = {
                let text = a.text, atts = a.attachments
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !atts.isEmpty else { return }
                a.text = ""; a.attachments = []
                stage.takeCursorOut(); stage.sent()
                // "I wish the app was calmer" is for a profile here
                if atts.isEmpty, AppWish.read(text) == nil, AppDesk.shared.obey(text) != nil { return }
                ProfileChat.begin(text.isEmpty ? "Make the app look like this picture" : text, atts)
            }
            a.onVoice = {
                stage.takeCursorOut()
                let id = shelf.create()
                VoiceStage.shared.start(ProfileChat.chat(id))
            }
            a.canTalk = { !HubServices.shared.runner.isRunning }
            a.chips = { typing in typing ? [] : Self.ideas.map { i in AskChip(title: i.title) { ProfileChat.begin(i.says) } } }
        }
    }

    /// A tap makes one of these.
    static let ideas: [(title: String, says: String)] = [
        ("Warm paper", "Make the app feel like a warm paper notebook: cream pages, brown ink, a serif, soft corners."),
        ("Green terminal", "Make the app look like an old green terminal: black, monospaced, square corners, scan lines, no animations."),
        ("Only what I need", "Strip the app down to the least: no tiles, no greeting, only the ask box and a clock on Home, and hide the places I use least: Companions, Tonight and Browser."),
        ("A habit page", "Add a page where I tick off habits each day and see my streaks, put it on Home as a card and among the places."),
        ("My week", "Make a page with my week: what’s on in my calendar, my open reminders and my mood from the journal. Put it on Home as a card and among the places."),
        ("For studying", "Make a study version of the app: calm colours, a focus timer page on Home, short clear answers, and a button under answers that quizzes me on it."),
    ]

    /// `nil`: the app as it came.
    private func card(_ p: AppProfile?) -> some View {
        let isOn = shelf.active == p?.id
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        return VStack(alignment: .leading, spacing: Theme.Space.s) {
            Button { shelf.wear(p?.id) } label: {
                ProfileFace(profile: p, picture: p.flatMap { $0.id == shelf.active ? Skin.shared.picture : shelf.picture($0.id) })
                    .aspectRatio(cover ? 0.9 : 0.72, contentMode: .fit)
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(isOn ? Theme.Palette.text : Theme.Palette.hairline, lineWidth: isOn ? 2.5 : 1) }
                    .overlay(alignment: .topTrailing) { if let p, shelf.painting.contains(p.id) { ProgressView().controlSize(.small).padding(Theme.Space.m) } }
                    .contentShape(shape)
            }
            .buttonStyle(.press)
            .accessibilityLabel(p?.name ?? "Standard").accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
            Button { if let p { router.push(.profile(p.id)) } else { shelf.wear(nil) } } label: {
                HStack(spacing: Theme.Space.xs) {
                    Text(p?.name ?? "Standard").font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).lineLimit(1)
                    Spacer(minLength: 0)
                    if p != nil { Image(systemName: "ellipsis").foregroundStyle(Theme.Palette.textSecondary).accessibilityHidden(true) }
                }
                .frame(minHeight: 32).contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityHint(p == nil ? "" : "Shows what it changes")
        }
    }
}

/// Home, small, the way it looks with a profile: its page, its type, its corners, its light.
struct ProfileFace: View {
    let profile: AppProfile?
    var picture: UIImage?
    /// for a profile's own mode, light or dark
    private var scheme: ColorScheme? { profile?.settings["look.scheme"]?.stringValue == "dark" ? .dark : profile?.settings["look.scheme"]?.stringValue == "light" ? .light : nil }
    @Environment(\.colorScheme) private var now

    var body: some View {
        let look = profile?.look ?? .init(), c = Skin.paint(look)
        let text = c[.text] ?? Theme.Base.text, card = c[.surface] ?? Theme.Base.surface, main = c[.prominent] ?? Theme.Base.prominent
        let glow = Skin.glow(look.glow) ?? Appearance.shared.glowColour.glow
        let r = 9 * CGFloat(look.corners), blocks = profile?.home.show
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

struct ProfilePage: View {
    let id: UUID
    @State private var shelf = ProfileShelf.shared
    @State private var stage = AskStage.shared
    @State private var desk = ChangeDesk.shared
    @State private var deleting = false
    @State private var showsEarlier = false
    @Environment(AppRouter.self) private var router
    private var ask: AskModel { stage.model(for: .profile(id)) }

    var body: some View {
        Group {
            if let p = shelf.profile(id) { content(p) } else { Color.clear }
        }
        .screenBackground()
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: fillAskBox)
    }

    private func content(_ p: AppProfile) -> some View {
        SettingsPage(title: p.name) {
            HStack(alignment: .top, spacing: Theme.Space.xl) {
                ProfileFace(profile: p, picture: shelf.picture(id)).frame(width: 128, height: 178)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.Palette.hairline) }
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    if let a = p.about { Text(a).font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary) }
                    Button(shelf.active == id ? "Turn off" : "Use") { shelf.wear(shelf.active == id ? nil : id) }
                        .buttonStyle(PillButtonStyle(main: shelf.active != id))
                    Button("Change") { ProfileChat.open(id) }.buttonStyle(PillButtonStyle())
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, Theme.Space.s)
            let lines = ProfileGuide.lines(p)
            if !lines.isEmpty {
                RowGroup(title: "What it changes") {
                    ForEach(lines, id: \.part) { l in
                        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                            Text(l.part.capitalized).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                            Text(l.text.prefix(1).uppercased() + l.text.dropFirst()).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(4)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.m)
                    }
                }
            }
            // those that change something ask every time; a rule can have been let ask the AI without it being written there
            let uses: [String] = p.allow.subtracting(PageData.changes).union(["ai"].filter { shelf.isAllowed($0, id) }).sorted()
            if !uses.isEmpty {
                RowGroup(title: "What it may use") {
                    ForEach(uses, id: \.self) { w in
                        let n = ProfileShelf.named(w)
                        Toggle(n.prefix(1).uppercased() + n.dropFirst(), isOn: Binding(get: { shelf.isAllowed(w, id) }, set: { shelf.setAllowed(w, id, $0) }))
                            .toggleStyle(InkSwitch()).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                            .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.s).frame(minHeight: RowSpace.height)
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
            let had = shelf.earlier(id)
            RowGroup {
                if !had.isEmpty {
                    ActRow(title: "Take back the last change", symbol: "arrow.uturn.backward") { if shelf.goBack(id) { stage.say("Back") } }
                    GoRow(title: "Earlier", value: "\(had.count)") { showsEarlier = true }
                }
                ActRow(title: "Duplicate") { if shelf.copy(id) != nil { stage.say("Duplicated") } }
                if let f = shelf.file(id) { ShareLink(item: f) { RowLine(title: "Share") {} }.buttonStyle(RowStyle()) }
                ActRow(title: "Delete", danger: true) { deleting = true }
            }
        }
        .confirmationDialog("Delete \(p.name)?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if !router.path.isEmpty { router.path.removeLast() }; shelf.delete(id) }
        } message: { Text("Its pages and what they keep go too.") }
        .sheet(isPresented: $showsEarlier) { EarlierSheet(id: id) }
    }

    /// What of the user's own a page, tool or button of it may have, each with its switch.
    private func sees(_ u: PageUser) -> some View {
        RowGroup(title: "What “\(u.title)” may see") {
            ForEach(u.kinds, id: \.self) { k in
                Toggle(k.name, isOn: Binding(get: { shelf.isAllowed(k.rawValue, id, who: u.id) }, set: { shelf.flip(k, id, who: u.id, $0) }))
                    .toggleStyle(InkSwitch()).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                    .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.s).frame(minHeight: RowSpace.height)
            }
        }
    }

    private func fillAskBox() {
        ask.configure { a in
            a.modes = [.chat]; a.mode = .chat
            a.placeholder = "Change anything"
            a.photosOnly = true
            a.onSend = {
                let text = a.text, atts = a.attachments
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !atts.isEmpty else { return }
                a.text = ""; a.attachments = []
                stage.takeCursorOut(); stage.sent()
                ProfileChat.begin(text, atts, for: id)
            }
            a.onVoice = { stage.takeCursorOut(); shelf.wear(id); VoiceStage.shared.start(ProfileChat.chat(id)) }
            a.canTalk = { !HubServices.shared.runner.isRunning }
        }
    }
}

/// How it was before each change: a tap goes back there, and that can be taken back too.
private struct EarlierSheet: View {
    let id: UUID
    @State private var shelf = ProfileShelf.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsPage(title: "Earlier") {
                RowGroup {
                    ForEach(shelf.earlier(id)) { e in
                        Button { shelf.goBack(id, to: e.id); dismiss() } label: {
                            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                                Text("Before “\(e.note.isEmpty ? "a change" : e.note)”").font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).lineLimit(2)
                                Text(e.at.formatted(.relative(presentation: .named))).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.m)
                        }
                        .buttonStyle(RowStyle())
                    }
                }
            }
            .screenBackground()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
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
                        ProfileFace(profile: p, picture: shelf.picture(p.id)).frame(width: 108, height: 150)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.Palette.hairline) }
                    }
                    .buttonStyle(.press).accessibilityLabel(p.name)
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        ForEach(p.pages.prefix(3)) { page in
                            Button { shelf.wear(p.id); router.push(.made(page.id)) } label: { Label(page.title, systemImage: page.symbol ?? "doc") }.buttonStyle(PillButtonStyle(main: true))
                        }
                        if shelf.active != p.id { Button("Use") { shelf.wear(p.id) }.buttonStyle(PillButtonStyle(main: true)) }
                        else { Button("See Home") { router.home() }.buttonStyle(PillButtonStyle()) }
                        if !shelf.earlier(p.id).isEmpty { Button("Undo") { if shelf.goBack(p.id) { wasUndone = true } }.buttonStyle(PillButtonStyle()) }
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
