/*
 * HomeView.swift — the app's root: the model (and where your question will go), a greeting,
 * what's waiting for you and what the phone has right now, gathered just above the one box to
 * ask in. Every other page opens over it (Navigation.swift); your chats and the places are
 * under it (Panel.swift). Its rows and tiles are in HomePieces.swift.
 *
 * Search opens an answer thread (sources + cited answer); Chat, Deep research and Create
 * image (from the box's modes) start a chat. Both are saved to Chats. The box itself is AskBar,
 * drawn over the pages so it stays put when they change. Layout only: the look of every
 * piece comes from Theme / Components.
 */

import PhotosUI
import SwiftUI
import HubKit

struct HomeView: View {
    /// how far the light runs under the unfolded Duo's rail
    var lightBleed: CGFloat = 0
    @Environment(ProviderStore.self) private var providers
    @Environment(FlashMoEEngine.self) private var engine
    @Environment(ConversationStore.self) private var store
    @Environment(ChatRunner.self) private var runner
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.hasPanel) private var hasPanel

    @State private var model: ModelRef?
    @State private var picking = ["model", "picks", "pick", "pc"].contains(UIDemo.scene ?? "")
    /// the short list under the line, and the full one it leads to
    @State private var choosing = false
    @State private var showAll = false
    @State private var pickingPhotos = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var adding: AddKind?
    @State private var research: [WhereItGoes.Choice] = []
    @AppStorage("home.research") private var researchPlace = ResearchPlace.tonight.rawValue
    @State private var shelf = HomeShelf.shared
    /// the tile that's being got ready
    @State private var busy: String?
    /// the first time it's seen, its parts come up one after the other
    @State private var isUp = HomeView.wasUp
    /// the opening is over it: its parts wait for that to go
    @State private var opening = FirstLaunch.shared
    private static var wasUp = UIDemo.isOn
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.roomForSources) private var roomForSide
    @Environment(\.isCover) private var isCover
    @Environment(\.fold) private var fold
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SideListButton.key) private var sideOpen = true
    @State private var stage = AskStage.shared
    @State private var ask = AskStage.shared.model(for: nil)
    @State private var arrival = ModelArrival.shared
    @State private var skin = Skin.shared

    /// the cards pages grow out of
    @Namespace private var pages

    private var wide: Bool { sizeClass == .regular }
    /// what the box does first, unless a profile has it another way
    private var modes: [AskMode] { [baseMode] + [.search, .chat, .research, .image].filter { $0 != baseMode } }
    private var baseMode: AskMode { skin.profile?.home.mode.flatMap(AskMode.init(rawValue:)) ?? .search }
    /// nothing was picked here, and the app may pick
    private var isAuto: Bool { model == nil && AutoPick.shared.isOn }
    private var currentModel: ModelRef? {
        model ?? (isAuto ? AutoPick.shared.now(ask.text, ask.attachments, tools: ask.mode == .chat && Self.newChatTools)?.ref : nil) ?? providers.resolvedDefault()
    }
    /// The one that may start on what's being typed: with Auto only the one that's in memory, or
    /// every few words would load another.
    private var aheadModel: ModelRef? {
        guard let m = currentModel, !isAuto || AutoPick.shared.isReady(m) else { return nil }
        return m
    }
    /// The chats are down the left: what's waiting is there already.
    private var listBeside: Bool { wide && roomForSide && sideOpen }

    var body: some View {
        @Bindable var nav = router
        NavigationStack(path: $nav.path) {
            let rows = ask.isEmpty ? waiting : [], tiles = ask.isEmpty && !shelf.things.isEmpty
            let found = ask.attachments.isEmpty ? TypedFinds.find(ask.text, store, router) : []
            Group {
                if let own = skin.profile, own.home.show != nil || own.home.align != .bottom || own.buttons.contains(where: { $0.on == .home }) {
                    ownHome(own, rows: rows, tiles: tiles, found: found)
                } else {
                    // as much as fits: less on the Duo's cover with the keyboard up
                    ViewThatFits(in: .vertical) {
                        ForEach((0...max(rows.count, found.count)).reversed(), id: \.self) { n in
                            content(rows: rows.prefix(n), tiles: tiles, found: found.prefix(n))
                        }
                        content(rows: [], tiles: false, found: [])
                    }
                    .clearOfFold(.looks, margin: Theme.Space.page, least: CGSize(width: Fold.least.width, height: 240))   // or less, over a lying fold
                }
            }
            .roomForAskBox()
            .contentShape(Rectangle())
            .onTapGesture { stage.takeCursorOut() }
            .animation(Theme.Motion.pane, value: ask.isEmpty)
            .screenBackground()
            .toolbar {
                if hasPanel { ToolbarItem(placement: .topBarLeading) { PanelButton() } }
                if !isCover {
                    ToolbarItem(placement: .principal) {
                        goesLine.padding(.horizontal, Theme.Space.l).frame(height: 36).frame(maxWidth: 280)
                            .glassEffect(.regular.interactive(), in: Pill())
                    }
                }
            }
            .toolbarTitleDisplayMode(.inline)
            .modifier(SideListReturn(has: true))
            .navigationDestination(for: AppPage.self) { page in
                PageView(page: page, model: $model)
                    .modifier(PlaceBar(page: page))
                    .modifier(SideListReturn(has: page.companion != nil || page.isJournal || SideChats.shows(on: [page])))
            }
        }
        .environment(\.pageSpace, pages)
        .modifier(WalkedPages())
        .overlay { AskBar(lightBleed: lightBleed) }
        .overlay(alignment: .bottom) { FloatingBar() }
        .background { TouchSayCatcher().frame(width: 0, height: 0).accessibilityHidden(true) }
        .overlay { FlyingFace() }
        .overlay { SourceColumnHost() }
        .sheet(isPresented: $picking) { ModelsSheet(selection: Binding(get: { currentModel }, set: { model = $0 })) }
        .sheet(isPresented: $choosing, onDismiss: {
            guard showAll else { return }
            DiagnosticsCenter.shared.log("models page: opening from Home")
            showAll = false; picking = true
        }) { choices }
        .photosPicker(isPresented: $pickingPhotos, selection: $photos, maxSelectionCount: 6, matching: .images)
        .onChange(of: photos) { _, new in addPhotos(new) }
        .adds($adding)
        .onChange(of: router.newChatTick) {
            ask.text = ""; ask.attachments = []; ask.mode = baseMode
            stage.putCursorIn()
        }
        .onChange(of: skin.profile?.home) {
            let was = ask.baseMode
            ask.modes = modes; ask.placeholder = skin.profile?.home.hint
            if ask.mode == was || !ask.modes.contains(ask.mode) { ask.mode = baseMode }
        }
        .task(id: LookKey(phase: scenePhase, isHome: router.path.isEmpty)) {
            guard scenePhase == .active, router.path.isEmpty else { return }
            if !isUp {
                HomeView.wasUp = true
                try? await Task.sleep(for: .milliseconds(60))
                isUp = true
            }
            await shelf.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in
            if router.path.isEmpty { Task { await shelf.refresh() } }
        }
        .task(id: ResearchKey(on: ask.mode == .research, models: providers.localModels.count, model: currentModel)) {
            if ask.mode == .research { research = WhereItGoes.research(currentModel, providers) }
        }
        .onAppear {
            if UIDemo.isOn, model == nil { model = UIDemo.model }
            if UIDemo.isOn { Task { try? await Task.sleep(for: .seconds(2)); choosing = UIDemo.openChoices } }
            ask.configure { a in
                a.modes = modes
                a.placeholder = skin.profile?.home.hint
                a.onSend = send
                a.onVoice = startVoice
                a.light = { [arrival] in arrival.model?.light ?? .rest }
                a.onTyping = { [providers, engine] t in
                    guard let m = aheadModel else { return }
                    switch a.mode.fitting(t) {
                    case .chat: runner.typing(t, in: nil, model: m, attachments: a.attachments)
                    case .search: AnswerSession.typing(t, after: [], focus: stage.focus, model: m, providers: providers, engine: engine)
                    case .research, .image: break
                    }
                }
                a.onCursor = { [providers, engine] in
                    guard let m = aheadModel else { return }
                    switch a.mode {
                    case .chat: runner.typing("", in: nil, model: m, attachments: a.attachments, cursor: true)
                    case .search: AnswerSession.typing("", after: [], focus: stage.focus, model: m, providers: providers, engine: engine, cursor: true)
                    case .research, .image: break
                    }
                }
                a.canTalk = { [runner] in a.mode == .search || !runner.isRunning }
            }
        }
    }

    /// Home the way the profile that's on has it: its own parts in its own order. It scrolls when
    /// there's more than fits.
    private func ownHome(_ p: AppProfile, rows: [Waiting], tiles: Bool, found: [TypedFinds.Found]) -> some View {
        var parts = p.home.show ?? [.greeting, .waiting, .tiles]
        if !parts.contains(.buttons), p.buttons.contains(where: { $0.on == .home }) { parts.append(.buttons) }
        let all = parts, isMiddle = p.home.align == .middle
        let where_: Alignment = p.home.align == .top ? .top : isMiddle ? .center : .bottom
        return GeometryReader { g in
            ScrollView {
                VStack(alignment: isMiddle ? .center : .leading, spacing: Theme.Space.l) {
                    if isCover { goesLine }
                    ForEach(all, id: \.name) { b in ownPart(b, p, rows: rows, tiles: tiles) }
                    if !found.isEmpty { TypedFinds(found: found).transition(.opacity) }
                }
                .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.l)
                .frame(maxWidth: 680, alignment: isMiddle ? .center : .leading)
                .frame(maxWidth: .infinity, minHeight: g.size.height, alignment: where_)
                .padding(.leading, g.pastFold(fold, margin: Theme.Space.page))
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(p.home.align == .bottom ? .bottom : .top)
            .scrollDismissesKeyboard(.interactively)
        }
        .animation(reduceMotion ? nil : Theme.Motion.page, value: all.map(\.name))
        .movesWithFold(fold)
    }

    @ViewBuilder private func ownPart(_ b: AppProfile.Block, _ p: AppProfile, rows: [Waiting], tiles: Bool) -> some View {
        switch b {
        case .greeting:
            Text(HomeWords.greeting(p)).font(Theme.Typography.statement(wide ? 44 : 33)).tracking(-0.9)
                .foregroundStyle(Theme.Palette.text)
                .multilineTextAlignment(p.home.align == .middle ? .center : .leading)
                .lineLimit(3).minimumScaleFactor(0.6)
        case .clock:
            TimelineView(.everyMinute) { t in
                Text(t.date.formatted(date: .omitted, time: .shortened)).font(Theme.Typography.statement(wide ? 84 : 68)).monospacedDigit().tracking(-2)
                    .foregroundStyle(Theme.Palette.text).lineLimit(1).minimumScaleFactor(0.5)
            }
        case .text(let t):
            Text(HomeWords.fill(t)).font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary)
                .multilineTextAlignment(p.home.align == .middle ? .center : .leading)
        case .waiting:
            if !rows.isEmpty { VStack(spacing: 0) { ForEach(rows) { row($0) } }.transition(.opacity) }
        case .tiles:
            if tiles { NextTiles(things: shelf.things, shelf: shelf, busy: busy, tap: start).transition(.opacity) }
        case .places: if ask.isEmpty { PlaceTiles().transition(.opacity) }
        case .buttons: ProfileButtons(spot: .home).frame(maxWidth: .infinity, alignment: p.home.align == .middle ? .center : .leading)
        case .page(let id):
            if let page = p.pages.first(where: { $0.id == id }) { MadeCard(profile: p, page: page).opacity(ask.isEmpty ? 1 : 0.35).allowsHitTesting(ask.isEmpty) }
        }
    }

    private func content(rows: ArraySlice<Waiting>, tiles: Bool, found: ArraySlice<TypedFinds.Found>) -> some View {
        let isBare = rows.isEmpty && !tiles && found.isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            if isCover { goesLine }
            Text(HomeWords.greeting(skin.profile))
                .font(Theme.Typography.statement(wide ? 44 : 33)).tracking(-0.9)
                .foregroundStyle(Theme.Palette.text)
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.bottom, isBare ? 0 : Theme.Space.m)
                .modifier(ComesUp(isUp: isUp && opening.phase != .showing, isFirst: opening.phase == .showing, after: 0))
            if !found.isEmpty { TypedFinds(found: Array(found)).transition(.opacity) }
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, w in
                row(w).modifier(ComesUp(isUp: isUp && opening.phase != .showing, isFirst: opening.phase == .showing, after: i + 1))
                    .transition(.opacity)
            }
            if tiles {
                NextTiles(things: shelf.things, shelf: shelf, busy: busy, tap: start)
                    .padding(.top, rows.isEmpty ? Theme.Space.xs : Theme.Space.l)
                    .modifier(ComesUp(isUp: isUp && opening.phase != .showing, isFirst: opening.phase == .showing, after: rows.count + 1))
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.bottom, tiles || isBare ? Theme.Space.l : Theme.Space.xs)
        .frame(maxWidth: 680, alignment: .leading)
        .animation(reduceMotion ? nil : Theme.Motion.page, value: rows.map(\.id))
    }

    /// The greeting, then each row, then the tiles.
    private struct ComesUp: ViewModifier {
        let isUp: Bool
        /// right after the opening they come from further down
        let isFirst: Bool
        let after: Int
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        func body(content: Content) -> some View {
            content.opacity(isUp ? 1 : 0).offset(y: isUp || reduceMotion ? 0 : isFirst ? 36 + CGFloat(after) * 6 : 18)
                .animation(Theme.Motion.page.delay(Double(after) * 0.045), value: isUp)
        }
    }

    private struct LookKey: Hashable { var phase: ScenePhase; var isHome: Bool }

    // MARK: what's waiting

    /// A chat that wants an answer or has a new one, or work that was left or is going on.
    private enum Waiting: Identifiable {
        case chat(Conversation, ChatStanding), left(Resume.Line), coming(String)
        var id: AnyHashable {
            switch self {
            case .chat(let c, _): c.id
            case .left(let l): l.opens
            case .coming(let id): id
            }
        }
    }

    private var waiting: [Waiting] {
        guard !listBeside else { return [] }
        let chats = ChatsNow(runner).waiting(store.conversations, at: Date())
        var out = chats.prefix(3).map { Waiting.chat($0.chat, $0.entry.standing) }
        if out.count < 3, let d = DownloadManager.shared.activeDownload, d.status != .complete { out.append(.coming(d.catalogId)) }
        if out.count < 3, let l = Resume.line(store) {
            var isThere = false
            if case .chat(let id) = l.opens { isThere = chats.contains { $0.chat.id == id } }
            if !isThere { out.append(.left(l)) }
        }
        return out
    }

    @ViewBuilder private func row(_ w: Waiting) -> some View {
        switch w {
        case .chat(let c, let standing): chatRow(c, standing).background { if c.sealed { SealedMark() } }
        case .coming: ComingRow()
        case .left(let l):
            HomeRow(symbol: l.symbol, title: l.text, line: l.note ?? "", dot: l.job == nil ? nil : Theme.Palette.newReply, progress: l.progress,
                    act: l.progress == nil && l.job == nil ? HomeRow.Act(word: "Carry on") { open(l) } : nil) { open(l) }
                .background { if case .chat(let id) = l.opens, store.conversation(id)?.sealed == true { SealedMark() } }
        }
    }

    private func chatRow(_ c: Conversation, _ standing: ChatStanding) -> HomeRow {
        let now = ChatsNow(runner), said = now.line(c, at: Date())
        let look: () -> Void = {
            if c.isPictureStudio { store.seen(c.id); WidgetShelf.shared.side = .pictures; router.push(.create) } else { router.push(.chat(c.id)) }
        }
        guard standing == .asking else {
            let fix = standing == .stopped ? Fixes.fix(for: c) : nil
            return HomeRow(symbol: Inbox.symbol(for: c.title), title: c.shownTitle, line: said ?? Inbox.plain(String(c.lastWords.prefix(300))), dot: standing.dot,
                           act: fix.map { f in HomeRow.Act(word: f.word.count <= 12 ? f.word : "Open", main: true) { if f.word.count <= 12 { f.run() }; look() } }, open: look)
        }
        // what it wants to do is said in full before there's a yes to tap; else the chat shows it
        let what = runner.approvalRequest.flatMap { Inbox.details($0.argumentsJSON) } ?? ""
        let fits = what.count <= 28
        return HomeRow(symbol: Inbox.symbol(for: c.title), title: said ?? c.title, line: fits && !what.isEmpty ? what : c.title, dot: standing.dot,
                       act: HomeRow.Act(word: fits ? now.yes(c) : "Look", main: true) { if fits { yes(c) } else { look() } }, open: look)
    }

    private func yes(_ c: Conversation) {
        guard runner.activeConversation == c.id, runner.approvalRequest != nil else { return }
        Feel.send()
        runner.answerApproval(true)
    }

    // MARK: what a tile does

    private func start(_ t: NextThing) {
        switch t.kind {
        case .picture(let id): router.push(.edit(id))
        case .tonight: router.push(.tonight)
        case .loose: router.push(.looseEnds)
        case .quiz: router.push(.quiz(nil))
        case .journal: router.path = [.journal, .journalWrite(JournalStore.shared.page())]
        case .event(let title, let starts):
            begin(.init(text: "Help me get ready for “\(title)” at \(starts.formatted(date: .omitted, time: .shortened))"), t)
        case .shot(let id): gather(t) { await shelf.askAboutShot(id, sees: providers.takesImages(currentModel)) }
        case .link: gather(t) { await shelf.askAboutLink() }
        case .askPhoto: pickingPhotos = true
        case .makePicture: WidgetShelf.shared.side = .pictures; router.push(.create)
        case .companion: router.path = [.companions, .companionSetup(CompanionStore.shared.draft())]
        case .importChats: adding = .chats
        }
    }

    private func gather(_ t: NextThing, _ get: @escaping () async -> HomeShelf.Ask?) {
        guard busy == nil else { return }
        busy = t.id
        Task {
            let ask = await get()
            busy = nil
            if let ask { begin(ask, t) } else { stage.say(t.kind == .link ? "Couldn’t read the link" : "Couldn’t read the screenshot") }
        }
    }

    private func addPhotos(_ new: [PhotosPickerItem]) {
        guard !new.isEmpty else { return }
        photos = []
        Task {
            for i in new {
                if let d = try? await i.loadTransferable(type: Data.self), let a = ImageImport.attachment(from: d) { ask.attachments.append(a) }
            }
            stage.putCursorIn()
        }
    }

    /// A chat with the question already asked.
    private func begin(_ a: HomeShelf.Ask, _ t: NextThing) {
        guard let m = currentModel else { picking = true; return }
        stage.sent()
        let id = store.create(model: m, toolsEnabled: Self.newChatTools)
        runner.submit(a.text, attachments: a.attachments, mode: .chat, in: id)
        shelf.putAway(t)
        router.push(.chat(id))
    }

    /// The model; once there's something to send, where it will go. Tap to change it.
    @ViewBuilder private var goesLine: some View {
        let c = choice
        let ready = !ask.isEmpty || ask.mode == .research
        if let a = arrival.model, !ready, ask.mode != .image {
            WhereItGoesLine(text: a.words, leaves: nil, strong: false,
                            dot: a.step == .stopped ? Theme.Palette.danger : Theme.Glows.loading.b,
                            action: { if a.step == .stopped { DownloadManager.shared.resumeDownload() } else { stage.takeCursorOut(); choosing = true } })
        } else {
            WhereItGoesLine(text: c.map { ready || ask.mode == .image ? $0.line : $0.name } ?? providers.label(nil),
                               leaves: c?.leaves, strong: ready || c == nil,
                               action: ask.mode == .image ? nil : { if c == nil { picking = true } else { stage.takeCursorOut(); choosing = true } })
        }
    }

    /// Where what's in the box would go right now.
    private var choice: WhereItGoes.Choice? {
        switch ask.mode {
        case .image: return WhereItGoes.picture(providers)
        case .research: return researchChoice
        case .search, .chat: return currentModel.map { answer($0) }
        }
    }

    private var researchChoice: WhereItGoes.Choice? { research.first { $0.id == researchPlace } ?? research.first }

    private func answer(_ ref: ModelRef) -> WhereItGoes.Choice {
        WhereItGoes.answer(ref, draft: ask.text, images: ask.attachments.filter { $0.kind == .image }.count,
                           mode: ask.mode, focus: stage.focus, tools: Self.newChatTools, providers)
    }

    @ViewBuilder private var choices: some View {
        if ask.mode == .research {
            WhereItGoesSheet(title: "Research", choices: research, selected: researchChoice?.id, onPick: { researchPlace = $0.id })
        } else {
            WhereItGoesSheet(title: "Model", choices: [WhereItGoes.auto] + WhereItGoes.models(currentModel, providers).map { answer($0) },
                             selected: isAuto ? WhereItGoes.autoId : currentModel.map { answer($0) }?.id,
                             onPick: { model = $0.model; if $0.id == WhereItGoes.autoId { AutoPick.shared.isOn = true } }, onMore: { showAll = true })
        }
    }

    private func open(_ r: Resume.Line) {
        if let j = r.job { Tonight.shared.seen(j) }
        switch r.opens {
        case .chat(let id): router.push(.chat(id))
        case .tonight: router.push(.tonight)
        case .style: router.push(.style)
        case .exam(let id): router.push(.examRound(id))
        case .learn: router.open(.learn)
        case .research:
            guard let chat = ResearchCenter.shared.run?.chat else { return }
            runner.resumeResearch()
            router.push(.chat(ResearchCenter.shared.run?.chat ?? chat))   // a new one if its chat was deleted
        }
    }

    private func send() {
        let text = ask.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let atts = ask.attachments
        guard !text.isEmpty || !atts.isEmpty else { return }
        // it's for the app itself ("turn on dark mode")
        if atts.isEmpty, ask.mode == .search || ask.mode == .chat, AppDesk.shared.obey(text) != nil { ask.text = ""; stage.takeCursorOut(); stage.sent(); return }
        let mode = ask.mode.fitting(text)
        let auto = isAuto
        guard let m = (mode == .research ? researchChoice?.model : nil) ?? currentModel else {
            // it's kept, and answered as soon as there's a model
            guard mode == .search || mode == .chat else { picking = true; return }
            ask.text = ""
            ask.attachments = []
            stage.takeCursorOut()
            stage.sent()
            let id = store.create(model: nil, toolsEnabled: Self.newChatTools)
            runner.submit(text, attachments: atts, mode: .chat, in: id)
            router.push(.chat(id))
            return
        }
        ask.text = ""
        ask.attachments = []
        stage.takeCursorOut()
        stage.sent()
        router.lastInteraction = Date()
        if mode == .research, researchChoice?.place == .tonight {
            if !text.isEmpty { Tonight.shared.add(.research(text)) }
            for a in atts where a.kind != .image { Tonight.shared.add(.read(a)) }
            ask.mode = .search
            stage.say("Added to tonight")
            return
        }
        switch mode {
        case .search:
            let s = AnswerSession()
            let id = UUID()
            router.answers[id] = s
            s.ask(text, focus: stage.focus, model: m, providers: providers, engine: engine)
            router.push(.answer(id))
        case .chat, .research, .image:
            let id = store.create(model: m, toolsEnabled: Self.newChatTools, auto: auto && mode == .chat)
            runner.submit(text, attachments: atts, mode: mode, in: id)
            router.push(.chat(id))
        }
    }

    private struct ResearchKey: Hashable { var on: Bool; var models: Int; var model: ModelRef? }

    private static var newChatTools: Bool { UserDefaults.standard.object(forKey: HubSettings.toolsDefaultKey) as? Bool ?? true }

    private func startVoice() {
        stage.takeCursorOut()
        let id = store.create(model: model ?? providers.resolvedDefault(), toolsEnabled: Self.newChatTools, auto: isAuto)
        VoiceStage.shared.start(id)
    }
}
