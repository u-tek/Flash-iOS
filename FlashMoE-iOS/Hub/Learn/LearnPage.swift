/*
 * LearnPage.swift — the page of the teacher. The language is its title, with a menu; under it all the exercises (LearnList) and
 * everything that's been learned (LearnWall). Folded, the board stands over her words; opened, her words are on the left half
 * and the board is on the right one, and nothing lies on the fold. She's drawn over all of it (TeacherView) and goes where the
 * desk sends her.
 */

import HubKit
import SwiftUI

struct LearnPage: View {
    @Environment(\.crease) private var crease
    @Environment(\.fold) private var fold
    @Environment(\.roomForSources) private var room
    @Environment(AppRouter.self) private var router
    @State private var desk = LearnDesk.shared
    @State private var store = LearnStore.shared
    @State private var stage = AskStage.shared
    @State private var dictation = Dictation.shared
    @State private var ask = AskStage.shared.model(for: .learn)
    @State private var spots = LearnSpots()
    /// The list of the exercises is open.
    @State private var isChoosing = false
    @State private var talkHeight: CGFloat = 60
    /// The microphone wrote what's in the box.
    @State private var wasSpoken = false
    /// What was typed for her before Find took the box.
    @State private var draft = ""

    var body: some View {
        GeometryReader { g in page(LearnRoom(g, fold, crease, head: spots.frames["head"]?.maxY)) }
            .roomForAskBox(desk.hasAsk)
            .background { LearnLook.sheet.ignoresSafeArea() }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(room ? .hidden : .automatic, for: .navigationBar)
            .onAppear { fill(); desk.open() }
            .onDisappear { desk.leave() }
            .onChange(of: "\(desk.prompt) \(desk.study != nil)") { fill() }
            .onChange(of: ask.attachments.map(\.id)) { photo() }
            .onChange(of: dictation.isOn(ask)) { _, on in if on { wasSpoken = true; LearnVoice.stop() } }
            .onChange(of: ask.isEmpty) { _, empty in if empty, !dictation.isOn(ask) { wasSpoken = false } }
            .onChange(of: desk.isDown) { _, down in
                stage.takeCursorOut()
                if down { draft = ask.text; ask.text = "" } else { ask.text = draft; draft = "" }
            }
    }

    // MARK: the parts

    private func page(_ r: LearnRoom) -> some View {
        ZStack(alignment: .topLeading) {
            Group {
                if r.isWide { opened(r) } else { folded(r) }
                TeacherView(desk: desk, spots: spots, size: r.size, seat: seat(r), board: spots.frames["board"] ?? CGRect(x: 0, y: r.edge, width: r.size.width, height: 300))
            }
            .opacity(desk.isDown ? 0 : 1)
            .allowsHitTesting(!desk.isDown)
            .accessibilityHidden(desk.isDown)
            if desk.isDown { wall(r, LearnFind(ask.text)).transition(.opacity) }
            head
                .frame(width: r.isWide ? r.left : r.size.width, alignment: .leading)
                .offset(y: r.start)
        }
        .frame(width: r.size.width, height: r.size.height, alignment: .topLeading)
        .coordinateSpace(.named(LearnSpots.space))
        .environment(\.learnSpots, spots)
        .offset(y: -r.top)
        .onChange(of: r.isWide ? r.size.width - r.mid : 0, initial: true) { _, w in ask.column = w }
        .animation(Theme.Motion.page, value: r.isWide)
    }

    private func seat(_ r: LearnRoom) -> CGRect {
        let f = spots.frames["seat"] ?? CGRect(x: Theme.Space.page, y: r.size.height - 100, width: 0, height: 0), side: CGFloat = r.isWide ? 92 : 30
        return CGRect(x: f.minX, y: f.minY, width: side, height: side)
    }

    // MARK: the title, and what's behind it

    private var head: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            if let p = desk.pack {
                Menu { languages(p) } label: {
                    HStack(spacing: Theme.Space.m) {
                        Text(p.name).font(Theme.Typography.pageTitle).lineLimit(1).minimumScaleFactor(0.7)
                        Image(systemName: "chevron.down").font(Theme.Typography.heading)
                    }
                    .foregroundStyle(Theme.Palette.text)
                    .frame(minHeight: Theme.Size.iconButton)
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(.isHeader)
                Wrap(gap: Theme.Space.s) {
                    Button("Exercises", systemImage: "rectangle.on.rectangle") { stage.takeCursorOut(); isChoosing = true }
                        .buttonStyle(.pillQuiet)
                        .popover(isPresented: $isChoosing) { LearnList(desk: desk).presentationCompactAdaptation(.popover) }
                    Button("Words", systemImage: "text.alignleft") { withAnimation(Theme.Motion.page) { desk.isDown.toggle() } }
                        .buttonStyle(PillButtonStyle(main: desk.isDown))
                        .accessibilityAddTraits(desk.isDown ? .isSelected : [])
                }
                .opacity(desk.hasAsk ? 1 : 0)
                .disabled(!desk.hasAsk)
                .accessibilityHidden(!desk.hasAsk)
            }
        }
        .learnSpot("head")
        .placeEdges()
    }

    /// The ones somebody began with, and this one.
    @ViewBuilder private func languages(_ now: LanguagePack) -> some View {
        ForEach((store.begun + (store.begun.contains(now.id) ? [] : [now.id])).compactMap { LanguagePacks.pack($0) }) { p in
            Toggle(p.name, isOn: Binding(get: { p.id == now.id }, set: { _ in if p.id != now.id { desk.pick(p) } }))
        }
        Divider()
        Button("Add a language", systemImage: "plus") { stage.takeCursorOut(); desk.change() }
        Button("Settings", systemImage: "gearshape") { stage.takeCursorOut(); router.open(.learnAbout, in: .learn) }
    }

    /// Everything that was learned: the days, and on the other half of the open phone the page of all the words.
    private func wall(_ r: LearnRoom, _ find: LearnFind) -> some View {
        ZStack(alignment: .topLeading) {
            LearnWall(desk: desk, find: find, shows: r.isWide ? .days : .both).frame(width: r.isWide ? r.left : r.size.width)
            if r.isWide { LearnWall(desk: desk, find: find, shows: .words).frame(width: r.size.width - r.right).offset(x: r.right) }
        }
        .frame(height: r.size.height - r.edge)
        .offset(y: r.edge)
    }

    // MARK: folded

    private func folded(_ r: LearnRoom) -> some View {
        VStack(spacing: 0) {
            board(r)
                .frame(maxWidth: .infinity, maxHeight: r.upper ?? .infinity)
            if r.upper != nil { Spacer(minLength: 0) }
            HStack(alignment: .bottom, spacing: Theme.Space.m) {
                talk(r)
                if desk.canGoOn { arrow }
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.vertical, Theme.Space.m)
        }
        .frame(width: r.size.width, height: r.size.height - r.edge)
        .offset(y: r.edge)
    }

    // MARK: opened

    @ViewBuilder private func opened(_ r: LearnRoom) -> some View {
        left(r).frame(width: r.left, height: r.size.height - r.edge).offset(y: r.edge)
        if let e = desk.exercise, e.spans {
            e.both(LearnSpan(size: r.size, edge: r.edge, left: r.left, right: r.right, talk: (spots.frames["said"]?.height ?? 40) + (desk.you.isEmpty ? 0 : 34) + Theme.Space.m))
                .frame(width: r.size.width, height: r.size.height, alignment: .topLeading)
        }
        right(r).frame(width: r.size.width - r.right, height: r.size.height - r.edge).offset(x: r.right, y: r.edge)
    }

    private func left(_ r: LearnRoom) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            talk(r)
        }
        .placeEdges()
        .padding(.bottom, Theme.Space.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .overlay(alignment: .topLeading) {
            // the first of two characters has this half to itself
            if let t = desk.big, LearnGlyphs.isApart(t, desk.pack, LearnPlace(isWide: true)), let w = spots.frames["word"] {
                LearnGlyphs(text: String(t.prefix(1)), place: LearnPlace(isWide: true), most: LearnGlyphs.half)
                    .frame(width: r.left, height: w.height)
                    .offset(y: w.minY - r.edge)
                    .opacity(desk.exercise?.faint ?? 1)
                    .accessibilityHidden(true)
                    .transition(.opacity)
            } else if let v = desk.exercise?.left() {
                v.frame(width: r.left).frame(maxHeight: max(120, r.size.height - r.edge - under)).padding(.top, Theme.Space.l)
            }
        }
    }

    /// What her words leave of the left half: lines that run along have all of it.
    private var under: CGFloat { min(330, max(desk.exercise is LearnLesson || desk.exercise is LearnReplay ? 150 : 240, talkHeight + 64)) }

    private func right(_ r: LearnRoom) -> some View {
        VStack(spacing: 0) {
            board(r).frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack { Spacer(minLength: 0); if desk.canGoOn { arrow } }
                .frame(height: Theme.Size.iconButton)
                .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.m)
        }
    }

    // MARK: what's in both

    private var arrow: some View {
        let isReady = desk.exercise == nil || desk.exercise?.asks != true && desk.exercise?.isListening != true
        return Button { desk.goOn() } label: {
            Image(systemName: "arrow.right").font(.system(size: 17, weight: .semibold))
                .foregroundStyle(isReady ? Theme.Palette.onProminent : Theme.Palette.text)
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                .background(isReady ? AnyShapeStyle(Theme.Palette.prominent) : AnyShapeStyle(LearnLook.button), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.press)
        .accessibilityLabel("Go on")
        .transition(.opacity)
    }

    private func board(_ r: LearnRoom) -> some View {
        let place = LearnPlace(isWide: r.isWide)
        return Group {
            switch desk.board {
            case .rest: Color.clear
            case .languages: LearnLanguages(desk: desk)
            case .download: LearnGet(desk: desk)
            case .card(let w): LearnCard(word: w, place: place)
            case .pair(let p): LearnTwo(pair: p)
            case .fix(let f): LearnFix(repair: f)
            case .exercise(let e): if r.isWide, e.spans { Color.clear.allowsHitTesting(false) } else { e.board(place) }
            }
        }
        .learnSpot("board")
        .overlay(alignment: .topTrailing) {
            if desk.canGoBack {
                Button { desk.back() } label: { RoundIcon(symbol: "xmark", fill: LearnLook.button) }
                    .buttonStyle(.press).accessibilityLabel("Close").padding(.trailing, Theme.Space.l).transition(.opacity)
            }
        }
    }

    private func talk(_ r: LearnRoom) -> some View {
        let most = r.isWide ? max(120, r.size.height - r.edge - 40) : max(90, (r.size.height - r.edge) * 0.46)
        return ScrollView {
            LearnTalk(desk: desk, isWide: r.isWide)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { talkHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .frame(height: min(most, max(34, talkHeight)))
    }

    // MARK: the ask box

    private func fill() {
        ask.configure { a in
            a.modes = [.chat]
            a.mode = .chat
            a.placeholder = desk.prompt
            a.allowsAttachments = desk.study != nil && !desk.isDown
            a.photosOnly = true
            a.onMic = { LearnDesk.shared.exercise?.listen() ?? false }
            a.isListening = { LearnDesk.shared.exercise?.isListening == true }
            a.onSound = { LearnDesk.shared.exercise?.onSound }
            a.glow = LearnLook.glow(desk.pack)
            a.hears = { LearnDesk.shared.exercise?.hears == true ? LearnDesk.shared.pack?.hears : nil }
            a.light = { LearnDesk.shared.isThinking ? .thinking : .rest }
            a.isRunning = { LearnDesk.shared.isThinking && !LearnDesk.shared.isDown }
            a.context = { LearnDesk.shared.big ?? "" }
            a.onVoice = nil
            a.onStop = { LearnDesk.shared.stop() }
            a.onSend = send
        }
    }

    /// A photo of something written: it goes on the board at once.
    private func photo() {
        let all = ask.attachments
        guard let a = all.first else { return }
        ask.attachments = []
        stage.sent()
        let data = AttachmentStore.data(a)
        for a in all { try? FileManager.default.removeItem(at: AttachmentStore.url(a)) }   // it has a copy of its own with the language
        guard let data, let s = LearnSign(desk, photo: data) else { return }
        desk.aside(s)
    }

    private func send() {
        let t = ask.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if desk.isDown { stage.takeCursorOut(); return }
        guard !t.isEmpty else { return }
        let spoken = wasSpoken
        ask.text = ""; wasSpoken = false
        stage.sent()
        desk.send(t, spoken: spoken)
    }
}

// MARK: - the room

/// How the page is laid out: everything counts from the upper left corner of the screen.
private struct LearnRoom {
    let size: CGSize
    /// What the bar at the top covers, and where the title begins under it.
    let top: CGFloat, start: CGFloat
    let isWide: Bool
    /// The middle, and where the halves end and begin beside the fold.
    let mid: CGFloat, left: CGFloat, right: CGFloat
    /// Where the page goes on under the title and its buttons.
    let edge: CGFloat
    /// The phone stands like a laptop: the board has the upper half.
    let upper: CGFloat?

    /// `head`: where the title and its buttons end, once they're there.
    init(_ g: GeometryProxy, _ fold: Fold, _ crease: Fold, head: CGFloat?) {
        let top = g.safeAreaInsets.top, size = CGSize(width: g.size.width, height: g.size.height + top)
        let line = g.sees(crease), bent = g.sees(fold)
        self.top = top; self.size = size
        start = max(top, Theme.Space.xl)
        isWide = size.width > 640 && size.width > size.height
        let isBook = line.way == .book && line.frame.midX > 260 && size.width - line.frame.midX > 260
        mid = isBook ? line.frame.midX : (size.width / 2).rounded()
        let half: CGFloat = isBook ? line.frame.width / 2 : 0
        left = mid - half; right = mid + half
        edge = (head ?? start + 2 * Theme.Size.iconButton) + Theme.Space.s
        let over = bent.way == .laptop ? bent.frame.minY + top - edge : 0
        upper = !isWide && over > 160 ? over : nil
    }
}

// MARK: - all the exercises

/// In their four groups, two beside each other where there's room. What can't be done now is dim.
private struct LearnList: View {
    let desk: LearnDesk
    @State private var height: CGFloat = 480
    @ScaledMetric private var least: CGFloat = 150
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let groups = LearnExercises.groups.map { $0.filter { desk.can($0) != nil } }.filter { !$0.isEmpty }
        ScrollView {
            VStack(spacing: Theme.Space.xs) {
                ForEach(groups, id: \.self) { g in
                    if g != groups.first { Hairline().padding(.horizontal, Theme.Space.l) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: least), spacing: 0)], spacing: 0) {
                        ForEach(g, id: \.self) { row($0) }
                    }
                }
            }
            .padding(Theme.Space.s)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(idealWidth: 400, maxWidth: 400)
        .frame(idealHeight: height, maxHeight: height)
    }

    private func row(_ id: String) -> some View {
        let can = desk.can(id) == true
        return Button { dismiss(); desk.start(id) } label: {
            HStack(spacing: Theme.Space.m) {
                Image(systemName: LearnExercises.symbol(id)).font(.system(size: 16)).foregroundStyle(Theme.Palette.textSecondary).frame(width: 22)
                Text(LearnExercises.name(id) ?? id).font(Theme.Typography.secondary).foregroundStyle(Theme.Palette.text).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(.leading, Theme.Space.m)
            .frame(maxWidth: .infinity, minHeight: Theme.Size.iconButton, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .disabled(!can)
        .opacity(can ? 1 : 0.4)
    }
}

// MARK: - what she says

/// What was said before, what the learner said, and her words.
private struct LearnTalk: View {
    let desk: LearnDesk
    let isWide: Bool

    var body: some View {
        let isBeside = desk.aim == .line, letters = desk.line.reduce(0) { $0 + $1.text.count }
        let size: CGFloat = isWide ? (letters > 170 ? 21 : 29) : (letters > 150 ? 18 : 21)
        VStack(alignment: .leading, spacing: isWide ? Theme.Space.m : Theme.Space.s) {
            if isWide {
                if desk.exercise?.spans != true { ForEach(Array(desk.earlier.enumerated()), id: \.offset) { i, t in
                    Text(t).font(LearnLook.words(17)).foregroundStyle(Theme.Palette.text).lineLimit(3)
                        .opacity(i == desk.earlier.count - 1 ? 0.58 : 0.36)
                } }
                Color.clear.frame(width: 92, height: isBeside ? 92 : 1).learnSpot("seat")
            }
            if !desk.you.isEmpty {
                Text(desk.you).font(LearnLook.words(isWide ? 20 : 17)).foregroundStyle(Theme.Palette.textSecondary).lineLimit(3)
                    .padding(.leading, isWide || !isBeside ? 0 : 38).transition(.opacity)
            }
            HStack(alignment: .top, spacing: 0) {
                if !isWide { Color.clear.frame(width: isBeside ? 38 : 0.5, height: 30).learnSpot("seat") }
                LearnWords(desk: desk, size: size).id(desk.lineId)
            }
            .learnSpot("said")
        }
        .animation(Theme.Motion.pane, value: isBeside)
    }
}

/// Her line: its words come in one after another, and what can be tapped has her stroke under it.
private struct LearnWords: View {
    let desk: LearnDesk
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var at = 0.0

    var body: some View {
        let parts = desk.line, letters = parts.reduce(0) { $0 + $1.text.unicodeScalars.count }   // at least as many as there are glyphs
        text(parts)
            .font(LearnLook.words(size)).lineSpacing(size * 0.17)
            .foregroundStyle(Theme.Palette.text)
            .textRenderer(LearnComing(at: still ? .infinity : at, color: LearnLook.hers(desk.pack)))
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.openURL, OpenURLAction { u in
                guard u.scheme == "learn", let i = Int(u.absoluteString.dropFirst(6)), desk.line.indices.contains(i), let l = desk.line[i].link else { return .discarded }
                desk.tap(l)
                return .handled
            })
            .onChange(of: letters, initial: true) { _, n in
                let end = LearnComing.end(n)
                withAnimation(.linear(duration: max(0.1, end - at))) { at = end }
            }
    }

    private func text(_ parts: [LearnPart]) -> Text {
        var out = Text("")
        for (i, p) in parts.enumerated() {
            var s = AttributedString(p.text)
            guard p.link != nil, let u = URL(string: "learn:\(i)") else { out = Text("\(out)\(Text(s))"); continue }
            s.link = u
            s.swiftUI.foregroundColor = Theme.Palette.text
            out = Text("\(out)\(Text(s).customAttribute(LearnTap()))")
        }
        return out
    }
}

private struct LearnTap: TextAttribute {}

private struct LearnComing: TextRenderer {
    /// Seconds since the line began.
    var at: Double
    let color: Color
    var animatableData: Double { get { at } set { at = newValue } }
    static func end(_ letters: Int) -> Double { min(1.6, Double(letters) * 0.011) + 0.3 }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        var all = 0, i = 0
        for line in layout { for run in line { all += run.count } }
        let step = min(1.6, Double(all) * 0.011) / Double(max(1, all)), isWhole = at >= Self.end(all)
        for line in layout {
            for run in line {
                let first = min(1, max(0, (at - Double(i) * step) / 0.28))
                if run[LearnTap.self] != nil {
                    let b = run.typographicBounds
                    ctx.fill(Path(roundedRect: CGRect(x: b.rect.minX, y: b.origin.y + 5, width: b.rect.width, height: 2.5), cornerRadius: 1.25), with: .color(color.opacity(isWhole ? 1 : first)))
                }
                if isWhole { ctx.draw(run); continue }
                for glyph in run {
                    var c = ctx
                    c.opacity = min(1, max(0, (at - Double(i) * step) / 0.28))
                    c.draw(glyph)
                    i += 1
                }
            }
        }
    }
}

// MARK: - the first opening

private struct LearnLanguages: View {
    let desk: LearnDesk
    @State private var another = ""
    @State private var isUnknown = false

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Space.m) {
                ForEach(LanguagePacks.all) { p in
                    Button { desk.pick(p) } label: {
                        HStack(spacing: Theme.Space.l) {
                            LearnMark(side: 34, pack: p)
                            Text(p.name).font(LearnLook.words(21)).foregroundStyle(Theme.Palette.text)
                            Spacer(minLength: Theme.Space.s)
                            Text(p.own).font(LearnLook.letters(24, p)).foregroundStyle(LearnLook.reading)
                        }
                        .padding(.horizontal, Theme.Space.l)
                        .frame(maxWidth: .infinity, minHeight: 66)
                        .background(LearnLook.button, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                }
                TextField("Another language", text: $another)
                    .fieldStyle().submitLabel(.go)
                    .foregroundStyle(isUnknown ? Theme.Palette.danger : Theme.Palette.text)
                    .onChange(of: another) { isUnknown = false }
                    .onSubmit { if let p = LanguagePacks.pack(another) { desk.pick(p) } else { isUnknown = !another.isEmpty } }
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.vertical, Theme.Space.l)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
    }
}

private struct LearnGet: View {
    let desk: LearnDesk
    @State private var data = LearnData.shared

    var body: some View {
        VStack(spacing: Theme.Space.l) {
            if let p = data.progress {
                ProgressLine(value: p, color: LearnLook.hers(desk.pack)).frame(maxWidth: 260)
            } else if let p = desk.pack {
                Button("\(data.failed ? "Try again" : "Download"), \(Int64(LearnData.missing(p).reduce(0) { $0 + $1.bytes }).formatted(.byteCount(style: .file)))") { desk.download() }
                    .buttonStyle(.wideMain).frame(maxWidth: 280)
            }
        }
        .padding(.horizontal, Theme.Space.page)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
