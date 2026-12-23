/*
 * VoicePlayer.swift — says queued text in order, with whatever voice is chosen. Each piece
 * is played while it's being made and the next one is made while this one plays, so there
 * is no wait between them, and stopping is immediate. One audio engine does the talking and,
 * in voice mode, the listening: that way the phone can take the voice out of what the
 * microphone hears, and you can talk over it.
 */

import AVFoundation
import HubKit

@MainActor
final class VoicePlayer {
    /// Everything queued has been heard.
    var onIdle: (@MainActor () -> Void)?
    var onError: (@MainActor (String) -> Void)?

    /// What has been said in the last while, for telling it from a person's words.
    private(set) var saying = ""
    var isSpeaking: Bool { !pieces.isEmpty || !waiting.isEmpty }
    private(set) static var anySpeaking = false

    var volume: Float = 1 { didSet { node.volume = volume } }

    private final class Piece {
        let text: String
        var left = 0          // buffers not yet heard
        var made = false      // all of it is scheduled
        init(_ text: String) { self.text = text }
    }

    private var waiting: [String] = []
    private var pieces: [Piece] = []
    private var worker: Task<Void, Never>?
    private var generation = 0
    /// Seconds scheduled and not yet heard.
    private var ahead = 0.0
    private var first: [Float] = []
    /// The voice of the reply being read: it doesn't change halfway.
    private var voice: NaturalVoice.Config?
    private var voiceChosen = false

    private var engine = AVAudioEngine()
    private var node = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: NaturalVoice.sampleRate, channels: 1)!
    private var microphone: (@Sendable (AVAudioPCMBuffer) -> Void)?
    private var observer: NSObjectProtocol?
    private var running = false
    private var rebuilds: [Date] = []

    /// Sound is cut into pieces of at least this long at the start, so it doesn't stutter.
    private static let cushion = Int(NaturalVoice.sampleRate * 0.2)

    // MARK: the audio engine

    /// Starts the sound, and the microphone when there's something to give it to. The audio
    /// session must be active.
    func start(microphone: (@Sendable (AVAudioPCMBuffer) -> Void)? = nil) throws {
        self.microphone = microphone
        try build()
    }

    func shutDown() {
        stop()
        tearDown()
        microphone = nil
    }

    private func tearDown() {
        guard running else { return }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if microphone != nil { engine.inputNode.removeTap(onBus: 0) }
        node.stop()
        engine.stop()
        running = false
    }

    private func build() throws {
        tearDown()
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        if let microphone {
            let input = engine.inputNode
            do {
                try input.setVoiceProcessingEnabled(true)   // takes the voice out of what's heard
                input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
            } catch { DiagnosticsCenter.shared.log("[voice] no echo cancelling: \(error.localizedDescription)") }
            let f = input.outputFormat(forBus: 0)
            guard f.sampleRate > 0, f.channelCount > 0 else { throw ProviderError("The microphone isn't available.") }
            input.installTap(onBus: 0, bufferSize: 1024, format: f, block: Self.tap(microphone))
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.prepare()
        try engine.start()
        node.volume = volume
        node.play()
        self.engine = engine
        self.node = node
        running = true
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.rebuild() }
        }
    }

    /// Built outside the main actor: it's called on the audio thread.
    private nonisolated static func tap(_ sink: @escaping @Sendable (AVAudioPCMBuffer) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in sink(buffer) }
    }

    /// Headphones came or went: the engine has stopped. What wasn't heard is said again.
    private func rebuild() {
        guard running, !engine.isRunning else { return }
        let unheard = pieces.map(\.text) + waiting
        let same = self.voice, chosen = voiceChosen
        stop()
        rebuilds = rebuilds.filter { $0.timeIntervalSinceNow > -10 } + [Date()]
        do {
            // a change that keeps coming back isn't headphones
            guard rebuilds.count < 6 else { throw ProviderError("the phone keeps changing its sound setup") }
            try build()
        } catch {
            tearDown()
            onError?("The sound stopped: \(error.localizedDescription)")
            onIdle?()
            return
        }
        voice = same; voiceChosen = chosen
        for t in unheard { say(t) }
    }

    // MARK: talking

    func say(_ text: String) {
        guard !text.isEmpty else { return }
        waiting.append(text)
        Self.anySpeaking = true
        if worker == nil { work() }
    }

    /// Silence, now. The next thing said may have another voice.
    func stop() {
        generation += 1
        worker?.cancel()
        worker = nil
        waiting = []; pieces = []; first = []
        ahead = 0
        saying = ""
        voiceChosen = false
        volume = 1
        Self.anySpeaking = false
        SystemVoice.shared.stop()
        guard running else { return }
        node.stop()
        if engine.isRunning { node.play() }
    }

    private func work() {
        let mine = generation
        worker = Task { [weak self] in
            while let self, mine == self.generation, !self.waiting.isEmpty {
                // far enough ahead: a reply that's interrupted shouldn't have been made in full
                if self.ahead > 8 { try? await Task.sleep(for: .milliseconds(200)); continue }
                await self.make(Piece(self.waiting.removeFirst()), mine)
            }
            guard let self, mine == self.generation else { return }
            self.worker = nil
            self.settle()
        }
    }

    private func make(_ piece: Piece, _ mine: Int) async {
        pieces.append(piece)
        saying = String((saying + " " + piece.text).suffix(600))
        if !voiceChosen {
            let v = await NaturalVoice.current()
            guard mine == generation else { return }
            voice = v
            voiceChosen = true
        }
        var trimmer = PauseTrimmer(sampleRate: NaturalVoice.sampleRate, pause: PauseTrimmer.pause(after: piece.text))
        var heard = false
        let language = NaturalVoice.otherLanguage(piece.text)
        if let config = voice, !(config.onDevice && language != nil) {
            do {
                for try await s in NaturalVoice.samples(piece.text, config) {
                    guard mine == generation else { return }
                    let sound = trimmer.add(s)
                    heard = heard || !sound.isEmpty
                    play(sound, piece)
                }
            } catch {
                guard mine == generation else { return }
                voice = nil   // the iPhone's voice finishes this reply
                DiagnosticsCenter.shared.log("[voice] \(error.localizedDescription)")
                if !config.onDevice { onError?(error.localizedDescription) }
            }
        }
        if !heard {
            for await s in SystemVoice.shared.samples(piece.text, language: language) {
                guard mine == generation else { return }
                let sound = trimmer.add(s)
                heard = heard || !sound.isEmpty
                play(sound, piece)
            }
        }
        guard mine == generation else { return }
        let rest = trimmer.finish()
        heard = heard || !rest.isEmpty
        play(rest, piece, last: true)
        if !heard { await SystemVoice.shared.speak(piece.text, language: language) }
        guard mine == generation else { return }
        piece.made = true
        settle()
    }

    /// Schedules sound. At the start (or after a gap) a little is saved up first.
    private func play(_ samples: [Float], _ piece: Piece, last: Bool = false) {
        first += samples
        guard running, !first.isEmpty, last || ahead > 0 || first.count >= Self.cushion else { return }
        let sound = first
        first = []
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sound.count)),
              let channel = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(sound.count)
        sound.withUnsafeBufferPointer { p in if let base = p.baseAddress { channel.update(from: base, count: sound.count) } }
        let seconds = Double(sound.count) / NaturalVoice.sampleRate
        let mine = generation
        piece.left += 1
        ahead += seconds
        node.scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: .dataPlayedBack, completionHandler: Self.played { [weak self, weak piece] in
            guard let self, mine == self.generation else { return }
            piece?.left -= 1
            self.ahead = max(0, self.ahead - seconds)
            self.settle()
        })
    }

    /// As `tap`: the audio engine calls it on a thread of its own.
    private nonisolated static func played(_ then: @escaping @MainActor @Sendable () -> Void) -> AVAudioPlayerNodeCompletionHandler {
        { _ in Task { @MainActor in then() } }
    }

    private func settle() {
        while let p = pieces.first, p.made, p.left == 0 { pieces.removeFirst() }
        guard pieces.isEmpty, waiting.isEmpty, worker == nil else { return }
        ahead = 0
        Self.anySpeaking = false
        onIdle?()
    }
}

/// The iPhone's own voices.
@MainActor
final class SystemVoice: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = SystemVoice()
    private let synth = AVSpeechSynthesizer()
    private var spoken: CheckedContinuation<Void, Never>?
    private var writing: AsyncStream<[Float]>.Continuation?
    private var current: ObjectIdentifier?

    private override init() {
        super.init()
        synth.delegate = self
    }

    /// The best installed voice for a language (Premium, then Enhanced), by default the user's.
    static func voice(_ language: String? = nil) -> AVSpeechSynthesisVoice? {
        let lang = language ?? Locale.current.language.languageCode?.identifier ?? "en"
        let region = Locale.current.identifier.replacingOccurrences(of: "_", with: "-")
        return AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(lang) }.max { a, b in
            if a.quality != b.quality { return a.quality.rawValue < b.quality.rawValue }
            return (a.language == region ? 1 : 0) < (b.language == region ? 1 : 0)
        } ?? AVSpeechSynthesisVoice(language: lang)
    }

    private func utterance(_ text: String, _ language: String?) -> AVSpeechUtterance {
        let u = AVSpeechUtterance(string: text)
        u.voice = Self.voice(language)
        return u
    }

    /// `text` as 24 kHz mono, for VoicePlayer. Ends empty if the voice won't give its sound away.
    func samples(_ text: String, language: String?) -> AsyncStream<[Float]> {
        writing?.finish()
        let (stream, c) = AsyncStream.makeStream(of: [Float].self)
        writing = c
        let sink = Sink(c)
        let u = utterance(text, language)
        current = ObjectIdentifier(u)
        synth.write(u, toBufferCallback: Self.receive(sink))
        Task {
            try? await Task.sleep(for: .seconds(4))
            if !sink.started { c.finish() }
        }
        return stream
    }

    /// Says it straight away, past VoicePlayer; returns when it's done.
    func speak(_ text: String, language: String?) async {
        stop()
        let u = utterance(text, language)
        current = ObjectIdentifier(u)
        await withCheckedContinuation { c in
            spoken = c
            synth.speak(u)
        }
    }

    func stop() {
        writing?.finish()
        writing = nil
        synth.stopSpeaking(at: .immediate)
        done()
    }

    private func done() {
        spoken?.resume()
        spoken = nil
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.finished(id) }
    }

    private func finished(_ id: ObjectIdentifier) {
        guard current == id else { return }
        done()
        // samples normally end with an empty buffer; in case it doesn't come
        guard let writing else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            writing.finish()
        }
    }

    private nonisolated static func receive(_ sink: Sink) -> AVSpeechSynthesizer.BufferCallback {
        { buffer in sink.take(buffer) }
    }

    private final class Once: @unchecked Sendable { var done = false }

    /// Turns the synthesizer's buffers, whatever their format, into 24 kHz mono.
    private final class Sink: @unchecked Sendable {
        private let out: AsyncStream<[Float]>.Continuation
        private let target = AVAudioFormat(standardFormatWithSampleRate: NaturalVoice.sampleRate, channels: 1)!
        private var converter: AVAudioConverter?
        private(set) var started = false

        init(_ out: AsyncStream<[Float]>.Continuation) { self.out = out }

        func take(_ buffer: AVAudioBuffer) {
            guard let b = buffer as? AVAudioPCMBuffer, b.frameLength > 0 else { out.finish(); return }
            started = true
            if converter?.inputFormat != b.format { converter = AVAudioConverter(from: b.format, to: target) }
            let room = AVAudioFrameCount(Double(b.frameLength) * target.sampleRate / b.format.sampleRate) + 512
            guard let converter, let o = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: room) else { out.finish(); return }
            let once = Once()   // this buffer is handed over once
            var error: NSError?
            _ = converter.convert(to: o, error: &error) { _, status in
                if once.done { status.pointee = .noDataNow; return nil }
                once.done = true
                status.pointee = .haveData
                return b
            }
            if let ch = o.floatChannelData?[0], o.frameLength > 0 { out.yield(Array(UnsafeBufferPointer(start: ch, count: Int(o.frameLength)))) }
        }
    }
}
