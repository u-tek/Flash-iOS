/*
 * AskBar.swift — the ask box and the light behind it.
 *
 * At rest it's one line: + | the question | microphone | one button (voice while it's empty, send
 * once there's text, stop while it runs). With the cursor in it the words get a line of their own
 * and the modes come out beside +. + opens the tray of photos and files in the box itself, and so
 * does a swipe up; a swipe sideways goes to the chat before or after. While you dictate, + becomes
 * cancel and the microphone done. What's sent while it runs waits in rows over the question.
 * There is one for the whole app, drawn over the pages: what it shows and does comes from the page
 * on top (AskStage). What it opens into is in AskPieces, the chats beside in ChatWalk. Colours,
 * sizes and motion come from Theme, the light from AskLight.
 */

import SwiftUI
import UIKit
import HubKit

struct AskBar: View {
    /// how far the light runs past the trailing edge (under the unfolded Duo's rail)
    var lightBleed: CGFloat = 0
    @Environment(AppRouter.self) private var router
    @Environment(ChatRunner.self) private var runner
    @Environment(\.scenePhase) private var scenePhase
    @State private var start = FirstLaunch.shared
    @State private var stage = AskStage.shared
    @State private var walk = ChatWalk.shared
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
    /// The light may be there without the box (the journal).
    private var isLit: Bool { shown || page?.isLit == true }
    private var lit: AskModel { shown || !isLit ? ask : stage.model(for: page) }

    /// The page's state, or the cursor's when nothing is going on.
    private var light: LightState {
        let s = lit.light()
        return s == .rest && typing ? .typing(ask.text.count) : s
    }

    /// Something the chat on this page wants to do, and has to ask first.
    private var asking: ToolCall? { ask.chat != nil && ask.chat == runner.activeConversation ? runner.approvalRequest : nil }

    var body: some View {
        let ask = ask
        let _ = ask.version   // redraw when a page fills in its actions
        let writes = page?.writes
        let chips = shown && asking == nil && !stage.menuOpen && !dictation.isOn(ask) ? ask.chips(typing) : []
        let over = shown && !stage.menuOpen ? ask.over() : nil
        // in pieces: as one expression it's more than the compiler can take
        let layers = ZStack(alignment: .bottom) {
            CameraCover(ask: ask)
            backdrop
                .ignoresSafeArea(.container, edges: [.horizontal, .bottom])
                .opacity(!isLit ? 0 : start.phase == .showing ? 0.3 : 1)   // it comes up when the opening goes
                .offset(y: isLit ? 0 : 40)
                .animation(Theme.Motion.page, value: isLit)
                .animation(.easeOut(duration: 0.9), value: start.phase)
            GeometryReader { g in
                let bottom = Self.gap(under: g.safeAreaInsets.bottom)
                ZStack(alignment: .bottomLeading) {
                    if stage.menuOpen {
                        Color.clear.ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture { stage.menuOpen = false }
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        if let name = walk.name {
                            Text(name).font(Theme.Typography.line.weight(.semibold)).foregroundStyle(Theme.Palette.text).lineLimit(1)
                                .padding(.horizontal, Theme.Space.xl).frame(height: 40)
                                .glassPane(20)
                                .frame(maxWidth: .infinity)
                                .opacity(walk.part)
                        }
                        if let t = stage.toast, let undo = stage.undo {
                            Toast(word: t) { stage.hush(); undo() }.frame(maxWidth: .infinity)
                        } else if let t = stage.toast {
                            Text(t).font(Theme.Typography.line.weight(.semibold)).foregroundStyle(Theme.Palette.onProminent)
                                .padding(.horizontal, Theme.Space.xl).frame(height: 40)
                                .background(Theme.Palette.prominent, in: Pill())
                                .frame(maxWidth: .infinity)
                                .transition(.opacity.combined(with: .offset(y: 10)))
                        }
                        if let call = asking {
                            ApprovalCard(call: call, runner: runner)
                                .transition(.scale(scale: 0.92, anchor: .bottom).combined(with: .opacity))
                        }
                        if let over { over.transition(.scale(scale: 0.94, anchor: .bottom).combined(with: .opacity)) }
                        if !chips.isEmpty {
                            AskChips(all: chips).transition(.opacity.combined(with: .offset(y: Theme.Space.l)))
                        }
                        AskBox(ask: ask, typing: $typing, onStop: { stopped = true })
                            .modifier(Walks(isOn: canWalk, lifts: !stage.menuOpen && !typing && !dictation.isOn(ask)))
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { boxHeight = $0 }
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { stage.boxFrame = $0 }
                            .opacity(stage.opening || !shown ? 0 : 1)
                            .offset(y: shown ? 0 : 40)
                            .allowsHitTesting(shown)
                            .accessibilityHidden(!shown)
                            .overlay(alignment: .bottom) {
                                if let writes, let page { JournalFoot(id: writes, box: stage.model(for: page)).transition(.opacity.combined(with: .offset(y: 110))) }
                            }
                            .animation(Theme.Motion.page, value: writes)
                    }
                    .padding(.horizontal, Theme.Space.askBox)
                    .padding(.bottom, bottom)
                    .frame(maxWidth: 680 + Theme.Space.askBox * 2)
                    // with its tray out it can be made lower: the tray scrolls
                    .clearOfFold(margin: Theme.Space.askBox, least: stage.menuOpen ? CGSize(width: Fold.least.width, height: 280) : nil)
                    .padding(.trailing, ask.column)
                }
                .onChange(of: bottom, initial: true) { _, b in gap = b }
            }
        }
        .allowsHitTesting(shown || writes != nil || stage.toast != nil)
        .accessibilityHidden(!shown && writes == nil && stage.toast == nil)

        let taken = boxHeight + gap + (chips.isEmpty ? 0 : Theme.Size.iconButton + Theme.Space.m)
        let moving = moves(layers, over: chips.map(\.id) + (over == nil ? [] : ["answer"]))
        .onChange(of: typing) { _, on in
            stage.isTyping = on
            if on { MoodDesk.shared.hide() }   // the keyboard needs the room
            if on, ask.text.isEmpty { ask.onCursor() }
            if !on, ask.isEmpty, !stage.menuOpen, !dictation.isOn(ask) { ask.onCursorOut() }
        }
        .onChange(of: taken, initial: true) { _, h in stage.height = h + Theme.Space.m }
        .onChange(of: scenePhase) { _, p in if p == .background { Task { await dictation.finish() } } }
        .onChange(of: router.path) { _, path in
            Task { await dictation.finish() }   // it stays in the box it was said into
            typing = false
            stage.menuOpen = false
            stage.keep(path)
        }

        moving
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

    private func moves(_ layers: some View, over ids: [String]) -> some View {
        layers
            .animation(Theme.Motion.page, value: shown)
            .animation(Theme.Motion.page, value: ask.column)
            .animation(Theme.Motion.pane, value: stage.menuOpen)
            .animation(Theme.Motion.pane, value: stage.toast)
            .animation(Theme.Motion.pop, value: asking?.id)
            .animation(Theme.Motion.pop, value: ids)
            .animation(Theme.Motion.quick, value: ask.attachments.count)
            .animation(Theme.Motion.quick, value: ask.waiting().map(\.id))
    }

    /// Between Home and the chats, with nothing in the box that would be left behind.
    private var canWalk: Bool {
        guard router.path.count <= 1, ask.isEmpty, ask.mode == ask.baseMode, !typing, !stage.menuOpen, !dictation.isOn(ask) else { return false }
        if case .chat? = page { return true }
        return page == nil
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
                VoiceLight(ask: lit, state: light, rest: lit.glow ?? lit.mode.glow, sends: stage.sends, finishes: finishes, pours: pours)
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

/// The choices over the box, slid along when there are many.
private struct AskChips: View {
    let all: [AskChip]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Theme.Space.s) {
                ForEach(all) { c in
                    Button { Feel.tick(); withAnimation(Theme.Motion.quick) { c.act() } } label: {
                        HStack(spacing: Theme.Space.s) {
                            if let s = c.symbol { Image(systemName: s).font(.system(size: 15, weight: .medium)) }
                            Text(c.title).font(Theme.Typography.line.weight(.medium)).lineLimit(1)
                        }
                        .foregroundStyle(c.isOn ? Theme.Palette.onProminent : Theme.Palette.text)
                        .padding(.horizontal, Theme.Space.xl).frame(height: 40)
                        .background { if c.isOn { Pill().fill(Theme.Palette.prominent) } }
                        .glassEffect(.regular.interactive(), in: Pill())
                        .frame(height: Theme.Size.iconButton).contentShape(Pill())
                    }
                    .buttonStyle(.press)
                    .padding(.leading, c.starts ? Theme.Space.m : 0)
                    .accessibilityAddTraits(c.isOn ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .slidesItself()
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
    @Namespace private var space
    @Environment(AppRouter.self) private var router
    private let dictation = Dictation.shared
    /// the cursor was in the box when dictation started: it goes back there
    @State private var wasTyping = false

    /// The modes are out: while it's being written in, and as long as one was picked.
    private var showsModes: Bool {
        ask.modes.count > 1 && !dictation.isOn(ask) && (typing.wrappedValue || stage.menuOpen || !ask.isEmpty || ask.mode != ask.baseMode)
    }
    private var prompt: String {
        if ask.mode == .search, stage.focus != .web { return "Search \(stage.focus.rawValue)" }
        if let look = ask.look, ask.mode == ask.baseMode { return "Change " + (look.part?.theName ?? (look.kind == .website ? "this page" : "it")) }
        return (ask.mode == ask.baseMode ? ask.placeholder : nil) ?? ask.mode.prompt ?? ask.placeholder ?? "Ask anything"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let line = ask.waiting()
            if stage.menuOpen { AskTray(ask: ask).transition(.offset(y: 20).combined(with: .opacity)) }
            if !line.isEmpty { waiting(line) }
            if let look = ask.look, let p = look.part { part(p) { look.part = nil } }
            if !ask.attachments.isEmpty { attachments }
            let listening = dictation.isOn(ask)
            AskRow {
                if listening { cancelButton } else { plusButton }
                if showsModes {
                    ModeLens(ask: ask).layoutValue(key: AskRow.Part.self, value: .modes)
                        .transition(.scale(scale: 0.9, anchor: .leading).combined(with: .offset(x: -14)).combined(with: .opacity))
                }
                if listening { DictatedWords().layoutValue(key: AskRow.Part.self, value: .words) } else { words }
                if listening { doneButton.layoutValue(key: AskRow.Part.self, value: .side) }
                else if queuesNow { stopButton.layoutValue(key: AskRow.Part.self, value: .side) }
                else { micButton.layoutValue(key: AskRow.Part.self, value: .side) }
                goButton
                    .modifier(GrowsFrom(id: "go", space: space, radius: Theme.Size.iconButton / 2))
                    .layoutValue(key: AskRow.Part.self, value: .go)
            }
        }
        .padding(5)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.askBox, style: .continuous))
        .askGlass()
        .animation(Theme.Motion.pane, value: showsModes)
        .animation(Theme.Motion.pop, value: ask.look?.part)
        .animation(Theme.Motion.quick, value: ask.mode)
        .animation(Theme.Motion.quick, value: dictation.isOn(ask))
        .onAppear {
            stage.goSpace = space
            if !ask.modes.contains(ask.mode) { ask.mode = ask.baseMode }
        }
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
        .accessibilityLabel(stage.menuOpen ? "Close" : "Add photos and files")
    }

    /// A plain round button in the box.
    private func plain(_ symbol: String, _ label: String, size: CGFloat = 18, color: Color = Theme.Palette.text, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .regular))
                .foregroundStyle(color)
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                .contentShape(Circle())
        }
        .buttonStyle(.press)
        .transition(.opacity)
        .accessibilityLabel(label)
    }

    // MARK: dictation

    private var micButton: some View {
        let isOn = ask.isListening()
        return plain(isOn ? "microphone.fill" : "microphone", isOn ? "Done" : "Dictate", color: isOn ? Theme.Palette.danger : Theme.Palette.text) {
            guard !ask.onMic() else { return }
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

    /// The part of the site that was tapped: what's typed is about it.
    private func part(_ p: SitePart, _ drop: @escaping () -> Void) -> some View {
        Button(action: drop) {
            HStack(spacing: Theme.Space.s) {
                Text(p.name).font(Theme.Typography.line.weight(.semibold)).foregroundStyle(Theme.Palette.text).contentTransition(.opacity)
                if !p.text.isEmpty {
                    Text(p.text).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1).truncationMode(.tail)
                }
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.Palette.textSecondary)
            }
            .padding(.horizontal, Theme.Space.l).frame(height: 36)
            .background(Theme.Palette.surfaceStrong, in: Pill())
            .contentShape(Pill())
        }
        .buttonStyle(.press)
        .padding(.top, Theme.Space.s).padding(.horizontal, Theme.Space.s).padding(.bottom, Theme.Space.xs)
        .transition(.scale(scale: 0.7, anchor: .leading).combined(with: .opacity))
        .accessibilityLabel("About \(p.theName)")
        .accessibilityHint("Removes it")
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
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .animation(Theme.Motion.pop, value: ask.attachments.map(\.id))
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

/// The box's row: +, the words, the buttons. When the modes are out the words move to a line of
/// their own above, the full width of the box, and the modes get the room between the buttons.
private struct AskRow: Layout {
    enum Part: LayoutValueKey {
        /// `side`: the button beside `go`
        case plus, modes, words, side, go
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
        guard let words = views.first(where: { $0[Part.self] == .words }) else { return Places() }
        var sizes = views.map { [.words, .modes].contains($0[Part.self]) ? .zero : $0.sizeThatFits(.unspecified) }
        let around = zip(views, sizes).reduce(0) { $0 + ([.words, .modes].contains($1.0[Part.self]) ? 0 : $1.1.width + gap) }
        let between = max(40, width - around)
        var bar = sizes.map(\.height).max() ?? 0
        let stacked = views.contains { $0[Part.self] == .modes }
        if let i = views.firstIndex(where: { $0[Part.self] == .modes }) {
            sizes[i] = views[i].sizeThatFits(ProposedViewSize(width: between, height: bar))
            bar = max(bar, sizes[i].height)
        }
        let wordsWidth = stacked ? width - inset * 2 : between
        let wordsHeight = words.sizeThatFits(ProposedViewSize(width: wordsWidth, height: nil)).height
        let height = stacked ? wordsHeight + bar : max(bar, wordsHeight)

        var p = Places(size: CGSize(width: width, height: height))
        var x: CGFloat = 0
        let goWidth = zip(views, sizes).first { $0.0[Part.self] == .go }?.1.width ?? 0
        for (v, s) in zip(views, sizes) {
            switch v[Part.self] {
            case .words:
                p.frames.append(stacked ? CGRect(x: inset, y: 0, width: wordsWidth, height: wordsHeight)
                                        : CGRect(x: x, y: height - wordsHeight, width: wordsWidth, height: wordsHeight))
            case .go:
                p.frames.append(CGRect(x: width - s.width, y: height - s.height, width: s.width, height: s.height))
            case .side:
                p.frames.append(CGRect(x: width - goWidth - gap - s.width, y: height - s.height, width: s.width, height: s.height))
            case .plus, .modes:
                p.frames.append(CGRect(x: x, y: height - (bar + s.height) / 2, width: s.width, height: s.height))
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

// MARK: - rows in a pane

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
    /// in the box's row of modes
    var name: String {
        switch self {
        case .search: return "Search"
        case .chat: return "Chat"
        case .research: return "Research"
        case .image: return "Image"
        }
    }
    var symbol: String {
        switch self {
        case .search: return "magnifyingglass"
        case .chat: return "bubble.left"
        case .research: return "books.vertical"
        case .image: return "photo"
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
    /// its own colour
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
        case .search, .chat: return Skin.shared.glow ?? Appearance.shared.glowColour.glow
        case .research: return Theme.Glows.research
        case .image: return Theme.Glows.image
        }
    }
}

/// An action of the page the ask box is on, shown in its tray.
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

/// The camera, opened from a widget: the photo goes into the box. And the page for the back screen.
private struct CameraCover: View {
    let ask: AskModel
    @State private var stage = AskStage.shared

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .fullScreenCover(isPresented: $stage.camera) {
                CameraPicker { img in
                    if let a = img?.jpegData(compressionQuality: 0.9).flatMap(ImageImport.attachment(from:)) { ask.attachments.append(a) }
                }
                .ignoresSafeArea()
            }
            .fullScreenCover(isPresented: $stage.back) { BackPage() }
            .accessibilityHidden(true)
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
