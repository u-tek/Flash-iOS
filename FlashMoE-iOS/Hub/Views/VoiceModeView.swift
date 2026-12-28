/*
 * VoiceModeView.swift — hands-free conversation: listen, send when you stop
 * talking, read the reply aloud while it is still being written, then listen
 * again. Works with any model, including the on-device ones. Talk over a reply to
 * cut it short, or tap the screen; a tap while listening sends early. The camera is
 * there for models that take images. The light behind the bar is the ask box's
 * (AskLight), moving with your voice. On the Duo standing like a laptop what's said
 * is on the upper half, large enough to read from a step away, and the buttons are on
 * the lower one.
 */

import SwiftUI
import AVFoundation
import HubKit

@MainActor
@Observable
final class VoiceSession {
    enum Phase { case starting, listening, thinking, speaking, stopped }
    private(set) var phase: Phase = .starting
    private(set) var heard = ""
    private(set) var level: Float = 0
    private(set) var error: String?
    /// The camera is on: each thing you say goes with a photo of what it sees.
    private(set) var cameraOn = false
    let camera = CameraFeed()

    private let runner: ChatRunner
    private let store: ConversationStore
    private let convId: UUID
    /// The chat's model takes images: asked before every photo.
    private let takesImages: @MainActor () -> Bool

    private let player = VoicePlayer()
    private let ear = Ear()
    @ObservationIgnored private var hearing: (any Hearing)?
    @ObservationIgnored private var listens = 0            // which hearing is the current one
    @ObservationIgnored private var hearingSince = Date()
    @ObservationIgnored private var quickFailures = 0
    @ObservationIgnored private var silence: Task<Void, Never>?
    @ObservationIgnored private var quiet: Task<Void, Never>?
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var cutter = SpeechCutter()
    @ObservationIgnored private var replyDone = false
    /// Words at the start of what's heard that were the voice's own.
    @ObservationIgnored private var skip = 0
    @ObservationIgnored private var held = false
    @ObservationIgnored private var ended = false
    /// Stopped because the microphone was gone.
    @ObservationIgnored private var silent = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(runner: ChatRunner, store: ConversationStore, convId: UUID, takesImages: @escaping @MainActor () -> Bool) {
        self.runner = runner; self.store = store; self.convId = convId; self.takesImages = takesImages
        if let c = CompanionStore.shared.companion(store.conversation(convId)?.companionId) { player.choose = { await NaturalVoice.voice(of: c) } }
        else { player.choose = { await NaturalVoice.current(sealed: store.conversation(convId)?.sealed ?? false) } }
        player.onIdle = { [weak self] in self?.saidAll() }
        player.onError = { [weak self] message in self?.error = message }
        player.onMicrophone = { [weak self] on in self?.microphone(on) }
        player.onLost = { [weak self] message in self?.lost(message) }
        ear.onLevel = { [weak self] l in Task { @MainActor in self?.moved(l) } }
    }

    /// Screenshot mode: listening, without a microphone.
    func demo() { phase = .listening; level = 0.7 }

    func start() async {
        DictationPack.shared.warmUp()
        guard await DictationPack.allowed() else { fail("Allow Speech Recognition for this app in Settings to use voice mode."); return }
        guard await AVAudioApplication.requestRecordPermission() else { fail("Allow the microphone for this app in Settings to use voice mode."); return }
        guard !ended else { return }
        VoicePack.shared.warmUp()
        if NaturalVoice.isLively { LivelyDesk.shared.warmUp() }
        Speech.shared.stop()
        SongPlayer.makeWay()
        if observers.isEmpty {
            observers = [
                NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
                    let began = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
                    Task { @MainActor in self?.interrupted(began) }
                },
                NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.cameBack() }
                },
            ]
        }
        await openAudio()
    }

    /// Opens the sound and listens.
    private func openAudio() async {
        let ear = self.ear
        do {
            try await player.start(microphone: { ear.hear($0) })
            guard !ended else { player.shutDown(); return }
            guard phase == .starting else { return }
            silent = false
            error = nil
            listen()
        } catch is CancellationError {} catch { lost(error.localizedDescription) }
    }

    /// The sound setup changed: a recognition can't go on with sound of another kind.
    private func microphone(_ on: Bool) {
        guard !ended else { return }
        guard on else { ear.hearing = nil; level = 0; return }
        // words already heard are on their way: the silence timer sends them
        if (phase == .listening && !held && heard.isEmpty) || phase == .speaking { startHearing() }
    }

    private func lost(_ message: String) {
        guard !ended else { return }
        DiagnosticsCenter.shared.recordError("voice", message)
        silence?.cancel(); quiet?.cancel(); watcher?.cancel()
        stopHearing()
        silent = true
        fail(message)
    }

    private func again() {
        guard !ended else { return }
        error = nil
        phase = .starting
        Task { await start() }
    }

    /// Back in the app after something else had the microphone.
    private func cameBack() {
        if phase == .stopped, silent { again() } else { interrupted(false) }
    }

    /// A call or Siri took the sound, or gave it back.
    private func interrupted(_ began: Bool) {
        guard !ended else { return }
        if began {
            quietDown()
            player.shutDown()
            phase = .starting
        } else if phase == .starting {
            Task { await openAudio() }
        }
    }

    func toggleCamera() async {
        if cameraOn { cameraOff(); return }
        guard takesImages() else { return }
        guard await CameraFeed.authorize() else {
            error = "Allow the camera for this app in the Settings app to use it in voice mode."
            return
        }
        guard takesImages(), !ended else { return }
        error = nil
        camera.start()
        cameraOn = true
    }

    func cameraOff() {
        guard cameraOn else { return }
        camera.stop()
        cameraOn = false
    }

    func end() {
        ended = true
        phase = .stopped
        cameraOff()
        quietDown()
        player.shutDown()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        if !UIDemo.isOn { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    /// Screen tapped: stop talking (or thinking) and listen; while listening, send now.
    func tap() {
        switch phase {
        case .speaking, .thinking:
            quietDown()
            listen()
        case .listening:
            if !heard.trimmingCharacters(in: .whitespaces).isEmpty { sendNow() }
        case .starting:
            if !observers.isEmpty { interrupted(false) }   // the sound never came back by itself
        case .stopped: again()
        }
    }

    /// Stops listening while something else is on screen (the models), and starts again after.
    func hold(_ on: Bool) {
        held = on
        guard phase == .listening, !UIDemo.isOn else { return }
        if on { silence?.cancel(); stopHearing(); level = 0 } else { listen() }
    }

    /// No more of this reply: not written, not said, nothing heard.
    private func quietDown() {
        silence?.cancel(); quiet?.cancel(); watcher?.cancel()
        stopHearing()
        player.stop()
        if runner.activeConversation == convId { runner.stop() }
    }

    private func fail(_ message: String) {
        error = message
        phase = .stopped
    }

    // MARK: listening

    private func listen() {
        guard !ended, phase != .stopped else { return }
        heard = ""
        level = 0
        skip = 0
        phase = .listening
        if !held { startHearing() }
    }

    /// Turns what the microphone hears into words, for a message or for someone talking over a reply.
    private func startHearing() {
        stopHearing()
        guard let h = DictationPack.hearing(names: Dictated.names(in: context())) else {
            if phase == .listening { fail("Speech recognition isn't available right now.") }
            return
        }
        let mine = listens
        hearingSince = Date()
        hearing = h
        h.onWords = { [weak self] text, over, failed in self?.recognized(text, over: over, failed: failed, mine) }
        ear.hearing = h
        h.start()
    }

    private func stopHearing() {
        listens += 1
        ear.hearing = nil
        hearing?.cancel()
        hearing = nil
    }

    /// The chat's last messages, for how its names are spelled.
    private func context() -> String {
        (store.conversation(convId)?.messages.suffix(6) ?? []).map(\.text).joined(separator: "\n")
    }

    /// Tapped while listening: the last word may not have been read yet.
    private func sendNow() {
        silence?.cancel()
        guard let h = hearing else { submit(); return }
        ear.hearing = nil
        h.onWords = nil
        let mine = listens
        Task {
            let t = await h.finish()
            guard mine == listens, phase == .listening else { return }
            let words = t.split(separator: " ")
            if words.count > skip { heard = words.dropFirst(skip).joined(separator: " ") }
            submit()
        }
    }

    private func recognized(_ text: String?, over: Bool, failed: Bool, _ which: Int) {
        guard which == listens else { return }
        if phase == .speaking { listenOver(text ?? "", over: over); return }
        guard phase == .listening else { return }
        if let t = text, !t.isEmpty {
            // drop the voice's own words, unless the phone has started a new sentence without them
            let words = t.split(separator: " ")
            let own = words.count > skip ? words.dropFirst(skip).joined(separator: " ") : t
            if own != heard {
                // only new words keep the message open, not a comma that moved
                let more = !Dictated.sameWords(own, heard)
                heard = own
                guard more else { return over ? submit() : () }
                error = nil
                quickFailures = 0
                armSilenceTimer()
            }
        }
        guard over else { return }
        if !heard.trimmingCharacters(in: .whitespaces).isEmpty { submit(); return }
        // nothing said (it stopped by itself): keep listening, but not in a tight circle
        guard failed, Date().timeIntervalSince(hearingSince) < 1 else { quickFailures = 0; listen(); return }
        quickFailures += 1
        guard quickFailures < 6 else { fail("Speech recognition isn't available right now."); return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, which == self.listens, self.phase == .listening else { return }
            self.listen()
        }
    }

    /// Something was heard during a reply: a person cutting in, or the voice itself.
    private func listenOver(_ text: String, over: Bool) {
        let saying = player.saying
        if Interruption.cutsIn(text, saying: saying) {
            let all = text.split(separator: " ")
            let own = Interruption.own(text, saying: saying).count
            silence?.cancel(); quiet?.cancel(); watcher?.cancel()
            player.stop()
            if runner.activeConversation == convId { runner.stop() }
            // the same recognition goes on: what they said so far is the start of the message
            skip = max(0, all.count - own)
            heard = all.dropFirst(skip).joined(separator: " ")
            if hearing?.forget(skip) == true { skip = 0 }
            phase = .listening
            if over { submit() } else { armSilenceTimer() }
            return
        }
        // the first word might be the start of it: speak softer while that's decided
        if !Interruption.own(text, saying: saying).isEmpty, player.volume == 1 {
            player.volume = 0.3
            quiet = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled else { return }
                self?.player.volume = 1
            }
        }
        if over {
            let which = listens
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard let self, which == self.listens, self.phase == .speaking else { return }
                self.startHearing()
            }
        }
    }

    private func armSilenceTimer() {
        silence?.cancel()
        silence = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1300))
            guard !Task.isCancelled, let self, self.phase == .listening,
                  !self.heard.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            self.submit()
        }
    }

    private func moved(_ l: Float) {
        guard phase == .listening, !held else { return }
        level = l
    }

    // MARK: thinking and speaking

    private func submit() {
        let text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        silence?.cancel()
        guard !text.isEmpty else { listen(); return }
        player.answering = text
        stopHearing()
        watcher?.cancel()
        // it's for the app itself: done at once, and said in a few words (not for whoever finds a locked phone)
        let forApp = PhoneLock.isShut(convId) && AppDesk.isOn && AppDesk.shared.speech.read(text) != nil
        if let done = forApp ? PhoneLock.unlockFirst : AppDesk.shared.obey(text, chat: convId, spoken: true) {
            guard !ended else { return }
            error = nil
            guard !done.isEmpty else { listen(); return }
            phase = .speaking
            replyDone = true
            player.say(done)
            startHearing()
            return
        }
        phase = .thinking
        cutter = SpeechCutter()
        replyDone = false
        error = nil
        watcher = Task { [weak self] in
            // a reply that was just cut short takes a moment to stop
            for _ in 0..<50 {
                guard let self, !Task.isCancelled, self.runner.isRunning else { break }
                if self.runner.activeConversation != self.convId { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            // right after the app was opened, the models on this phone aren't known yet
            let known = HubServices.shared.providers
            if known.localModels.isEmpty { await known.refreshLocalModels() }
            guard let self, !Task.isCancelled else { return }
            guard !self.runner.isRunning else {
                self.error = "Another chat is still answering."
                self.listen()
                return
            }
            var attachments: [Attachment] = []
            if self.cameraOn, self.takesImages(), let jpeg = self.camera.snapshot(),
               let a = AttachmentStore.save(jpeg, mimeType: "image/jpeg", displayName: Attachment.voiceCameraName) {
                attachments = [a]
            }
            self.runner.send(text, attachments: attachments, in: self.convId, spoken: true)
            await self.follow()
        }
    }

    /// Says the reply as it's written.
    private func follow() async {
        // the runner marks the chat active right away; wait for it to finish
        while !Task.isCancelled {
            let running = runner.activeConversation == convId
            guard phase == .thinking || phase == .speaking else { return }
            player.isMoreComing = running
            for piece in cutter.take(replyText(), final: !running) {
                if phase == .thinking {
                    phase = .speaking
                    startHearing()   // for someone talking over it
                }
                player.say(piece)
            }
            if !running {
                replyDone = true
                if !player.isSpeaking { listen() }
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Text of the reply to the last thing said (all assistant steps after it).
    private func replyText() -> String {
        guard let c = store.conversation(convId), let u = c.messages.lastIndex(where: { $0.role == .user }) else { return "" }
        let replies = c.messages[(u + 1)...].filter { $0.role == .assistant }
        var t = replies.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n")
        if t.isEmpty, let e = replies.last?.error { t = "Sorry, that didn't work. \(e)" }
        return t
    }

    private func saidAll() {
        if replyDone, phase == .speaking { listen() }
    }
}

struct VoiceModeView: View {
    let conversationId: UUID
    @Environment(ChatRunner.self) private var runner
    @Environment(ConversationStore.self) private var store
    @Environment(ProviderStore.self) private var providers
    @State private var voice = VoiceStage.shared
    @State private var picking = false
    @State private var pack = VoicePack.shared

    /// the light's right side follows a beat behind the left
    @State private var trailing: Double = 0
    @State private var gap: CGFloat = 0
    @Environment(\.fold) private var fold
    /// how far the light is lifted, to begin on the fold
    @State private var lift: CGFloat = 0
    /// standing: all of the talk instead of the last thing said
    @State private var showsText = false

    private var session: VoiceSession? { voice.session }
    private var phase: VoiceSession.Phase { session?.phase ?? .starting }
    private var cameraOn: Bool { session?.cameraOn == true }
    private var model: ModelRef? {
        if UIDemo.isOn { return UIDemo.voiceModel }
        return Seal.model(of: store.conversation(conversationId))
    }
    private var takesImages: Bool { providers.takesImages(model) }
    /// Something this chat wants to do, and has to ask first.
    private var asking: ToolCall? { runner.activeConversation == conversationId ? runner.approvalRequest : nil }
    private var level: Double { Double(min(1, max(0, session?.level ?? 0))) }

    private var light: LightState {
        if session?.error != nil { return .error }
        switch phase {
        case .starting, .stopped: return .rest
        case .listening: return .voice(level, trailing)
        case .thinking: return ModelActivity.shared.light ?? .thinking
        case .speaking: return .writing(0.6)
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Backdrop()
                .fromFold(CGFloat.self, { fold, size in fold.way == .laptop ? max(0, size.height - fold.frame.midY) : 0 }, to: { lift = $0 })
                .ignoresSafeArea()
            AskLight(state: light, rest: Theme.Glows.voice)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, lift)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            // tap anywhere: send early, or cut a reply short and talk
            Color.clear.contentShape(Rectangle())
                .onTapGesture { session?.tap() }
                .accessibilityElement()
                .accessibilityLabel(title)
                .accessibilityHint(phase == .listening ? "Sends now" : phase == .stopped ? "Tries again" : "Stops and listens")
                .accessibilityAddTraits(.isButton)
            if fold.way == .laptop { standing } else { page }
        }
        .animation(Theme.Motion.pane, value: phase)
        .animation(Theme.Motion.pane, value: cameraOn)
        .animation(Theme.Motion.pop, value: asking?.id)
        .onChange(of: level) { old, _ in trailing = old * 0.85 }
        .sheet(isPresented: $picking) {
            ModelsSheet(selection: Binding(
                get: { model },
                set: { ref in store.update(conversationId, touch: false) { $0.model = ref } }))
                .environment(\.isSealed, store.conversation(conversationId)?.sealed == true)
                .environment(\.isAfterDark, store.conversation(conversationId)?.isDark == true)
        }
        .onChange(of: picking) { _, on in session?.hold(on) }
        .onChange(of: takesImages) { _, can in if !can { session?.cameraOff() } }
        .onDisappear { session?.cameraOff() }
        // out of the round button; dragged down it goes on as a bar over the page (VoiceStage)
        .modifier(GrownFrom(id: "go", space: AskStage.shared.goSpace))
    }

    private var names: some View {
        VStack(spacing: Theme.Space.s) {
            ModelTitle(label: providers.label(model), color: light == .rest ? Theme.Glows.ready.a : light.glow(rest: Theme.Glows.ready).a,
                       images: takesImages) { picking = true }
            voiceStatus
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Theme.Space.s)
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            names
            if let s = session, s.cameraOn {
                CameraPreview(session: s.camera.session)
                    .aspectRatio(3 / 4, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous))
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, Theme.Space.page)
                    .padding(.top, Theme.Space.l)
                    .transition(.opacity)
            }
            Spacer(minLength: Theme.Space.l)
            words
                .padding(.horizontal, Theme.Space.page)
                .padding(.bottom, Theme.Space.xl)
                .allowsHitTesting(false)
            if let call = asking {
                ApprovalCard(call: call, runner: runner)
                    .padding(.horizontal, Theme.Space.askBox)
                    .padding(.bottom, Theme.Space.m)
                    .transition(.scale(scale: 0.92, anchor: .bottom).combined(with: .opacity))
            }
            bar
                .padding(.horizontal, Theme.Space.askBox)
                .padding(.bottom, gap < 20 ? Theme.Space.m : Theme.Space.xs)
        }
        .readableOffFold(680 + Theme.Space.askBox * 2, margin: Theme.Space.askBox)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { gap = $0 }
    }

    // MARK: standing like a laptop

    private var standing: some View {
        TwoSides(AnyLayout(VStackLayout(spacing: 0)), laptop: true) { _ in
            VStack(spacing: Theme.Space.l) {
                names.overlay(alignment: .topLeading) {
                    Button { voice.shrink() } label: { RoundIcon(symbol: "chevron.backward", bold: false) }
                        .buttonStyle(.press)
                        .accessibilityLabel("Back")
                        .padding(.leading, Theme.Space.page)
                }
                HStack(alignment: .bottom, spacing: Theme.Space.xxl) {
                    if showsText { talk } else { last.allowsHitTesting(false) }
                    if let s = session, s.cameraOn {
                        CameraPreview(session: s.camera.session)
                            .aspectRatio(3 / 4, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous))
                            .frame(maxWidth: 210)
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, 40)
                .padding(.bottom, Theme.Space.l)
            }
        } second: { _ in
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                if let call = asking {
                    ApprovalCard(call: call, runner: runner).frame(maxWidth: 520)
                        .transition(.scale(scale: 0.92, anchor: .bottom).combined(with: .opacity))
                } else {
                    HStack(spacing: 0) {
                        bigButton(cameraOn ? "video.fill" : "video", cameraOn ? "Turn camera off" : "Camera") { Task { await session?.toggleCamera() } }
                            .disabled(!takesImages)
                        speak
                        bigButton("xmark", "End voice mode") { voice.end() }
                    }
                }
                Spacer(minLength: 0)
                HStack {
                    smallButton("keyboard", "Keyboard") {
                        voice.shrink()
                        Task { try? await Task.sleep(for: .milliseconds(450)); AskStage.shared.putCursorIn() }
                    }
                    Spacer()
                    if cameraOn { smallButton("arrow.triangle.2.circlepath.camera", "Switch camera") { session?.camera.flip() } }
                    if asking != nil { smallButton("xmark", "End voice mode") { voice.end() } }
                    Spacer()
                    smallButton("text.alignleft", showsText ? "Show the last words" : "Show the text") { withAnimation(Theme.Motion.page) { showsText.toggle() } }
                }
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.bottom, Theme.Space.s)
        }
    }

    /// What was said and what comes back, to be read from a step away.
    private var last: some View {
        let mine = said, reply = answered
        return VStack(alignment: .leading, spacing: Theme.Space.l) {
            if !mine.isEmpty {
                Text(mine).font(Theme.Typography.entry).foregroundStyle(Theme.Palette.textSecondary).lineLimit(3)
            }
            if let e = session?.error {
                Text(e).font(Theme.Typography.entry).foregroundStyle(Theme.Palette.text)
            } else if reply.isEmpty {
                Text(title).font(Theme.Typography.statement(36)).foregroundStyle(Theme.Palette.text).contentTransition(.opacity)
            } else {
                // the end of a long one, as it's written
                ViewThatFits(in: .vertical) {
                    ForEach([36, 28, 22], id: \.self) { size in
                        Text(reply).font(Theme.Typography.statement(CGFloat(size))).foregroundStyle(Theme.Palette.text).fixedSize(horizontal: false, vertical: true)
                    }
                    ScrollView {
                        Text(reply).font(Theme.Typography.statement(22)).foregroundStyle(Theme.Palette.text).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .defaultScrollAnchor(.bottom)
                    .scrollIndicators(.hidden)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }

    /// All that was said in this chat.
    private var talk: some View {
        let all = (store.conversation(conversationId)?.messages ?? []).filter { ($0.role == .user || $0.role == .assistant) && !$0.text.isEmpty }.suffix(40)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Space.l) {
                ForEach(all) { m in
                    Text(m.text).font(Theme.Typography.body).foregroundStyle(m.role == .user ? Theme.Palette.textSecondary : Theme.Palette.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .defaultScrollAnchor(.bottom)
        .scrollIndicators(.hidden)
    }

    private var said: String {
        if phase == .listening || phase == .thinking, let h = session?.heard, !h.isEmpty { return h }
        return store.conversation(conversationId)?.messages.last { $0.role == .user }?.text ?? ""
    }

    /// The reply to it, until something new is said.
    private var answered: String {
        guard phase != .thinking, phase != .listening || session?.heard.isEmpty != false,
              let msgs = store.conversation(conversationId)?.messages, let at = msgs.lastIndex(where: { $0.role == .user }) else { return "" }
        return msgs[(at + 1)...].last { $0.role == .assistant && !$0.text.isEmpty }?.text ?? ""
    }

    private var speak: some View {
        Button { session?.tap() } label: {
            Image(systemName: phase == .listening ? "waveform" : "mic.fill").font(.system(size: 44, weight: .medium)).contentTransition(.symbolEffect(.replace))
                .foregroundStyle(Theme.Palette.onProminent)
                .frame(width: 136, height: 136)
                .background(Theme.Palette.prominent, in: Circle())
                .overlay { Circle().strokeBorder(Theme.Glows.voice.a, lineWidth: 4).padding(-10).opacity(phase == .listening ? 1 : 0) }
                .contentShape(Circle())
        }
        .buttonStyle(.press)
        .accessibilityLabel(phase == .listening ? "Send now" : "Speak")
        .frame(maxWidth: .infinity)
    }

    private func bigButton(_ symbol: String, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: symbol).font(.system(size: 28, weight: .regular)).foregroundStyle(Theme.Palette.text)
                .frame(width: 84, height: 84)
                .background(Theme.Palette.surfaceStrong, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.press)
        .accessibilityLabel(label)
        .frame(maxWidth: .infinity)
    }

    private func smallButton(_ symbol: String, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { RoundIcon(symbol: symbol, bold: false) }
            .buttonStyle(.press)
            .accessibilityLabel(label)
    }

    /// The voice on its way to the phone, until it can speak.
    @ViewBuilder private var voiceStatus: some View {
        if NaturalVoice.isLively {
            if LivelyDesk.shared.isLoading { StatusLine(text: "Preparing the voice", color: Theme.Glows.loading.a) }
        } else if NaturalVoice.source == NaturalVoice.phononSource {
            switch pack.state {
            case .missing, .failed:
                Button { pack.get() } label: {
                    Label("Get the voice, \(VoicePack.size)", systemImage: "arrow.down.circle")
                        .font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.press)
            case .downloading(let f):
                StatusLine(text: "Getting the voice, \(Int(f * 100))%", color: Theme.Glows.loading.a)
            case .loading:
                StatusLine(text: "Preparing the voice", color: Theme.Glows.loading.a)
            case .stored, .ready:
                EmptyView()
            }
        }
    }

    /// What's happening in large light type, and under it what was heard or is being said.
    private var words: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(title).font(Theme.Typography.display(cameraOn ? 28 : 40)).tracking(-1).foregroundStyle(Theme.Palette.text)
                .contentTransition(.opacity)
            Text(session?.error ?? caption).font(Theme.Typography.body)
                .foregroundStyle(session?.error == nil ? Theme.Palette.textSecondary : Theme.Palette.text)
                .lineLimit(cameraOn ? 2 : 7, reservesSpace: false)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The ask box's shape: camera on the left, stop on the right.
    private var bar: some View {
        HStack(spacing: Theme.Space.xxs) {
            Button { Task { await session?.toggleCamera() } } label: {
                Image(systemName: cameraOn ? "video.fill" : "video").font(.system(size: 18))
                    .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Circle())
            }
            .buttonStyle(.press)
            .disabled(!takesImages)
            .accessibilityLabel(cameraOn ? "Turn camera off" : "Camera")
            .accessibilityHint(takesImages ? "" : "This model doesn't take images")
            if cameraOn {
                Button { session?.camera.flip() } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera").font(.system(size: 18))
                        .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Circle())
                }
                .buttonStyle(.press)
                .accessibilityLabel("Switch camera")
            }
            Text(hint).font(Theme.Typography.body).foregroundStyle(Theme.Palette.placeholder).lineLimit(1)
                .padding(.leading, Theme.Space.xxs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            Button { voice.end() } label: {
                Image(systemName: "stop.fill").font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.Palette.onProminent)
                    .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                    .background(Theme.Palette.prominent, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.press)
            .accessibilityLabel("End voice mode")
        }
        .foregroundStyle(Theme.Palette.text)
        .padding(5)
        .askGlass()
    }

    private var title: String {
        switch phase {
        case .starting: return "Starting"
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .speaking: return "Speaking"
        case .stopped: return "Voice is off"
        }
    }

    private var hint: String {
        switch phase {
        case .listening: return session?.heard.isEmpty == false ? "Tap to send" : ""
        case .thinking, .speaking: return "Tap to interrupt"
        case .stopped: return "Tap to try again"
        case .starting: return ""
        }
    }

    private var caption: String {
        guard let s = session else { return "" }
        switch s.phase {
        case .listening:
            return s.heard
        case .thinking:
            return s.heard.isEmpty ? (runner.status ?? "") : s.heard
        case .starting, .stopped:
            return ""
        case .speaking:
            let msgs = store.conversation(conversationId)?.messages ?? []
            return String(InReply.plain(msgs.last(where: { $0.role == .assistant })?.text ?? "").suffix(240))
        }
    }
}
