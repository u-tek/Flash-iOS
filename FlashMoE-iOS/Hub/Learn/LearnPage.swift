/*
 * LearnPage.swift — the page of the teacher. Folded, the board stands over her words; opened, her words are on the left half
 * and the board is on the right one, and nothing lies on the fold. Pulled down, today's sheet uncovers everything that's
 * been learned (LearnWall). She's drawn over all of it (TeacherView) and goes where the desk sends her.
 */

import HubKit
import SwiftUI

struct LearnPage: View {
    @Environment(\.crease) private var crease
    @Environment(\.fold) private var fold
    @Environment(AppRouter.self) private var router
    @State private var desk = LearnDesk.shared
    @State private var store = LearnStore.shared
    @State private var stage = AskStage.shared
    @State private var dictation = Dictation.shared
    @State private var ask = AskStage.shared.model(for: .learn)
    @State private var spots = LearnSpots()
    /// How far a finger has the sheet away from where it was.
    @GestureState(resetTransaction: Transaction(animation: .easeOut(duration: 0.3))) private var pull: CGFloat = 0
    @State private var talkHeight: CGFloat = 60
    /// The microphone wrote what's in the box.
    @State private var wasSpoken = false
    /// What was typed for her before Find took the box.
    @State private var draft = ""

    var body: some View {
        GeometryReader { g in page(LearnRoom(g, fold, crease)) }
            .roomForAskBox(desk.hasAsk)
            .background { LearnLook.sheet.ignoresSafeArea() }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let other {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { desk.pick(other) } label: { LearnMark(side: 28, pack: other) }.accessibilityLabel("\(LearnLook.name(other)), \(other.name)")
                    }
                }
                if desk.pack != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { stage.takeCursorOut(); router.open(.learnAbout, in: .learn) } label: { Image(systemName: "ellipsis") }.accessibilityLabel("More")
                    }
                }
            }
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

    /// The teacher of the language that was learned last beside this one.
    private var other: LanguagePack? { desk.pack.flatMap { p in store.begun.last { $0 != p.id }.flatMap { LanguagePacks.pack($0) } } }

    // MARK: the parts

    private func page(_ r: LearnRoom) -> some View {
        let isDown = desk.isDown, y = min(r.travel, max(0, (isDown ? r.travel : 0) + pull)), part = r.travel > 0 ? Double(y / r.travel) : 0
        let find = LearnFind(isDown ? ask.text : "")
        return ZStack(alignment: .topLeading) {
            behind(r, part, find)
            sheet(r, part).offset(y: y)
            if r.isWide {
                if let e = desk.exercise, e.spans {
                    e.both(LearnSpan(size: r.size, edge: r.edge, left: r.left, right: r.right, talk: (spots.frames["said"]?.height ?? 40) + (desk.you.isEmpty ? 0 : 34) + Theme.Space.m))
                        .frame(width: r.size.width, height: r.size.height, alignment: .topLeading)
                        .opacity(1 - min(1, part * 1.6))
                        .allowsHitTesting(part == 0)
                        .accessibilityHidden(part > 0)
                }
                right(r, part, find)
                    .frame(width: r.size.width - r.right, height: r.size.height - r.top)
                    .offset(x: r.right, y: r.top)
            }
            TeacherView(desk: desk, spots: spots, size: r.size, seat: seat(r), edge: r.edge + y, board: spots.frames["board"] ?? CGRect(x: 0, y: r.edge, width: r.size.width, height: 300))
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

    /// The day before, over the edge of the sheet, and all of it once the sheet is down.
    private func behind(_ r: LearnRoom, _ part: Double, _ find: LearnFind) -> some View {
        ZStack(alignment: .topLeading) {
            LearnLook.ground.mask {
                if r.isWide { LinearGradient(stops: [.init(color: .black, location: 0.7), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing) } else { Color.black }
            }
            if part > 0 {
                LearnWall(desk: desk, find: find, shows: r.isWide ? .days : .both, top: r.top, bottom: r.lip)
                    .opacity(min(1, part * 2))
            }
            if part < 1 {
                LearnLast(days: store.days, pack: desk.pack)
                    .padding(.leading, r.top > r.strip ? 66 : Theme.Space.page)
                    .frame(height: r.strip).offset(y: r.edge - r.strip)
                    .opacity(1 - min(1, part * 4))
            }
        }
        .frame(width: r.isWide ? r.left : r.size.width, height: r.size.height)
        .contentShape(Rectangle())
    }

    private func sheet(_ r: LearnRoom, _ part: Double) -> some View {
        VStack(spacing: 0) {
            Capsule().fill(Theme.Palette.textTertiary).frame(width: 40, height: 5)
                .frame(maxWidth: .infinity, minHeight: 30, maxHeight: 30)
                .contentShape(Rectangle())
                .onTapGesture { if canPull { withAnimation(Theme.Motion.page) { desk.isDown.toggle() } } }
                .gesture(drag, including: canPull ? .all : .subviews)
                .accessibilityElement()
                .accessibilityLabel(desk.isDown ? "Today" : "Everything learned")
                .accessibilityAddTraits(.isButton)
                .opacity(canPull ? 1 : 0)
            Group {
                if r.isWide { left(r) } else { all(r) }
            }
            .opacity(1 - min(1, part * 1.6))
            .allowsHitTesting(part == 0)
            .accessibilityHidden(part > 0)
        }
        .frame(width: r.isWide ? r.left : r.size.width, height: r.size.height - r.edge)
        .background(alignment: .top) {
            UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: r.isWide ? 0 : 30, style: .continuous).fill(LearnLook.sheet)
                .frame(height: r.size.height + 400)
                .contentShape(Rectangle())
                .gesture(drag, including: canPull && desk.isDown ? .all : .subviews)
        }
        .offset(y: r.edge)
    }

    /// There's something under it.
    private var canPull: Bool { desk.study != nil }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($pull) { v, s, _ in s = v.translation.height }
            .onEnded { v in
                let by = abs(v.predictedEndTranslation.height) > abs(v.translation.height) ? v.predictedEndTranslation.height : v.translation.height
                if desk.isDown ? by < -70 : by > 70 { Feel.tick(); withAnimation(Theme.Motion.page) { desk.isDown.toggle() } }
            }
    }

    // MARK: folded

    private func all(_ r: LearnRoom) -> some View {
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
    }

    // MARK: opened

    private func left(_ r: LearnRoom) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            talk(r)
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.bottom, Theme.Space.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .overlay(alignment: .topLeading) {
            // the first of two characters has this half to itself
            if let t = desk.big, LearnGlyphs.isApart(t, desk.pack, LearnPlace(isWide: true)), let w = spots.frames["word"] {
                LearnGlyphs(text: String(t.prefix(1)), place: LearnPlace(isWide: true), most: LearnGlyphs.half)
                    .frame(width: r.left, height: w.height)
                    .offset(y: w.minY - r.edge - 30)
                    .opacity(desk.exercise?.faint ?? 1)
                    .accessibilityHidden(true)
                    .transition(.opacity)
            } else if let v = desk.exercise?.left() {
                v.frame(width: r.left).frame(maxHeight: max(120, r.size.height - r.edge - under)).padding(.top, Theme.Space.l)
            }
        }
    }

    /// What her words leave of the left half: lines that run along have all of it.
    private var under: CGFloat { desk.exercise is LearnLesson || desk.exercise is LearnReplay ? min(330, max(150, talkHeight + 64)) : 330 }

    private func right(_ r: LearnRoom, _ part: Double, _ find: LearnFind) -> some View {
        ZStack {
            VStack(spacing: 0) {
                board(r).frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack { Spacer(minLength: 0); if desk.canGoOn { arrow } }
                    .frame(height: Theme.Size.iconButton)
                    .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.m)
            }
            .opacity(1 - min(1, part * 1.6))
            .allowsHitTesting(part == 0)
            .accessibilityHidden(part > 0)
            if part > 0 {
                LearnWall(desk: desk, find: find, shows: .words, top: 0, bottom: 0).opacity(max(0, part * 1.6 - 0.6))
            }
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
            case .rest:
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { if desk.canGoOn { desk.goOn() } }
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
        let most = r.isWide ? max(120, r.size.height - r.edge - 70) : max(90, (r.size.height - r.edge) * 0.46)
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
    /// What the bar at the top covers.
    let top: CGFloat
    let isWide: Bool
    /// The middle, and where the halves end and begin beside the fold.
    let mid: CGFloat, left: CGFloat, right: CGFloat
    /// The upper edge of the sheet, and how much of the day before is to be seen over it.
    let edge: CGFloat
    let strip: CGFloat = 40
    /// What stays of the sheet when it's down, and how far it goes.
    let lip: CGFloat = 46
    let travel: CGFloat
    /// The phone stands like a laptop: the board has the upper half.
    let upper: CGFloat?

    init(_ g: GeometryProxy, _ fold: Fold, _ crease: Fold) {
        let top = g.safeAreaInsets.top, size = CGSize(width: g.size.width, height: g.size.height + top)
        let line = g.sees(crease), bent = g.sees(fold)
        self.top = top; self.size = size
        isWide = size.width > 640 && size.width > size.height
        let isBook = line.way == .book && line.frame.midX > 260 && size.width - line.frame.midX > 260
        mid = isBook ? line.frame.midX : (size.width / 2).rounded()
        let half: CGFloat = isBook ? line.frame.width / 2 : 0
        left = mid - half; right = mid + half
        edge = max(top, strip)
        travel = max(0, size.height - edge - lip)
        let over = bent.way == .laptop ? bent.frame.minY + top - edge - 30 : 0
        upper = !isWide && over > 160 ? over : nil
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
