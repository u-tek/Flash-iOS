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
    /// The microphone stopped for a moment (false), or is back (true).
    var onMicrophone: (@MainActor (Bool) -> Void)?
    /// It didn't come back.
    var onLost: (@MainActor (String) -> Void)?

    /// What has been said in the last while, for telling it from a person's words.
    private(set) var saying = ""
    var isSpeaking: Bool { !pieces.isEmpty || !waiting.isEmpty }
    private(set) static var anySpeaking = false

    /// Whose voice it is: the one from Settings, or a companion's.
    var choose: @MainActor () async -> NaturalVoice.Config? = { await NaturalVoice.current() }

    /// What the person just said, when this is a talk: the lively voice answers in kind. Nil: a text is read out.
    var answering: String?
    /// The reply is still being written.
    var isMoreComing = false
    private var manner: SpeakingManner?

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
    private let pulse = Pulse()
    private var watch: Task<Void, Never>?
    /// The microphone is being opened: what's said waits for it.
    private var opening = false
    private var opens = 0
    /// Off when this phone, or what's connected to it, can't: then voice mode knows its own words.
    private static var cancelsEcho = true

    /// Sound is cut into pieces of at least this long at the start, so it doesn't stutter.
    private static let cushion = Int(NaturalVoice.sampleRate * 0.2)

    // MARK: the audio engine

    var isRunning: Bool { running }

    /// Only for talking. The audio session must be active.
    func start() throws {
        shutDown()
        try build()
    }

    /// Talking and listening. Sets up the audio session too.
    func start(microphone: @escaping @Sendable (AVAudioPCMBuffer) -> Void) async throws {
        shutDown()
        rebuilds = []
        self.microphone = microphone
        try await open()
    }

    func shutDown() {
        opens += 1
        opening = false
        watch?.cancel()
        watch = nil
        stop()
        tearDown()
        microphone = nil
    }

    private func tearDown() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        guard running else { return }
        running = false
        if microphone != nil { engine.inputNode.removeTap(onBus: 0) }
        node.stop()
        engine.stop()
        // let go of it: a second engine with echo cancelling gets no microphone while the first one exists
        engine = AVAudioEngine()
        node = AVAudioPlayerNode()
    }

    /// The phone can take a moment to hand the microphone over: tries again, in the end
    /// without echo cancelling.
    private func open() async throws {
        opens += 1
        let mine = opens
        opening = true
        defer { if mine == opens { opening = false } }
        var problem: Error = ProviderError("The microphone isn't available.")
        for wait in [0, 250, 500, 1000] {
            if wait > 0 { try await Task.sleep(for: .milliseconds(wait)) }
            guard mine == opens, microphone != nil else { throw CancellationError() }
            do {
                let s = AVAudioSession.sharedInstance()
                // echo cancelling switches to voiceChat by itself, but in the middle of starting
                try s.setCategory(.playAndRecord, mode: Self.cancelsEcho ? .voiceChat : .default,
                                  options: [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP, .duckOthers])
                try s.setActive(true)
                try build()
                note("microphone on")
                watchMicrophone()
                return
            } catch {
                problem = error
                note("microphone failed (\(error.localizedDescription))")
                if wait > 0 { Self.cancelsEcho = false }
            }
        }
        Self.cancelsEcho = true   // it wasn't that
        throw problem
    }

    private func build() throws {
        tearDown()
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        if let microphone {
            let input = engine.inputNode
            if Self.cancelsEcho {
                try input.setVoiceProcessingEnabled(true)   // takes the voice out of what's heard
                input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
            }
            let f = input.outputFormat(forBus: 0)
            guard f.sampleRate > 0, f.channelCount > 0 else { throw ProviderError("The microphone isn't available.") }
            pulse.beat()
            input.installTap(onBus: 0, bufferSize: 1024, format: f, block: Self.tap(microphone, pulse))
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
            Task { @MainActor in
                guard let self, self.running, !self.engine.isRunning else { return }
                self.rebuild("the sound setup changed")
            }
        }
    }

    /// Built outside the main actor: it's called on the audio thread.
    private nonisolated static func tap(_ sink: @escaping @Sendable (AVAudioPCMBuffer) -> Void, _ pulse: Pulse) -> AVAudioNodeTapBlock {
        { buffer, _ in pulse.beat(); sink(buffer) }
    }

    /// When the microphone last gave any sound, silence included.
    private final class Pulse: @unchecked Sendable {
        private let lock = NSLock()
        private var last = 0.0
        func beat() { lock.withLock { last = ProcessInfo.processInfo.systemUptime } }
        var age: TimeInterval { lock.withLock { ProcessInfo.processInfo.systemUptime - last } }
    }

    /// The engine can say it's running while nothing comes in.
    private func watchMicrophone() {
        watch?.cancel()
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                if self.running, !self.opening, self.pulse.age > 2.5 {
                    self.rebuild("nothing came from the microphone", mute: true)
                    return
                }
            }
        }
    }

    /// Headphones came or went, or something else took the sound: starts it again. What
    /// wasn't heard is said again.
    private func rebuild(_ why: String, mute: Bool = false) {
        guard running else { return }
        note(why)
        let unheard = pieces.map(\.text) + waiting
        let same = self.voice, chosen = voiceChosen
        watch?.cancel()
        stop()
        tearDown()
        rebuilds = rebuilds.filter { $0.timeIntervalSinceNow > -10 } + [Date()]
        let often = rebuilds.count
        guard microphone != nil else {
            do {
                guard often < 6 else { throw ProviderError("the phone keeps changing its sound setup") }
                try build()
            } catch {
                onError?("The sound stopped: \(error.localizedDescription)")
                onIdle?()
                return
            }
            voice = same; voiceChosen = chosen
            sayFirst(unheard)
            return
        }
        // a change that keeps coming back comes from the echo cancelling
        if often > (mute ? 1 : 2) { Self.cancelsEcho = false }
        onMicrophone?(false)
        opening = true
        opens += 1
        let mine = opens, said = generation
        Task {
            do {
                try await Task.sleep(for: .milliseconds(150))   // the old engine is gone by then
                guard mine == opens else { return }
                guard often < 6 else { throw ProviderError("The phone keeps changing its sound setup.") }
                try await open()
            } catch is CancellationError { return } catch {
                shutDown()
                onLost?(error.localizedDescription)
                return
            }
            if said == generation {
                voice = same; voiceChosen = chosen
                sayFirst(unheard)
            }
            onMicrophone?(true)
        }
    }

    private func note(_ what: String) {
        guard microphone != nil else { return }
        let s = AVAudioSession.sharedInstance(), r = s.currentRoute
        DiagnosticsCenter.shared.log("[voice] \(what): echo cancelling \(Self.cancelsEcho ? "on" : "off"), \(Int(s.sampleRate)) Hz, "
            + "in \(r.inputs.map { $0.portType.rawValue }.joined(separator: "+")), out \(r.outputs.map { $0.portType.rawValue }.joined(separator: "+"))")
    }

    // MARK: talking

    func say(_ text: String) {
        guard !text.isEmpty else { return }
        waiting.append(text)
        Self.anySpeaking = true
        if worker == nil { work() }
    }

    private func sayFirst(_ texts: [String]) {
        waiting.insert(contentsOf: texts, at: 0)
        guard !waiting.isEmpty else { return }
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
        manner = nil
        isMoreComing = false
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
                if self.ahead > 8 || self.opening { try? await Task.sleep(for: .milliseconds(200)); continue }
                await self.pickVoice(mine)
                guard mine == self.generation, let text = await self.next(mine) else { return }
                await self.make(Piece(text), mine)
            }
            guard let self, mine == self.generation else { return }
            self.worker = nil
            self.settle()
        }
    }

    private func pickVoice(_ mine: Int) async {
        guard !voiceChosen else { return }
        let v = await choose()
        guard mine == generation else { return }
        voice = v
        voiceChosen = true
    }

    /// What's said next. The lively voice gets a few words wrong when they come alone ("Oh, nice!"),
    /// so there they wait a moment for the sentence after them. Nil: it was stopped meanwhile.
    private func next(_ mine: Int) async -> String? {
        guard let first = waiting.first else { return nil }
        guard voice?.isLively ?? false else { waiting.removeFirst(); return first }
        for _ in 0..<8 where isMoreComing && waiting.count == 1 && SpeakingManner.isShort(first) {
            try? await Task.sleep(for: .milliseconds(100))
            guard mine == generation else { return nil }
        }
        guard let (text, taken) = SpeakingManner.joined(waiting) else { return nil }
        waiting.removeFirst(taken)
        return text
    }

    private func make(_ piece: Piece, _ mine: Int) async {
        pieces.append(piece)
        saying = String((saying + " " + piece.text).suffix(600))
        var trimmer = PauseTrimmer(sampleRate: NaturalVoice.sampleRate, pause: PauseTrimmer.pause(after: piece.text))
        var heard = false
        let language = NaturalVoice.otherLanguage(piece.text)
        if var config = voice, config.speaks(language) {
            if case .lively(let id, _) = config {
                let m = answering.map { SpeakingManner.talking(piece.text, after: $0, last: manner) } ?? .reading
                manner = m
                config = .lively(id, m)
            }
            do {
                for try await s in NaturalVoice.samples(piece.text, config) {
                    guard mine == generation else { return }
                    let sound = trimmer.add(s)
                    heard = heard || !sound.isEmpty
                    play(sound, piece)
                }
            } catch {
                guard mine == generation else { return }
                // the iPhone's voice finishes this reply; the lively one only sits out this sentence, its reasons pass
                if !config.isLively { voice = nil }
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
    /// Where it is in what `speak` says, as far as the voice tells.
    var onWord: ((NSRange) -> Void)?

    /// `shared` talks; a talk that's being made has one of its own (TalkMaker), and so has a lesson (LearnHosts).
    override init() {
        super.init()
        synth.delegate = self
    }

    /// The best installed voice for a language (Premium, then Enhanced), by default the user's.
    static func voice(_ language: String? = nil) -> AVSpeechSynthesisVoice? {
        // text is known by its script, a voice by its country
        let lang = language.map { ["zh-Hans": "zh-CN", "zh-Hant": "zh-TW"][$0] ?? $0 } ?? Locale.current.language.languageCode?.identifier ?? "en"
        let region = Locale.current.identifier.replacingOccurrences(of: "_", with: "-")
        return AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(lang) }.max { a, b in
            if a.quality != b.quality { return a.quality.rawValue < b.quality.rawValue }
            return (a.language == region ? 1 : 0) < (b.language == region ? 1 : 0)
        } ?? AVSpeechSynthesisVoice(language: lang)
    }

    /// Two that sound different in a language. With only one, the second talks lower.
    static func two(_ language: String? = nil) -> [(voice: AVSpeechSynthesisVoice?, pitch: Float)] {
        guard let first = voice(language) else { return [(nil, 1), (nil, 0.75)] }
        let others = AVSpeechSynthesisVoice.speechVoices().filter { v in
            v.language.prefix(2) == first.language.prefix(2) && (v.language == "zh-HK") == (first.language == "zh-HK") && v.identifier != first.identifier && v.name != first.name
                && !v.voiceTraits.contains(.isNoveltyVoice) && !v.identifier.contains("eloquence")
        }
        func rank(_ v: AVSpeechSynthesisVoice) -> Int { (v.gender != first.gender ? 100 : 0) + v.quality.rawValue * 10 + (v.language == first.language ? 1 : 0) }
        guard let second = others.max(by: { rank($0) < rank($1) }) else { return [(first, 1), (first, 0.75)] }
        return [(first, 1), (second, 1)]
    }

    private func utterance(_ text: String, _ language: String?) -> AVSpeechUtterance {
        let u = AVSpeechUtterance(string: text)
        u.voice = Self.voice(language)
        return u
    }

    /// `text` as 24 kHz mono, for VoicePlayer. Ends empty if the voice won't give its sound away.
    func samples(_ text: String, language: String?, voice: AVSpeechSynthesisVoice? = nil, pitch: Float = 1) -> AsyncStream<[Float]> {
        writing?.finish()
        let (stream, c) = AsyncStream.makeStream(of: [Float].self)
        writing = c
        let sink = Sink(c)
        let u = utterance(text, language)
        if let voice { u.voice = voice }
        u.pitchMultiplier = pitch
        current = ObjectIdentifier(u)
        synth.write(u, toBufferCallback: Self.receive(sink))
        Task {
            try? await Task.sleep(for: .seconds(4))
            if !sink.started { c.finish() }
        }
        return stream
    }

    /// Says it straight away, past VoicePlayer; returns when it's done.
    func speak(_ text: String, language: String?, voice: AVSpeechSynthesisVoice? = nil, slow: Bool = false) async {
        stop()
        let u = utterance(text, language)
        if let voice { u.voice = voice }
        if slow { u.rate = AVSpeechUtteranceDefaultSpeechRate * 0.75 }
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

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in if self.current == id { self.onWord?(characterRange) } }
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
