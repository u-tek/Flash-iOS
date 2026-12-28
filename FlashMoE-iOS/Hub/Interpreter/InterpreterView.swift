/*
 * InterpreterView.swift — the screen in two halves, one for each of two people with the phone
 * between them; the far one is turned round. Each half has its own language, microphone and
 * read-aloud switch, and shows what was said to it large and its own words small. It's laid
 * out along the fold whichever way the phone is held (HubKit's InterpreterHalves) and fills
 * the screen, over the whole app (ContentView) while `.interpreter` is the page on top.
 */

import SwiftUI
import HubKit

struct InterpreterView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var session = InterpreterSession.shared
    @State private var voice = VoiceStage.shared
    /// the owner sits at the other end
    @State private var swapped = false

    var body: some View {
        GeometryReader { g in
            let i = g.safeAreaInsets
            let width = g.size.width + i.leading + i.trailing, height = g.size.height + i.top + i.bottom
            page(halves(width, height, i))
                .frame(width: width, height: height)
                .offset(x: -i.leading, y: -i.top)
        }
        .ignoresSafeArea(.keyboard)
        .background { Theme.Palette.background.ignoresSafeArea() }
        .accessibilityAction(.escape) { leave() }
        .onAppear { session.begin() }
        .onChange(of: voice.chat) { _, chat in if chat != nil { leave() } }   // one microphone: voice mode was started over it
        .onDisappear { session.close() }
    }

    private func halves(_ width: CGFloat, _ height: CGFloat, _ i: EdgeInsets) -> InterpreterHalves {
        InterpreterHalves(width: Double(width), height: Double(height),
                          insets: .init(top: Double(i.top), left: Double(i.leading), bottom: Double(i.bottom), right: Double(i.trailing)),
                          leftDown: Self.leftDown, swapped: swapped)
    }

    /// Held on its side, the phone's own bottom is on the left.
    private static var leftDown: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive }?.effectiveGeometry.interfaceOrientation == .landscapeLeft
    }

    private func page(_ h: InterpreterHalves) -> some View {
        let half = CGFloat(h.height / 2)
        return VStack(spacing: 0) {
            InterpreterHalf(side: .far, halves: h) { EmptyView() }
                .frame(height: half)
                .rotationEffect(.degrees(180))
            InterpreterHalf(side: .near, halves: h) { tools }
                .frame(height: half)
                .accessibilitySortPriority(1)
        }
        .frame(width: CGFloat(h.width), height: CGFloat(h.height))
        .rotationEffect(.degrees(h.turn))
    }

    /// The owner's, by the fold.
    private var tools: some View {
        HStack(spacing: Theme.Space.m) {
            Button { leave() } label: { RoundIcon(symbol: "xmark") }
                .buttonStyle(.press).accessibilityLabel("Close")
            Spacer(minLength: 0)
            if !session.turns.isEmpty {
                Button { session.keep() } label: { RoundIcon(symbol: session.chat == nil ? "bookmark" : "bookmark.fill") }
                    .buttonStyle(.press)
                    .allowsHitTesting(session.chat == nil)
                    .accessibilityLabel(session.chat == nil ? "Keep this talk" : "Kept in your chats")
                    .transition(.opacity)
            }
            Button { swap() } label: { RoundIcon(symbol: "arrow.up.arrow.down") }
                .buttonStyle(.press).accessibilityLabel("Turn the halves round")
        }
        .animation(Theme.Motion.plain, value: session.turns.isEmpty)
    }

    private func swap() {
        Feel.tick()
        withAnimation(reduceMotion ? nil : Theme.Motion.page) { swapped.toggle() }
    }

    private func leave() {
        session.close()
        if router.path.last == .interpreter { router.path.removeLast() }
    }
}

/// One person's half, the way they see it: the fold is at its top.
private struct InterpreterHalf<Tools: View>: View {
    let side: InterpreterSide
    let halves: InterpreterHalves
    @ViewBuilder var tools: Tools
    @State private var session = InterpreterSession.shared

    private var edges: InterpreterHalves.Edges { side == .near ? halves.near : halves.far }
    private var isWide: Bool { halves.width >= Double(Theme.Size.wide) }
    private var margin: CGFloat { isWide ? 34 : Theme.Space.page }
    /// nothing to touch on the Duo's fold itself
    private var fold: CGFloat { isWide ? Theme.Space.xxl : side == .near ? Theme.Space.m : 0 }

    var body: some View {
        let choosing = session.choosing.contains(side)
        let left: CGFloat = max(margin, CGFloat(edges.left) + Theme.Space.m)
        let right: CGFloat = max(margin, CGFloat(edges.right) + Theme.Space.m)
        let clear = CGFloat(edges.bottom)
        let bottom: CGFloat = choosing ? clear : max(28, clear + Theme.Space.s)
        VStack(spacing: 0) {
            tools
            if choosing {
                InterpreterChoices(side: side).transition(.opacity)
            } else {
                InterpreterWords(side: side, width: halves.width).transition(.opacity)
                InterpreterControls(side: side).transition(.opacity)
            }
        }
        .padding(.top, fold)
        .padding(.leading, left)
        .padding(.trailing, right)
        .padding(.bottom, bottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(side == .far ? Theme.Palette.card : Theme.Palette.background)
        .animation(Theme.Motion.plain, value: choosing)
        .accessibilityElement(children: .contain)
    }
}

/// What was said: to this side large, by it small. The last of it stands over the buttons.
private struct InterpreterWords: View {
    let side: InterpreterSide
    let width: Double
    @State private var session = InterpreterSession.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = session.turns.shown(side), language = session.language(side)
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                ForEach(shown) { s in
                    line(s, language?.id).transition(.opacity)
                }
                if side == .near, let p = session.problem { trouble(p).transition(.opacity) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, language?.isRightToLeft == true ? .rightToLeft : .leftToRight)
            .typesettingLanguage(Locale.Language(identifier: language?.id ?? "en"))
            .padding(.top, Theme.Space.xxxl)
            .padding(.bottom, Theme.Space.xxl)
        }
        .defaultScrollAnchor(.bottom)
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .mask(LinearGradient(stops: Self.fade, startPoint: .top, endPoint: .bottom))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? nil : Theme.Motion.pane, value: shown.map(\.id))
        .animation(Theme.Motion.plain, value: session.problem)
    }

    private static var fade: [Gradient.Stop] {
        [Gradient.Stop(color: .clear, location: 0), Gradient.Stop(color: .black, location: 0.16),
         Gradient.Stop(color: .black, location: 0.92), Gradient.Stop(color: .clear, location: 1)]
    }

    /// Tap what was said to you to hear it again, and your own words when they weren't translated.
    @ViewBuilder private func line(_ s: InterpreterTurns.Shown, _ code: String?) -> some View {
        if s.large || s.failed {
            Button { session.tap(line: s.id) } label: {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                    words(s, code)
                    if s.failed {
                        Image(systemName: "arrow.clockwise").font(Theme.Typography.heading).foregroundStyle(Theme.Palette.text)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityHint(s.failed ? "Translates it again" : "Reads it aloud")
        } else {
            words(s, code)
        }
    }

    private func words(_ s: InterpreterTurns.Shown, _ code: String?) -> some View {
        var t = AttributedString(s.text)
        if let code { t.languageIdentifier = code }   // VoiceOver reads it as what it is
        return Text(t)
            .font(s.large ? Theme.Typography.statement(CGFloat(InterpreterHalves.size(of: s.text, width: width))) : Theme.Typography.entry)
            .foregroundStyle(s.large ? Theme.Palette.text : Theme.Palette.textSecondary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func trouble(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            GlowDot(color: Theme.Palette.danger)
            Text(text).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).multilineTextAlignment(.leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The side's language, its microphone, and whether it reads aloud.
private struct InterpreterControls: View {
    let side: InterpreterSide
    @State private var session = InterpreterSession.shared

    var body: some View {
        let language = session.language(side), aloud = session.setup.aloud(side)
        HStack(spacing: Theme.Space.l) {
            ZStack(alignment: .leading) {
                Color.clear.frame(height: 1)
                if let l = language {
                    Button { session.choose(side) } label: {
                        Text(l.name).font(Theme.Typography.body.weight(.medium)).foregroundStyle(Theme.Palette.text)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .padding(.horizontal, Theme.Space.xl + 2)
                            .frame(height: Theme.Size.iconButton)
                            .background(Theme.Palette.surface, in: Pill())
                            .contentShape(Pill())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Language, \(l.name)")
                }
            }
            InterpreterMic(side: side)
            ZStack(alignment: .trailing) {
                Color.clear.frame(height: 1)
                if language?.voice != nil {
                    Button { session.setAloud(!aloud, side) } label: {
                        RoundIcon(symbol: aloud ? "speaker.wave.2" : "speaker.slash", foreground: aloud ? Theme.Palette.text : Theme.Palette.textSecondary, bold: false)
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Read aloud")
                    .accessibilityValue(aloud ? "On" : "Off")
                }
            }
        }
        .frame(height: InterpreterMic.size)
    }
}

/// Tapped it listens until it's quiet or tapped again; held it listens until it's let go of.
private struct InterpreterMic: View {
    static let size: CGFloat = 72
    let side: InterpreterSide
    @State private var session = InterpreterSession.shared
    @GestureState private var isDown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isMine: Bool { session.turns.mic.side == side }
    private var isOn: Bool { session.turns.mic == .on(side) }

    var body: some View {
        let pack = session.pack(side)
        face(pack)
            .contentShape(Circle())
            // a drag from the first touch: it knows when the finger is gone, also when iOS takes it
            .gesture(DragGesture(minimumDistance: 0).updating($isDown) { _, d, _ in d = true })
            .onChange(of: isDown) { _, d in if d { session.press(side) } else { session.release(side) } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label(pack))
            .accessibilityValue(isOn ? "Listening" : "")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { session.tap(side) }
    }

    private func face(_ pack: LanguagePacks.State) -> some View {
        Image(systemName: symbol(pack))
            .font(.system(size: 28, weight: .medium))
            .foregroundStyle(Theme.Palette.onProminent)
            .frame(width: Self.size, height: Self.size)
            .background(Theme.Palette.prominent, in: Circle())
            .overlay { ring(pack) }
            .background { if isOn { InterpreterGlow().transition(.opacity) } }
            .scaleEffect(isDown && !reduceMotion ? 0.96 : 1)
            .opacity(pack == .unknown ? 0.4 : 1)
            .animation(Theme.Motion.plain, value: session.turns.mic)
            .animation(Theme.Motion.plain, value: isDown)
    }

    private func symbol(_ pack: LanguagePacks.State) -> String {
        switch pack {
        case .needed: return "arrow.down"
        case .failed: return "arrow.clockwise"
        case .unknown, .ready, .loading: return "mic"
        }
    }

    @ViewBuilder private func ring(_ pack: LanguagePacks.State) -> some View {
        if case .loading(let part) = pack {
            Circle().trim(from: 0, to: CGFloat(max(0.02, min(1, part))))
                .stroke(Theme.Palette.working, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(-7)
                .animation(.smooth(duration: 0.5), value: part)
        } else {
            // faint until it hears you
            Circle().stroke(Theme.Glows.voice.a, lineWidth: 4).padding(-7).opacity(isOn ? 1 : isMine ? 0.35 : 0)
        }
    }

    private func label(_ pack: LanguagePacks.State) -> String {
        let name = session.language(side)?.name ?? ""
        switch pack {
        case .needed: return "Download \(name)"
        case .failed: return "Download \(name) again"
        case .loading(let part): return "Downloading \(name), \(Int(part * 100))%"
        case .unknown, .ready: return "Speak \(name)"
        }
    }
}

/// The light round a microphone that's listening: it follows the voice, and stands still while
/// a model needs the phone.
private struct InterpreterGlow: View {
    @State private var session = InterpreterSession.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let moves = !reduceMotion && ModelActivity.shared.phase == nil
        let level = moves ? Double(session.level) : 0.5
        GlowSpot(color: Theme.Glows.voice.b, opacity: 0.5 + level * 0.5)
            .frame(width: InterpreterMic.size * 2.6, height: InterpreterMic.size * 2.6)
            .animation(.easeOut(duration: 0.12), value: level)
    }
}

/// The languages a side can have, in their own words.
private struct InterpreterChoices: View {
    let side: InterpreterSide
    @State private var session = InterpreterSession.shared

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 12) {
                ForEach(session.choices(side)) { l in choice(l, session.setup[side] == l.id) }
            }
            .padding(.vertical, Theme.Space.xxl)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func choice(_ l: InterpreterLanguage, _ isOn: Bool) -> some View {
        Button { session.choose(l, side) } label: {
            Text(l.name).font(isOn ? Theme.Typography.title : Theme.Typography.entry.weight(.medium))
                .foregroundStyle(isOn ? Theme.Palette.onProminent : Theme.Palette.text)
                .lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
                .padding(.horizontal, Theme.Space.l)
                .frame(maxWidth: .infinity, minHeight: 64)
                .background(isOn ? Theme.Palette.prominent : Theme.Palette.surfaceStrong, in: Pill())
                .contentShape(Pill())
        }
        .buttonStyle(.press)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
