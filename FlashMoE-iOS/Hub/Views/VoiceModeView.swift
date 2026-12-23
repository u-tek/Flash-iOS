/*
 * VoiceModeView.swift — hands-free conversation: listen, send when you stop
 * talking, read the reply aloud while it is still being written, then listen
 * again. Works with any model, including the on-device ones. Talk over a reply to
 * cut it short, or tap the screen; a tap while listening sends early. The camera is
 * there for models that take images. The light behind the bar is the ask box's
 * (AskLight), moving with your voice.
 */

import SwiftUI
import AVFoundation
import Speech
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
    @ObservationIgnored private var recognition: SFSpeechRecognitionTask?
    @ObservationIgnored private var hearing = 0            // which recognition is the current one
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
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(runner: ChatRunner, store: ConversationStore, convId: UUID, takesImages: @escaping @MainActor () -> Bool) {
        self.runner = runner; self.store = store; self.convId = convId; self.takesImages = takesImages
        player.onIdle = { [weak self] in self?.saidAll() }
        player.onError = { [weak self] message in self?.error = message }
        ear.onLevel = { [weak self] l in Task { @MainActor in self?.moved(l) } }
    }

    /// Screenshot mode: listening, without a microphone.
    func demo() { phase = .listening; level = 0.7 }

    func start() async {
        let speechOK = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        guard speechOK else { fail("Allow Speech Recognition for this app in Settings to use voice mode."); return }
        guard await AVAudioApplication.requestRecordPermission() else { fail("Allow the microphone for this app in Settings to use voice mode."); return }
        guard !ended else { return }
        VoicePack.shared.warmUp()
        Speech.shared.stop()
        do { try openAudio() } catch { fail("Couldn't start audio: \(error.localizedDescription)"); return }
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let began = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
            Task { @MainActor in self?.interrupted(began) }
        })
        listen()
    }

    private func openAudio() throws {
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP, .duckOthers])
        try s.setActive(true)
        let ear = self.ear
        try player.start(microphone: { ear.hear($0) })
    }

    /// A call or Siri took the sound, or gave it back.
    private func interrupted(_ began: Bool) {
        guard !ended else { return }
        if began {
            quietDown()
            player.shutDown()
            phase = .starting
        } else if phase == .starting {
            do { try openAudio(); listen() } catch { fail("Couldn't start audio: \(error.localizedDescription)") }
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
            if !heard.trimmingCharacters(in: .whitespaces).isEmpty { submit() }
        case .starting:
            if !observers.isEmpty { interrupted(false) }   // the sound never came back by itself
        case .stopped: break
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
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            if phase == .listening { fail("Speech recognition isn't available right now.") }
            return
        }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        let mine = hearing
        hearingSince = Date()
        ear.request = req
        recognition = recognizer.recognitionTask(with: req) { [weak self] result, err in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            let failed = err != nil
            Task { @MainActor in self?.recognized(text, over: final || failed, failed: failed, mine) }
        }
    }

    private func stopHearing() {
        hearing += 1
        let old = ear.request
        ear.request = nil
        old?.endAudio()
        recognition?.cancel()
        recognition = nil
    }

    private func recognized(_ text: String?, over: Bool, failed: Bool, _ which: Int) {
        guard which == hearing else { return }
        if phase == .speaking { listenOver(text ?? "", over: over); return }
        guard phase == .listening else { return }
        if let t = text, !t.isEmpty {
            // drop the voice's own words, unless the phone has started a new sentence without them
            let words = t.split(separator: " ")
            let own = words.count > skip ? words.dropFirst(skip).joined(separator: " ") : t
            if own != heard {
                heard = own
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
            guard let self, which == self.hearing, self.phase == .listening else { return }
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
            let which = hearing
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard let self, which == self.hearing, self.phase == .speaking else { return }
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
        stopHearing()
        watcher?.cancel()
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
            self.runner.send(text, attachments: attachments, in: self.convId)
            await self.follow()
        }
    }

    /// Says the reply as it's written.
    private func follow() async {
        // the runner marks the chat active right away; wait for it to finish
        while !Task.isCancelled {
            let running = runner.activeConversation == convId
            guard phase == .thinking || phase == .speaking else { return }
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

/// The microphone's end: gives its sound to the recognition that's running, on the audio thread.
private final class Ear: @unchecked Sendable {
    private let lock = NSLock()
    private var current: SFSpeechAudioBufferRecognitionRequest?
    var onLevel: (@Sendable (Float) -> Void)?

    var request: SFSpeechAudioBufferRecognitionRequest? {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    func hear(_ buffer: AVAudioPCMBuffer) {
        guard let r = request, let one = Self.mono(buffer) else { return }
        r.append(one)
        onLevel?(Self.level(of: one))
    }

    /// With echo cancelling some phones hand over several channels; the first is the voice.
    private static func mono(_ b: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard b.format.channelCount > 1, let from = b.floatChannelData?[0] else { return b }
        guard let f = AVAudioFormat(standardFormatWithSampleRate: b.format.sampleRate, channels: 1),
              let out = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: b.frameLength), let to = out.floatChannelData?[0] else { return nil }
        let step = b.format.isInterleaved ? Int(b.format.channelCount) : 1
        for i in 0..<Int(b.frameLength) { to[i] = from[i * step] }
        out.frameLength = b.frameLength
        return out
    }

    private static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let ch = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += ch[i] * ch[i] }
        let rms = sqrt(sum / Float(buffer.frameLength))
        // map roughly -50 dB…0 dB to 0…1
        let db = 20 * log10(max(rms, 1e-6))
        return max(0, min(1, (db + 50) / 50))
    }
}

struct VoiceModeView: View {
    let conversationId: UUID
    @Environment(ChatRunner.self) private var runner
    @Environment(ConversationStore.self) private var store
    @Environment(ProviderStore.self) private var providers
    @Environment(\.dismiss) private var dismiss
    @State private var session: VoiceSession?
    @State private var picking = false
    @State private var pack = VoicePack.shared

    /// the light's right side follows a beat behind the left
    @State private var trailing: Double = 0
    @State private var gap: CGFloat = 0

    private var phase: VoiceSession.Phase { session?.phase ?? .starting }
    private var cameraOn: Bool { session?.cameraOn == true }
    private var model: ModelRef? {
        if UIDemo.isOn { return UIDemo.voiceModel }
        return store.conversation(conversationId)?.model ?? providers.resolvedDefault()
    }
    private var takesImages: Bool { providers.takesImages(model) }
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
            Theme.Palette.background.ignoresSafeArea()
            AskLight(state: light, rest: Theme.Glows.voice)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            // tap anywhere: send early, or cut a reply short and talk
            Color.clear.contentShape(Rectangle())
                .onTapGesture { session?.tap() }
                .accessibilityElement()
                .accessibilityLabel(title)
                .accessibilityHint(phase == .listening ? "Sends now" : "Stops and listens")
                .accessibilityAddTraits(.isButton)
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: Theme.Space.s) {
                    ModelTitle(label: providers.label(model), color: light == .rest ? Theme.Glows.ready.a : light.glow(rest: Theme.Glows.ready).a,
                               images: takesImages) { picking = true }
                    voiceStatus
                }
                .frame(maxWidth: .infinity)
                .padding(.top, Theme.Space.s)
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
                bar
                    .padding(.horizontal, Theme.Space.askBox)
                    .padding(.bottom, gap < 20 ? Theme.Space.m : Theme.Space.xs)
            }
            .frame(maxWidth: 680 + Theme.Space.askBox * 2)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { gap = $0 }
        }
        .animation(Theme.Motion.pane, value: phase)
        .animation(Theme.Motion.pane, value: cameraOn)
        .onChange(of: level) { old, _ in trailing = old * 0.85 }
        .sheet(isPresented: $picking) {
            ModelPickerView(selection: Binding(
                get: { model },
                set: { ref in store.update(conversationId, touch: false) { $0.model = ref } }))
        }
        .onChange(of: picking) { _, on in session?.hold(on) }
        .onChange(of: takesImages) { _, can in if !can { session?.cameraOff() } }
        .alert("Allow this action?", isPresented: Binding(get: { runner.approvalRequest != nil && runner.activeConversation == conversationId },
                                                          set: { if !$0 { runner.answerApproval(false) } })) {
            Button("Allow") { runner.answerApproval(true) }
            Button("Deny", role: .cancel) { runner.answerApproval(false) }
        } message: {
            if let c = runner.approvalRequest { Text("\(c.name)\n\(c.argumentsJSON)") }
        }
        .task {
            let chat = conversationId, chats = store, accounts = providers
            let s = VoiceSession(runner: runner, store: store, convId: chat, takesImages: {
                accounts.takesImages(chats.conversation(chat)?.model ?? accounts.resolvedDefault())
            })
            session = s
            if UIDemo.isOn { s.demo(); return }
            if providers.localModels.isEmpty { await providers.refreshLocalModels() }
            await s.start()
        }
        .onAppear { store.opened(conversationId) }
        .onDisappear { session?.end(); store.closed(conversationId) }
    }

    /// The voice on its way to the phone, until it can speak.
    @ViewBuilder private var voiceStatus: some View {
        if NaturalVoice.source == NaturalVoice.phononSource {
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
            Button { session?.end(); dismiss() } label: {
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
        case .starting, .stopped: return ""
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
            return String((msgs.last(where: { $0.role == .assistant })?.text ?? "").suffix(240))
        }
    }
}
