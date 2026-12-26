/*
 * AskBar.swift — the ask box, its + menu and the light behind it.
 *
 * + | the question | microphone | one button (voice while it's empty, send once there's text,
 * stop while it runs). While you dictate, + becomes cancel and the microphone done. What's sent while it runs waits in rows over the question. There is one for the whole app, drawn over the pages: what it shows and does
 * comes from the page on top (AskStage). The + menu is a glass pane that opens out of the
 * button: the modes, where Search looks, attachments, the page's own actions and the
 * privacy shield. Colours, sizes and motion come from Theme, the light from AskLight.
 */

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import HubKit

struct AskBar: View {
    /// how far the light runs past the trailing edge (under the unfolded Duo's rail)
    var lightBleed: CGFloat = 0
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @State private var stage = AskStage.shared
    @State private var look = Appearance.shared
    @State private var boxHeight: CGFloat = 54
    @State private var gap: CGFloat = 0
    /// replies that finished on the page you're looking at (the light blooms)
    @State private var finishes = 0
    /// modes picked on this page (the new colour pours in)
    @State private var pours = 0
    @State private var stopped = false
    @State private var lastPage: AppPage?
    @FocusState private var typing: Bool
    private let dictation = Dictation.shared

    private var page: AppPage? { router.path.last }
    private var shown: Bool { page?.hasAskBox ?? true }
    private var ask: AskModel { stage.model(for: shown ? page : nil) }

    /// The page's state, or the cursor's when nothing is going on.
    private var light: LightState {
        let s = ask.light()
        return s == .rest && typing ? .typing(ask.text.count) : s
    }

    var body: some View {
        let ask = ask
        let _ = ask.version   // redraw when a page fills in its actions
        ZStack(alignment: .bottom) {
            backdrop
                .ignoresSafeArea(.container, edges: [.horizontal, .bottom])
            GeometryReader { g in
                let bottom = Self.gap(under: g.safeAreaInsets.bottom)
                ZStack(alignment: .bottomLeading) {
                    if stage.menuOpen {
                        Color.black.opacity(0.35).ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture { stage.menuOpen = false }
                            .transition(.opacity)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        if stage.menuOpen {
                            AskMenu(ask: ask, wide: g.size.width - ask.column >= Theme.Size.wide - 40)
                                .transition(.scale(scale: 0.12, anchor: .bottomLeading).combined(with: .opacity))
                        }
                        if let t = stage.toast {
                            Text(t).font(Theme.Typography.line.weight(.semibold)).foregroundStyle(Theme.Palette.onProminent)
                                .padding(.horizontal, Theme.Space.xl).frame(height: 40)
                                .background(Theme.Palette.prominent, in: Capsule())
                                .frame(maxWidth: .infinity)
                                .transition(.opacity.combined(with: .offset(y: 10)))
                        }
                        AskBox(ask: ask, typing: $typing, onStop: { stopped = true })
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { boxHeight = $0 }
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { stage.boxFrame = $0 }
                            .opacity(stage.opening ? 0 : 1)
                    }
                    .padding(.horizontal, Theme.Space.askBox)
                    .padding(.bottom, bottom)
                    .frame(maxWidth: 680 + Theme.Space.askBox * 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.trailing, ask.column)
                }
                .onChange(of: bottom, initial: true) { _, b in gap = b }
            }
        }
        .opacity(shown ? 1 : 0)
        .offset(y: shown ? 0 : 40)
        .allowsHitTesting(shown)
        .accessibilityHidden(!shown)
        .animation(Theme.Motion.page, value: shown)
        .onChange(of: typing) { _, on in if on, ask.text.isEmpty { ask.onCursor() } }
        .animation(Theme.Motion.page, value: ask.column)
        .animation(Theme.Motion.pane, value: stage.menuOpen)
        .animation(Theme.Motion.pane, value: stage.toast)
        .animation(Theme.Motion.quick, value: ask.attachments.count)
        .animation(Theme.Motion.quick, value: ask.waiting().map(\.id))
        .onChange(of: boxHeight + gap, initial: true) { _, h in stage.height = h + Theme.Space.m }
        .onChange(of: scenePhase) { _, p in if p == .background { Task { await dictation.finish() } } }
        .onChange(of: router.path) { _, path in
            Task { await dictation.finish() }   // it stays in the box it was said into
            typing = false
            stage.menuOpen = false
            stage.keep(path)
        }
        .onChange(of: stage.focusTick) { typing = true }
        .onChange(of: stage.blurTick) { typing = false }
        .onChange(of: ask.light()) { old, new in
            // finished by itself, on the page you're looking at
            if old.isWorking, new == .rest, page == lastPage, !stopped {
                finishes += 1
                if scenePhase == .active { Feel.done() }
            }
            if !new.isWorking { stopped = false }
        }
        .onChange(of: ask.mode) { if page == lastPage { pours += 1 } }
        .onChange(of: page, initial: true) { _, p in lastPage = p }   // last: the ones above compare with the page before
    }

    /// The page fading out under the box, and the light.
    private var backdrop: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(stops: [.init(color: Theme.Palette.background.opacity(0), location: 0),
                                   .init(color: Theme.Palette.background.opacity(0.85), location: 0.4),
                                   .init(color: Theme.Palette.background, location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: boxHeight + 26 + Theme.Space.l)
            if look.glows {
                VoiceLight(ask: ask, state: light, rest: ask.mode.glow, sends: stage.sends, finishes: finishes, pours: pours)
                    .padding(.trailing, -lightBleed)
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(false)
    }

    /// The box sits 26 pt above the bottom of the screen, closer to the keyboard.
    static func gap(under inset: CGFloat) -> CGFloat {
        if inset > 100 { return Theme.Space.s + 2 }   // the keyboard is up
        return inset > 0 ? max(-Theme.Space.m, 26 - inset) : Theme.Space.askBox
    }
}

/// The light, following your voice while you dictate. Its own view: the level changes ten times a second.
private struct VoiceLight: View {
    let ask: AskModel
    let state: LightState
    let rest: Theme.Glow
    let sends: Int, finishes: Int, pours: Int
    private let dictation = Dictation.shared

    var body: some View {
        AskLight(state: dictation.isOn(ask) ? .voice(dictation.level, dictation.level * 0.8) : state,
                 rest: rest, sends: sends, finishes: finishes, pours: pours)
    }
}

// MARK: - the box

private struct AskBox: View {
    @Bindable var ask: AskModel
    var typing: FocusState<Bool>.Binding
    /// told when the reply is stopped by hand (no bloom, no "done" tap)
    let onStop: () -> Void
    @State private var stage = AskStage.shared
    @Environment(AppRouter.self) private var router
    private let dictation = Dictation.shared
    /// the cursor was in the box when dictation started: it goes back there
    @State private var wasTyping = false

    /// a mode picked from the + menu shows as a chip in the box
    private var chip: AskMode? { ask.mode != ask.baseMode ? ask.mode : nil }
    private var prompt: String { (chip == nil ? ask.placeholder : nil) ?? ask.mode.prompt ?? ask.placeholder ?? "Ask anything" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let line = ask.waiting()
            if !line.isEmpty { waiting(line) }
            if !ask.attachments.isEmpty { attachments }
            let listening = dictation.isOn(ask)
            AskRow {
                if listening { cancelButton } else { plusButton }
                if let m = chip { modeChip(m).layoutValue(key: AskRow.Part.self, value: .chip) }
                if listening { DictatedWords().layoutValue(key: AskRow.Part.self, value: .words) } else { words }
                if listening { doneButton.layoutValue(key: AskRow.Part.self, value: .side) }
                else if queuesNow { stopButton.layoutValue(key: AskRow.Part.self, value: .side) }
                else { micButton.layoutValue(key: AskRow.Part.self, value: .side) }
                goButton
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { stage.goFrame = $0 }
                    .layoutValue(key: AskRow.Part.self, value: .go)
            }
        }
        .padding(5)
        .askGlass()
        .animation(Theme.Motion.quick, value: ask.mode)
        .animation(Theme.Motion.quick, value: dictation.isOn(ask))
        .onAppear { if !ask.modes.contains(ask.mode) { ask.mode = ask.baseMode } }
        .onChange(of: ask.text) { _, t in
            router.lastInteraction = Date()
            ask.onTyping(t)
        }
        .onChange(of: ask.attachments.count) { old, new in
            // Search only takes words: a picture or file turns it into a chat
            if new > old, ask.mode == .search, ask.modes.contains(.chat) { ask.mode = .chat }
        }
    }

    private var words: some View {
        TextField(prompt, text: $ask.text, prompt: Text(prompt).foregroundStyle(Theme.Palette.placeholder), axis: .vertical)
            .lineLimit(1...8)
            .font(Theme.Typography.body)
            .foregroundStyle(Theme.Palette.text)
            .focused(typing)
            .padding(.vertical, Theme.Space.s + 2)
            .frame(maxWidth: .infinity, minHeight: Theme.Size.iconButton, alignment: .leading)
            .accessibilityLabel(prompt)
            .layoutValue(key: AskRow.Part.self, value: .words)
    }

    private var plusButton: some View {
        Button {
            typing.wrappedValue = false
            stage.menuOpen.toggle()
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(Theme.Palette.text)
                .rotationEffect(.degrees(stage.menuOpen ? 45 : 0))
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                .contentShape(Circle())
        }
        .buttonStyle(.press)
        .accessibilityLabel(stage.menuOpen ? "Close menu" : "Modes and attachments")
    }

    /// A plain round button in the box.
    private func plain(_ symbol: String, _ label: String, size: CGFloat = 18, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .regular))
                .foregroundStyle(Theme.Palette.text)
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                .contentShape(Circle())
        }
        .buttonStyle(.press)
        .transition(.opacity)
        .accessibilityLabel(label)
    }

    // MARK: dictation

    private var micButton: some View {
        plain("microphone", "Dictate") {
            let at = Cursor.range(in: ask.text)
            wasTyping = typing.wrappedValue
            dictation.start(ask, at: at)
        }
    }

    private var cancelButton: some View {
        plain("xmark", "Cancel dictation") {
            dictation.cancel()
            typing.wrappedValue = wasTyping
        }
    }

    /// Leaves the words in the box, to change or add to.
    private var doneButton: some View {
        plain("checkmark", "Done") {
            Task {
                await dictation.finish()
                typing.wrappedValue = wasTyping
            }
        }
        .disabled(dictation.phase == .finishing)
    }

    private func sendDictated() {
        Task {
            await dictation.finish()
            if !ask.isEmpty, ask.canSend(), !ask.isRunning() || ask.queues { ask.onSend() }
        }
    }

    private func modeChip(_ m: AskMode) -> some View {
        Button { ask.mode = ask.baseMode } label: {
            HStack(spacing: Theme.Space.s) {
                Text(m.name)
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.Palette.textSecondary)
            }
            .font(Theme.Typography.line.weight(.medium))
            .foregroundStyle(Theme.Palette.text)
            .padding(.horizontal, Theme.Space.m + 2).frame(height: 34)
            .background(Theme.Palette.selected, in: Capsule())
            .frame(height: Theme.Size.iconButton)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .fixedSize()
        .transition(.scale(scale: 0.6, anchor: .leading).combined(with: .opacity))
        .accessibilityLabel("\(m.name) is on")
        .accessibilityHint("Turns it off")
    }

    /// There's something to send while a reply is still being written.
    private var queuesNow: Bool { ask.queues && ask.isRunning() && !ask.isEmpty }

    private func stop() { onStop(); Feel.stop(); ask.onStop() }

    /// Beside Send, once there's something to send while it runs.
    private var stopButton: some View {
        Button(action: stop) {
            Image(systemName: "stop.fill").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.Palette.text)
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                .contentShape(Circle())
        }
        .buttonStyle(.press)
        .transition(.opacity)
        .accessibilityLabel("Stop")
    }

    /// Messages that go once the reply is done, the next one first. Tap one to change it.
    private func waiting(_ line: [WaitingMessage]) -> some View {
        VStack(spacing: 0) {
            ForEach(line.prefix(4)) { m in
                HStack(spacing: 0) {
                    Button { change(m) } label: {
                        Text(m.line).font(Theme.Typography.line).foregroundStyle(Theme.Palette.text).lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: Theme.Size.iconButton, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Waiting: \(m.line)")
                    .accessibilityHint("Puts it back in the box")
                    if ask.canSendNow() {
                        Button { Feel.send(); ask.onSendNow(m.id) } label: {
                            Text("Send now").font(Theme.Typography.line.weight(.semibold)).foregroundStyle(Theme.Palette.text)
                                .fixedSize()
                                .padding(.horizontal, Theme.Space.m)
                                .frame(height: Theme.Size.iconButton)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.press)
                    }
                    Button { ask.onDrop(m.id) } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.Palette.textSecondary)
                            .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Remove")
                }
                .padding(.leading, Theme.Space.l)
                .transition(.opacity)
            }
            if line.count > 4 {
                Text("\(line.count - 4) more").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.Space.l).padding(.bottom, Theme.Space.s)
            }
            Rectangle().fill(Theme.Palette.hairline).frame(height: 1).padding(.horizontal, Theme.Space.l).padding(.bottom, Theme.Space.xs)
        }
    }

    /// Back into the box, before whatever is there already.
    private func change(_ m: WaitingMessage) {
        ask.onDrop(m.id)
        if ask.isEmpty {
            if ask.modes.contains(m.mode) { ask.mode = m.mode }
            ask.text = m.text
        } else {
            ask.text = m.text + "\n" + ask.text
        }
        ask.attachments = m.attachments + ask.attachments
        typing.wrappedValue = true
    }

    /// Stop while it runs, voice while the box is empty, send once there's something.
    private var goButton: some View {
        let listening = dictation.isOn(ask)
        let running = !listening && ask.isRunning() && !queuesNow
        let voice = !listening && !running && ask.isEmpty && ask.onVoice != nil && ask.canTalk() && (ask.mode == .chat || ask.mode == .search)
        let ready = listening ? dictation.phase == .listening : running || voice || (ask.canSend() && (!ask.isEmpty || ask.sendsEmpty))
        return Button {
            if listening { sendDictated() }
            else if running { stop() }
            else if voice { ask.onVoice?() }
            else { ask.onSend() }
        } label: {
            Image(systemName: running ? "stop.fill" : voice ? ask.voiceSymbol : ask.sendSymbol)
                .font(.system(size: running ? 16 : 19, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(Theme.Palette.onProminent)
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                .background(Theme.Palette.prominent, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.press)
        .disabled(!ready)
        .accessibilityLabel(running ? "Stop" : voice ? (ask.voiceSymbol == "waveform" ? "Voice mode" : "Call") : "Send")
    }

    private var attachments: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.s) {
                ForEach(ask.attachments) { a in
                    AttachmentChip(attachment: a)
                        .overlay(alignment: .topTrailing) {
                            Button { ask.attachments.removeAll { $0.id == a.id } } label: {
                                Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.6))
                            }
                            .offset(x: 4, y: -4)
                            .accessibilityLabel("Remove \(a.displayName)")
                        }
                }
            }
            .padding(.top, Theme.Space.s)
            .padding(.horizontal, Theme.Space.m)
        }
        .padding(.bottom, Theme.Space.xs)
    }
}

/// What dictation hears, in the ask box's place for words: what may still change is dimmer.
private struct DictatedWords: View {
    private let dictation = Dictation.shared
    private let pack = DictationPack.shared

    var body: some View {
        let said = dictation.words, before = dictation.before, after = dictation.after
        let nothing = said.isEmpty && before.isEmpty && after.isEmpty
        ScrollView {
            Group {
                if nothing {
                    Text(pack.state == .loading ? "Getting dictation ready" : "Listening").foregroundStyle(Theme.Palette.placeholder)
                } else {
                    let new = Dictated.fit(said, before: before, after: after)
                    let steady = Dictated.wholeWords(new, min(new.count, max(0, dictation.settled + new.count - said.count)))
                    Text("\(Text(before + new.prefix(steady)))\(Text(String(new.dropFirst(steady))).foregroundStyle(Theme.Palette.textSecondary))\(Text(after))")
                        .foregroundStyle(Theme.Palette.text)
                }
            }
            .font(Theme.Typography.body)
            .padding(.vertical, Theme.Space.s + 2)
            .frame(maxWidth: .infinity, minHeight: Theme.Size.iconButton, alignment: .leading)
        }
        .defaultScrollAnchor(.bottom)
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .frame(maxHeight: 200)
        .accessibilityElement(children: .combine)
    }
}

/// Where the cursor is, or what's selected, in the text field being typed in.
@MainActor
enum Cursor {
    static func range(in text: String) -> Range<String.Index>? {
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        guard let field = windows.lazy.compactMap({ editing($0) }).first, field.text == text else { return nil }
        return Range(field.selectedRange, in: text)
    }

    private static func editing(_ v: UIView) -> UITextView? {
        if v.isFirstResponder { return v as? UITextView }
        return v.subviews.lazy.compactMap { editing($0) }.first
    }
}

/// The box's row: +, the mode's chip, the words, the buttons. When the words need a second
/// line beside a chip they move to a row of their own above, the full width of the box.
private struct AskRow: Layout {
    enum Part: LayoutValueKey {
        /// `side`: the button beside `go`
        case plus, chip, words, side, go
        static let defaultValue = Part.plus
    }

    private let gap: CGFloat = Theme.Space.xs
    /// the words' inset when they have the box's width
    private let inset: CGFloat = Theme.Space.l

    private struct Places {
        var size = CGSize.zero
        var frames: [CGRect] = []
    }

    private func places(_ width: CGFloat, _ views: Subviews) -> Places {
        var side: CGFloat = 0, bar: CGFloat = 0
        let sizes = views.map { $0[Part.self] == .words ? .zero : $0.sizeThatFits(.unspecified) }
        for (v, s) in zip(views, sizes) where v[Part.self] != .words { side += s.width + gap; bar = max(bar, s.height) }
        guard let words = views.first(where: { $0[Part.self] == .words }) else { return Places() }
        let beside = max(40, width - side)
        var wordsSize = words.sizeThatFits(ProposedViewSize(width: beside, height: nil))
        let stacked = views.contains { $0[Part.self] == .chip } && wordsSize.height > bar + 8
        if stacked { wordsSize = words.sizeThatFits(ProposedViewSize(width: width - inset * 2, height: nil)) }
        let height = stacked ? wordsSize.height + bar : max(bar, wordsSize.height)

        var p = Places(size: CGSize(width: width, height: height))
        var x: CGFloat = 0
        let goWidth = zip(views, sizes).first { $0.0[Part.self] == .go }?.1.width ?? 0
        for (v, s) in zip(views, sizes) {
            switch v[Part.self] {
            case .words:
                if stacked {
                    p.frames.append(CGRect(x: inset, y: 0, width: width - inset * 2, height: wordsSize.height))
                } else {
                    p.frames.append(CGRect(x: x, y: height - wordsSize.height, width: beside, height: wordsSize.height))
                    x += beside + gap
                }
            case .go:
                p.frames.append(CGRect(x: width - s.width, y: height - s.height, width: s.width, height: s.height))
            case .side:
                p.frames.append(CGRect(x: width - goWidth - gap - s.width, y: height - s.height, width: s.width, height: s.height))
            case .plus, .chip:
                p.frames.append(CGRect(x: x, y: height - s.height, width: s.width, height: s.height))
                x += s.width + gap
            }
        }
        return p
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        places(proposal.width ?? 320, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, f) in zip(subviews, places(bounds.width, subviews).frames) {
            v.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
        }
    }
}

// MARK: - the + menu

/// The glass pane over the + button.
private struct AskMenu: View {
    @Bindable var ask: AskModel
    let wide: Bool
    @State private var stage = AskStage.shared
    @AppStorage(PrivacyShieldSettings.enabledKey) private var shieldOn = false

    private enum Page { case main, focus, actions }
    @State private var page: Page = UIDemo.scene == "plus-chat" ? .actions : .main

    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var showCamera = false
    @State private var showRecorder = false

    var body: some View {
        ViewThatFits(in: .vertical) {
            rows
            ScrollView { rows }.scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: wide ? 330 : 296)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.pane, style: .continuous))
        .glassPane()
        .animation(Theme.Motion.pane, value: page)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 6, matching: .images)
        .onChange(of: photoItems) {
            let items = photoItems
            photoItems = []
            Task {
                for item in items {
                    if let d = try? await item.loadTransferable(type: Data.self), let a = ImageImport.attachment(from: d) {
                        ask.attachments.append(a)
                    }
                }
                stage.menuOpen = false
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                for u in urls {
                    if let a = AttachmentStore.importFile(at: u) {
                        if a.kind == .image, let d = AttachmentStore.data(a), let small = ImageImport.attachment(from: d) {
                            ask.attachments.append(small)
                        } else {
                            ask.attachments.append(a)
                        }
                    }
                }
                stage.menuOpen = false
            }
        }
        .sheet(isPresented: $showRecorder) {
            RecorderSheet { a in
                if let a { ask.attachments.append(a) }
                showRecorder = false
                if a != nil { stage.menuOpen = false }
            }
            .presentationDetents([.medium])
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { img in
                if let img, let d = img.jpegData(compressionQuality: 0.9), let a = ImageImport.attachment(from: d) {
                    ask.attachments.append(a)
                    stage.menuOpen = false
                }
            }
            .ignoresSafeArea()
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            switch page {
            case .main: main
            case .focus: focusRows
            case .actions: actionRows
            }
        }
        .padding(Theme.Space.s + 2)
        .transition(.opacity)
    }

    // MARK: first page

    @ViewBuilder private var main: some View {
        if ask.modes.count > 1 {
            ForEach(ask.modes) { m in
                PaneRow(title: m.menuName, dot: m.color, selected: ask.mode == m) {
                    ask.mode = m
                    stage.menuOpen = false
                }
            }
        }
        if ask.mode == .search {
            PaneRow(title: "Look in", value: stage.focus.rawValue, more: true) { page = .focus }
        }
        if ask.allowsAttachments {
            HStack(spacing: Theme.Space.s) {
                tile("photo", "Photos") { showPhotos = true }
                tile("camera", "Camera") { showCamera = true }
                if !ask.photosOnly {
                    tile("doc", "Files") { showFiles = true }
                    tile("mic", "Audio") { showRecorder = true }
                }
            }
            .padding(.vertical, Theme.Space.s + 2)
            if !ask.photosOnly {
                PaneRow(title: "Scan", symbol: "doc.viewfinder") { scan() }
            }
        }
        if ask.photosOnly { buttons } else if !ask.actions().isEmpty {
            PaneRow(title: ask.actionsTitle, symbol: "ellipsis.bubble", more: true) { page = .actions }
        }
        if !ask.photosOnly {   // Create runs on the phone: nothing to hide
            PaneSwitch(title: "Privacy shield", symbol: "checkmark.shield", isOn: $shieldOn)
                .accessibilityHint("Hides personal details from cloud models")
        }
    }

    /// Paper through the document camera: the PDF is attached, with its text.
    private func scan() {
        stage.menuOpen = false
        let ask = self.ask, stage = self.stage
        Task {
            do {
                let doc = try await DocumentScan.scan(title: nil) { stage.say($0 == 1 ? "Reading the page" : "Reading \($0) pages") }
                if let doc, let a = Attachment.scan(doc) { ask.attachments.append(a) }
            } catch {
                stage.say(error.localizedDescription)
            }
        }
    }

    private func tile(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: Theme.Space.s) {
                Image(systemName: symbol).font(.system(size: 19, weight: .regular)).frame(height: 22)
                Text(title).font(.footnote).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Theme.Palette.text)
            .frame(maxWidth: .infinity, minHeight: 68)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
        }
        .buttonStyle(.press)
    }

    // MARK: second pages

    @ViewBuilder private var focusRows: some View {
        PaneRow(title: "Look in", symbol: "chevron.backward", strong: true) { page = .main }
        ForEach(AnswerFocus.allCases) { f in
            PaneRow(title: f.rawValue, symbol: f.symbol, selected: stage.focus == f) {
                stage.focus = f
                page = .main
            }
        }
    }

    @ViewBuilder private var actionRows: some View {
        PaneRow(title: ask.actionsTitle, symbol: "chevron.backward", strong: true) { page = .main }
        buttons
    }

    private var buttons: some View {
        ForEach(ask.actions()) { a in
            switch a.kind {
            case .button(let run):
                PaneRow(title: a.title, symbol: a.symbol) { stage.menuOpen = false; run() }
                    .disabled(a.disabled)
            case .share(let text):
                ShareLink(item: text) { PaneRow.label(title: a.title, symbol: a.symbol) }
                    .buttonStyle(.press)
            case .toggle(let on):
                PaneSwitch(title: a.title, symbol: a.symbol, isOn: on)
            }
        }
    }
}

/// A row in a glass pane: an icon or a coloured dot, a name, and a value or a chevron.
struct PaneRow: View {
    let title: String
    var symbol: String? = nil
    var dot: Color? = nil
    var value: String? = nil
    var more = false
    var selected = false
    var strong = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Self.label(title: title, symbol: symbol, dot: dot, value: value, more: more, selected: selected, strong: strong)
        }
        .buttonStyle(.press)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    static func label(title: String, symbol: String? = nil, dot: Color? = nil, value: String? = nil,
                      more: Bool = false, selected: Bool = false, strong: Bool = false) -> some View {
        HStack(spacing: Theme.Space.m + 2) {
            if let dot { Circle().fill(dot).frame(width: 9, height: 9).padding(.horizontal, 1) }
            if let symbol {
                Image(systemName: symbol).font(.system(size: 17, weight: .regular)).frame(width: 24)
            }
            Text(title).font(Theme.Typography.body.weight(strong ? .semibold : .regular)).lineLimit(1)
            Spacer(minLength: Theme.Space.s)
            if let value { Text(value).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1) }
            if more {
                Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.Palette.textTertiary)
            }
        }
        .foregroundStyle(Theme.Palette.text)
        .padding(.horizontal, Theme.Space.m + 2)
        .frame(minHeight: Theme.Size.paneRow)
        .background(selected ? Theme.Palette.selected : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
    }
}

/// A switch in a glass pane.
struct PaneSwitch: View {
    let title: String
    var symbol: String? = nil
    @Binding var isOn: Bool
    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: Theme.Space.m + 2) {
                if let symbol { Image(systemName: symbol).font(.system(size: 17, weight: .regular)).frame(width: 24) }
                Text(title).font(Theme.Typography.body).lineLimit(1)
            }
            .foregroundStyle(Theme.Palette.text)
        }
        .padding(.horizontal, Theme.Space.m + 2)
        .frame(minHeight: Theme.Size.paneRow)
    }
}

// MARK: - modes and actions

/// What the ask box does with the question.
enum AskMode: String, Codable, CaseIterable, Identifiable {
    /// a cited answer from the web (Home, Answers)
    case search
    /// a normal chat with the model (and its tools)
    case chat
    /// a long, many-source report
    case research
    /// a picture
    case image

    var id: String { rawValue }
    /// Search leaves what the web can't answer ("make a website", "wake me at 7") to the
    /// model and its tools.
    func fitting(_ text: String) -> AskMode { self == .search && Errand.isAsked(text) ? .chat : self }
    /// on its chip in the box
    var name: String {
        switch self {
        case .search: return "Search"
        case .chat: return "Chat"
        case .research: return "Research"
        case .image: return "Image"
        }
    }
    /// its name in the composer's + menu
    var menuName: String {
        switch self {
        case .search: return "Search the web"
        case .chat: return "Chat"
        case .research: return "Deep research"
        case .image: return "Create image"
        }
    }
    /// what the box asks for in this mode; nil = the page's own words
    var prompt: String? {
        switch self {
        case .research: return "What should I research?"
        case .image: return "Describe a picture"
        case .search, .chat: return nil
        }
    }
    /// its dot in the + menu
    var color: Color {
        switch self {
        case .search: return Theme.Palette.searchMode
        case .chat: return Theme.Palette.chatMode
        case .research: return Theme.Palette.researchMode
        case .image: return Theme.Palette.imageMode
        }
    }
    /// the light behind the ask box while nothing is running
    var glow: Theme.Glow {
        switch self {
        case .search, .chat: return Appearance.shared.glowColour.glow
        case .research: return Theme.Glows.research
        case .image: return Theme.Glows.image
        }
    }
}

/// An action of the screen the ask box is on, shown in its + menu.
struct ComposerAction: Identifiable {
    enum Kind {
        case button(() -> Void)
        case share(String)
        case toggle(Binding<Bool>)
    }
    let title: String
    let symbol: String
    let kind: Kind
    var disabled = false
    var id: String { title }
}

enum ImageImport {
    /// Downscale to at most 2048 px and save as JPEG (vision APIs don't need more).
    static func attachment(from data: Data) -> Attachment? {
        guard let img = UIImage(data: data) else { return nil }
        let maxSide: CGFloat = 2048
        let scale = min(1, maxSide / max(img.size.width, img.size.height))
        let size = CGSize(width: floor(img.size.width * scale), height: floor(img.size.height * scale))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        let out = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        guard let jpeg = out.jpegData(compressionQuality: 0.85) else { return nil }
        return AttachmentStore.save(jpeg, mimeType: "image/jpeg", displayName: "Photo.jpg")
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    let onDone: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onDone: (UIImage?) -> Void
        init(onDone: @escaping (UIImage?) -> Void) { self.onDone = onDone }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onDone(info[.originalImage] as? UIImage)
            picker.dismiss(animated: true)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onDone(nil)
            picker.dismiss(animated: true)
        }
    }
}
