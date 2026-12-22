/*
 * VoiceModeView.swift — hands-free conversation: listen, send when you stop
 * talking, read the reply aloud sentence by sentence as it streams in, then
 * listen again. Works with any model, including the on-device ones. Tap the
 * screen to send early, or to cut a reply short and talk. The light behind the bar
 * is the ask box's (AskLight), moving with your voice.
 */

import SwiftUI
import AVFoundation
import Speech
import HubKit

@MainActor
@Observable
final class VoiceSession: NSObject, AVSpeechSynthesizerDelegate {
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
    private let synth = AVSpeechSynthesizer()
    private let cloud = CloudSpeaker()
    private var cloudFailed = false
    private var audio: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var silence: Task<Void, Never>?
    private var watcher: Task<Void, Never>?
    private var spoken = 0          // characters of the reply already queued for speech
    private var queued = 0          // utterances not yet finished
    private var replyDone = false
    private var inCode = false
    private var listenGeneration = 0

    init(runner: ChatRunner, store: ConversationStore, convId: UUID) {
        self.runner = runner; self.store = store; self.convId = convId
        super.init()
        synth.delegate = self
        cloud.onFinished = { [weak self] in self?.utteranceEnded() }
        cloud.onError = { [weak self] message in
            self?.cloudFailed = true      // the rest of this session uses the iPhone voice
            self?.error = message
        }
    }

    /// Screenshot mode: listening, without a microphone.
    func demo() { phase = .listening; level = 0.7 }

    func start() async {
        let speechOK = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        guard speechOK else { fail("Allow Speech Recognition for this app in Settings to use voice mode."); return }
        guard await AVAudioApplication.requestRecordPermission() else { fail("Allow the microphone for this app in Settings to use voice mode."); return }
        let s = AVAudioSession.sharedInstance()
        do {
            try s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .duckOthers])
            try s.setActive(true)
        } catch { fail("Couldn't start audio: \(error.localizedDescription)"); return }
        listen()
    }

    func toggleCamera() async {
        if cameraOn {
            camera.stop()
            cameraOn = false
            return
        }
        guard await CameraFeed.authorize() else {
            error = "Allow the camera for this app in the Settings app to use it in voice mode."
            return
        }
        error = nil
        camera.start()
        cameraOn = true
    }

    func end() {
        phase = .stopped
        camera.stop()
        cloud.stop()
        silence?.cancel(); watcher?.cancel()
        stopListening()
        synth.stopSpeaking(at: .immediate)
        if runner.activeConversation == convId { runner.stop() }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Orb tapped: stop talking (or thinking) and listen; while listening, send now.
    func tap() {
        switch phase {
        case .speaking, .thinking:
            watcher?.cancel()
            if runner.activeConversation == convId { runner.stop() }
            queued = 0
            synth.stopSpeaking(at: .immediate)
            cloud.stop()
            listen()
        case .listening:
            if !heard.trimmingCharacters(in: .whitespaces).isEmpty { submit() }
        default: break
        }
    }

    private func fail(_ message: String) {
        error = message
        phase = .stopped
    }

    // MARK: listening

    private func listen() {
        guard phase != .stopped else { return }
        stopListening()
        heard = ""
        level = 0
        listenGeneration += 1
        let generation = listenGeneration
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            fail("Speech recognition isn't available right now."); return
        }
        let engine = AVAudioEngine()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        let input = engine.inputNode
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { [weak self] buffer, _ in
            req.append(buffer)
            let lvl = VoiceSession.level(of: buffer)
            Task { @MainActor in self?.level = lvl }
        }
        engine.prepare()
        do { try engine.start() } catch { fail("Couldn't use the microphone: \(error.localizedDescription)"); return }
        audio = engine
        request = req
        phase = .listening
        recognition = recognizer.recognitionTask(with: req) { [weak self] result, err in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            let failed = err != nil
            Task { @MainActor in self?.recognized(text, final: final, failed: failed, generation: generation) }
        }
    }

    private func recognized(_ text: String?, final: Bool, failed: Bool, generation: Int) {
        guard phase == .listening, generation == listenGeneration else { return }
        if let t = text, !t.isEmpty, t != heard {
            heard = t
            armSilenceTimer()
        }
        if final || failed {
            if !heard.trimmingCharacters(in: .whitespaces).isEmpty { submit() }
            else { listen() }   // nothing said (recognizer timed out): keep listening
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

    private func stopListening() {
        silence?.cancel()
        recognition?.cancel()
        request?.endAudio()
        if let a = audio {
            a.stop()
            a.inputNode.removeTap(onBus: 0)
        }
        audio = nil; request = nil; recognition = nil
    }

    nonisolated static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let ch = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += ch[i] * ch[i] }
        let rms = sqrt(sum / Float(buffer.frameLength))
        // map roughly -50 dB…0 dB to 0…1
        let db = 20 * log10(max(rms, 1e-6))
        return max(0, min(1, (db + 50) / 50))
    }

    // MARK: thinking and speaking

    private func submit() {
        let text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        stopListening()
        guard !text.isEmpty else { listen(); return }
        guard !runner.isRunning else { error = "Another chat is still answering."; listen(); return }
        phase = .thinking
        spoken = 0; queued = 0; replyDone = false; inCode = false
        var attachments: [Attachment] = []
        if cameraOn, let jpeg = camera.snapshot(),
           let a = AttachmentStore.save(jpeg, mimeType: "image/jpeg", displayName: "Camera.jpg") {
            attachments = [a]
        }
        runner.send(text, attachments: attachments, in: convId)
        watcher = Task { [weak self] in
            // the runner marks the chat active right away; wait for it to finish
            while let self, !Task.isCancelled {
                let running = self.runner.activeConversation == self.convId
                self.speakNew(self.replyText(), final: !running)
                if !running { break }
                try? await Task.sleep(for: .milliseconds(150))
            }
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

    private func speakNew(_ text: String, final: Bool) {
        guard phase == .thinking || phase == .speaking else { return }
        if text.count > spoken {
            let rest = String(text.dropFirst(spoken))
            let cut: String.Index? = final ? rest.endIndex : Self.lastSentenceEnd(in: rest)
            if let cut {
                let chunk = String(rest[..<cut])
                spoken += chunk.count
                enqueue(chunk)
            }
        }
        if final {
            replyDone = true
            if queued == 0 { listen() }
        }
    }

    /// End of the last complete sentence (or line) in `s`.
    static func lastSentenceEnd(in s: String) -> String.Index? {
        var best: String.Index?
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            let next = s.index(after: i)
            if c == "\n" { best = next }
            else if ".!?:;".contains(c), next < s.endIndex, s[next].isWhitespace { best = next }
            i = next
        }
        return best
    }

    private func enqueue(_ chunk: String) {
        let text = clean(chunk)
        guard !text.isEmpty else { return }
        queued += 1
        phase = .speaking
        if !cloudFailed, let c = NaturalVoice.current() {
            cloud.enqueue(text, c)
            return
        }
        let u = AVSpeechUtterance(string: text)
        u.voice = Self.voice
        synth.speak(u)
    }

    /// Markdown to speakable text: code blocks are announced, not read.
    private func clean(_ chunk: String) -> String {
        var lines: [String] = []
        for line in chunk.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                if !inCode { lines.append("Here's the code; it's on screen.") }
                inCode.toggle()
                continue
            }
            if inCode { continue }
            var l = line
            l = l.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
            l = l.replacingOccurrences(of: #"https?://\S+"#, with: "link", options: .regularExpression)
            l = l.replacingOccurrences(of: #"^\s*([#>]+|[-*+]\s|\d+\.\s|\|)"#, with: "", options: .regularExpression)
            for s in ["**", "__", "`", "|", "~~"] { l = l.replacingOccurrences(of: s, with: s == "|" ? ", " : "") }
            lines.append(l)
        }
        return lines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The best installed voice for the user's language (Premium, then Enhanced).
    static let voice: AVSpeechSynthesisVoice? = {
        let lang = Locale.current.language.languageCode?.identifier ?? "en"
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(lang) }
        let region = Locale.current.identifier.replacingOccurrences(of: "_", with: "-")
        return voices.max { a, b in
            if a.quality != b.quality { return a.quality.rawValue < b.quality.rawValue }
            return (a.language == region ? 1 : 0) < (b.language == region ? 1 : 0)
        } ?? AVSpeechSynthesisVoice(language: lang)
    }()

    private func utteranceEnded() {
        queued = max(0, queued - 1)
        if queued == 0, replyDone, phase == .speaking { listen() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.utteranceEnded() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.utteranceEnded() }
    }
}

struct VoiceModeView: View {
    let conversationId: UUID
    @Environment(ChatRunner.self) private var runner
    @Environment(ConversationStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var session: VoiceSession?

    /// the light's right side follows a beat behind the left
    @State private var trailing: Double = 0
    @State private var gap: CGFloat = 0

    private var phase: VoiceSession.Phase { session?.phase ?? .starting }
    private var cameraOn: Bool { session?.cameraOn == true }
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
        .alert("Allow this action?", isPresented: Binding(get: { runner.approvalRequest != nil && runner.activeConversation == conversationId },
                                                          set: { if !$0 { runner.answerApproval(false) } })) {
            Button("Allow") { runner.answerApproval(true) }
            Button("Deny", role: .cancel) { runner.answerApproval(false) }
        } message: {
            if let c = runner.approvalRequest { Text("\(c.name)\n\(c.argumentsJSON)") }
        }
        .task {
            let s = VoiceSession(runner: runner, store: store, convId: conversationId)
            session = s
            if UIDemo.isOn { s.demo() } else { await s.start() }
        }
        .onDisappear { session?.end() }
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
            .accessibilityLabel(cameraOn ? "Turn camera off" : "Show the camera what you're talking about")
            if cameraOn {
                Button { session?.camera.flip() } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera").font(.system(size: 18))
                        .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Circle())
                }
                .buttonStyle(.press)
                .accessibilityLabel("Switch camera")
            }
            Text(hint).font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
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
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.askBox, style: .continuous))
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
        case .listening: return session?.heard.isEmpty == false ? "Tap to send now" : "Talk, or tap to stop"
        case .thinking, .speaking: return "Tap to interrupt"
        case .starting, .stopped: return ""
        }
    }

    private var caption: String {
        guard let s = session else { return "" }
        switch s.phase {
        case .listening:
            if s.heard.isEmpty { return s.cameraOn ? "Ask about what the camera sees." : "It sends when you stop talking." }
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
